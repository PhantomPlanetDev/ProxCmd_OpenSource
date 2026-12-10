from sources import source_list, includes, root
import subprocess,os,concurrent.futures,hashlib,json
sdk=subprocess.check_output(['xcrun','--sdk','iphonesimulator','--show-sdk-path'],text=True).strip()
clang=subprocess.check_output(['xcrun','--find','clang'],text=True).strip()
out=root/'Probe';out.mkdir(exist_ok=True)
flags=['-target','arm64-apple-ios27.0-simulator','-isysroot',sdk,'-DLIBPM3','-DDEFAULT_PM5','-DHAVE_SNPRINTF','-DNOSIMD_BUILD','-DID48_NO_STDIO','-DLUA_COMPAT_ALL','-DHAVE_STDINT_H','-Wno-error=implicit-function-declaration','-Wno-error=int-conversion','-O1']+['-I'+str(p) for p in includes()]
def compile(p):
    dest=out/(hashlib.sha1(str(p).encode()).hexdigest()+'.o')
    if dest.exists() and dest.stat().st_mtime>p.stat().st_mtime:return None
    r=subprocess.run([clang,*flags,'-c',str(p),'-o',str(dest)],text=True,capture_output=True)
    return (str(p.relative_to(root)),r.stderr) if r.returncode else None
with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool: failures=[r for r in pool.map(compile,source_list()) if r]
(out/'failures.json').write_text(json.dumps(failures,indent=2))
print('Sources:',len(source_list()),'Failed:',len(failures))
for p,error in failures:print(p+'\n'+error[:2500])
