#!/usr/bin/env python3
"""Build the reviewed Mac client from verified public sources; never connect hardware."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import urllib.request

REVISION = 'dc0110c29d320e04b37ea436ee2924901407ae72'
SOURCES = {
    'proxmark3': (f'https://codeload.github.com/RfidResearchGroup/proxmark3/tar.gz/{REVISION}', 'f70c71c1c9f7038a09df67a806aa339a7f0d85b2eba27641838305ae4f9537a3'),
    'lz4': ('https://codeload.github.com/lz4/lz4/tar.gz/refs/tags/v1.10.0', '537512904744b35e232912055ccf8ec66d768639ff3abe5788d90d792ec5f48b'),
}
FLAGS = ['PLATFORM=PM5', 'PLATFORM_EXTRAS=BWM', 'SKIPQT=1', 'SKIPPYTHON=1', 'SKIPGD=1', 'SKIPREADLINE=1', 'SKIPLINENOISE=1', 'SKIPLUASYSTEM=1', 'SKIPJANSSONSYSTEM=1', 'SKIPWHEREAMISYSTEM=1', 'SKIPBT=1', 'USE_BREW=0']
def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()
def run(args, cwd): subprocess.run(args, cwd=cwd, check=True)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', required=True, type=Path, help='New directory outside the checkout')
    parser.add_argument('--archives', type=Path, help='Optional directory with proxmark3.tar.gz and lz4.tar.gz for offline builds')
    args = parser.parse_args()
    out = args.output.absolute()
    repo = Path(__file__).resolve().parents[2]
    if any(p.is_symlink() for p in (out, *out.parents)): parser.error('Symlink output refused')
    out = out.resolve()
    if out == repo or repo in out.parents or out in repo.parents: parser.error('Build outside the checkout')
    if out.exists() and any(out.iterdir()): parser.error('Use a fresh empty output directory')
    out.mkdir(parents=True, exist_ok=True)
    roots = {}
    for name, (url, expected) in SOURCES.items():
        archive = out / (name + '.tar.gz')
        if args.archives:
            shutil.copyfile(args.archives / archive.name, archive)
        else:
            with urllib.request.urlopen(url) as response, archive.open('wb') as stream:
                shutil.copyfileobj(response, stream)
        if sha(archive) != expected: raise SystemExit('Source checksum mismatch: ' + name)
        target = out / 'sources' / name
        target.mkdir(parents=True)
        with tarfile.open(archive) as tar:
            for member in tar.getmembers():
                if member.issym() or member.islnk() or not (member.isfile() or member.isdir()): raise SystemExit('Non-regular source archive member')
                if '.git' in Path(member.name).parts: raise SystemExit('Git metadata in source archive')
            tar.extractall(target, filter='data')
        children = list(target.iterdir())
        if len(children) != 1 or not children[0].is_dir(): raise SystemExit('Unexpected source archive layout')
        roots[name] = children[0]
    source = roots['proxmark3']
    shutil.copytree(roots['lz4'], source / 'apple-lz4')
    run(['make', '-C', 'apple-lz4/lib', '-j8', 'liblz4.a'], source)
    makefile = source / 'client/Makefile'
    original = makefile.read_text()
    if original.count('LDLIBS += -llz4') != 1: raise SystemExit('Upstream build recipe changed')
    makefile.write_text(original.replace('LDLIBS += -llz4', 'LDLIBS += ../apple-lz4/lib/liblz4.a\nPM3INCLUDES += -I../apple-lz4/lib'))
    (source / 'client/default_version_pm3.c').write_text('''#include "common.h"
const struct version_information_t g_version_information = {
 VERSION_INFORMATION_MAGIC, 1, 1, 1,
 "Iceman/master/v4.23346", "2026-12-10 00:00:00", "dc0110c29"
};
''')
    run(['make', 'client', '-j8', *FLAGS], source)
    executable = out / 'proxmark3'
    shutil.copy2(source / 'client/proxmark3', executable)
    dependencies = subprocess.check_output(['otool', '-L', str(executable)], text=True)
    for line in dependencies.splitlines()[1:]:
        dependency = line.strip().split(' (')[0]
        if not dependency.startswith(('/usr/lib/', '/System/Library/')): raise SystemExit('Non-system dynamic dependency: ' + dependency)
    version = subprocess.check_output([str(executable), '--version'], text=True)
    receipt = {'sourceRevision': REVISION, 'capabilitiesVersion': 11, 'sha256': sha(executable), 'sources': SOURCES, 'flags': FLAGS, 'versionOutput': version, 'recipeSHA256': sha(Path(__file__))}
    (out / 'runtime.json').write_text(json.dumps(receipt, indent=2) + '\n')
    print('Verified source runtime ready: ' + str(out))
if __name__ == '__main__': main()
