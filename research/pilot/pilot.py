"""Local, time-limited macOS battery study. Python 3.9+, standard library."""
import datetime, fcntl, json, os, pathlib, platform, plistlib, re
import shutil, sqlite3, subprocess, sys, time, zlib

ROOT = pathlib.Path.home() / 'Library' / 'Application Support' / 'StaminaPilot'
DB = ROOT / 'study.sqlite'
LABEL = 'local.stamina.pilot72'
PLIST = pathlib.Path.home() / 'Library' / 'LaunchAgents' / (LABEL+'.plist')
DOMAIN = 'gui/'+str(os.getuid())
DURATION = 72*3600
CAP = 2*1024**3
os.umask(0o077)

def command(*args):
    return subprocess.check_output(args, timeout=5, stderr=subprocess.DEVNULL)

def battery(raw):
    d = plistlib.loads(raw)[0]
    keys = ('Voltage','Amperage','InstantAmperage','CurrentCapacity','MaxCapacity',
            'AppleRawCurrentCapacity','AppleRawMaxCapacity','DesignCapacity','CycleCount',
            'Temperature','ExternalConnected','IsCharging','FullyCharged','ExternalChargeCapable')
    b = {k:d[k] for k in keys if k in d and isinstance(d[k],(int,float))}
    for k in ['Amperage','InstantAmperage']:
        if k in b and b[k]>=2**63:
            b[k]-=2**64
        elif k in b and 2**31<=b[k]<2**32:
            b[k]-=2**32
    ma = b.get('Amperage',b.get('InstantAmperage'))
    mv = b.get('Voltage')
    w = -ma*mv/1e6 if ma is not None and mv and 0<mv<30000 and abs(ma)<30000 else None
    pct = b.get('CurrentCapacity')
    if pct is None or not 0<=pct<=100 or b.get('MaxCapacity',100)!=100:
        raise ValueError('No normalized battery percentage')
    t = b.get('Temperature')
    return pct,w,b.get('ExternalConnected'),b.get('IsCharging'),t/100 if t and 0<t<10000 else None,b

def read_pack():
    return battery(command('/usr/sbin/ioreg','-a','-r','-c','AppleSmartBattery'))

def memory():
    raw=command('/usr/bin/vm_stat').decode()
    return {k:int(v) for k,v in re.findall(r'^([A-Za-z "()-]+):\s+(\d+)',raw,re.M)} | {
        'page_bytes':int(re.search(r'page size of (\d+)',raw).group(1))}

def fallback():
    rows=[]
    for line in command('/bin/ps','-axo','pid=,ppid=,pcpu=,rss=,comm=').decode(errors='replace').splitlines():
        p=line.split(None,4)
        if len(p)==5:
            rows.append([*p[:4],os.path.basename(p[4])[:100]])
    return rows

def network():
    # Only aggregate link counters. Never persist addresses or destinations.
    totals=[0,0]
    for line in command('/usr/sbin/netstat','-ibn').decode(errors='replace').splitlines():
        a=line.split()
        if len(a)>=10 and a[0].startswith('en') and a[2].startswith('<Link#') and a[6].isdigit() and a[9].isdigit():
            totals[0]+=int(a[6])
            totals[1]+=int(a[9])
    return totals

def detail():
    data={}
    for name,fn in [('vm',memory),('en_bytes',network),
                    ('probe',lambda:json.loads(subprocess.check_output([str(ROOT/'probe')],input=b'sample\n',timeout=6,stderr=subprocess.DEVNULL).splitlines()[0]))]:
        try:
            data[name]=fn()
        except Exception as e:
            data[name+'_error']=type(e).__name__
    try:
        data['parents']=[list(map(int,line.split())) for line in command('/bin/ps','-axo','pid=,ppid=').splitlines() if len(line.split())==2]
    except Exception:
        data['parents_error']=True
    if not (data.get('probe') or {}).get('processes'):
        try:
            data['ps_pid_ppid_cpu_rssKB_name']=fallback()
        except Exception as e:
            data['ps_error']=type(e).__name__
    return data

def setup(c):
    c.executescript('''
    CREATE TABLE IF NOT EXISTS samples(ts REAL PRIMARY KEY,pct REAL,watts REAL,ac INTEGER,charging INTEGER,temp REAL,payload TEXT);
    CREATE TABLE IF NOT EXISTS details(ts REAL PRIMARY KEY, json_zlib BLOB);
    CREATE TABLE IF NOT EXISTS errors(ts REAL, kind TEXT);
    CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY,value TEXT);
    ''')
    c.commit()

def record(c,ts,pack,extra):
    pct,w,ac,ch,t,b=pack
    with c:
        c.execute('INSERT INTO samples VALUES(?,?,?,?,?,?,?)',(ts,pct,w,ac,ch,t,json.dumps(b)))
        if extra is not None:
            c.execute('INSERT INTO details VALUES(?,?)',(ts,zlib.compress(json.dumps(extra,separators=(',',':')).encode(),3)))
        c.execute("INSERT OR IGNORE INTO meta VALUES('start',?)",(str(ts),))

def start_ts(c):
    r=c.execute("SELECT value FROM meta WHERE key='start'").fetchone()
    return float(r[0]) if r else None

def report():
    with (ROOT/'report.tmp').open('w') as out:
        subprocess.run([sys.executable,str(ROOT/'review.py'),str(DB)],stdout=out,check=True)
    (ROOT/'report.tmp').replace(ROOT/'report.txt')

def run():
    with (ROOT/'lock').open('w') as lock:
        run_locked(lock)

def run_locked(lock):
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    c=sqlite3.connect(DB,timeout=10)
    setup(c)
    if (ROOT/'finished').exists(): return
    with c:
        c.execute('INSERT OR REPLACE INTO meta VALUES(?,?)',('platform',platform.mac_ver()[0]+' '+platform.machine()))
    start=start_ts(c)
    limit=(start or time.time())+DURATION
    last_report=0
    reason='72 hours elapsed'
    while time.time()<limit:
        ts=time.time()
        if shutil.disk_usage(ROOT).free<3*1024**3 or DB.stat().st_size>=CAP:
            reason='storage guard reached'
            break
        try:
            pack=read_pack()
            extra=detail() if DB.stat().st_size<CAP*0.95 else {'degraded':'capacity'}
            extra['monotonic']=time.monotonic()
            extra['duration_s']=time.time()-ts
            extra['collector_cpu_s']=time.process_time()
            record(c,ts,pack,extra)
            if start is None:
                start=ts
                limit=start+DURATION
        except Exception as e:
            with c:
                c.execute('INSERT INTO errors VALUES(?,?)',(ts,type(e).__name__))
        if start and ts-last_report>=3600:
            try:
                report()
                last_report=ts
            except Exception:
                pass
        time.sleep(max(0,min(limit,ts+15)-time.time()))
    c.close()
    (ROOT/'finished').write_text(reason)
    if start: report()

def status():
    if not DB.exists():
        print('No study database yet.')
        return
    with sqlite3.connect(DB) as c:
        setup(c)
        n,last,pct=c.execute('SELECT count(*),max(ts),pct FROM samples').fetchone()
        print('Samples:',n,' Failed reads:',c.execute('SELECT count(*) FROM errors').fetchone()[0])
        if last:
            print('Last sample age (s):',round(time.time()-last),'Battery:',pct,'Percent')
            print('Deadline:',datetime.datetime.fromtimestamp(start_ts(c)+DURATION))
            print('Latest detail fields:',list(json.loads(zlib.decompress(c.execute('SELECT json_zlib FROM details ORDER BY ts DESC LIMIT 1').fetchone()[0]))))
    if (ROOT/'finished').exists(): print((ROOT/'finished').read_text())
    print('Local data:',ROOT)

def main(action):
    if sys.platform!='darwin': sys.exit('Run on the target Mac.')
    ROOT.mkdir(parents=True,exist_ok=True,mode=0o700)
    if action=='run': return run()
    if action=='status': return status()
    if action=='report':
        if not DB.exists(): sys.exit('No study yet.')
        report()
        print((ROOT/'report.txt').read_text())
        return
    if action=='stop':
        subprocess.run(['launchctl','bootout',DOMAIN+'/'+LABEL],check=False)
        PLIST.unlink(missing_ok=True)
        print('LaunchAgent removed. Data retained at',ROOT)
        return
    if action!='start': sys.exit('Use start, status, report or stop')
    if (ROOT/'finished').exists(): sys.exit('Study ended. Review and archive the study folder first.')
    if PLIST.exists(): return status()
    if shutil.disk_usage(ROOT).free<3*1024**3: sys.exit('Free at least 3 GiB before starting.')
    print('Battery preflight:',read_pack()[:5])
    for name in ('pilot.py','review.py','probe.swift'):
        src=pathlib.Path(__file__).resolve().with_name(name)
        if src!=ROOT/name: shutil.copyfile(src,ROOT/name)
    try:
        subprocess.run(['xcrun','swiftc',str(ROOT/'probe.swift'),'-o',str(ROOT/'probe')],check=True,timeout=120)
    except (OSError,subprocess.SubprocessError):
        print('Using reduced process-only fallback without window data.')
    PLIST.parent.mkdir(parents=True,exist_ok=True)
    job=dict(Label=LABEL,ProgramArguments=[sys.executable,str(ROOT/'pilot.py'),'run'],
             RunAtLoad=True,KeepAlive={'SuccessfulExit':False},ThrottleInterval=60,
             StandardErrorPath=str(ROOT/'errors.log'))
    PLIST.write_bytes(plistlib.dumps(job))
    try:
        subprocess.run(['launchctl','bootstrap',DOMAIN,str(PLIST)],check=True)
    except Exception:
        PLIST.unlink(missing_ok=True)
        raise
    for _ in range(25):
        time.sleep(1)
        if DB.exists() and DB.stat().st_size>0:
            with sqlite3.connect(DB) as c:
                setup(c)
                if start_ts(c): return status()
    sys.exit('No sample verified. Check status and errors.log or stop.')
if __name__=='__main__': main(sys.argv[1] if len(sys.argv)>1 else 'status')
