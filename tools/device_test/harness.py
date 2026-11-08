import time,os,re,sys,io
sys.stdout=io.TextIOWrapper(sys.stdout.buffer,encoding='utf8',errors='replace')
OUT=os.path.abspath(os.environ.get('OUT','out'))
APP=os.path.join(OUT,'app_device.log'); CMD=os.path.join(OUT,'cmd.txt')
pos=os.path.getsize(APP); t0=time.time(); out=[]
def new_lines():
    global pos
    with open(APP,'rb') as f:
        f.seek(pos); d=f.read(); pos+=len(d)
    return [l.decode('utf8','replace') for l in d.splitlines()]
def interesting(l): return any(k in l for k in('[TTS]','[POLICY]','[REPORTER]'))
def pump(dur):
    end=time.time()+dur; got=[]
    while time.time()<end:
        for l in new_lines():
            if interesting(l):
                m=re.search(r'\]\s*(\[.*)',l); txt=m.group(1) if m else l
                got.append((time.time()-t0,txt)); print('  %6.1f  %s'%(time.time()-t0,txt))
        time.sleep(0.15)
    return got
def send(c):
    print('>>> %6.1f  %s'%(time.time()-t0,c)); open(CMD,'a').write(c+'\n')
def settle(quiet=3.0,maxw=25):
    """wait until no new [TTS] line for `quiet` s (and at least quiet)"""
    last=time.time(); start=last
    while time.time()-start<maxw:
        for l in new_lines():
            if interesting(l):
                m=re.search(r'\]\s*(\[.*)',l); txt=m.group(1) if m else l
                print('  %6.1f  %s'%(time.time()-t0,txt))
                if '[TTS]' in l: last=time.time()
        if time.time()-last>=quiet: break
        time.sleep(0.15)
def step(name,*cmds,quiet=3.0):
    print('\n=== %s'%name)
    for c in cmds: send(c)
    settle(quiet)
def wait(s):
    print('--- waiting %ds (observing)'%s); pump(s)
exec(open(sys.argv[1]).read())
