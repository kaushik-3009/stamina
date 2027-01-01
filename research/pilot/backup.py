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


def hybrid_details(db, first, last):
    """Decode just the blocks touching this batch, including the open block."""
    import hybrid_store
    import hybrid_blocks
    for payload, in db.execute(
            'SELECT payload FROM hybrid_blocks WHERE last_ts>=? AND first_ts<=? ORDER BY first_ts',
            (first, last)):
        for ts, detail, full in hybrid_store.decode_block(payload):
            if first <= ts <= last:
                yield ts, detail, full
    pending = [r[0] for r in db.execute(
        'SELECT payload FROM hybrid_pending WHERE ts<=? ORDER BY ts', (last,))]
    if pending:
        for ts, detail, full in hybrid_store.decode_block(hybrid_blocks.pack(pending)):
            if ts >= first:
                yield ts, detail, full


def export(db, stream, cursor, expected_start, hybrid=False):
    # Append-only tables. Row IDs preserve insert order across wall-clock changes.
    db.execute('BEGIN')
    if study_id(db) != expected_start:
        raise RuntimeError('Unexpected study')
    limit = db.execute('SELECT max(rowid) FROM samples').fetchone()[0] or 0
    last = min(limit,cursor['samples']+360)
    errors = db.execute('SELECT max(rowid) FROM errors').fetchone()[0] or 0
    end = dict(samples=last,errors=errors)
    if last < cursor['samples'] or errors < cursor['errors']:
        raise RuntimeError('Study cursor moved backwards')
    def emit(row):
        stream.write((json.dumps(row,separators=(',',':'))+'\n').encode())
    emit(dict(schema=2 if hybrid else 1,meta=dict(db.execute('SELECT key,value FROM meta')),after=cursor,through=end))
    rows = db.execute('''SELECT s.rowid,s.ts,s.pct,s.watts,s.ac,s.charging,s.temp,s.payload,d.json_zlib
        FROM samples s LEFT JOIN details d ON s.ts=d.ts WHERE s.rowid>? AND s.rowid<=? ORDER BY s.rowid''',
        (cursor['samples'],last)).fetchall()
    if hybrid and rows:
        details = hybrid_details(db, rows[0][1], rows[-1][1])
    for row in rows:
        sample = dict(zip(('id','ts','pct','watts','ac','charging','temp'),row[:7]))
        sample['payload'] = json.loads(row[7])
        if hybrid:
            ts, detail, full = next(details, (None, None, None))
            if ts != row[1]:
                raise RuntimeError('Missing hybrid detail')
            sample.update(details=detail, fullDetail=full)
        else:
            sample['details'] = json.loads(zlib.decompress(row[8])) if row[8] else None
        emit(sample)
    for row in db.execute('SELECT rowid,ts,kind FROM errors WHERE rowid>? AND rowid<=?',(cursor['errors'],errors)):
        emit(dict(errorId=row[0],ts=row[1],kind=row[2]))
    if hybrid and rows and next(details, None) is not None:
        raise RuntimeError('Unmatched hybrid detail')
    db.rollback()
    return end, last == limit

HYBRID_REF = 'refs/heads/hybrid-study'


def sync(config, hybrid=False):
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
                end, caught_up = export(db,stream,cursor,config['start'],hybrid)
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
    ref = config['ref'] if hybrid else 'refs/heads/main'
    cmd('push', url, 'refs/heads/main:' + ref)
    if cmd('ls-remote',url,ref).split()[0] != cmd('rev-parse','HEAD'):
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

def hybrid_paths():
    global ROOT, DB, LABEL, PLIST, GIT, CONFIG
    ROOT = ROOT.with_name('StaminaPilotHybrid')
    DB = ROOT / 'study.sqlite'
    LABEL = 'local.stamina.pilot72.hybrid.backup'
    PLIST = PLIST.with_name(LABEL+'.plist')
    GIT = ROOT/'backup.git'
    CONFIG = ROOT/'backup-settings.json'


def hybrid_tick():
    done = ROOT/'backup.finished'
    if not DB.exists() or done.exists():
        return
    with (ROOT/'backup.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        config = json.loads(CONFIG.read_text())
        if not re.fullmatch(r'refs/heads/hybrid-[a-zA-Z0-9_-]+', config['ref']):
            raise RuntimeError('Unexpected backup branch')
        with closing(sqlite3.connect(DB.as_uri()+'?mode=ro', uri=True)) as db:
            if not db.execute("SELECT 1 FROM sqlite_master WHERE name='hybrid_blocks'").fetchone():
                return
            if not db.execute("SELECT 1 FROM meta WHERE key='start'").fetchone():
                return
            start = study_id(db)
        if 'start' not in config:
            config['start'] = start
            tmp = CONFIG.with_suffix('.tmp')
            tmp.write_text(json.dumps(config))
            tmp.replace(CONFIG)
        if config['start'] != start:
            raise RuntimeError('Unexpected hybrid study')
        final = (ROOT/'finished').exists()
        sync(config, hybrid=True)
        if final:
            done.write_text(time.ctime())


def prepare_hybrid(target):
    """Reserve an empty private branch and arm hourly checks before a study."""
    if PLIST.exists() or DB.exists():
        sys.exit('Hybrid setup requires a fresh study folder and no installed backup job')
    gh = shutil.which('gh')
    if not gh or not re.fullmatch(r'/[a-zA-Z0-9_./+-]+',gh):
        sys.exit('Install GitHub CLI in a standard location')
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    config = dict(target=target, id=destination(target,gh), gh=gh, ref=HYBRID_REF)
    if CONFIG.exists():
        if json.loads(CONFIG.read_text()) != config:
            raise RuntimeError('Different backup binding')
    elif GIT.exists():
        raise RuntimeError('Unbound cache')
    else:
        with CONFIG.open('x') as f:
            json.dump(config, f)
    def cmd(*args, **kwargs):
        return git(gh, *args, **kwargs)
    if not GIT.exists():
        cmd('init','--bare','--initial-branch=main')
    url = verify(config)
    remote = cmd('ls-remote',url,HYBRID_REF)
    if not cmd('branch','--list','main'):
        if remote:
            raise RuntimeError('Branch already exists')
        blob = cmd('hash-object','-w','--stdin',data=b'{"samples":0,"errors":0}')
        tree = cmd('mktree',data=b'100644 blob '+blob+b'\tcursor.json\n')
        commit = cmd('commit-tree',tree.decode(),'-m','Initialize hybrid study backup')
        cmd('update-ref','refs/heads/main',commit.decode())
    if not remote:
        cmd('push',verify(config),'refs/heads/main:'+HYBRID_REF)
    if cmd('ls-remote',url,HYBRID_REF).split()[0] != cmd('rev-parse','HEAD'):
        raise RuntimeError('Branch mismatch')
    for name in ('backup.py','hybrid_store.py','hybrid_blocks.py','hybrid_events.py'):
        shutil.copyfile(pathlib.Path(__file__).with_name(name), ROOT/name)
    job = dict(Label=LABEL, ProgramArguments=[sys.executable,str(ROOT/'backup.py'),'hybrid-tick'],
               RunAtLoad=True, StartInterval=3600,
               StandardOutPath=str(ROOT/'backup.log'), StandardErrorPath=str(ROOT/'backup-errors.log'))
    PLIST.parent.mkdir(parents=True,exist_ok=True)
    PLIST.write_bytes(plistlib.dumps(job))
    try:
        subprocess.run(['launchctl','bootstrap',DOMAIN,str(PLIST)],check=True)
    except Exception:
        PLIST.unlink(missing_ok=True)
        raise


if __name__ == '__main__':
    if len(sys.argv)>1 and sys.argv[1].startswith('hybrid-'):
        hybrid_paths()
    if sys.argv[1:] == ['hybrid-tick']:
        hybrid_tick()
        sys.exit()
    if len(sys.argv)==4 and sys.argv[1:3] == ['hybrid-prepare','--upload-raw-to']:
        prepare_hybrid(sys.argv[3])
        sys.exit()
    if len(sys.argv)==4 and sys.argv[1:3] == ['install','--upload-raw-to']:
        install(sys.argv[3])
    elif sys.argv[1:] == ['run']:
        run()
    elif sys.argv[1:] in (['stop'], ['hybrid-stop']):
        subprocess.run(['launchctl','bootout',DOMAIN+'/'+LABEL],check=False)
        PLIST.unlink(missing_ok=True)
    else:
        sys.exit('Use install --upload-raw-to OWNER/REPOSITORY or stop')
