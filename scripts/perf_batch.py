"""Check lazy restoration of each synthetic document from a fresh group."""
from gui_smoke import pids, action, title
from benchmark import document_names
import pathlib, subprocess, sys, tempfile, time, signal, os
app=pathlib.Path(sys.argv[1]).resolve()
exe=app/'Contents/MacOS/BetterTextEdit'
with tempfile.TemporaryDirectory() as root:
    files={}
    for i in range(10):
        value=f'Pane {i} Пример 😀'
        p=pathlib.Path(root)/('Probe-%02d'%i+('.md' if i%2 else '.txt'))
        p.write_text(f'**{value}**' if i%2 else value,encoding='utf-8')
        files[p]=(value,p.read_bytes())
    before=pids(exe)
    launch=subprocess.Popen(['open','-n','-W','-a',str(app),*files,'--args','-ApplePersistenceIgnoreState','YES'])
    pid=None
    try:
        for _ in range(80):
            fresh=pids(exe)-before
            if len(fresh)==1:
                pid=fresh.pop()
                break
            time.sleep(.1)
        assert pid
        time.sleep(2)
        assert {p.name for p in files}<=document_names(pid)
        seen=set()
        for i in range(11):
            name=title(pid)
            current=next(p for p in files if p.stem in name)
            if i==0: first=current
            if i==10:
                assert current==first and len(seen)==10
                break
            assert current not in seen
            seen.add(current)
            text=action(pid,'return value of attribute "AXValue" of (value of attribute "AXFocusedUIElement")')
            assert text==files[current][0],(name,text)
            print(i,name,flush=True)
            action(pid,'key code 48 using {control down}\n delay 0.6')
        assert all(p.read_bytes()==original for p,(_,original) in files.items())
        print('PASS ten distinct tabs, focus, Unicode text, Markdown projection and original bytes')
    finally:
        if pid and pid in pids(exe): os.kill(pid,signal.SIGTERM)
        launch.wait(timeout=10)
