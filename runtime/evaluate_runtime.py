#!/usr/bin/env python3
"""Compare warm-profile scheduling against actual one-shot dispatcher costs.
Run from the project root: python3 runtime/evaluate_runtime.py
"""
import argparse
import csv
import hashlib
import math
import random
import re
import statistics
import subprocess
import tempfile
import time
from pathlib import Path


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--runs', type=int, default=5)
    p.add_argument('--sizes', type=int, nargs='+', default=[16, 128, 256, 512])
    args = p.parse_args()
    if args.runs < 1 or len(set(args.sizes)) != len(args.sizes) or any(not 1 <= n <= 2048 for n in args.sizes):
        p.error('Use positive runs and unique sizes from 1 to 2048')
    root = Path(__file__).resolve().parent.parent
    dest = root / 'benchmarks/system'
    dest.mkdir(parents=True, exist_ok=True)
    with (root / 'benchmarks/performance_profiles.csv').open(newline='') as f:
        profiles = list(csv.DictReader(f))
    chosen = {}
    for n in args.sizes:
        for backend, evidence in [('CPU','measured_cpu'), ('GPU','measured_gpu_end_to_end')]:
            candidates = [r for r in profiles if int(r['matrix_size']) == n and r['backend'] == backend and r['evidence'] == evidence and r['correctness'] == 'PASS' and math.isfinite(float(r['latency_ms'])) and float(r['latency_ms']) > 0]
            if not candidates:
                raise SystemExit(f'No positive measured {backend} profile at N={n}')
            chosen[n,backend] = min(candidates, key=lambda r: float(r['latency_ms']))
    fields = ['size','run','backend','implementation','profile_ms','processing_ms','process_wall_ms','correctness','result_sha256']
    records = []
    with tempfile.TemporaryDirectory(prefix='evaluation_', dir=dest) as tmp:
        tmp = Path(tmp)
        with (dest/'cpu_gpu_dispatch_runs.csv').open('w', newline='') as f:
            writer = csv.DictWriter(f, fieldnames=fields)
            writer.writeheader()
            for n in args.sizes:
                rng = random.Random(42)
                inp = tmp / f'input_{n}.txt'
                with inp.open('w') as s:
                    s.write(f'{n}\n')
                    for _ in range(2*n):
                        s.write(' '.join(str(rng.randint(-128,127)) for _ in range(n))+'\n')
                expected_hash = None
                for run in range(1,args.runs+1):
                    order = ('CPU','GPU') if run % 2 else ('GPU','CPU')
                    for backend in order:
                        profile = chosen[n,backend]
                        impl = profile['implementation']
                        folder = root/'build/runtime'
                        cmd = [str(folder/'cpu_dispatch'),impl] if backend=='CPU' else [str(folder/f'gpu_{impl}_dispatch')]
                        out = tmp / 'result.txt'
                        if out.exists():
                            out.unlink()
                        start = time.perf_counter()
                        proc = subprocess.run(cmd+[str(inp),str(out)], cwd=root, capture_output=True, text=True)
                        elapsed = (time.perf_counter()-start)*1000
                        if proc.returncode or not out.is_file() or not re.search(r'^Correctness: PASS\s*$',proc.stdout,re.M):
                            raise SystemExit(f'Failed: N={n} {backend}\n{proc.stdout}\n{proc.stderr}')
                        m = re.search(r'^(?:CPU computation time|GPU transfer \+ computation time) \(single run\):\s*([\d.eE+-]+) ms',proc.stdout,re.M)
                        if not m:
                            raise SystemExit(f'Missing processing timing: {proc.stdout}')
                        # Normalize whitespace so equivalent matrices compare even if formatted differently.
                        tokens = out.read_text().split()
                        if len(tokens) != n*n+1 or int(tokens[0]) != n:
                            raise SystemExit('Unexpected output matrix format')
                        digest = hashlib.sha256(' '.join(tokens).encode()).hexdigest()
                        if expected_hash is None:
                            expected_hash = digest
                        if digest != expected_hash:
                            raise SystemExit(f'Cross-backend output mismatch at N={n}')
                        record = dict(size=n,run=run,backend=backend,implementation=impl,profile_ms=float(profile['latency_ms']),processing_ms=float(m.group(1)),process_wall_ms=elapsed,correctness='PASS',result_sha256=digest)
                        records.append(record); writer.writerow(record); f.flush()
                        print(f'N={n:4} run={run:2} {backend} {impl:18} process={elapsed:9.3f} ms PASS',flush=True)
    summary=[]
    totals={'always_cpu':0.,'always_gpu':0.,'profile_scheduled':0.,'observed_dispatch_oracle':0.}
    for n in args.sizes:
        cpu,gpu=[statistics.median(r['process_wall_ms'] for r in records if r['size']==n and r['backend']==b) for b in ('CPU','GPU')]
        selected=min(('CPU','GPU'),key=lambda b:float(chosen[n,b]['latency_ms']))
        observed='CPU' if cpu<=gpu else 'GPU'
        totals['always_cpu']+=cpu; totals['always_gpu']+=gpu; totals['profile_scheduled']+=cpu if selected=='CPU' else gpu; totals['observed_dispatch_oracle']+=min(cpu,gpu)
        summary.append(dict(size=n,cpu_process_median_ms=cpu,gpu_process_median_ms=gpu,profile_selected=selected,observed_faster=observed))
    with (dest/'cpu_gpu_dispatch_summary.csv').open('w',newline='') as f:
        w=csv.DictWriter(f,fieldnames=list(summary[0])); w.writeheader(); w.writerows(summary)
    print('\nSize | CPU process ms | GPU process ms | Profile choice | Faster process')
    for r in summary:
        print(f"{r['size']:4} | {r['cpu_process_median_ms']:14.3f} | {r['gpu_process_median_ms']:14.3f} | {r['profile_selected']:14} | {r['observed_faster']}")
    print('\nEstimated sequential mix cost (sum of medians, one job per size):')
    for k,v in totals.items(): print(f'{k}: {v:.3f} ms')
    print('Not a timed mixed workload. Excludes scheduler selection, input generation and external hash checks. FPGA simulation is evaluated separately.')
    print(f'PASS: {len(records)} dispatches; raw and summary CSV saved in {dest}')

if __name__=='__main__':
    main()
