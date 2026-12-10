#!/usr/bin/env python3
"""Build an unsigned local Mac app and install its verified source-built runtime."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
sys.dont_write_bytecode = True
from build_runtime import REVISION, SOURCES, FLAGS, sha

ROOT = Path(__file__).resolve().parents[1] / 'Source'
BUNDLE = Path('ProxCommand/Device Runtimes/Proxmark 5/ProxmarkClient.bundle')

def validate_runtime(runtime):
    receipt = json.loads((runtime / 'runtime.json').read_text())
    if receipt['sourceRevision'] != REVISION or receipt['capabilitiesVersion'] != 11: raise ValueError('Unreviewed runtime revision')
    if receipt['flags'] != FLAGS: raise ValueError('Unreviewed build flags')
    if receipt['recipeSHA256'] != sha(Path(__file__).with_name('build_runtime.py')): raise ValueError('Runtime was built by a different recipe; rebuild it')
    for name, (_, expected) in SOURCES.items():
        if sha(runtime / (name + '.tar.gz')) != expected: raise ValueError('Source archive verification failed')
    if sha(runtime / 'proxmark3') != receipt['sha256']: raise ValueError('Runtime hash verification failed')
    return receipt

def install_runtime(runtime, app):
    receipt = validate_runtime(runtime)
    resources = app / 'Contents/Resources'
    candidates = list(resources.rglob('ProxmarkClient.bundle'))
    if len(candidates) != 1: raise ValueError('Expected one packaged runtime bundle')
    bundle = candidates[0]
    plist_path = bundle / 'Contents/Info.plist'
    info = plistlib.loads(plist_path.read_bytes())
    catalog_path = resources / 'TerminalCommandCatalog.json'
    catalog = json.loads(catalog_path.read_text())
    if info['RRGSourceRevision'] != REVISION or catalog['identity']['source_revision'] != REVISION: raise ValueError('Catalog revision mismatch')
    if info['RRGCapabilitiesVersion'] != 11 or catalog['identity']['capabilities_version'] != 11: raise ValueError('Catalog capability mismatch')
    executable = bundle / 'Contents/MacOS/proxmark3'
    shutil.copy2(runtime / 'proxmark3', executable)
    info['RRGExecutableSHA256'] = receipt['sha256']
    catalog['identity']['client_sha256'] = receipt['sha256']
    plist_path.write_bytes(plistlib.dumps(info))
    catalog_path.write_text(json.dumps(catalog, indent=2) + '\n')
    shutil.copy2(runtime / 'runtime.json', resources / 'SourceRuntimeBuild.json')
    print('Installed verified runtime; command policies and source revision unchanged.')

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--runtime', type=Path, required=True)
    parser.add_argument('--derived-data', type=Path, required=True)
    parser.add_argument('--configuration', choices=['Debug', 'Release'], default='Debug')
    parser.add_argument('--test', action='store_true', help='Run the Terminal identity/policy tests after installing runtime')
    args = parser.parse_args()
    validate_runtime(args.runtime)
    derived = args.derived_data.resolve()
    repo = ROOT.parents[1]
    if derived == repo or derived in repo.parents or repo in derived.parents: parser.error('DerivedData must be outside the checkout')
    command = ['xcodebuild', '-project', str(ROOT / 'ProxCommand.xcodeproj'), '-scheme', 'ProxCommand', '-configuration', args.configuration, '-destination', 'platform=macOS', '-derivedDataPath', str(derived), 'CODE_SIGNING_ALLOWED=NO']
    if args.test:
        command.append('ENABLE_TESTABILITY=YES')
    subprocess.run(command + ['build-for-testing' if args.test else 'build'], check=True)
    install_runtime(args.runtime, derived / 'Build/Products' / args.configuration / 'ProxCommand.app')
    if args.test:
        subprocess.run(command + ['-only-testing:ProxCommandTests/TerminalConsensusTests', 'test-without-building'], check=True)
if __name__ == '__main__': main()
