"""Run from root with e.g. python3 scripts/perf_memory.py folder 3 baseline.app candidate.app"""
from benchmark import ROOT, APPS, command, task_counters, document_names
import subprocess as sp, tempfile, pathlib, time, sys, os, signal, json
out=pathlib.Path(sys.argv[1])
out.mkdir(exist_ok=True,parents=True)
apps=[pathlib.Path(x).resolve() for x in sys.argv[3:]]
def run(app,files,tag,profile):
    apple=app.name=='TextEdit.app'
    exe=app/'Contents/MacOS'/app.stem
    def pids():
        return {int(l.split()[0]) for l in command('ps','-ax','-o','pid=,comm=').splitlines() if l.strip().split(None,1)[-1]==str(exe)}
    before=pids()
    flags=[] if apple else os.getenv('CT_FLAGS','-LineNumbers YES -DisableLineWrap YES').split()
    proc=sp.Popen(['open','-n','-W','-a',str(app),*files,'--args','-ApplePersistenceIgnoreState','YES',*flags])
    t=time.monotonic()
    for _ in range(100):
        new=pids()-before
        if new:break
        time.sleep(.04)
    assert len(new)==1
    pid=new.pop()
    try:
        for sec in (.8,2,5):
            time.sleep(max(0,t+sec-time.monotonic()))
            row=task_counters(pid)
            print(json.dumps(dict(tag=tag,time=sec,app=str(app),**row)),flush=True)
        if profile:
            for tool in [['vmmap','-summary'],['heap','-sortBySize']]:
                with (out/(tag+'.'+tool[0])).open('w') as f:
                    sp.run([*tool,str(pid)],stdout=f,stderr=sp.STDOUT,timeout=12)
        assert {f.name for f in files}<=document_names(pid)
    finally:
        if proc.poll() is None and pid in pids(): os.kill(pid,signal.SIGTERM)
        proc.wait(timeout=10)
with tempfile.TemporaryDirectory() as tmp:
    paths=[]
    for i in range(10):
        p=pathlib.Path(tmp)/f'document-{i:02}.txt'
        p.write_text('Sample text with Unicode — Пример текста.\n'*200)
        paths.append(p)
    for n in (1,10):
        for i in range(int(sys.argv[2])):
            for j in range(len(apps)):
                k=(i+j)%len(apps)
                run(apps[k],paths[:n],f'{n}-{i}-{k}',i==0)
