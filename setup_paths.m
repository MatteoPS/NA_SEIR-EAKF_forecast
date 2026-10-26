function paths = setup_paths(experiment)
%SETUP_PATHS  Put the project on the MATLAB path and return every project path.
%
%   paths = setup_paths()                 % inputs only - data/, config/
%   paths = setup_paths('02-real')        % also results/02-real/
%   paths = setup_paths('01-synth/r2')    % one realisation of a multi-realisation experiment
%   paths = setup_paths('01-synth')       % experiment-level csv/ and figures/ only
%
% Every script in this project starts with this call. It does two things:
%
%   1. Adds src/ (and all its subfolders) to the MATLAB search path, so the
%      model, forecast and plotting functions can be called from anywhere.
%   2. Returns a struct of ABSOLUTE paths to every input file and output
%      folder, resolved relative to this file's own location, so scripts work
%      from any current folder.
%
% Results are organised by experiment, as declared in config/experiments.csv
% (see READ_EXPERIMENTS). An experiment with several stochastic realisations
% keeps each one in its own subfolder, results/<experiment>/r<k>/, and is
% addressed as '<experiment>/r<k>'. The realisation fixes the random seed rule
% and the filename prefix of its runs (paths.seed_rule, paths.run_prefix).
%
% Output folders under results/ are created on demand.
%
% See also RUN_PIPELINE, READ_EXPERIMENTS, FIND_ONE, ASSERT_WRITE_INSIDE_REPO.

root = fileparts(mfilename('fullpath'));

%% ---- MATLAB search path -------------------------------------------------
addpath(root);
addpath(genpath(fullfile(root, 'src')));

%% ---- folders ------------------------------------------------------------
paths           = struct();
paths.root      = root;
paths.config    = fullfile(root, 'config');
paths.data      = fullfile(root, 'data');
paths.results   = fullfile(root, 'results');

paths.truths          = fullfile(paths.data, 'truths');
paths.raw             = fullfile(paths.data, 'raw');
paths.gis             = fullfile(paths.data, 'gis');
paths.air_travel      = fullfile(paths.data, 'air_travel');

%% ---- configuration tables (config/) -------------------------------------
paths.runs_description   = fullfile(paths.config, 'Runs-description.xlsx');
paths.truths_description = fullfile(paths.config, 'Truths-description.xlsx');
paths.groups_description = fullfile(paths.config, 'Groups-description-pois.xlsx');

%% ---- model input data (data/) -------------------------------------------
paths.population        = fullfile(paths.data, 'population.mat');
paths.statecodes        = fullfile(paths.data, 'statecodes.mat');
paths.statecodes_csv    = fullfile(paths.data, 'statecodes.csv');
paths.parafit_vars      = fullfile(paths.data, 'parafit_vars.mat');

paths.commutedata       = fullfile(paths.data, 'mobility', 'commutedata.mat');
paths.commutedata_zeros = fullfile(paths.data, 'mobility', 'commutedata_ZEROS.mat');
paths.flightsflow       = fullfile(paths.data, 'mobility', 'flightsflow.mat');

paths.incidence_real    = fullfile(paths.data, 'incidence', 'dailyincidence_real.csv');

% truth summaries (produced by src/truths/)
paths.truth_struct      = fullfile(paths.truths, 'all_truths_struct.mat');
paths.truth_stats       = fullfile(paths.truths, 'all_truths_stats.mat');
paths.real_stats        = fullfile(paths.truths, 'real_stats.mat');

% raw matrices used to rebuild the mobility structures (src/preprocessing/)
paths.raw_commuting_matrix = fullfile(paths.raw, 'final_commuting_matrix_Oct2023.csv');
paths.raw_air_flow_matrix  = fullfile(paths.raw, 'Matrix-air-flow-sep04.csv');

%% ---- experiment-scoped output -------------------------------------------
% Without an experiment the results fields are absent, so a script that needs
% them fails on the missing field rather than writing somewhere arbitrary.
if nargin < 1 || isempty(experiment)
    paths.experiment = '';
    return
end

spec  = char(experiment);
parts = strsplit(spec, '/');
exp_id = parts{1};
row = read_experiments(paths, exp_id);

paths.experiment      = spec;
paths.experiment_id   = exp_id;
paths.experiment_root = fullfile(paths.results, exp_id);
paths.figures         = fullfile(paths.experiment_root, 'figures');
seed_rules = strtrim(strsplit(char(row.seeds), ';'));
prefixes   = strtrim(strsplit(char(row.prefixes), ';'));

if row.kind == "inputs"
    % no model runs: figures and csv only
    paths.csv = fullfile(paths.experiment_root, 'csv');
    ensure_dirs({paths.csv, paths.figures});
    return
end

if numel(parts) > 1
    k = sscanf(parts{2}, 'r%d');
    if isempty(k) || k < 1 || k > row.realisations
        error('setup_paths:realisation', ...
            '"%s": %s has realisations r1..r%d.', spec, exp_id, row.realisations);
    end
    paths.realisation    = k;
    paths.experiment_dir = fullfile(paths.experiment_root, sprintf('r%d', k));
elseif row.realisations > 1
    % experiment level: combined outputs across realisations only
    paths.realisation = [];
    paths.csv = fullfile(paths.experiment_root, 'csv');
    ensure_dirs({paths.csv, paths.figures});
    return
else
    paths.realisation    = 1;
    paths.experiment_dir = paths.experiment_root;
end

paths.seed_rule       = seed_rules{paths.realisation};
paths.run_prefix      = prefixes{paths.realisation};

paths.model_runs      = fullfile(paths.experiment_dir, 'model_runs');
paths.forecasts       = fullfile(paths.experiment_dir, 'forecasts');
paths.forecast_groups = fullfile(paths.experiment_dir, 'forecast_groups');
paths.csv             = fullfile(paths.experiment_dir, 'csv');

paths.synth_group_file = fullfile(paths.forecast_groups, 'all_synth_forecast_metrics-pois.mat');
paths.real_group_file  = fullfile(paths.forecast_groups, 'all_real_forecast_metrics.mat');
paths.csv_synth        = fullfile(paths.csv, 'rel_bars_synth.csv');
paths.csv_real         = fullfile(paths.csv, 'rel_bars_real.csv');

ensure_dirs({paths.model_runs, paths.forecasts, paths.forecast_groups, ...
             paths.csv, paths.figures});
end

%% -------------------------------------------------------------------------
function ensure_dirs(dirs)
for k = 1:numel(dirs)
    if ~isfolder(dirs{k})
        % [~,~] swallows the "already exists" warning if two parallel
        % workers race to create the same folder
        [~, ~] = mkdir(dirs{k});
    end
end
end
