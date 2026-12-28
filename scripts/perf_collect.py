"""Measure the seven release budgets. Called from perf_check.py."""
import csv
import json
import os
from pathlib import Path
import subprocess as sp
import tempfile

import benchmark

FRAME = '1133 295 787 701 0 0 1920 1205 '
FLAGS = ['-LineNumbers', 'YES', '-DisableLineWrap', 'YES', '-NSWindow Frame CoolTextEditEditor', FRAME]


def collect(app, out):
    def run(name, *args, **env):
        with (out / (name+'.err')).open('w') as err:
            data = sp.check_output(args, text=True, timeout=60, stderr=err,
                                   env={**os.environ, **env})
        (out / (name+'.csv')).write_text(data)
        return list(csv.reader(data.splitlines()))

    benchmark.ROOT = out
    helper = out/'build/profiles/task_memory'
    helper.parent.mkdir(parents=True)
    sp.run(['xcrun','clang','-O2','scripts/task_memory.c','-o',helper],check=True)
    sp.run(['xcrun','clang','-O2','-fobjc-arc','scripts/perf_ax.m','-framework','AppKit',
            '-framework','ApplicationServices','-o',out/'ax'],check=True)
    sp.run(['zsh','scripts/perf-build.sh','.',out,'perf','perf_ui'],check=True)
    ui = out/'Scroll.app'
    exe = ui/'Contents/MacOS/Scroll'
    exe.parent.mkdir(parents=True)
    (out/'perf_ui').rename(exe)
    import plistlib
    (ui/'Contents/Info.plist').write_bytes(plistlib.dumps(dict(
        CFBundleExecutable='Scroll', CFBundleIdentifier='local.cooltextedit.perfscroll',
        CFBundleName='Scroll', CFBundlePackageType='APPL')))
    sp.run(['codesign','--force','--sign','-',ui],check=True)
    values = {key:[] for key in ('txt','md','scroll','ready','one','idle','ten')}
    with tempfile.TemporaryDirectory() as folder:
        files=[Path(folder)/f'document-{i:02}.txt' for i in range(10)]
        for file in files:
            file.write_text('Sample text with Unicode — Пример текста.\n'*200)
        for i in range(4):
            print('Warmup' if not i else f'Run {i}/3',flush=True)
            rows=run(f'launch{i}',out/'ax',app,'10','YES','YES',CT_COMPARE_FRAME=FRAME)
            if rows[0][0]!='launch' or rows[0][4:6]!=['787','701'] or float(rows[0][6])<=0:
                raise RuntimeError('Invalid AX sample or unexpected window size')
            if not i:
                continue
            for key,idx,scale in [('ready',3,1),('one',6,1048576),('idle',8,1)]:
                values[key].append(float(rows[0][idx])/scale)
            for key,kb in [('txt','1024'),('md','100')]:
                rows=run(f'{key}{i}',out/'perf',key,kb)
                values[key].extend(float(r[1]) for r in rows if r[0] in ('start','middle','end'))
            rows=run(f'scroll{i}',exe,CT_SCROLL_ONLY='1')
            values['scroll'].extend(float(r[1]) for r in rows if r[0]=='page')
            ten=benchmark.run(app/'Contents/MacOS/BetterTextEdit',files,3,2,launch_args=FLAGS)
            (out/f'ten{i}.json').write_text(json.dumps(ten,indent=2))
            values['ten'].append(ten['task_after_idle']['footprint']/1048576)
            (out/'samples.json').write_text(json.dumps(values,indent=2))
    return values
