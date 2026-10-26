function export_fan_data(experiment)
%EXPORT_FAN_DATA  Export forecast-ensemble spread + observed incidence to CSV.
%
%   export_fan_data()            % '02-real'
%   export_fan_data(experiment)
%
% Input for src/plotting/plot_fan_forecast.R (Figure 5). For the four
% real-incidence runs and a handful of selected locations it collapses the
% 150-member forecast ensemble to mean + quantiles of WEEKLY NEW CASES PER
% 100,000, for every forecast start week, and writes
%
%   results/<experiment>/csv/fan_forecast_real.csv   one row per run x forecast start week x location x week
%   results/<experiment>/csv/fan_truth_real.csv      one row per location x week, reported incidence
%
% Units follow src/forecast/make_forecast_metrics.m exactly:
%   week      = 1:floor(num_times/7)
%   start_day = (week-1)*7+1 ;  end_day = week*7
%   value     = sum(dailyIr(:, start_day:end_day, :), 2) ./ population * 100000
% i.e. weekly NEW cases per 100k. Not daily, not cumulative.
%
% Reads the per-run *_fore_real_stats.mat files written by the "metrics" stage
% of run_pipeline.
%
% See also PLOT_FAN_FORECAST (R), MAKE_FORECAST_METRICS_REAL.

if nargin < 1 || isempty(experiment), experiment = '02-real'; end
paths = setup_paths(experiment);

%% ─────────────────────── CONFIG ────────────────────────────────────────────

P.forecasts_dir = paths.forecasts;
P.run_prefix    = paths.run_prefix;
P.out_dir       = paths.csv;

% Locations: row index into statecodes / population (see data/statecodes.csv).
% Export a superset; pick the ones to plot with STATES in plot_fan_forecast.R.
P.loc_rows = [84, 10, 66, 22, 55];
% Texas, California, Ontario, Estado de Mexico, New York

% Real runs: matched as  <prefix>*_<name>_fore_real_stats.mat
P.real_runs = {'601_real_nf_n_pois', '602_real_f_n_pois', ...
               '603_real_nf_p_pois', '604_real_f_p_pois'};

% --- how much of each forecast to keep -------------------------------------
P.quantiles          = [0.05 0.25 0.50 0.75 0.95];  % -> columns q05 q25 q50 q75 q95
P.weeks_before_start = 1;    % observed weeks kept before the forecast start,
                             % so the fan visually attaches to the truth line
P.max_horizon_weeks  = Inf;  % weeks of forecast kept after the start week
P.forecast_weeks     = [];   % [] = every forecast start week; or e.g. [8 16 24]

%% ─────────────────────── END CONFIG ────────────────────────────────────────

population = load_one(paths.population, 'population');
statecodes = load_one(paths.statecodes, 'statecodes');

locs = build_loc_table(statecodes, population, P.loc_rows);
fprintf('Locations:\n');
for i = 1:height(locs)
    fprintf('  row %2d  %-20s %s  pop=%.0f\n', ...
        locs.loc_row(i), locs.loc_name(i), locs.country(i), locs.population(i));
end

qnames = arrayfun(@(p) sprintf('q%02d', round(p*100)), P.quantiles, 'UniformOutput', false);

real_stats = load_one(paths.real_stats, 'real_stats');

% Calendar date of absolute week 1, from the slice bookkeeping
week1_date = real_stats.slice_start_dates(1) - days(7*(real_stats.slice_start_week(1)-1));
fprintf('Week 1 starts %s\n', string(week1_date, 'dd-MMM-yyyy'));

% --- observed trajectory ---------------------------------------------------
t = long_truth(real_stats.cases_100k_week, locs, week1_date);
t.dataset  = repmat("real",  height(t), 1);
t.truth_id = repmat("tr00",  height(t), 1);
t.nick     = repmat("real",  height(t), 1);
t.strain   = repmat("",      height(t), 1);
t.beta     = nan(height(t), 1);
t.seed_loc = repmat("",      height(t), 1);
t = movevars(t, {'dataset','truth_id','nick','strain','beta','seed_loc'}, 'Before', 1);

out = fullfile(P.out_dir, 'fan_truth_real.csv');
writetable(t, out);
fprintf('wrote %s  (%d rows)\n', out, height(t));

% --- forecast ensembles ----------------------------------------------------
fore_tbl = table();
for r = 1:numel(P.real_runs)
    pat = sprintf('%s*%s_fore_real_stats.mat', P.run_prefix, P.real_runs{r});
    f = find_one(fullfile(P.forecasts_dir, pat), P.real_runs{r});
    fore_tbl = [fore_tbl; one_run(f, locs, population, P, qnames, 'real', week1_date)]; %#ok<AGROW>
end

out = fullfile(P.out_dir, 'fan_forecast_real.csv');
writetable(fore_tbl, out);
fprintf('wrote %s  (%d rows)\n', out, height(fore_tbl));

fprintf('\nDone.\n');
end

%% ─────────────────────── HELPERS ───────────────────────────────────────────

function v = load_one(file, name)
if ~isfile(file), error('Missing input file: %s', file); end
S = load(file, name);
v = S.(name);
end

function locs = build_loc_table(statecodes, population, rows)
rows = rows(:);
locs = table(rows, 'VariableNames', {'loc_row'});
locs.loc_name   = string(statecodes.Var2(rows));
locs.country    = string(statecodes.Var3(rows));
locs.population = population(rows);
end

function t = long_truth(cases_100k_week, locs, week1_date)
% cases_100k_week : [num_loc_all x num_weeks]  ->  long table for the chosen rows
sub    = cases_100k_week(locs.loc_row, :);
nloc   = size(sub, 1);
nweeks = size(sub, 2);

week = repmat(1:nweeks, nloc, 1);
li   = repmat((1:nloc)', 1, nweeks);

t = table();
t.loc_row    = locs.loc_row(li(:));
t.loc_name   = locs.loc_name(li(:));
t.country    = locs.country(li(:));
t.week       = week(:);
t.week_date  = week_dates(week(:), week1_date);
t.truth_100k = sub(:);
end

function d = week_dates(week, week1_date)
% ISO 8601 so R's as.Date() parses it without a format string or a locale.
if isnat(week1_date)
    d = NaT(numel(week), 1);
else
    d = week1_date + days(7*(week - 1));
end
d.Format = 'yyyy-MM-dd';
end

function tbl = one_run(file, locs, population, P, qnames, dataset, week1_date)
%ONE_RUN  Ensemble summary for every forecast start week of one run file.

fprintf('loading %s\n', file);
tic;
S  = load(file, 'forecast_struct');
fs = S.forecast_struct;
clear S
fprintf('  %d forecast start weeks, loaded in %.1f s\n', numel(fs), toc);

meta = parse_nickname(char(fs(1).nickname));

nloc = height(locs);
nq   = numel(P.quantiles);
rows = locs.loc_row;

chunks = cell(numel(fs), 1);
for t = 1:numel(fs)
    fw = double(fs(t).forecast_week_abs);
    if ~isempty(P.forecast_weeks) && ~ismember(fw, P.forecast_weeks), continue; end

    W = weekly_100k(fs(t), rows, population);   % [nloc x nweeks x nens]
    nweeks = size(W, 2);

    w_lo = max(1,      fw - P.weeks_before_start);
    w_hi = min(nweeks, fw + P.max_horizon_weeks - 1);
    keep = w_lo:w_hi;
    if isempty(keep), continue; end

    Wk = W(:, keep, :);
    mu = mean(Wk, 3);                       % [nloc x nk]
    qv = quantile(Wk, P.quantiles, 3);      % [nloc x nk x nq]
    nk = numel(keep);

    week = repmat(keep,        nloc, 1);
    li   = repmat((1:nloc)',   1,    nk);

    c = table();
    c.loc_row       = locs.loc_row(li(:));
    c.loc_name      = locs.loc_name(li(:));
    c.country       = locs.country(li(:));
    c.forecast_week = repmat(fw, nloc*nk, 1);
    c.week          = week(:);
    c.horizon       = week(:) - fw + 1;      % 1 = first forecast week, <=0 = observed
    c.is_forecast   = double(week(:) >= fw);
    c.week_date     = week_dates(week(:), week1_date);
    c.mean          = mu(:);
    for k = 1:nq
        c.(qnames{k}) = reshape(qv(:, :, k), [], 1);
    end
    chunks{t} = c;
end

tbl = vertcat(chunks{:});
if isempty(tbl), return; end

n = height(tbl);
tbl.dataset   = repmat(string(dataset),      n, 1);
tbl.run_num   = repmat(string(meta.num),     n, 1);
tbl.nickname  = repmat(string(meta.nickname),n, 1);
tbl.truth_id  = repmat(string(fs(1).truth_id), n, 1);
tbl.strain    = repmat(string(meta.strain),  n, 1);
tbl.beta      = repmat(meta.beta,            n, 1);
tbl.seed_loc  = repmat(string(meta.seed),    n, 1);
tbl.flights   = repmat(string(meta.flights), n, 1);
tbl.commuting = repmat(string(meta.comm),    n, 1);
tbl.stoch     = repmat(string(meta.stoch),   n, 1);

tbl = movevars(tbl, {'dataset','run_num','nickname','truth_id','strain','beta', ...
                     'seed_loc','flights','commuting','stoch'}, 'Before', 1);
end

function W = weekly_100k(fst, rows, population)
%WEEKLY_100K  [nloc x nweeks x nens] of weekly new cases per 100k.
% Uses the precomputed dailyIr_100K_week when present, otherwise rebuilds it
% from dailyIr with the exact transform of make_forecast_metrics.m.
if isfield(fst, 'dailyIr_100K_week') && ~isempty(fst.dailyIr_100K_week)
    W = double(fst.dailyIr_100K_week(rows, :, :));
    return
end
% Fallback, only reachable on a forecast_struct that never went through
% make_forecast_metrics; forecasts files do not carry raw dailyIr.
if ~isfield(fst, 'dailyIr')
    error('export_fan_data:noWeekly', ...
        ['forecast_struct has neither dailyIr_100K_week nor dailyIr. This ' ...
         'file has not been through make_forecast_metrics - run the ' ...
         '"metrics" stage before exporting fan data.']);
end
d      = double(fst.dailyIr(rows, :, :));
nweeks = floor(size(d, 2) / 7);
W      = zeros(numel(rows), nweeks, size(d, 3));
pop    = population(rows);
for week = 1:nweeks
    start_day = (week - 1)*7 + 1;
    end_day   = week*7;
    W(:, week, :) = sum(d(:, start_day:end_day, :), 2) ./ pop * 100000;
end
end

function m = parse_nickname(nickname)
%PARSE_NICKNAME  e.g. 001_synth_tr01_ls_NY_f_n_pois  /  601_real_nf_n_pois
m = struct('nickname', nickname, 'num', '', 'strain', '', 'beta', NaN, ...
           'seed', '', 'flights', '', 'comm', '', 'stoch', '');

beta_of = containers.Map({'ls','lo','me','hi','hs'}, {0.8, 1, 2, 3, 4});

tok = regexp(nickname, ['^(?<num>\d+)_synth_tr\d+_(?<strain>[a-z]{2})_(?<seed>[A-Z]{2})_' ...
                        '(?<flights>n?f)_(?<comm>[np])_(?<stoch>pois|det)$'], 'names');
if ~isempty(tok)
    m.num = tok.num; m.strain = tok.strain; m.seed = tok.seed;
    m.flights = tok.flights; m.comm = tok.comm; m.stoch = tok.stoch;
    if isKey(beta_of, tok.strain), m.beta = beta_of(tok.strain); end
    return
end

tok = regexp(nickname, ['^(?<num>\d+)_real_(?<flights>n?f)_(?<comm>[np])_' ...
                        '(?<stoch>pois|det)$'], 'names');
if ~isempty(tok)
    m.num = tok.num; m.flights = tok.flights; m.comm = tok.comm; m.stoch = tok.stoch;
    return
end

warning('Could not parse nickname "%s"', nickname);
end
