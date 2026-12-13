#!/usr/bin/env python3
"""Compare single-job processes with fixed-size batches using identical binary jobs.
Verification against an independent CPU reference is outside measured process time.
Each trial contains distinct signed matrices, identical for all modes/backends.
"""
import argparse
import csv
import math
import random
import re
import statistics
import subprocess
import tempfile
import time
from pathlib import Path


def invoke(cmd, n, jobs, inp, out):
    out.unlink(missing_ok=True)
    start = time.perf_counter()
    proc = subprocess.run([*map(str, cmd), str(n), str(jobs), str(inp), str(out)],
                          capture_output=True, text=True, timeout=240)
    elapsed = (time.perf_counter() - start) * 1000
    if proc.returncode or not out.is_file():
        raise RuntimeError(f'{cmd}: {proc.stdout}\n{proc.stderr}')
    rows = re.findall(r'^JOB (\d+) processing_ms ([\d.eE+-]+) axi_cycles (\d+)\s*$', proc.stdout, re.M)
    if [int(r[0]) for r in rows] != list(range(1, jobs+1)) or not re.search(rf'^BATCH_COMPLETE {jobs}\s*$',proc.stdout,re.M):
        raise RuntimeError(f'Incomplete job log: {proc.stdout}')
    times = [float(r[1]) for r in rows]
    cycles = [int(r[2]) for r in rows]
    if any(not math.isfinite(t) or t < 0 for t in times): raise RuntimeError('Invalid processing time')
    data = out.read_bytes()
    if len(data) != jobs*n*n*4: raise RuntimeError('Incorrect output length')
    return elapsed, times, cycles, data


def save(path, rows):
    with path.open('w', newline='') as f:
        w=csv.DictWriter(f,fieldnames=list(rows[0])); w.writeheader(); w.writerows(rows)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--sizes',nargs='+',type=int,default=[4,16,128,256,512])
    p.add_argument('--jobs',type=int,default=5)
    p.add_argument('--trials',type=int,default=3)
    p.add_argument('--backends',nargs='+',choices=['FPGA','GPU','CPU'],default=['FPGA','GPU','CPU'])
    a=p.parse_args()
    if (not 2<=a.jobs<=50 or not 1<=a.trials<=20 or len(set(a.sizes))!=len(a.sizes)
        or len(set(a.backends))!=len(a.backends) or any(not 1<=n<=2048 for n in a.sizes)):
        p.error('Use 2–50 jobs, 1–20 trials, unique sizes 1–2048 and unique backends')
    root=Path(__file__).resolve().parent.parent
    build=root/'build/batch'; dest=root/'benchmarks/system'; dest.mkdir(parents=True,exist_ok=True)
    with (dest/'all_backend_dispatch_summary.csv').open(newline='') as f:
        profiles={(int(r['size']),r['backend']):r['implementation'] for r in csv.DictReader(f) if r['correctness']=='PASS'}
    reference=[build/'cpu_batch','reference']
    def command(n,b):
        impl=profiles[n,b]
        if b=='CPU': return [build/'cpu_batch',impl]
        if b=='GPU' and impl in ('naive','tiled'): return [build/f'gpu_{impl}_batch']
        if b=='FPGA' and impl=='systolic_4x4_tiled': return [build/'fpga_obj_dir/Vaxi_matrix_accelerator']
        raise ValueError(f'Unknown implementation {b} {impl}')
    rows=[]
    # Linux temporary directory: same filesystem for cold/batch binary tests.
    with tempfile.TemporaryDirectory(prefix='hc_batch_') as td:
        tmp=Path(td); out=tmp/'result.bin'; inp=tmp/'batch.bin'
        for n in a.sizes:
            eligible=[b for b in a.backends if not (b=='FPGA' and n>128)]
            if not eligible: continue
            for b in eligible:
                if (n,b) not in profiles: raise ValueError(f'No evaluated implementation at {n} {b}')
            for trial in range(1,a.trials+1):
                rng=random.Random(42000+n*100+trial)
                # Uniform bytes encode all signed INT8 values, with fresh jobs each trial.
                payloads=[rng.randbytes(2*n*n) for _ in range(a.jobs)]
                singles=[]
                for j, payload in enumerate(payloads):
                    f=tmp/f'job_{j}.bin'; f.write_bytes(payload); singles.append(f)
                inp.write_bytes(b''.join(payloads))
                _,_,_,expected=invoke(reference,n,a.jobs,inp,out)
                shift=(trial-1)%len(eligible); order=eligible[shift:]+eligible[:shift]
                for b in order:
                    cmd=command(n,b)
                    modes=['cold','batch'] if trial%2 else ['batch','cold']
                    for mode in modes:
                        if mode=='batch':
                            elapsed,times,cycles,data=invoke(cmd,n,a.jobs,inp,out)
                            if data!=expected: raise RuntimeError(f'Batch mismatch: {n} {b} trial {trial}')
                        else:
                            elapsed=0.0; times=[]; cycles=[]
                            for j,f in enumerate(singles):
                                e,t,c,data=invoke(cmd,n,1,f,out)
                                if data!=expected[j*n*n*4:(j+1)*n*n*4]: raise RuntimeError(f'Cold mismatch: {n} {b} job {j}')
                                elapsed+=e; times.extend(t); cycles.extend(c)
                        target=45*((n+3)//4)**3 if b=='FPGA' else 0
                        if any(c!=target for c in cycles): raise RuntimeError('Unexpected AXI cycle count')
                        rec=dict(size=n,backend=b,implementation=profiles[n,b],trial=trial,mode=mode,jobs=a.jobs,total_process_ms=elapsed,amortized_process_ms=elapsed/a.jobs,median_processing_ms=statistics.median(times),fpga_axi_cycles_per_job=target if b=='FPGA' else '',fpga_estimated_axi_ms=target/100000 if b=='FPGA' else '',correctness='PASS')
                        rows.append(rec)
                        print(f'N={n:4} {b:4} trial={trial} {mode:5} {elapsed/a.jobs:10.4f} ms/job | {a.jobs} jobs PASS',flush=True)
    if not rows: raise ValueError('No supported workloads')
    save(dest/'batch_runtime_trials.csv',rows)
    summary=[]
    for n,b in sorted({(r['size'],r['backend']) for r in rows}):
        records=[r for r in rows if r['size']==n and r['backend']==b]
        med=lambda mode,field: statistics.median(r[field] for r in records if r['mode']==mode)
        cold=med('cold','amortized_process_ms'); batch=med('batch','amortized_process_ms')
        summary.append(dict(size=n,backend=b,implementation=profiles[n,b],trials=a.trials,jobs_per_trial=a.jobs,cold_ms_per_job=cold,batch_ms_per_job=batch,speedup=cold/batch,cold_median_processing_ms=med('cold','median_processing_ms'),batch_median_processing_ms=med('batch','median_processing_ms'),fpga_axi_cycles_per_job=records[0]['fpga_axi_cycles_per_job'],fpga_estimated_axi_ms=records[0]['fpga_estimated_axi_ms'],correctness='PASS'))
    save(dest/'batch_runtime_summary.csv',summary)
    print('\nSize | Backend | Cold ms/job | Batch ms/job | Speedup')
    for r in summary:
        print(f"{r['size']:4} | {r['backend']:4} | {r['cold_ms_per_job']:12.4f} | {r['batch_ms_per_job']:12.4f} | {r['speedup']:.2f}x")
    print(f"PASS: {sum(r['jobs'] for r in rows)} verified jobs (excluding reference generation).")
    print('Both modes use binary files; verification is outside timed processes. Batch time includes process startup once; cold time includes startup per job.')
    print('FPGA is Verilator simulation; cycle estimate excludes job reset/status, host tiling and physical link costs.')
    print(f'CSV files saved in {dest}')

if __name__=='__main__': main()
