import plistlib, os, sys, re, concurrent.futures as cf
roots=["/System/Library/PrivateFrameworks","/System/Library/Frameworks","/System/Applications","/System/Library/CoreServices","/System/Library/ExtensionKit","/System/Library/PreferencePanes"]
files=[]
for r in roots:
    for d,_,fs in os.walk(r):
        for f in fs:
            if f.endswith(".loctable"): files.append(os.path.join(d,f))
def flat(v):
    if isinstance(v,str): yield v
    elif isinstance(v,dict):
        for x in v.values(): yield from flat(x)
def one(p):
    try: t=plistlib.load(open(p,"rb"))
    except Exception: return [],[]
    return [s for s in flat(t.get("ru",{}))],[s for s in flat(t.get("en",{}))]
if __name__=="__main__":
    ru,en=set(),set()
    with cf.ProcessPoolExecutor(3) as ex:
        for a,b in ex.map(one,files,chunksize=40): ru.update(a); en.update(b)
    def clean(s): return re.sub(r"%[\d$]*[@a-z]+|\$\{[^}]*\}|<[^>]*>|\s+"," ",s).strip()
    for name,S in(("ru",ru),("en",en)):
        L=sorted({clean(s) for s in S if len(s)>2})
        open(f"{sys.argv[1]}/loc-{name}.txt","w").write("\n".join(L))
        print(name,len(L),"строк",sum(len(x.split()) for x in L),"слов")
