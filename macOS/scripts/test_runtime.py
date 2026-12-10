import json
import os
from pathlib import Path
import plistlib
import shutil
import tempfile
import unittest
import sys
sys.dont_write_bytecode = True
from build_mac import validate_runtime, install_runtime, REVISION
from build_runtime import SOURCES, sha

class RuntimeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.runtime = self.root/'runtime'
        self.runtime.mkdir()
        original = Path(os.environ['PROXCMD_TEST_RUNTIME'])
        for name in ['runtime.json', 'proxmark3']:
            shutil.copy2(original/name, self.runtime/name)
        for name in SOURCES:
            os.link(original/(name+'.tar.gz'), self.runtime/(name+'.tar.gz'))
        self.app = self.root/'Test.app'
        self.resources = self.app/'Contents/Resources'
        self.bundle = self.resources/'ProxmarkClient.bundle/Contents'
        (self.bundle/'MacOS').mkdir(parents=True)
        (self.bundle/'Info.plist').write_bytes(plistlib.dumps({'RRGSourceRevision':REVISION,'RRGCapabilitiesVersion':11,'RRGExecutableSHA256':'previous'}))
        self.catalog = {'identity':{'source_revision':REVISION,'capabilities_version':11,'client_sha256':'previous'}, 'commands':[{'command':'test','policy':'unchanged'}]}
        (self.resources/'TerminalCommandCatalog.json').write_text(json.dumps(self.catalog))
    def tearDown(self): self.temp.cleanup()
    def test_valid_runtime_installs_without_changing_policies(self):
        receipt = validate_runtime(self.runtime)
        install_runtime(self.runtime,self.app)
        catalog=json.loads((self.resources/'TerminalCommandCatalog.json').read_text())
        self.assertEqual(catalog['commands'],self.catalog['commands'])
        self.assertEqual(catalog['identity']['source_revision'],REVISION)
        self.assertEqual(catalog['identity']['client_sha256'],receipt['sha256'])
        self.assertEqual(sha(self.bundle/'MacOS/proxmark3'),receipt['sha256'])
    def test_modified_executable_rejected(self):
        with (self.runtime/'proxmark3').open('ab') as f: f.write(b'tamper')
        with self.assertRaises(ValueError): validate_runtime(self.runtime)
    def test_wrong_revision_rejected(self):
        p=self.runtime/'runtime.json';d=json.loads(p.read_text());d['sourceRevision']='0'*40;p.write_text(json.dumps(d))
        with self.assertRaises(ValueError): validate_runtime(self.runtime)
    def test_wrong_catalog_rejected_before_install(self):
        self.catalog['identity']['source_revision']='0'*40
        (self.resources/'TerminalCommandCatalog.json').write_text(json.dumps(self.catalog))
        with self.assertRaises(ValueError): install_runtime(self.runtime,self.app)
        self.assertFalse((self.bundle/'MacOS/proxmark3').exists())
    def test_wrong_flags_rejected(self):
        p=self.runtime/'runtime.json';d=json.loads(p.read_text());d['flags']=[];p.write_text(json.dumps(d))
        with self.assertRaises(ValueError): validate_runtime(self.runtime)
if __name__=='__main__': unittest.main()
