#!/usr/bin/env python3
"""
Bar heights and per-realisation points for the synthetic relative-skill figure
(Figure 3, Figure S4).

For every strain, configuration, onset threshold and metric:

  * one point per realisation: the metric averaged over the weekly forecasts
    from 8 weeks before onset to the onset week, normalised to the
    no commuting – no flight configuration OF THE SAME REALISATION, and
  * the bar height: the median over the four realisations.

Normalising within a realisation makes the baseline exactly 1 and pairs
numerator and denominator on the same random draw.

Aggregation follows the pipeline (make_forecast_group / make_csv_synth): pool
all locations of all seeding locations within a lead-time bin, then average the
nine bins with equal weight.

Check: realisation 1 recomputed through this path must reproduce
results/01-synth/r1/csv/rel_bars_synth.csv, the output of run_pipeline's own
grouping stages; any mismatch is printed.

Input   results/01-synth/csv/onset_skill.csv      (score_realisations.m)
        results/01-synth/r1/csv/rel_bars_synth.csv (run_pipeline, realisation 1)
Output  results/01-synth/csv/rel_bars_realisations.csv   one row per point
        results/01-synth/csv/rel_bars_median.csv         one row per bar
"""

import csv
import collections
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
EXP = os.path.join(ROOT, "results", "01-synth")
SKILL = os.path.join(EXP, "csv", "onset_skill.csv")
RELBARS = os.path.join(EXP, "r1", "csv", "rel_bars_synth.csv")
OUT = os.path.join(EXP, "csv")

BINS = list(range(-8, 1))
STRAINS = ["ls", "lo", "me", "hi", "hs"]
CONFIGS = ["nf_p", "f_p", "nf_n", "f_n"]      # bar order
BASELINE = "nf_p"
TARGETS = ["onset100", "onset150"]
METRICS = {"mean_mae": "sum_mae", "mean_wis": "sum_wis"}


def eqw(rows, col):
    """Pipeline rule: pool locations within a lead-time bin, then average bins."""
    per = collections.defaultdict(lambda: [0.0, 0])
    for r in rows:
        b = int(r["bin"])
        per[b][0] += float(r[col]); per[b][1] += int(r["n"])
    v = [per[b][0] / per[b][1] for b in BINS if b in per and per[b][1]]
    return float(np.mean(v)) if v else np.nan


def main():
    if not os.path.exists(SKILL):
        sys.exit(f"missing {SKILL} - run score_realisations.m first")

    # (strain, config, target, realisation) -> rows   (locations pooled later)
    acc = collections.defaultdict(list)
    for r in csv.DictReader(open(SKILL)):
        strain = r["file"].split("_synth_")[1].split("_")[1]
        acc[(strain, r["config"], r["target"], r["realisation"])].append(r)

    pipeline = collections.defaultdict(dict)
    if os.path.exists(RELBARS):
        for r in csv.DictReader(open(RELBARS)):
            pipeline[(r["strain"], r["target"], r["metric"])][
                r["flights"] + "_" + r["commuting"]] = float(r["rel_val"])

    reals = sorted({k[3] for k in acc}, key=int)
    print(f"realisations: {reals}\n")

    dots, bars, bad = [], [], 0
    for s in STRAINS:
        for target in TARGETS:
            for metric, col in METRICS.items():
                vals = collections.defaultdict(dict)   # config -> realisation -> rel
                for rp in reals:
                    base = eqw(acc[(s, BASELINE, target, rp)], col)
                    if not np.isfinite(base) or base == 0:
                        continue
                    for cfg in CONFIGS:
                        v = eqw(acc[(s, cfg, target, rp)], col)
                        if np.isfinite(v):
                            vals[cfg][rp] = v / base

                # realisation 1 must match the pipeline's own bars
                ref = pipeline.get((s, target, metric), {})
                for cfg in CONFIGS:
                    if "1" in vals[cfg] and cfg in ref:
                        if not np.isclose(vals[cfg]["1"], ref[cfg], atol=2e-3):
                            print(f"  MISMATCH {s} {target} {metric} {cfg}: "
                                  f"recomputed {vals[cfg]['1']:.4f} vs "
                                  f"pipeline {ref[cfg]:.4f}")
                            bad += 1

                for cfg in CONFIGS:
                    series = [vals[cfg][rp] for rp in reals if rp in vals[cfg]]
                    if not series:
                        continue
                    for rp in reals:
                        if rp in vals[cfg]:
                            dots.append(dict(
                                strain=s, target=target, metric=metric,
                                group_id=f"{cfg}_{s}_pois",
                                flights=cfg.split("_")[0], commuting=cfg.split("_")[1],
                                realisation=rp, rel_val=vals[cfg][rp]))
                    bars.append(dict(
                        strain=s, target=target, metric=metric,
                        group_id=f"{cfg}_{s}_pois",
                        rel_val_median=float(np.median(series)),
                        rel_val_mean=float(np.mean(series)),
                        rel_val_min=float(np.min(series)),
                        rel_val_max=float(np.max(series)),
                        n_realisations=len(series)))

    if not pipeline:
        print(f"(no {RELBARS}; realisation 1 not checked)")
    else:
        print("realisation 1 reproduces rel_bars_synth.csv: "
              + ("ALL MATCH" if bad == 0 else f"{bad} MISMATCHES"))

    for name, rowset in (("rel_bars_realisations.csv", dots),
                         ("rel_bars_median.csv", bars)):
        p = os.path.join(OUT, name)
        with open(p, "w", newline="") as fh:
            w = csv.DictWriter(fh, fieldnames=list(rowset[0]))
            w.writeheader(); w.writerows(rowset)
        print(f"wrote {p}  ({len(rowset)} rows)")

    print("\nonset100 / mean_mae: median and range over realisations")
    print(f"{'strain':<7}{'config':<7}{'median':>9}{'min':>8}{'max':>8}{'n':>4}")
    for b in bars:
        if b["target"] != "onset100" or b["metric"] != "mean_mae":
            continue
        cfg = b["group_id"].rsplit("_", 2)[0]
        print(f"{b['strain']:<7}{cfg:<7}{b['rel_val_median']:>9.3f}"
              f"{b['rel_val_min']:>8.3f}{b['rel_val_max']:>8.3f}"
              f"{b['n_realisations']:>4}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
