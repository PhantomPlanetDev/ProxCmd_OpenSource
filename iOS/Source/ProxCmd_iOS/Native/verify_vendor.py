from pathlib import Path
import hashlib
import json

root = Path(__file__).resolve().parent
upstream = root / 'Upstream'
expected = json.loads((root / 'vendored-hashes.json').read_text())
actual = {}
for path in upstream.rglob('*'):
    if path.is_symlink():
        raise SystemExit('Unexpected vendor symlink: ' + str(path))
    if path.is_file():
        actual[str(path.relative_to(upstream))] = hashlib.sha256(path.read_bytes()).hexdigest()
if actual != expected:
    changed = sorted(set(actual) ^ set(expected) | {name for name in actual.keys() & expected.keys() if actual[name] != expected[name]})
    raise SystemExit('Vendor verification failed: ' + ', '.join(changed))
print(f'Verified {len(actual)} vendored files.')
