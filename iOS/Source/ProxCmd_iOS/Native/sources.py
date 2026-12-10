from pathlib import Path
import re
root = Path(__file__).resolve().parent
upstream = root / 'Upstream'
def source_list():
    make = (upstream / 'client/Makefile').read_text().replace('\\\n', ' ')
    names = []
    for line in make.splitlines():
        if line.startswith('SRCS =') or line.startswith('SRCS += bucketsort'):
            names.extend(re.findall(r'[\w/]+\.c', line))
    excluded = {'uart/uart_posix.c', 'uart/ble_posix.c', 'uart/uart_win32.c', 'relay/relay_win32.c'}
    result = [(upstream / 'client/src' / f if (upstream / 'client/src' / f).exists() else upstream / 'common' / f) for f in names if f not in excluded]
    for folder in ['amiitool','cliparser','hardnested','id48/src','jansson','liblua','reveng','tinycbor','whereami','mqtt']:
        path = upstream / 'client/deps' / folder
        make = (path / 'Makefile').read_text().replace('\\\n', ' ')
        line = next(x for x in make.splitlines() if x.startswith('MYSRCS ='))
        result += [path / f for f in re.findall(r'[\w/]+\.c', line)]
        if folder == 'hardnested': result += [path / 'hardnested_bf_core.c',path / 'hardnested_bitarray_core.c']
    path = upstream / 'common/mbedtls'
    line = next(x for x in (path/'Makefile').read_text().replace('\\\n', ' ').splitlines() if x.startswith('MYSRCS ='))
    result += [path/f for f in re.findall(r'[\w/]+\.c',line)]
    result += [upstream/'common/lz4/lz4.c',upstream/'common/lz4/lz4hc.c',upstream/'common/lz4/lz4frame.c',upstream/'common/lz4/xxhash.c',upstream/'client/src/guidummy.cpp',root/'NativeClient.c']
    return sorted(set(result))
def includes():
    return [root,upstream/'client/src',upstream/'client/include',upstream/'include',upstream/'common',upstream/'common/mbedtls',upstream/'common/lz4',upstream/'common_fpga',upstream/'client/deps/id48/public'] + [upstream/'client/deps'/f for f in ['amiitool','cliparser','hardnested','jansson','liblua','reveng','tinycbor','whereami','mqtt','vec']]
if __name__ == '__main__': print('\n'.join(str(p) for p in source_list()))
