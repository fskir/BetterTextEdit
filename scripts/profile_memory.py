#!/usr/bin/env python3
"""Profile isolated temporary document windows with macOS vmmap and footprint."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import signal
import subprocess
import tempfile
import time

from benchmark import APPS, ROOT, command, document_names, sample


TASK_MEMORY = ROOT / 'build' / 'profiles' / 'task_memory'


def build_task_memory():
    source = ROOT / 'scripts' / 'task_memory.c'
    if TASK_MEMORY.is_file() and TASK_MEMORY.stat().st_mtime_ns >= source.stat().st_mtime_ns:
        return TASK_MEMORY
    TASK_MEMORY.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(['xcrun', 'clang', '-O2', '-Wall', '-Wextra', '-Werror', str(source),
                    '-o', str(TASK_MEMORY)], check=True)
    return TASK_MEMORY


def matching_pids(executable):
    rows = command('/bin/ps', '-A', '-o', 'pid=,comm=').splitlines()
    return {int(row.split(None, 1)[0]) for row in rows
            if len(row.split(None, 1)) == 2 and row.split(None, 1)[1] == str(executable)}


def memory_sample(pid):
    reading = sample(pid)
    counter = subprocess.run([str(TASK_MEMORY), str(pid)], capture_output=True, text=True, timeout=5)
    if counter.returncode == 0:
        reading['task_bytes'] = json.loads(counter.stdout)
    else:
        reading['task_error'] = counter.stderr.strip()
    return reading


def snapshot(executable, files, dest):
    before = matching_pids(executable)
    launcher = subprocess.Popen(['/usr/bin/open', '-n', '-W', '-a', str(executable.parents[2]),
                                 *map(str, files), '--args', '-ApplePersistenceIgnoreState', 'YES'])
    pid = None
    try:
        for _ in range(100):
            fresh = matching_pids(executable) - before
            if len(fresh) > 1:
                raise RuntimeError('Ambiguous process list')
            if fresh:
                pid = fresh.pop()
                break
            time.sleep(.1)
        if pid is None:
            raise RuntimeError('Application did not launch')
        time.sleep(4)
        readings = {'pre_menu': memory_sample(pid), 'sha256': hashlib.sha256(executable.read_bytes()).hexdigest()}
        if not {f.name for f in files} <= document_names(pid):
            raise RuntimeError('Fixture documents missing from Window menu')
        readings['post_menu'] = memory_sample(pid)
        time.sleep(2)
        readings['settled'] = memory_sample(pid)
        time.sleep(6)
        readings['idle'] = memory_sample(pid)
        for label, args in [('vmmap', ['/usr/bin/vmmap', '-wide', '-pages', str(pid)]),
                            ('footprint', ['/usr/bin/footprint', '-p', str(pid), '-w', '-f', 'bytes'])]:
            result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=30)
            (dest / f'{label}.txt').write_text(result.stdout)
            readings[label + '_status'] = result.returncode
            if result.returncode:
                print(result.stdout[:300], flush=True)
        readings['post_profile'] = memory_sample(pid)
        (dest / 'samples.json').write_text(json.dumps(readings, indent=2))
        print(dest, readings, flush=True)
    finally:
        if pid is not None and launcher.poll() is None and pid in matching_pids(executable):
            os.kill(pid, signal.SIGTERM)
        try:
            launcher.wait(timeout=5)
        except subprocess.TimeoutExpired:
            launcher.terminate()
            launcher.wait(timeout=5)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--documents', type=int, default=1, choices=[1, 10])
    parser.add_argument('--label', default='baseline')
    parser.add_argument('--app', choices=list(APPS))
    parser.add_argument('--reverse', action='store_true')
    parser.add_argument('--candidate', type=Path)
    args = parser.parse_args()
    build_task_memory()
    if args.candidate:
        APPS['BetterTextEdit'] = args.candidate.resolve() / 'Contents' / 'MacOS' / 'BetterTextEdit'
    output_dir = ROOT / 'build' / 'profiles' / f'{args.label}-{args.documents}'
    with tempfile.TemporaryDirectory(prefix='cooltextedit-profile-') as temp:
        files = []
        for i in range(args.documents):
            path = Path(temp) / f'document-{i:02}.txt'
            path.write_text('Sample text with Unicode — Пример текста.\n' * 200, encoding='utf-8')
            files.append(path)
        names = [args.app] if args.app else list(APPS)
        if args.reverse:
            names.reverse()
        for name in names:
            dest = output_dir / name
            dest.mkdir(parents=True, exist_ok=False)
            snapshot(APPS[name], files, dest)


if __name__ == '__main__':
    main()
