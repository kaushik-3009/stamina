import http.client
import json
import subprocess
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

import browsers

class Browsers(unittest.TestCase):
    def test_bridge(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root/'tabs.js').write_text(Path(__file__).with_name('tabs.js').read_text())
            bridge = browsers.Bridge(root,time.time()+100)
            bridge.prepare()
            for name in browsers.BUNDLES:
                manifest = json.loads((root/'Browsers'/name/'manifest.json').read_text())
                self.assertEqual(manifest['permissions'],['alarms'])
                self.assertEqual(manifest['host_permissions'],['http://127.0.0.1/*'])
            bridge.listen(0)
            try:
                def submit(token,rows):
                    conn = http.client.HTTPConnection('127.0.0.1',bridge.server.server_port,timeout=3)
                    try:
                        conn.request('POST','/Safari',json.dumps([token,rows]))
                        return conn.getresponse().status
                    finally:
                        conn.close()
                tabs = [[2,4,1,True]]
                self.assertEqual(submit(bridge.keys['Zen'],tabs),400)
                self.assertEqual(submit(bridge.keys['Safari'],[['url',2,1,False]]),400)
                self.assertEqual(submit(bridge.keys['Safari'],tabs),204)
                processes = [{'pid':i,'bundleId':bundle} for i,bundle in enumerate(browsers.BUNDLES.values(),1)]
                with patch.object(browsers,'scripted',return_value={'status':'unavailable'}):
                    result = bridge.sample(processes)
                    self.assertEqual(set(result),set(browsers.BUNDLES))
                    self.assertEqual(result['Safari']['tabs'],tabs)
                    bridge.latest['Safari'] = (time.time()-100,tabs)
                    self.assertEqual(bridge.sample(processes)['Safari']['status'],'extension-required')
                bridge.deadline = 0
                self.assertEqual(submit(bridge.keys['Safari'],tabs),400)
            finally:
                bridge.server.shutdown()
                bridge.server.server_close()

    def test_private_and_unknown_windows(self):
        js = Path(__file__).with_name('tabs.js').read_text().split('const api =')[0]
        fixture = """const normal = {windowId:1,id:7,index:0,active:true,incognito:false,url:'secret'};
        console.log(JSON.stringify(numericTabs([normal,{...normal,incognito:true},{...normal,incognito:undefined}])));"""
        self.assertEqual(json.loads(subprocess.check_output(['node','-e',js+fixture])),[[1,7,1,True]])
