# Air travel and commuting data improve epidemic onset forecasts of fast-spreading pathogens in a continental scale model

[![DOI](https://zenodo.org/badge/DOI/10.5281/zenodo.25300439.svg)](https://doi.org/10.5281/zenodo.25300439)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Data: CC BY 4.0](https://img.shields.io/badge/Data-CC_BY_4.0-lightgrey.svg)](LICENSE-DATA.md)
[![MATLAB R2025b](https://img.shields.io/badge/MATLAB-R2025b-orange.svg)](#requirements)
[![R 4.6](https://img.shields.io/badge/R-4.6-276DC3.svg)](#requirements)

Code and data accompanying

> Perini M, Yamana TK, Shaman J. *Air travel and commuting data improve epidemic onset forecasts of fast-spreading pathogens in a continental scale model.* PLOS Computational Biology, provisionally accepted.

A stochastic metapopulation SEIR model of 96 locations in Canada, the United
States and Mexico, coupled with an Ensemble Adjustment Kalman Filter (EAKF),
with daily commuting and air passenger travel that can be switched on and off
independently. The model is run as a weekly forecasting system on synthetic
outbreaks and on reported COVID-19 incidence (20 January 2020 – 31 March 2021),
and scored on epidemic onset week.

<p align="center">
  <img src="results/00-network/figures/plot_NAR_5070_legend.png" width="100%"
       alt="Daily work commuting (a) and annual air passenger travel (b) between the 96 locations">
</p>

## Requirements

- MATLAB (R2025b used) with the Statistics and Machine Learning and Parallel
  Computing toolboxes. The model step `src/model/integrate_model.cpp` is a MEX
  file: a binary for Apple silicon is included; elsewhere build it with
  `build_mex` (needs a C++ compiler, `mex -setup C++`).
- R (4.6.0 used) with `ggplot2`, `ggpattern`, `dplyr`, `patchwork`, `cowplot`,
  `viridis`, `scales`, `reshape2`, `geosphere`, `sf`:
  `Rscript install_packages.R` installs the missing ones.
- Python 3 with `numpy`: `pip install -r requirements.txt`.
- ImageMagick 7 (`magick`) and Ghostscript, for the Figure 1 PNG and the TIFF
  figure files.

## Quick start

The CSV files in `results/` hold the numbers behind the figures, so most figures
can be redrawn without running the model:

```bash
git clone https://github.com/MatteoPS/NA_SEIR-EAKF_forecast.git
cd NA_SEIR-EAKF_forecast
Rscript install_packages.R
Rscript src/plotting/plot_air_flow_heatmap.R                 # Figures 2 and S1
TARGET=onset100 Rscript src/plotting/plot_rel_bars_synth.R   # Figure 3
TARGET=onset50 Rscript src/plotting/plot_rel_bars_real.R     # Figure 4
```

S2–S8 Figs are redrawn the same way (commands under [Figures](#figures)).
Figure 1 also needs the boundary shapefile (see `data/gis/shape/README.md`), and
Figure 5 needs the forecasts written by `run_pipeline`.

## Layout

```
run_pipeline.m     entry point for the model runs and their scoring
setup_paths.m      resolves every project path; called by every script
install_packages.R installs the R packages used by the figure scripts
requirements.txt   Python packages
config/            experiments.csv (experiments, realisations, seeds) and the run,
                   truth and group tables
data/              model inputs (see data/README.md)
src/
  model/           SEIR-EAKF model and forecasts
  forecast/        forecast metrics and their aggregation
  export/          CSV export and scoring across realisations
  truths/          synthetic truth generation
  preprocessing/   builds the mobility inputs in data/
  plotting/        figure scripts
  utils/           shared helpers
results/
  00-network/              mobility networks (no model runs)
  01-synth/r1 … r4/        synthetic experiments, four realisations
  02-real/                 retrospective forecasts, reported COVID-19 data
  03-real-flight-scaled/   as 02-real, air travel scaled by the observed decline
```

Each experiment folder holds `csv/` and `figures/`, which are included, and
`model_runs/`, `forecasts/` and `forecast_groups/`, which are not: the model
output is several hundred GB and is regenerated with `run_pipeline`.

## Running the model

```matlab
run_pipeline('Experiment', '01-synth')                % 4 realisations x 140 runs
run_pipeline('Experiment', '02-real')                 % 4 runs
run_pipeline('Experiment', '03-real-flight-scaled')   % 4 runs
```

Options: `'Realisation', k`, `'Runs', ids`, `'Workers', n`, and
`'Stages', ["model" "metrics" "group" "csv"]` to run only some stages. Each run
is seeded as declared in `config/experiments.csv` (realisation 1 of `01-synth`
seeds each run with its run id; realisations 2–4 use one shared seed each), so
a run is reproducible regardless of scheduling. A synthetic run takes about 30
minutes per worker.

Every truth, and the reported data, is forecast under four mobility
configurations, coded `<Flights>_<Commuting>` in the run tables and file names:
`nf_p` no commuting – no flight, `f_p` no commuting – flight,
`nf_n` commuting – no flight and `f_n` commuting – flight (the full model).

## Figures

All commands from the repository root. MATLAB lines are run with
`matlab -batch "<command>"`.

| Figure | Commands | Output |
| ------ | -------- | ------ |
| 1      | `Rscript src/plotting/plot_maps_NA.R` | `results/00-network/figures/plot_NAR_5070_legend.pdf` |
| 2, S1  | `Rscript src/plotting/plot_air_flow_heatmap.R` | `results/00-network/figures/Matrix-air-flow-tri2.pdf`, `GravitiyModel_loglog.pdf` |
| 3, S4  | `score_realisations` → `python3 src/export/make_realisation_bars.py` → `TARGET=onset100 Rscript src/plotting/plot_rel_bars_synth.R` (S4: `TARGET=onset150`) | `results/01-synth/figures/rel_bars_synth_onset100.pdf`, `_onset150.pdf` |
| 4, S5  | `TARGET=onset50 Rscript src/plotting/plot_rel_bars_real.R` (S5: `TARGET=onset100`) | `results/02-real/figures/rel_bars_real_onset50.pdf`, `_onset100.pdf` |
| 5      | `export_fan_data` → `Rscript src/plotting/plot_fan_forecast.R` | `results/02-real/figures/fan_real_3states.pdf` |
| S2     | `plot_synthetic_truths` | `results/01-synth/figures/synthetic_truths_weekly.png` |
| S3     | `plot_reported_incidence` | `results/02-real/figures/reported_incidence_weekly.png` |
| S6     | `export_flight_scaling` → `Rscript src/plotting/plot_flight_scaling.R` | `results/00-network/figures/flight_scaling.pdf` |
| S7, S8 | as Figure 4 with `NASEIR_EXPERIMENT=03-real-flight-scaled` | `results/03-real-flight-scaled/figures/rel_bars_real_onset50.pdf`, `_onset100.pdf` |

Each script also writes a PNG next to its PDF. The R scripts read the CSVs in
`results/<experiment>/csv/`, which are included. Regenerating those CSVs needs the
model output of the experiment: the `csv` stage of `run_pipeline` for Figures 4,
S5, S7 and S8, and `score_realisations` → `make_realisation_bars.py` for Figures
3 and S4. Figure 5 reads the forecasts through `export_fan_data`.
`make_realisation_bars.py` checks that realisation 1, scored by
`score_realisations`, reproduces the pipeline's own
`results/01-synth/r1/csv/rel_bars_synth.csv`.

### Figure files

TIFF files formatted for journal submission (RGB, 300 dpi, at most 2250 px wide,
LZW compression) are made from the files above and saved next to them:

```bash
bash src/plotting/make_tiff_figures.sh
```

The source file of each figure, viewable on GitHub:

- [Figure 1](results/00-network/figures/plot_NAR_5070_legend.pdf): commuting and air passenger travel networks
- [Figure 2](results/00-network/figures/Matrix-air-flow-tri2.pdf): annual air passenger travel matrix
- [Figure 3](results/01-synth/figures/rel_bars_synth_onset100.pdf): relative forecast skill, synthetic truths
- [Figure 4](results/02-real/figures/rel_bars_real_onset50.pdf): relative forecast skill, retrospective COVID-19 forecasts
- [Figure 5](results/02-real/figures/fan_real_3states.pdf): forecast trajectories for Ontario, California and Estado de Mexico
- [S1 Fig](results/00-network/figures/GravitiyModel_loglog.pdf): gravity model fit
- [S2 Fig](results/01-synth/figures/synthetic_truths_weekly.png): synthetic outbreaks
- [S3 Fig](results/02-real/figures/reported_incidence_weekly.png): reported weekly incidence
- [S4 Fig](results/01-synth/figures/rel_bars_synth_onset150.pdf): as Figure 3, onset threshold of 150 cases per 100,000
- [S5 Fig](results/02-real/figures/rel_bars_real_onset100.pdf): as Figure 4, onset threshold of 100 cases per 100,000
- [S6 Fig](results/00-network/figures/flight_scaling.pdf): daily multiplier applied to the air passenger travel matrix
- [S7 Fig](results/03-real-flight-scaled/figures/rel_bars_real_onset50.pdf): as Figure 4, air travel scaled by the observed decline
- [S8 Fig](results/03-real-flight-scaled/figures/rel_bars_real_onset100.pdf): as S5 Fig, air travel scaled by the observed decline

## Citation

If you use this code or data, please cite the article above. The "Cite this
repository" button on GitHub gives the reference in APA and BibTeX
(from `CITATION.cff`).

## License

Code: MIT ([`LICENSE`](LICENSE)). Figures and derived data: CC BY 4.0
([`LICENSE-DATA.md`](LICENSE-DATA.md)). Third-party input data remain under their
own terms; see [`data/README.md`](data/README.md).
