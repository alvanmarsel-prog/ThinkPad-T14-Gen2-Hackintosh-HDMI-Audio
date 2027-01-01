"""Validate each workload before summarizing instrumentation."""
import json
import math
import sys
from pathlib import Path
from statistics import median

root = Path(sys.argv[1])
print("run,mode,commands,traces,gaps_over_1e12_us,median_4q_threads_ms")
for run in ("A1", "B1", "B2", "A2"):
    cycles = json.loads((root / (run + ".json")).read_text())["colas"]["ciclos"]
    if len(cycles) != 21 or not all(c["ok"] == len(c["comandos"]) == 64 and
                                  c["verificado"] and c["mismatches"] == 0 for c in cycles):
        raise ValueError(run + " invalid output")
    times = [c["makespan_ms"] for c in cycles if c["config"] == "4q_hilos" and c["fase"] == "medido"]
    lines = (root / (run + ".err")).read_text().splitlines()
    modes = [s.split()[1] for s in lines if s.startswith("MODE ")]
    gaps = [float(s.split(" gap ")[1].split()[0]) for s in lines if s.startswith("PERFSUB ")]
    if len(modes) != 1 or len(times) != 5 or len(gaps) not in (1344, 1345) or not all(math.isfinite(g) and g >= 0 for g in gaps):
        raise ValueError(run + " incomplete telemetry")
    print(run, modes[0], len(cycles)*64, len(gaps), sum(g > 1e12 for g in gaps), round(median(times), 2), sep=",")
