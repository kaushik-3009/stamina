"""Allowlisted browser metadata. Keep the browser bridge separate from the study database."""
import hmac
import json
import secrets
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

BUNDLES = {
    'Helium':'net.imput.helium', 'Safari':'com.apple.Safari',
    'Chrome':'com.google.Chrome', 'Edge':'com.microsoft.edgemac',
    'Firefox':'org.mozilla.firefox', 'Zen':'app.zen-browser.zen',
    'Dia':'company.thebrowser.dia', 'Arc':'company.thebrowser.Browser',
    'Brave':'com.brave.Browser', 'Opera':'com.operasoftware.Opera',
    'Vivaldi':'com.vivaldi.Vivaldi', 'Chromium':'org.chromium.Chromium',
}
SCRIPTABLE = {'Chrome','Helium','Edge','Brave','Chromium','Dia','Vivaldi','Opera'}
PORT = 49672
MAX_BODY = 256 * 1024


def valid(rows):
    return isinstance(rows,list) and len(rows)<=5000 and all(
        isinstance(t,list) and len(t)==4 and type(t[3]) is bool and
        all(type(n) is int and 0<=n<2**53 for n in t[:3]) and t[2]>0 for t in rows)


def parse_windows(raw):
    rows = []
    for line in raw.decode('ascii').strip().splitlines():
        window,selected,tab_ids = line.split('|')
        ids = [int(i) for i in tab_ids.split(',')] if tab_ids else []
        if ids and not 1 <= int(selected) <= len(ids):
            raise ValueError('Inconsistent selection')
        rows.extend([int(window),tab,index,index==int(selected)] for index,tab in enumerate(ids,1))
    if not valid(rows):
        raise ValueError('Invalid tab identifiers')
    return rows


def scripted(root, name):
    try:
        script = (root/'windows.applescript').read_text().replace('PILOT_BUNDLE',BUNDLES[name])
        raw = subprocess.check_output(['/usr/bin/osascript','-e',script],timeout=3,stderr=subprocess.DEVNULL)
        return {'status':'ok','source':'automation','tabs':parse_windows(raw)}
    except (OSError, subprocess.SubprocessError, ValueError):
        return {'status':'unavailable'}


class Receiver(BaseHTTPRequestHandler):
    timeout = 2

    def log_message(self, *args):
        pass

    def do_POST(self):
        bridge = self.server.bridge
        name = self.path.removeprefix('/')
        try:
            length = int(self.headers.get('Content-Length','0'))
            if (self.headers.get('Host') != '127.0.0.1:'+str(self.server.server_port)
                    or not 0 < length <= MAX_BODY or time.time() >= bridge.deadline
                    or name not in bridge.keys):
                raise ValueError
            token, rows = json.loads(self.rfile.read(length))
            if not isinstance(token,str) or not hmac.compare_digest(token,bridge.keys[name]) or not valid(rows):
                raise ValueError
        except (ValueError,TypeError,RecursionError):
            self.send_error(400)
            return
        previous = bridge.latest.get(name)
        ts = time.time()
        bridge.latest[name] = (ts, rows)
        if bridge.on_change and (previous is None or previous[1] != rows):
            bridge.on_change(name, ts, rows)
        self.send_response(204)
        self.end_headers()


class Bridge:
    def __init__(self, root, deadline):
        self.root = root
        self.deadline = deadline
        self.latest = {}
        self.on_change = None
        self.retry = {}
        self.keys = {}
        self.server = None

    def prepare(self):
        folder = self.root/'Browsers'
        folder.mkdir(mode=0o700,exist_ok=True)
        source = (self.root/'tabs.js').read_text()
        for name in BUNDLES:
            dest = folder/name
            dest.mkdir(mode=0o700,exist_ok=True)
            key = dest/'background.js'
            prefix = 'const credential = '
            token = secrets.token_hex(32)
            if key.exists():
                old = key.read_text().splitlines()[0]
                if old.startswith(prefix):
                    token = json.loads(old[len(prefix):-1])
            self.keys[name] = token
            endpoint = f'http://127.0.0.1:{PORT}/{name}'
            config = (prefix+json.dumps(token)+';\nconst endpoint = '+json.dumps(endpoint)+
                      ';\nconst expires = '+str(int(self.deadline*1000))+';\n')
            key.write_text(config+source)
            background = ({'scripts':['background.js']} if name in ('Firefox','Zen','Safari')
                          else {'service_worker':'background.js'})
            manifest = dict(manifest_version=3,name='Battery pilot — '+name,version='1.0',
                            permissions=['alarms'],host_permissions=['http://127.0.0.1/*'],
                            background=background)
            (dest/'manifest.json').write_text(json.dumps(manifest,indent=2))

    def listen(self, port=PORT):
        self.server = HTTPServer(('127.0.0.1',port),Receiver)
        self.server.bridge = self
        threading.Thread(target=self.server.serve_forever,args=(5,),daemon=True).start()

    def sample(self, processes):
        pids = {p.get('bundleId'):p['pid'] for p in processes}
        result = {}
        start = time.monotonic()
        for name,bundle in BUNDLES.items():
            if bundle not in pids:
                self.latest.pop(name,None)
                self.retry.pop(name,None)
                continue
            stamp, rows = self.latest.get(name,(0,None))
            if rows is not None and 0 <= time.time()-stamp <= 90:
                observation = dict(status='ok',source='extension',received=stamp,tabs=rows)
            elif name in SCRIPTABLE:
                if time.time() < self.retry.get(name,0):
                    observation = dict(status='unavailable')
                elif time.monotonic()-start > 2:
                    observation = dict(status='skipped')
                else:
                    observation = scripted(self.root,name)
                    if observation['status'] != 'ok':
                        self.retry[name] = time.time()+60
            else:
                observation = dict(status='extension-required')
            result[name] = dict(observation,pid=pids[bundle])
        return result
