"""Opt-in pilot backup. Use only with the explicitly approved private repository."""
import re
import fcntl, gzip, json, os, pathlib, plistlib, shutil, sqlite3
import subprocess, sys, tempfile, time, zlib
from contextlib import closing

ROOT = pathlib.Path.home() / 'Library/Application Support/StaminaPilot'
DB = ROOT / 'study.sqlite'
LABEL = 'local.stamina.pilot72.backup'
PLIST = pathlib.Path.home() / 'Library/LaunchAgents' / (LABEL+'.plist')
DOMAIN = 'gui/'+str(os.getuid())
GIT = ROOT/'backup.git'
CONFIG = ROOT/'backup-settings.json'
os.umask(0o077)


def study_id(db):
    row = db.execute("SELECT value FROM meta WHERE key='start'").fetchone()
    if not row:
        raise RuntimeError('No study start')
    return row[0]


def destination(target, gh):
    if not re.fullmatch(r'[A-Za-z0-9-]+/[A-Za-z0-9_][A-Za-z0-9_.-]*',target):
        raise ValueError('Expected GitHub owner/repository')
    info = json.loads(subprocess.check_output([gh,'api','--hostname','github.com',
                                               'repos/'+target],timeout=30))
    if info['full_name'] != target or info['visibility'] != 'private' or info['private'] is not True:
        raise RuntimeError('Private repository check failed')
    return info['id']


def git(gh, *args, data=None):
    return subprocess.check_output(['/usr/bin/git','--git-dir='+str(GIT),
        '-c','credential.helper=', '-c','credential.helper=!'+gh+' auth git-credential',
        '-c','user.name=Pilot backup','-c','user.email=pilot@localhost',
        '-c','core.hooksPath=/dev/null','-c','commit.gpgsign=false',
        *args],input=data,timeout=180,env=dict(os.environ,GIT_TERMINAL_PROMPT='0')).strip()


def verify(config):
    if destination(config['target'],config['gh']) != config['id']:
        raise RuntimeError('Repository identity changed')
    url = 'https://github.com/'+config['target']+'.git'
    if git(config['gh'],'ls-remote','--get-url',url).decode() != url:
        raise RuntimeError('Unexpected Git URL rewrite')
    return url


def export(db, stream, cursor, expected_start):
    # Append-only tables. Row IDs preserve insert order across wall-clock changes.
    db.execute('BEGIN')
    if study_id(db) != expected_start:
        raise RuntimeError('Unexpected study')
    limit = db.execute('SELECT max(rowid) FROM samples').fetchone()[0] or 0
    last = min(limit,cursor['samples']+360)
    errors = db.execute('SELECT max(rowid) FROM errors').fetchone()[0] or 0
    end = dict(samples=last,errors=errors)
    def emit(row):
        stream.write((json.dumps(row,separators=(',',':'))+'\n').encode())
    emit(dict(schema=1,meta=dict(db.execute('SELECT key,value FROM meta')),after=cursor,through=end))
    for row in db.execute('''SELECT s.rowid,s.ts,s.pct,s.watts,s.ac,s.charging,s.temp,s.payload,d.json_zlib
        FROM samples s LEFT JOIN details d ON s.ts=d.ts WHERE s.rowid>? AND s.rowid<=? ORDER BY s.rowid''',
        (cursor['samples'],last)):
        sample = dict(zip(('id','ts','pct','watts','ac','charging','temp'),row[:7]))
        sample['payload'] = json.loads(row[7])
        sample['details'] = json.loads(zlib.decompress(row[8])) if row[8] else None
        emit(sample)
    for row in db.execute('SELECT rowid,ts,kind FROM errors WHERE rowid>? AND rowid<=?',(cursor['errors'],errors)):
        emit(dict(errorId=row[0],ts=row[1],kind=row[2]))
    db.rollback()
    return end, last == limit

def sync(config):
    def cmd(*args, **kwargs):
        return git(config['gh'], *args, **kwargs)
    if not GIT.exists():
        cmd('init','--bare','--initial-branch=main')
    url = verify(config)
    while True:
        if shutil.disk_usage(ROOT).free < 4*1024**3:
            raise RuntimeError('Backup storage reserve')
        has_head = bool(cmd('branch','--list','main'))
        cursor = json.loads(cmd('show','HEAD:cursor.json')) if has_head else dict(samples=0,errors=0)
        with tempfile.NamedTemporaryFile(dir=ROOT) as tmp:
            with closing(sqlite3.connect(DB.as_uri()+'?mode=ro',uri=True)) as db, gzip.GzipFile(
                    filename='',mode='wb',fileobj=tmp,compresslevel=3,mtime=0) as stream:
                end, caught_up = export(db,stream,cursor,config['start'])
            if end == cursor:
                break
            tmp.flush()
            name = 'batch-%06d-%06d.jsonl.gz' % (end['samples'],end['errors'])
            if has_head:
                cmd('read-tree','HEAD')
            else:
                cmd('read-tree','--empty')
            for path,blob in [(name,cmd('hash-object','-w',tmp.name)),
                              ('cursor.json',cmd('hash-object','-w','--stdin',data=json.dumps(end).encode()))]:
                cmd('update-index','--add','--cacheinfo','100644',blob.decode(),path)
            parent = ['-p','HEAD'] if has_head else []
            commit = cmd('commit-tree',cmd('write-tree').decode(),*parent,'-m','Archive '+name)
            cmd('update-ref','refs/heads/main',commit.decode())
        if caught_up:
            break
    url = verify(config)
    cmd('push',url,'refs/heads/main:refs/heads/main')
    if cmd('ls-remote',url,'refs/heads/main').split()[0] != cmd('rev-parse','HEAD'):
        raise RuntimeError('Remote commit mismatch')
    print('Verified',cmd('show','HEAD:cursor.json').decode(),time.ctime(),flush=True)

def run():
    config = json.loads(CONFIG.read_text())
    with (ROOT/'backup.lock').open('w') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        with closing(sqlite3.connect(DB.as_uri()+'?mode=ro',uri=True)) as db:
            if study_id(db) != config['start']:
                raise RuntimeError('Unexpected study')
            deadline = float(config['start'])+72*3600
        done = ROOT/'backup.finished'
        while not done.exists() and time.time() < deadline+86400:
            final = (ROOT/'finished').exists()
            try:
                sync(config)
                if final:
                    done.write_text(time.ctime())
                    return
                delay = 3600
            except Exception as exc:
                print('Retry',type(exc).__name__,time.ctime(),flush=True)
                delay = 600
            time.sleep(min(delay,max(60,deadline-time.time())) if time.time()<deadline else 300)

def install(target):
    if PLIST.exists() or not DB.exists() or (ROOT/'finished').exists():
        sys.exit('Check active study and existing job before installing')
    gh = shutil.which('gh')
    if not gh or not re.fullmatch(r'/[a-zA-Z0-9_./+-]+',gh):
        sys.exit('Install GitHub CLI in a standard location')
    with closing(sqlite3.connect(DB.as_uri()+'?mode=ro',uri=True)) as db:
        start = study_id(db)
    config = dict(target=target,id=destination(target,gh),gh=gh,start=start)
    if CONFIG.exists():
        if json.loads(CONFIG.read_text()) != config:
            sys.exit('Backup already bound to another study or repository')
    elif GIT.exists():
        sys.exit('Refusing to reuse an existing unbound Git cache')
    else:
        with CONFIG.open('x') as settings:
            json.dump(config,settings)
    shutil.copyfile(__file__,ROOT/'backup.py')
    job = dict(Label=LABEL,ProgramArguments=[sys.executable,str(ROOT/'backup.py'),'run'],
               RunAtLoad=True,KeepAlive={'SuccessfulExit':False},ThrottleInterval=300,
               StandardOutPath=str(ROOT/'backup.log'),StandardErrorPath=str(ROOT/'backup-errors.log'))
    PLIST.write_bytes(plistlib.dumps(job))
    try:
        subprocess.run(['launchctl','bootstrap',DOMAIN,str(PLIST)],check=True)
    except Exception:
        PLIST.unlink(missing_ok=True)
        raise

if __name__ == '__main__':
    if len(sys.argv)==4 and sys.argv[1:3] == ['install','--upload-raw-to']:
        install(sys.argv[3])
    elif sys.argv[1:] == ['run']:
        run()
    elif sys.argv[1:] == ['stop']:
        subprocess.run(['launchctl','bootout',DOMAIN+'/'+LABEL],check=False)
        PLIST.unlink(missing_ok=True)
    else:
        sys.exit('Use install --upload-raw-to OWNER/REPOSITORY or stop')
