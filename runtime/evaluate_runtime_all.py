#!/usr/bin/env python3
"""Evaluate CPU, CUDA and FPGA RTL simulation with identical inputs."""
import argparse
import contextlib
import csv
import hashlib
import io
import math
import random
import re
import statistics
import subprocess
import tempfile
import time
from pathlib import Path

BACKENDS = ('CPU', 'GPU', 'FPGA')
EVIDENCE = {'CPU':'measured_cpu', 'GPU':'measured_gpu_end_to_end', 'FPGA':'estimated_axi_100mhz'}
PATTERNS = {'CPU':r'^CPU computation time \(single run\):\s*([\d.eE+-]+) ms',
            'GPU':r'^GPU transfer \+ computation time \(single run\):\s*([\d.eE+-]+) ms',
            'FPGA':r'^Actual simulation wall time \(includes host tiling\):\s*([\d.eE+-]+) ms'}

def read_number(pattern, output, cast=float):
    m = re.search(pattern, output, re.M)
    if not m:
        raise ValueError(f'Missing output field: {pattern}\n{output}')
    val = cast(m.group(1))
    if not math.isfinite(val) or val < 0:
        raise ValueError(f'Invalid value: {val}')
    return val

def write_csv(path, records):
    with path.open('w', newline='') as f:
        w = csv.DictWriter(f, fieldnames=list(records[0]))
        w.writeheader(); w.writerows(records)

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--runs', type=int, default=5)
    p.add_argument('--sizes', nargs='+', type=int, default=[4,16,128,256,512])
    args = p.parse_args()
    if args.runs < 1 or len(set(args.sizes)) != len(args.sizes) or any(not 1 <= n <= 2048 for n in args.sizes):
        p.error('Use positive runs and unique sizes from 1 to 2048')
    root = Path(__file__).resolve().parent.parent
    dest = root/'benchmarks/system'; dest.mkdir(parents=True, exist_ok=True)
    from scheduler_v3 import select
    with (root/'benchmarks/performance_profiles.csv').open(newline='') as f:
        profiles = list(csv.DictReader(f))
    chosen = {}
    for n in args.sizes:
        for b in BACKENDS:
            if b == 'FPGA' and n > 128:
                continue
            candidates = [r for r in profiles if int(r['matrix_size']) == n and r['backend'] == b and r['evidence'] == EVIDENCE[b] and r['correctness'] == 'PASS' and math.isfinite(float(r['latency_ms'])) and float(r['latency_ms']) > 0]
            if candidates:
                r = min(candidates,key=lambda r:float(r['latency_ms']))
                chosen[n,b] = (r['implementation'], float(r['latency_ms']))
            elif b == 'GPU' and n == 4:
                # No existing N=4 GPU profile; measure tiled directly, without fabricating a profile.
                chosen[n,b] = ('tiled', None)
            else:
                raise ValueError(f'No positive exact-size {b} profile at N={n}; benchmark this size first')
    folder = root/'build/runtime'
    records = []
    fields = ['size','run','backend','implementation','profile_ms','profile_evidence','processing_kind','processing_ms','fpga_axi_cycles','fpga_estimated_axi_ms','process_wall_ms','correctness','result_sha256']
    raw = dest/'all_backend_dispatch_runs.csv'
    with tempfile.TemporaryDirectory(prefix='all_eval_',dir=dest) as td, raw.open('w',newline='') as f:
        tmp = Path(td); w = csv.DictWriter(f,fieldnames=fields); w.writeheader()
        for n in args.sizes:
            rng = random.Random(42)
            inp = tmp/f'input_{n}.txt'
            with inp.open('w') as s:
                s.write(f'{n}\n')
                for _ in range(2*n):
                    s.write(' '.join(str(rng.randint(-128,127)) for _ in range(n))+'\n')
            digest_expected = None
            eligible = [b for b in BACKENDS if (n,b) in chosen]
            for run in range(1,args.runs+1):
                # FPGA first on the first common-size run; rotate order to reduce systematic bias.
                order = list(reversed(eligible)); shift=(run-1)%len(order); order=order[shift:]+order[:shift]
                for b in order:
                    impl, profile = chosen[n,b]
                    if b=='CPU': cmd=[str(folder/'cpu_dispatch'),impl]
                    elif b=='GPU': cmd=[str(folder/f'gpu_{impl}_dispatch')]
                    else: cmd=[str(folder/'fpga_obj_dir/Vaxi_matrix_accelerator')]
                    out=tmp/'result.txt'; out.unlink(missing_ok=True)
                    start=time.perf_counter()
                    proc=subprocess.run(cmd+[str(inp),str(out)],cwd=root,capture_output=True,text=True,timeout=180)
                    elapsed=(time.perf_counter()-start)*1000
                    if proc.returncode or not out.is_file() or not re.search(r'^Correctness: PASS\s*$',proc.stdout,re.M):
                        raise ValueError(f'Failed N={n} {b}\n{proc.stdout}\n{proc.stderr}')
                    processing=read_number(PATTERNS[b],proc.stdout)
                    cycles=estimate=None
                    if b=='FPGA':
                        cycles=read_number(r'^Simulated AXI cycles:\s*(\d+)\s*$',proc.stdout,int)
                        estimate=cycles/100000.0
                        reported=read_number(r'^Estimated AXI time at 100 MHz:\s*([\d.eE+-]+) ms',proc.stdout)
                        if cycles != 45*((n+3)//4)**3 or not math.isclose(estimate,reported,rel_tol=5e-6,abs_tol=1e-9):
                            raise ValueError(f'FPGA cycle or latency mismatch at N={n}')
                    verified=read_number(r'^Verified elements:\s*(\d+)\s*$',proc.stdout,int)
                    tokens=out.read_text().split()
                    if verified!=n*n or len(tokens)!=n*n+1 or int(tokens[0])!=n:
                        raise ValueError('Unexpected output matrix size')
                    digest=hashlib.sha256(' '.join(str(int(t)) for t in tokens).encode()).hexdigest()
                    if digest_expected is None: digest_expected=digest
                    if digest!=digest_expected: raise ValueError(f'Cross-backend mismatch at N={n}')
                    rec=dict(size=n,run=run,backend=b,implementation=impl,profile_ms=profile,profile_evidence=EVIDENCE[b] if profile is not None else 'unprofiled_test_only',processing_kind={'CPU':'cpu_computation','GPU':'gpu_transfer_and_computation','FPGA':'rtl_simulation_with_host_tiling'}[b],processing_ms=processing,fpga_axi_cycles=cycles,fpga_estimated_axi_ms=estimate,process_wall_ms=elapsed,correctness='PASS',result_sha256=digest)
                    records.append(rec); w.writerow(rec); f.flush()
                    extra=f' | {cycles} cycles | estimated AXI {estimate:.6f} ms' if b=='FPGA' else ''
                    print(f'N={n:4} run={run} {b:4} process={elapsed:9.3f} ms{extra} PASS',flush=True)
    summary=[]; medians={}; processing_medians={}
    for (n,b),(impl,profile) in chosen.items():
        rr=[r for r in records if r['size']==n and r['backend']==b]
        med=lambda field: statistics.median(r[field] for r in rr)
        medians[n,b]=med('process_wall_ms'); processing_medians[n,b]=med('processing_ms')
        summary.append(dict(size=n,backend=b,implementation=impl,runs=len(rr),profile_ms=profile,processing_kind=rr[0]['processing_kind'],median_processing_ms=processing_medians[n,b],median_process_wall_ms=medians[n,b],min_process_wall_ms=min(r['process_wall_ms'] for r in rr),max_process_wall_ms=max(r['process_wall_ms'] for r in rr),fpga_axi_cycles=med('fpga_axi_cycles') if b=='FPGA' else None,fpga_estimated_axi_ms=med('fpga_estimated_axi_ms') if b=='FPGA' else None,correctness='PASS'))
    write_csv(dest/'all_backend_dispatch_summary.csv',summary)
    print('\nMedian process wall times (ms): FPGA is actual simulation wall time including startup/I/O/verification')
    print('Size | CPU | GPU | FPGA simulation')
    for n in args.sizes:
        print(f'{n:4} | '+' | '.join(f'{medians[n,b]:.3f}' if (n,b) in medians else 'unsupported' for b in BACKENDS))
    # Compare policies using the actual scheduler's selection logic, not a reimplementation.
    policies=[]
    for n in args.sizes:
        for policy in ('latency','simulation','streaming','offload'):
            if policy=='streaming' and n!=4: continue
            if policy in ('simulation','offload') and (n,'FPGA') not in chosen: continue
            with contextlib.redirect_stdout(io.StringIO()):
                r=select(root,n,policy,return_profile=True)
            if r is None: continue
            b=r['backend']; key=(n,b)
            if key not in chosen or chosen[key][0]!=r['implementation']:
                raise ValueError(f'Scheduler choice not directly tested: {n} {policy} {b}')
            policies.append(dict(size=n,policy=policy,selected_backend=b,implementation=r['implementation'],profile_ms=r['latency_ms'],profile_evidence=r['evidence'],selected_process_median_ms=medians[key],coverage_note='GPU has no N=4 profile' if n==4 else ''))
    write_csv(dest/'all_backend_policy_choices.csv',policies)
    print('\nActual scheduler decisions (profile-based; not new dispatched jobs):')
    for r in policies:
        print(f"N={r['size']:4} {r['policy']:10} -> {r['selected_backend']} {r['implementation']}")
    common=[n for n in args.sizes if all((n,b) in medians for b in BACKENDS)]
    if common:
        print(f'\nCommon-size unconstrained mix: {common} (sum of medians; not a timed sequence)')
        for b in BACKENDS: print(f'always_{b.lower()}: {sum(medians[n,b] for n in common):.3f} ms')
        latency_choices={r['size']:r['selected_backend'] for r in policies if r['policy']=='latency'}
        print(f"profile_scheduler_latency: {sum(medians[n,latency_choices[n]] for n in common):.3f} ms")
        print(f'observed_best_process: {sum(min(medians[n,b] for b in BACKENDS) for n in common):.3f} ms')
    print('FPGA estimates are not physical measurements. Fixed-backend totals ignore streaming/offload constraints; simulation consumes CPU resources.')
    print(f'PASS: {len(records)} dispatches; three CSV files saved in {dest}')

if __name__=='__main__':
    main()
