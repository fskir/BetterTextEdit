#!/usr/bin/env python3
"""Exercise native tab shortcuts and saving in a fresh instance, using temporary documents."""
import argparse
import os
import pathlib
import signal
import subprocess
import tempfile
import time

from benchmark import APPS, ROOT, command, document_names


def pids(executable):
    return {int(line.split(None, 1)[0]) for line in command('/bin/ps', '-A', '-o', 'pid=,comm=').splitlines()
            if len(line.split(None, 1)) == 2 and line.split(None, 1)[1] == str(executable)}


def action(pid, source):
    script = f'''tell application "System Events"
        tell (first application process whose unix id is {pid})
            repeat 10 times
                set frontmost to true
                delay 0.15
                if frontmost then exit repeat
            end repeat
            if not frontmost then error "Test application is not frontmost"
            {source}
        end tell
    end tell'''
    try:
        return command('/usr/bin/osascript', '-e', script)
    except subprocess.CalledProcessError as error:
        raise RuntimeError(f'System Events failed: {error.output}') from error


def title(pid):
    return action(pid, 'return name of (value of attribute "AXFocusedWindow")')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--app', type=pathlib.Path, default=ROOT / 'build/BetterTextEdit.app')
    args = parser.parse_args()
    executable = args.app.resolve() / 'Contents/MacOS/BetterTextEdit'
    helper = ROOT / 'build/ax_text_bounds'
    subprocess.run(['/usr/bin/xcrun', 'clang', '-O2', str(ROOT / 'scripts/ax_text_bounds.c'),
                    '-framework', 'ApplicationServices', '-o', str(helper)], check=True)
    with tempfile.TemporaryDirectory(prefix='cooltextedit-gui-') as folder:
        fixtures = [pathlib.Path(folder) / f'Smoke-{i}.txt' for i in range(3)]
        for file in fixtures:
            file.write_text('First line\n', encoding='utf-8')
        before = pids(executable)
        launch = subprocess.Popen(['/usr/bin/open', '-n', '-W', '-a', str(executable.parents[2]),
                                   *map(str, fixtures), '--args', '-ApplePersistenceIgnoreState', 'YES'])
        pid = None
        try:
            for _ in range(100):
                fresh = pids(executable) - before
                if len(fresh) == 1:
                    pid = fresh.pop()
                    break
                time.sleep(0.1)
            if pid is None:
                raise RuntimeError('No unique new application process')
            for _ in range(20):
                try:
                    if {p.name for p in fixtures} <= document_names(pid):
                        break
                except subprocess.CalledProcessError:
                    pass
                time.sleep(0.25)
            else:
                raise RuntimeError('Could not confirm all three fixture documents')
            first = title(pid)
            # Text area bounds for the first character change with the actual
            # key events; this avoids reading internal application state.
            before_bounds = tuple(map(float, command(str(helper), str(pid)).split()))
            action(pid, 'repeat 3 times\n key code 24 using {command down, shift down}\n delay 0.1\n end repeat\n delay 0.2')
            larger = tuple(map(float, command(str(helper), str(pid)).split()))
            action(pid, 'repeat 3 times\n key code 27 using {command down}\n delay 0.1\n end repeat\n delay 0.2')
            smaller = tuple(map(float, command(str(helper), str(pid)).split()))
            action(pid, 'key code 29 using {command down}\n delay 0.2')
            original = tuple(map(float, command(str(helper), str(pid)).split()))
            if not (larger[1] > before_bounds[1] and smaller[1] < larger[1] and abs(original[1] - before_bounds[1]) < 0.1):
                raise RuntimeError(f'Cmd zoom shortcuts failed: {before_bounds}, {larger}, {smaller}, {original}')
            print('PASS: Cmd+plus, Cmd+minus and Cmd+0 change and restore actual text bounds', flush=True)
            action(pid, 'key code 48 using {control down}\n delay 0.7')
            next_title = title(pid)
            action(pid, 'key code 48 using {control down}\n delay 0.7')
            third = title(pid)
            action(pid, 'key code 48 using {control down, shift down}\n delay 0.7')
            previous = title(pid)
            action(pid, 'key code 48 using {control down, shift down}\n delay 0.7')
            returned = title(pid)
            if len({first, next_title, third}) != 3 or previous != next_title or returned != first:
                raise RuntimeError(f'Tab shortcuts failed: {first!r}, {next_title!r}, {third!r}, {previous!r}, {returned!r}')
            print('PASS: Ctrl+Tab and Ctrl+Shift+Tab cycle three distinct documents: ', first, next_title, third, flush=True)
            matching = next((p for p in fixtures if p.name in returned or p.stem in returned), None)
            if matching is None:
                raise RuntimeError(f'Focused test document cannot be identified: {returned!r}')
            focused = action(pid, 'return role of (value of attribute "AXFocusedUIElement")')
            if focused != 'AXTextArea':
                raise RuntimeError(f'After switching tabs focus is {focused!r}, not editor')
            action(pid, 'key code 0 using {command down}\n keystroke "12345"\n key code 48\n keystroke "678"\n delay 0.7')
            value = action(pid, 'return value of attribute "AXValue" of (value of attribute "AXFocusedUIElement")')
            print('Active text after typing:', repr(value), flush=True)
            action(pid, 'key code 1 using {command down}\n delay 0.5')
            for _ in range(20):
                if matching.read_text(encoding='utf-8') == '12345\t678':
                    break
                time.sleep(0.2)
            else:
                raise RuntimeError(f'Saved text mismatch: {[p.read_text(encoding="utf-8") for p in fixtures]!r}')
            print('PASS: physical Tab produces U+0009; Cmd+S saved the text to the active fixture', flush=True)
            action(pid, 'key code 48 using {control down}\n delay 0.7\n key code 48 using {control down, shift down}\n delay 0.7')
            if title(pid) != returned:
                raise RuntimeError('Edited document was not restored')
            action(pid, 'key code 0 using {command down}\n keystroke "987"\n key code 1 using {command down}\n delay 0.5')
            for _ in range(20):
                if matching.read_text(encoding='utf-8') == '987':
                    break
                time.sleep(0.2)
            else:
                raise RuntimeError('Reloaded inactive tab is not editable/savable')
            print('PASS: edited tab remains editable and savable after switching away and back', flush=True)
        finally:
            if pid is not None:
                try:
                    os.kill(pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
            try:
                launch.wait(timeout=5)
            except subprocess.TimeoutExpired:
                launch.terminate()
                launch.wait(timeout=5)


if __name__ == '__main__':
    main()
