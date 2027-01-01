"""Local, time-limited macOS battery study. Python 3.9+, standard library."""
from contextlib import closing
import browsers
import datetime, fcntl, json, os, pathlib, platform, plistlib, re
import resource, shutil, sqlite3, subprocess, sys, time, zlib

ROOT = pathlib.Path.home() / 'Library' / 'Application Support' / 'StaminaPilot'
DB = ROOT / 'study.sqlite'
LABEL = 'local.stamina.pilot72'
PLIST = pathlib.Path.home() / 'Library' / 'LaunchAgents' / (LABEL+'.plist')
DOMAIN = 'gui/'+str(os.getuid())
DURATION = 72*3600
INTERVAL = 10
HYBRID = False
CONFIG = pathlib.Path('/Library/Application Support/Stamina/helper-config.json')
CAP = 2*1024**3
os.umask(0o077)

def command(*args):
    return subprocess.check_output(args, timeout=5, stderr=subprocess.DEVNULL)

def battery(raw):
    return parse_gauge(plistlib.loads(raw)[0])

def parse_gauge(d):
    keys = ('Voltage','Amperage','InstantAmperage','CurrentCapacity','MaxCapacity',
            'AppleRawCurrentCapacity','AppleRawMaxCapacity','DesignCapacity','CycleCount',
            'Temperature','ExternalConnected','IsCharging','FullyCharged','ExternalChargeCapable',
            'SystemPowerIn','SystemLoad','BatteryPower','AdapterWatts','adapterControl',
            'cablePresent','TB0T','TB1T','TB2T','BC1V','BC2V','BC3V')
    b = {k:d[k] for k in keys if k in d and isinstance(d[k],(int,float))}
    # macOS 27 exposes mAh capacities under BatteryData. Keep normalized
    # percentage separate and never persist the entire registry dictionary.
    gauge = d.get('BatteryData') or d
    for key in ('DesignCapacity','RemainingCapacity','FullChargeCapacity',
                'NominalChargeCapacity','Temperature','CycleCount','Voltage'):
        if key not in b and isinstance(gauge.get(key), (int, float)):
            b[key] = gauge[key]
    for k in ['Amperage','InstantAmperage','BatteryPower']:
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
    temps = [b[k] for k in ('TB0T','TB1T','TB2T') if 0 < b.get(k,0) < 100]
    temp = sum(temps)/len(temps) if temps else (t/100 if t and 0<t<10000 else None)
    return pct,w,b.get('ExternalConnected'),b.get('IsCharging'),temp,b

def power_mode(b):
    cable, cut = b.get('cablePresent'), b.get('adapterControl')
    ac, charging = b.get('ExternalConnected'), b.get('IsCharging')
    incoming, pack = b.get('SystemPowerIn'), b.get('BatteryPower')
    if ac is None or charging is None or cut not in (None, 0, 8):
        return 'unknown'
    if not ac:
        if charging or (incoming or 0) > 0 or (pack or 0) > 0:
            return 'transition'
        if cable is True and cut == 8:
            return 'adapter-cut'
        if cable is False and cut == 0:
            return 'battery-only'
        return 'battery-unverified'
    if cable is False or cut == 8 or incoming == 0:
        return 'transition'
    if charging:
        return 'charging' if pack is None or pack >= 0 else 'transition'
    if pack is None or incoming is None or incoming < 0:
        return 'connected-unknown'
    if pack == 0:
        return 'adapter-only'
    return 'adapter-plus-battery' if pack < 0 else 'transition'

def annotate(pack):
    b = pack[-1]
    b['powerMode'] = power_mode(b)
    b['intervalSeconds'] = INTERVAL
    try:
        config = json.loads(CONFIG.read_bytes())
        b['stamina'] = {k:config[k] for k in ('limit','sailRange','nativeHold','dischargeTo')
                        if isinstance(config,dict) and type(config.get(k)) is int and 0 <= config[k] <= 100}
    except (OSError,ValueError):
        pass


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

def process_network(raw):
    # nettop -P exports process totals only. Discard the executable name.
    lines = raw.decode(errors='replace').splitlines()
    if not lines or lines[0].rstrip(',') != ',bytes_in,bytes_out':
        raise ValueError('Unknown nettop columns')
    result = {}
    for line in lines[1:]:
        match = re.fullmatch(r'.+\.([0-9]+),([0-9]+),([0-9]+),?', line)
        if match:
            pid, received, sent = map(int, match.groups())
            if pid > 0:
                result[str(pid)] = [received, sent]
    if not result:
        raise ValueError('No readable network totals')
    return result


def memory_bytes(vm):
    fields = {'freeBytes':'Pages free','activeBytes':'Pages active',
              'inactiveBytes':'Pages inactive','wiredBytes':'Pages wired down',
              'compressedBytes':'Pages occupied by compressor','anonymousBytes':'Anonymous pages',
              'fileBackedBytes':'File-backed pages','purgeableBytes':'Pages purgeable'}
    if not vm.get('page_bytes'):
        return {}
    return {key:vm[name]*vm['page_bytes'] for key,name in fields.items() if name in vm}


def sample_pack(extra):
    gauge = (extra.get('probe') or {}).pop('battery', None)
    if gauge:
        try:
            pack = parse_gauge(gauge)
            if pack[1] is not None and pack[2] is not None:
                return pack
        except ValueError:
            pass
    return read_pack()

def detail(bridge, full=True):
    data={}
    for name,fn in [('vm',memory),('en_bytes',network),
                    ('probe',lambda:json.loads(subprocess.check_output([str(ROOT/'probe')],input=b'sample\n' if full else b'light\n',timeout=6,stderr=subprocess.DEVNULL).splitlines()[0]))]:
        try:
            data[name]=fn()
        except Exception as e:
            data[name+'_error']=type(e).__name__
    rows = (data.get('probe') or {}).get('processes') or []
    data['ram'] = memory_bytes(data.get('vm',{}))
    if full:
        try:
            data['nettop'] = process_network(subprocess.check_output(
                ['/usr/bin/nettop','-P','-n','-L','1','-x','-J','bytes_in,bytes_out'],
                stderr=subprocess.DEVNULL,timeout=2))
            data['nettop_ts'] = time.time()
        except (OSError, subprocess.SubprocessError, ValueError) as exc:
            data['nettop_error'] = type(exc).__name__
    data['browsers'] = bridge.sample(rows)
    if rows and all('ppid' in row for row in rows):
        data['parents'] = [[row['pid'], row.pop('ppid')] for row in rows]
        return data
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

def record(c,ts,pack,extra,full=True):
    pct,w,ac,ch,t,b=pack
    with c:
        c.execute('INSERT INTO samples VALUES(?,?,?,?,?,?,?)',(ts,pct,w,ac,ch,t,json.dumps(b)))
        if HYBRID:
            hybrid_runtime.hybrid_store.record(c, ts, extra, full)
        elif extra is not None:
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
        callbacks = hybrid_runtime.Callbacks(ROOT) if HYBRID else None
        try:
            run_locked(lock, callbacks)
        finally:
            if callbacks:
                callbacks.close()

def run_locked(lock, callbacks=None):
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    c=sqlite3.connect(DB,timeout=10)
    if HYBRID:
        c.execute("PRAGMA journal_mode=WAL")
    setup(c)
    if (ROOT/'finished').exists():
        c.close()
        return
    with c:
        c.execute('INSERT OR REPLACE INTO meta VALUES(?,?)',('platform',platform.mac_ver()[0]+' '+platform.machine()))
    if HYBRID:
        with c:
            c.execute("INSERT OR IGNORE INTO meta VALUES('duration',?)", (str(DURATION),))
    start=start_ts(c)
    limit=(start or time.time())+DURATION
    bridge = browsers.Bridge(ROOT,limit)
    if HYBRID:
        with c:
            hybrid_runtime.hybrid_store.setup(c)
        policy = hybrid_runtime.Policy()
        bridge.on_change = callbacks.browser
    if (ROOT/'tabs.js').exists() and time.time()<limit:
        try:
            bridge.prepare()
            bridge.listen()
        except OSError as exc:
            print('Tab extension bridge unavailable',type(exc).__name__,file=sys.stderr,flush=True)
    last_report=0
    report_thread = None
    reason=f'{DURATION//3600} hours elapsed' if HYBRID else '72 hours elapsed'
    while time.time()<limit:
        ts=time.time()
        if HYBRID and shutil.disk_usage(ROOT).free < 3*1024**3:
            time.sleep(min(60, max(0, limit-ts)))
            continue
        if DB.stat().st_size>=CAP or (not HYBRID and shutil.disk_usage(ROOT).free<3*1024**3):
            reason='storage guard reached'
            break
        try:
            full = True
            if HYBRID:
                callbacks.ensure()
                full = policy.due(ts)
                extra = detail(bridge, full)
            else:
                extra=detail(bridge) if DB.stat().st_size<CAP*0.95 else {'degraded':'capacity'}
            pack=sample_pack(extra)
            annotate(pack)
            if HYBRID:
                if not full and policy.opener(ts, pack):
                    full = True
                    extra = detail(bridge, True)
                    pack = sample_pack(extra)
                    annotate(pack)
                extra['callbacks'] = callbacks.snapshot()
                pack[-1]['fullDetail'] = full
            extra['monotonic']=time.monotonic()
            extra['duration_s']=time.time()-ts
            extra['collector_cpu_s']=time.process_time()
            children = resource.getrusage(resource.RUSAGE_CHILDREN)
            extra['children_cpu_s'] = children.ru_utime + children.ru_stime
            extra['collector_pid'] = os.getpid()
            extra['collector_peak_bytes'] = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
            extra['child_peak_bytes'] = children.ru_maxrss
            record(c,ts,pack,extra,full)
            if HYBRID:
                callbacks.acknowledge(extra['callbacks'])
                policy.commit(ts, pack)
            if start is None:
                start=ts
                limit=start+DURATION
        except Exception as e:
            with c:
                c.execute('INSERT INTO errors VALUES(?,?)',(ts,type(e).__name__))
        if start and ts-last_report>=3600:
            try:
                if HYBRID:
                    if report_thread is None or not report_thread.is_alive():
                        import threading
                        report_thread = threading.Thread(target=report, daemon=True)
                        report_thread.start()
                else:
                    report()
                last_report=ts
            except Exception:
                pass
        time.sleep(max(0,min(limit,ts+INTERVAL)-time.time()))
    if HYBRID:
        with c:
            hybrid_runtime.hybrid_store.flush(c)
    c.close()
    (ROOT/'finished').write_text(reason)
    if report_thread:
        report_thread.join()
    if start: report()

def status():
    if not DB.exists():
        print('No study database yet.')
        return
    with closing(sqlite3.connect(DB)) as c:
        setup(c)
        n,last,pct=c.execute('SELECT count(*),max(ts),pct FROM samples').fetchone()
        print('Samples:',n,' Failed reads:',c.execute('SELECT count(*) FROM errors').fetchone()[0])
        if last:
            print('Last sample age (s):',round(time.time()-last),'Battery:',pct,'Percent')
            print('Deadline:',datetime.datetime.fromtimestamp(start_ts(c)+DURATION))
            if HYBRID:
                latest = hybrid_runtime.hybrid_store.latest(c)
                print('Latest detail type', 'full' if latest and latest[2] else 'compact')
                if (ROOT/'finished').exists(): print((ROOT/'finished').read_text())
                return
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
    files = ['pilot.py','review.py','probe.swift','sensors.h','windows.applescript','browsers.py','tabs.js']
    if HYBRID:
        files.extend(['events.swift','hybrid_runtime.py','hybrid_store.py','hybrid_blocks.py','hybrid_events.py'])
    for name in files:
        src=pathlib.Path(__file__).resolve().with_name(name)
        if src!=ROOT/name: shutil.copyfile(src,ROOT/name)
    if HYBRID:
        hybrid_runtime.build(ROOT)
    else:
        try:
            subprocess.run(['xcrun','swiftc','-O','-import-objc-header',str(ROOT/'sensors.h'),str(ROOT/'probe.swift'),'-o',str(ROOT/'probe')],check=True,timeout=120)
        except (OSError,subprocess.SubprocessError):
            print('Using reduced process-only fallback without window data.')
    PLIST.parent.mkdir(parents=True,exist_ok=True)
    job=dict(Label=LABEL,ProgramArguments=[sys.executable,str(ROOT/'pilot.py'),'hybrid-run' if HYBRID else 'run'],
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
            with closing(sqlite3.connect(DB)) as c:
                setup(c)
                if start_ts(c): return status()
    sys.exit('No sample verified. Check status and errors.log or stop.')
def cli(action):
    global ROOT, DB, LABEL, PLIST, HYBRID, hybrid_runtime, DURATION
    if action.startswith('hybrid-'):
        if sys.version_info < (3, 14):
            sys.exit('Hybrid collection requires Python 3.14 with Zstandard.')
        import hybrid_runtime
        HYBRID = True
        DURATION = 7 * 86400
        ROOT = ROOT.with_name('StaminaPilotHybrid')
        DB = ROOT/'study.sqlite'
        LABEL += '.hybrid'
        PLIST = PLIST.with_name(LABEL+'.plist')
        action = action.removeprefix('hybrid-')
    main(action)


if __name__ == '__main__':
    cli(sys.argv[1] if len(sys.argv) > 1 else 'status')
