"""Paired release runs. Supply e.g. raw/new 4 a c from build/performance."""
import csv, subprocess, sys
out, repeats, *variants = sys.argv[1:]
cases = ['txt:0','ascii:1','unicode:10','txt:100','txt:1024','txt:5120','txt:10240',
         'short:256','long:100','md:10','md:100','md:1024','mdcode:100',
         'mdlinks:100','mdplain:1024','txt:51200']
with open(out+'.csv','x') as table, open(out+'.log','x') as log:
    w=csv.writer(table)
    w.writerow('run variant kind KiB op ms cpu_ms footprint rss peak_rss internal compressed'.split())
    for test in cases:
        kind,kb=test.split(':')
        for r in range(min(2, int(repeats)) if int(kb)>10240 else int(repeats)):
            for v in variants[::1 if r%2==0 else -1]:
                result=subprocess.run([v+'/perf',kind,kb],capture_output=True,text=True,timeout=90)
                print(test,r,v,result.returncode,result.stderr.strip(),file=log,flush=True)
                if result.returncode==77:
                    if int(kb)>10240: continue
                    sys.exit('pressure or thermal limit')
                result.check_returncode()
                for row in csv.reader(result.stdout.splitlines()):
                    w.writerow([r,v,kind,kb,*row])
                table.flush()
        print(test,flush=True)
