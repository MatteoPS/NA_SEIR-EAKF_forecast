function run_pipeline(varargin)
%RUN_PIPELINE  Main entry point: run the SEIR-EAKF model and build every output.
%
%   run_pipeline('Experiment', '02-real')                 % all runs, 4 workers
%   run_pipeline('Experiment', '01-synth')                % all four realisations
%   run_pipeline(..., 'Realisation', 2)       % one realisation only
%   run_pipeline(..., 'Runs', 1:10)           % a subset of run ids
%   run_pipeline(..., 'Workers', 8)           % parallel pool size
%   run_pipeline(..., 'Stages', ["metrics" "group" "csv"])   % skip the model runs
%
% Experiments, their run ids, ensemble size, realisations and seeds are declared
% in config/experiments.csv; run ids in config/Runs-description.xlsx (synthetic
% 1-140, real incidence 601-604).
%
% Runs are reproducible: each realisation fixes the seed of every run (either
% the run id or one shared value, see experiments.csv), so the same call always
% produces the same output regardless of worker scheduling.
%
% Stages, in order, for each realisation:
%   "model"    model_forecast_run             -> results/<experiment>/[r<k>/]model_runs/
%   "metrics"  make_forecast_metrics[_real]   -> .../forecasts/
%   "group"    make_forecast_group[_real]     -> .../forecast_groups/
%   "csv"      make_csv_synth / make_csv_real -> .../csv/
%
% The figures are produced separately; see README.md.

%% ---- options ------------------------------------------------------------
opts = inputParser;
addParameter(opts, 'Experiment', '');
addParameter(opts, 'Realisation', []);
addParameter(opts, 'Runs', []);
addParameter(opts, 'Workers',  4);
addParameter(opts, 'Stages',   ["model" "metrics" "group" "csv"]);
parse(opts, varargin{:});

experiment = char(opts.Results.Experiment);
if isempty(experiment)
    E = read_experiments(setup_paths());
    error('run_pipeline:experiment', ...
        ['Experiment is required, e.g.\n' ...
         '  run_pipeline(''Experiment'', ''02-real'')\n\n' ...
         'Declared experiments:\n  %s'], strjoin(cellstr(E.id), sprintf('\n  ')));
end
row = read_experiments(setup_paths(), experiment);
if row.kind == "inputs"
    error('run_pipeline:inputs', '%s has no model runs; see README.md for its figures.', experiment);
end

realisations = opts.Results.Realisation;
if isempty(realisations), realisations = 1:row.realisations; end
run_ids = opts.Results.Runs;
if isempty(run_ids), run_ids = eval(char(row.run_ids)); end
workers = opts.Results.Workers;
stages  = string(opts.Results.Stages);
num_ens = row.num_ens;
is_real = row.kind == "real";

for k = realisations
    if row.realisations > 1
        spec = sprintf('%s/r%d', experiment, k);
    else
        spec = experiment;
    end
    paths = setup_paths(spec);
    fprintf('\n##### %s  (seed rule: %s, prefix: %s) #####\n', ...
        spec, paths.seed_rule, paths.run_prefix);

    %% ---- stage 1: model runs + forecasts --------------------------------
    if ismember("model", stages)
        runs_description = read_runs_table(paths);
        nickname = cell(numel(run_ids), 1);
        for j = 1:numel(run_ids)
            nickname{j} = runs_description.nickname{find_run_row(runs_description, run_ids(j))};
        end
        if strcmp(paths.seed_rule, 'run_id')
            seeds = run_ids;
        else
            seeds = repmat(str2double(paths.seed_rule), size(run_ids));
        end
        prefix = paths.run_prefix;
        assert_write_inside_repo(paths.model_runs);

        fprintf('\n=== Stage 1/4: model runs (%d runs, %d workers, num_ens=%d) ===\n', ...
            numel(run_ids), workers, num_ens);
        start_time = datetime('now');

        % a pool left over from an earlier call keeps its own size
        pool = gcp('nocreate');
        if ~isempty(pool) && pool.NumWorkers ~= workers
            delete(pool);
            pool = [];
        end
        if isempty(pool), parpool(workers); end

        runtime = cell(1, numel(run_ids));
        parfor (j = 1:numel(run_ids), workers)
            loop_start = datetime('now');
            model_forecast_run(spec, run_ids(j), prefix, seeds(j), num_ens);
            runtime{j} = format_duration(seconds(datetime('now') - loop_start));
            fprintf('\nCompleted run %d: %s in (%s)\n', run_ids(j), nickname{j}, runtime{j});
        end

        disp(table(run_ids(:), nickname, runtime(:), ...
            'VariableNames', {'RunID', 'nickname', 'runtime'}));
        fprintf('\nTotal model runtime: %s\n', ...
            format_duration(seconds(datetime('now') - start_time)));
    end

    %% ---- stage 2: forecast metrics, one file per run --------------------
    if ismember("metrics", stages)
        fprintf('\n=== Stage 2/4: forecast metrics ===\n');
        if is_real, make_forecast_metrics_real(spec); else, make_forecast_metrics(spec); end
    end

    %% ---- stage 3: aggregate metrics into groups -------------------------
    if ismember("group", stages)
        fprintf('\n=== Stage 3/4: grouping forecast metrics ===\n');
        if is_real, make_forecast_group_real(spec); else, make_forecast_group(spec); end
    end

    %% ---- stage 4: analysis-ready CSVs -----------------------------------
    if ismember("csv", stages)
        fprintf('\n=== Stage 4/4: exporting CSVs ===\n');
        if is_real, make_csv_real(spec); else, make_csv_synth(spec); end
    end

    fprintf('\nDone. Outputs are under %s\n', paths.experiment_dir);
end
end

%% -------------------------------------------------------------------------
function str = format_duration(total_seconds)
h = floor(total_seconds / 3600);
m = floor(mod(total_seconds, 3600) / 60);
s = mod(total_seconds, 60);
str = sprintf('%dh %dm %.3fs', h, m, s);
end
