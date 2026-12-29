"""Release budget gate. Exit 0 within limits, 1 over budget, 2 incomplete."""
import csv
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import plistlib
import shutil
import statistics
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT/'performance-46.json'
METRICS = {
    'one': ('Footprint · 1 TXT', 'МиБ', 3),
    'ten': ('Footprint · 10 TXT', 'МиБ', 3),
    'idle': ('Простой', '% ядра', 3),
    'ready': ('До готовности поля', 'мс', 3),
    'txt': ('Ввод TXT · 1 МиБ', 'мс', 45),
    'md': ('Ввод Markdown · 100 КиБ', 'мс', 90),
    'scroll': ('Page Down · p95', 'мс', 45),
    'rss': ('RSS · 1 TXT', 'МиБ', 3),
    'rss10': ('RSS · 10 TXT', 'МиБ', 3),
}


def summarize(raw):
    result = {}
    for key, (_, _, count) in METRICS.items():
        values = sorted(raw[key])
        if len(values) != count or any(not math.isfinite(x) or x < 0 or
                                       (x == 0 and key != 'idle') for x in values):
            raise ValueError(f'Invalid or incomplete samples for {key}')
        result[key] = (values[math.ceil(.95*count)-1] if key == 'scroll'
                       else statistics.median(values))
    return result


def read_samples(folder):
    data = json.loads((folder/'samples.json').read_text())
    data['rss'], data['rss10'] = [], []
    for i in range(1,4):
        rows = list(csv.reader((folder/f'launch{i}.csv').read_text().splitlines()))
        if len(rows) != 14 or rows[0][0] != 'launch' or rows[-1][0] != 'cpu':
            raise ValueError('Incomplete AX measurement')
        data['rss'].append(float(rows[0][7])/1048576)
        ten = json.loads((folder/f'ten{i}.json').read_text())
        if len(set(ten['verified_document_names'])) != 10:
            raise ValueError('Missing tabs')
        data['rss10'].append(ten['task_after_idle']['rss']/1048576)
    return data


def compare(raw, config):
    values = summarize(raw)
    if set(config['limits']) != set(METRICS)-{'rss','rss10'}:
        raise ValueError('Expected seven budgets')
    rows = {}
    for key, x in values.items():
        ref = config['reference'][key]
        limit = config['limits'].get(key)
        if not math.isfinite(ref) or ref < 0 or (limit is not None and
                                               (not math.isfinite(limit) or limit <= 0)):
            raise ValueError(f'Invalid budget or reference for {key}')
        rows[key] = dict(value=x, reference=ref, delta=x-ref,
                         percent=(x-ref)*100/ref if ref else None,
                         limit=limit, margin=limit-x if limit else None,
                         status=('INFO' if limit is None else 'FAIL' if x > limit else 'OK'))
    return rows


def report(rows, build):
    lines = [f'# Build {build} — сравнение с Build 46', '',
             '| Метрика | 46 | Сейчас | Δ | Δ % | Бюджет | Запас | Статус |',
             '|---|---:|---:|---:|---:|---:|---:|---|']
    for k,r in rows.items():
        title, unit, _ = METRICS[k]
        pct = '—' if r['percent'] is None else f"{r['percent']:+.1f}%"
        budget = '— | —' if r['limit'] is None else f"{r['limit']} | {r['margin']:+.4f}"
        lines.append(f"| {title}, {unit} | {r['reference']:.4f} | {r['value']:.4f} | "
                     f"{r['delta']:+.4f} | {pct} | {budget} | {r['status']} |")
    return '\n'.join(lines)+'\n'


def main():
    from perf_collect import collect
    os.chdir(ROOT)
    base = ROOT/'build/budgets'
    base.mkdir(parents=True,exist_ok=True)
    out = Path(tempfile.mkdtemp(prefix='run-', dir=base))
    latest = base/'latest.md'
    latest.write_text(f'Проверка не завершена. Данные в {out}\n')
    print(f'Performance logs: {out}',flush=True)
    try:
        config = json.loads(CONFIG.read_text())
        app = out/'BetterTextEdit.app'
        shutil.copytree(Path(sys.argv[1]),app)
        subprocess.run(['codesign','--verify','--strict',app],check=True)
        info = plistlib.loads((app/'Contents/Info.plist').read_bytes())
        binary = app/'Contents/MacOS/BetterTextEdit'
        digest = hashlib.sha256(binary.read_bytes()).hexdigest()
        # A fresh LaunchServices instance can otherwise restore real drafts,
        # record test history, and write settings in the user's app domain.
        info['CFBundleIdentifier']='local.cooltextedit.perf.'+out.name
        (app/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
        subprocess.run(['codesign','--force','--sign','-',app],check=True)
        subprocess.run(['codesign','--verify','--strict',app],check=True)
        collect(app,out)
        rows = compare(read_samples(out),config)
        result = dict(build=info['CFBundleVersion'], sha256=digest, os=platform.mac_ver()[0],
                      measured_sha256=hashlib.sha256(binary.read_bytes()).hexdigest(),
                      profile=info['CFBundleIdentifier'], arch=platform.machine(), metrics=rows)
        (out/'results.json').write_text(json.dumps(result,indent=2,allow_nan=False))
        message = report(rows,result['build'])
        (out/'report.md').write_text(message)
        latest.write_text(message+f'\n[JSON и сырые данные]({out.name}/results.json)\n')
        print(message)
        return int(any(r['status']=='FAIL' for r in rows.values()))
    except Exception as error:
        msg = f'Проверка не завершена. {error}\nДанные в {out}\n'
        latest.write_text(msg)
        print(msg,file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
