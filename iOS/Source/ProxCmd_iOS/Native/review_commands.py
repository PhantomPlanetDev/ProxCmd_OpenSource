from pathlib import Path
import hashlib, json, re
root = Path(__file__).resolve().parent
project = root.parent.parent
upstream = root / 'Upstream'
proof = json.loads((project / 'ProxCommand/Resources/TerminalSourceReview.json').read_text())
catalog = json.loads((project / 'ProxCommand/Resources/TerminalCommandCatalog.json').read_text())
def tokens(text):
    pattern = r'"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|/\*[\s\S]*?\*/|//[^\n]*|[A-Za-z_][A-Za-z_0-9]*|[0-9]+|[^\s]'
    return [t for t in re.findall(pattern,text) if not t.startswith(('//','/*'))]
def digest(ts): return hashlib.sha256('\n'.join(ts).encode()).hexdigest()
files = {}
def file(name):
    if name not in files: files[name] = tokens((upstream/name).read_text())
    return files[name]
def body(ts, name, opening='(', closing=')'):
    for start in range(len(ts)-2):
        if ts[start:start+2] != [name,opening]: continue
        depth=0; end=start+1
        while end<len(ts):
            if ts[end]==opening: depth+=1
            if ts[end]==closing: depth-=1
            if depth==0: break
            end+=1
        end+=1
        if opening=='[' and end<len(ts) and ts[end]=='=': end+=1
        if end>=len(ts) or ts[end]!='{': continue
        begin=end; depth=0
        while end<len(ts):
            if ts[end]=='{': depth+=1
            if ts[end]=='}': depth-=1
            if depth==0: return ts[begin:end+1]
            end+=1
    return []
assert all(digest(file(name))==expected for name,expected in proof['commonFiles'].items())
assert digest(body(file('client/src/cmdparser.c'),'CmdsParse')) == proof['dispatcher']
reviewed=[]
for name,c in proof['commands'].items():
    if any(digest(body(file(c['file']),function))!=expected for function,expected in c['functions'].items()):continue
    routes=True
    for route in c['routes']:
        table=body(file(route['file']),route['table'],'[',']')
        row=['{','"'+route['name']+'"',',',route['handler'],',']
        if not any(table[i:i+len(row)]==row for i in range(len(table)-len(row)+1)):routes=False;break
    if routes:reviewed.append(name)
revision=re.search(r'"([0-9a-f]{40})"',(root/'NativeClient.c').read_text()).group(1)
capabilities=int(re.search(r'#define CAPABILITIES_VERSION (\d+)',(upstream/'include/pm3_cmd.h').read_text()).group(1))
result={'sourceRevision':revision,'capabilities':capabilities,'catalogRevision':catalog['identity']['source_revision'],'catalogSHA256':hashlib.sha256((project/'ProxCommand/Resources/TerminalCommandCatalog.json').read_bytes()).hexdigest(),'reviewedCommands':sorted(reviewed)}
(root/'NativeCommandReview.json').write_text(json.dumps(result,indent=2)+'\n')
print('Per-command review:',len(reviewed),'of',len(proof['commands']),'unchanged commands')
