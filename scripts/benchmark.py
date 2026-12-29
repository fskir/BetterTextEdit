#!/usr/bin/env python3
"""Measure fresh GUI processes; run from a logged-in macOS desktop session."""
import argparse
import json
import os
import pathlib
import re
import signal
import statistics
import subprocess
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
APPS = {
    'TextEdit': pathlib.Path('/System/Applications/TextEdit.app/Contents/MacOS/TextEdit'),
    'BetterTextEdit': ROOT / 'build/BetterTextEdit.app/Contents/MacOS/BetterTextEdit',
}


def command(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT).strip()


def windows(pid):
    script = f'tell application "System Events" to count windows of (first application process whose unix id is {pid})'
    return int(command('/usr/bin/osascript', '-e', script))


def document_names(pid):
    script = f'''set namesFound to {{}}
tell application "System Events"
    tell (first application process whose unix id is {pid})
        repeat with barItem in menu bar items of menu bar 1
            try
                set namesFound to namesFound & (name of every menu item of menu 1 of barItem)
            end try
        end repeat
    end tell
end tell
set AppleScript's text item delimiters to linefeed
return namesFound as text'''
    return set(command('/usr/bin/osascript', '-e', script).splitlines())


def sample(pid):
    line = command('/bin/ps', '-p', str(pid), '-o', 'rss=,time=,%cpu=')
    rss, cpu_time, cpu_percent = line.split()
    parts = cpu_time.split(':')
    seconds = float(parts[-1]) + int(parts[-2]) * 60
    if len(parts) == 3:
        seconds += int(parts[0]) * 3600
    return {'rss_kib': int(rss), 'cpu_seconds': seconds, 'instant_cpu_percent': float(cpu_percent)}


def footprint(pid):
    try:
        output = command('/usr/bin/footprint', '-p', str(pid))
        matches = [line.strip() for line in output.splitlines() if 'phys_footprint' in line.lower() or 'physical footprint' in line.lower()]
        return matches or None
    except (subprocess.CalledProcessError, PermissionError, FileNotFoundError):
        return None


def task_counters(pid):
    helper = ROOT / 'build/profiles/task_memory'
    try:
        return json.loads(command(str(helper), str(pid)))
    except (subprocess.CalledProcessError, FileNotFoundError, json.JSONDecodeError):
        return None


def run(executable, files, idle, settle, menu_before=False, no_ax_before=False, launch_args=(), profile=None):
    start = time.monotonic()
    def matching_pids():
        output = command('/bin/ps', '-A', '-o', 'pid=,comm=')
        return {int(line.strip().split(None, 1)[0]) for line in output.splitlines()
                if len(line.strip().split(None, 1)) == 2 and line.strip().split(None, 1)[1] == str(executable)}

    before = matching_pids()
    bundle = executable.parents[2]
    environment = ['--env', f'CFFIXED_USER_HOME={profile}', '--env', f'HOME={profile}'] if profile else []
    launcher = subprocess.Popen(['/usr/bin/open', '-n', '-W', *environment, '-a', str(bundle), *map(str, files), '--args', '-ApplePersistenceIgnoreState', 'YES', *launch_args], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    proc = None
    for _ in range(100):
        new_pids = matching_pids() - before
        if len(new_pids) == 1:
            proc = next(iter(new_pids))
            break
        if len(new_pids) > 1:
            raise RuntimeError('Multiple new processes appeared; cannot identify isolated instance')
        if launcher.poll() is not None:
            raise RuntimeError('Launch Services failed: ' + launcher.stderr.read().decode(errors='replace'))
        time.sleep(0.1)
    if proc is None:
        launcher.terminate()
        raise RuntimeError('Launch Services did not start a new process')
    try:
        count = 0
        first_window_seconds = None
        if not no_ax_before:
            deadline = start + 30
            while time.monotonic() < deadline:
                if launcher.poll() is not None:
                    raise RuntimeError(f'application exited with status {launcher.returncode}')
                try:
                    count = windows(proc)
                except subprocess.CalledProcessError:
                    time.sleep(0.1)
                    continue
                if count >= 1:
                    break
                time.sleep(0.1)
            if count < 1:
                raise RuntimeError('No accessible application window within 30 seconds')
            first_window_seconds = time.monotonic() - start
        time.sleep(settle)
        if launcher.poll() is not None:
            raise RuntimeError(f'application exited with status {launcher.returncode}')
        if not no_ax_before:
            count = windows(proc)
        if menu_before:
            visible_names = document_names(proc)
        initial = sample(proc)
        before_idle = task_counters(proc)
        values = [initial['rss_kib']]
        for _ in range(idle):
            time.sleep(1)
            values.append(sample(proc)['rss_kib'])
        final = sample(proc)
        after_idle = task_counters(proc)
        footprint_reading = footprint(proc) if after_idle is None else None
        if no_ax_before:
            count = windows(proc)
            if count < 1:
                raise RuntimeError("No accessible application window after idle sampling")
        if not menu_before:
            visible_names = document_names(proc)
        missing = {path.name for path in files} - visible_names
        if missing:
            raise RuntimeError(f'Document names missing from accessibility menus: {sorted(missing)}; found: {sorted(visible_names)}')
        time.sleep(2)
        after_menu = task_counters(proc)
        return {'pid': proc, 'first_accessible_window_seconds': first_window_seconds,
                'accessible_window_count': count, 'verified_document_names': sorted(path.name for path in files), 'rss_kib_median': statistics.median(values),
                'rss_kib_max': max(values), 'idle_cpu_percent_one_core': (final['cpu_seconds'] - initial['cpu_seconds']) / idle * 100,
                'task_before_idle': before_idle, 'task_after_idle': after_idle,
                'task_after_menu': after_menu, 'footprint_output': footprint_reading}
    finally:
        # Only the PID detected as the newly launched instance is signalled.
        try:
            os.kill(proc, signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            launcher.wait(timeout=5)
        except subprocess.TimeoutExpired:
            launcher.terminate()
            launcher.wait(timeout=5)



def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--app', choices=(*APPS, 'both', 'ab', 'variants'), default='both',
                        help='both compares TextEdit/current app; ab compares TextEdit, baseline and candidate')
    parser.add_argument('--baseline', type=pathlib.Path, help='baseline .app bundle or executable')
    parser.add_argument('--candidate', type=pathlib.Path, help='candidate .app bundle or executable')
    parser.add_argument('--variant', action='append', default=[], metavar='NAME=PATH', help='variant app bundle, repeatable with --app variants')
    parser.add_argument('--documents', type=int, default=1)
    parser.add_argument('--lines', type=int, default=200)
    parser.add_argument('--menu-before', action='store_true', help='verify names before idle sampling (legacy protocol)')
    parser.add_argument('--no-ax-before', action='store_true', help='measure idle without Accessibility inspection; omits startup-window timing')
    parser.add_argument('--runs', type=int, default=3)
    parser.add_argument('--idle', type=int, default=15)
    parser.add_argument('--settle', type=int, default=5)
    parser.add_argument('--output', type=pathlib.Path, required=True)
    args = parser.parse_args()
    if min(args.runs, args.idle, args.documents, args.lines) < 1 or args.settle < 0:
        parser.error('runs, idle, documents and lines must be positive; settle must be nonnegative')
    if args.menu_before and args.no_ax_before:
        parser.error("--menu-before conflicts with --no-ax-before")
    def executable(path):
        path = path.resolve()
        return path / 'Contents/MacOS/BetterTextEdit' if path.suffix == '.app' else path

    apps = dict(APPS)
    if args.app == 'ab':
        if not args.baseline or not args.candidate:
            parser.error('--app ab requires --baseline and --candidate')
        apps = {'TextEdit': APPS['TextEdit'],
                'Baseline': executable(args.baseline), 'Candidate': executable(args.candidate)}
        names = list(apps)
    elif args.app == 'variants':
        apps = {}
        for variant in args.variant:
            name, sep, path = variant.partition('=')
            if not sep or not name or not path or name in apps:
                parser.error('variants require unique NAME=PATH values')
            apps[name] = executable(pathlib.Path(path))
        if not apps:
            parser.error('--app variants requires --variant')
        names = list(apps)
    else:
        if args.candidate:
            apps['BetterTextEdit'] = executable(args.candidate)
        names = list(apps) if args.app == 'both' else [args.app]
    for name in names:
        if not apps[name].is_file():
            parser.error(f'executable missing: {apps[name]}')
    result = {'host': command('/usr/bin/uname', '-m'), 'macos': command('/usr/bin/sw_vers', '-productVersion'),
              'documents': args.documents, 'runs': args.runs, 'idle_seconds': args.idle,
              'settle_seconds': args.settle, 'lines': args.lines, 'menu_before': args.menu_before, 'no_ax_before': args.no_ax_before,
              'executables': {name: str(apps[name]) for name in names}, 'results': []}
    helper = ROOT / 'build/profiles/task_memory'
    helper.parent.mkdir(parents=True, exist_ok=True)
    source = ROOT / 'scripts/task_memory.c'
    if not helper.exists() or helper.stat().st_mtime < source.stat().st_mtime:
        subprocess.run(['/usr/bin/xcrun', 'clang', '-O2', str(source), '-o', str(helper)], check=True)
    with tempfile.TemporaryDirectory(prefix='cooltextedit-benchmark-') as temp:
        files = []
        for i in range(args.documents):
            path = pathlib.Path(temp) / f'document-{i:02}.txt'
            path.write_text(('Sample text with Unicode — Пример текста.\n' * args.lines), encoding='utf-8')
            files.append(path)
        for run_number in range(args.runs):
            if len(names) > 2:
                # Rotate start positions across multi-variant comparisons.
                offset = run_number % len(names)
                order = names[offset:] + names[:offset]
            else:
                order = names[::1 if run_number % 2 == 0 else -1]
            for name in order:
                measurement = run(apps[name], files, args.idle, args.settle, args.menu_before, args.no_ax_before)
                result['results'].append({'application': name, 'run': run_number + 1, **measurement})
                print(json.dumps(result['results'][-1], ensure_ascii=False), flush=True)
    args.output.write_text(json.dumps(result, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')


if __name__ == '__main__':
    main()
