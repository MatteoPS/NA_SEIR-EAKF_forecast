function score_realisations(experiment, realisations)
%SCORE_REALISATIONS  Onset skill of every synthetic run in every realisation.
%
%   score_realisations()                      % '01-synth', all realisations
%   score_realisations('01-synth', [1 2])     % a subset
%
% Scores each run file in results/<experiment>/r<k>/model_runs/ straight from
% its forecast ensembles, for both synthetic onset thresholds (100 and 150 per
% 100,000), and writes one row per run x target x lead bin to
%
%   results/<experiment>/csv/onset_skill.csv
%
% with columns file, realisation, truth, config, target, bin, n, sum_mae,
% sum_wis, sum_cens, sum_members. This is the input to make_realisation_bars.py
% (Figure 3, Figure S4).
%
% The arithmetic reproduces the pipeline: onset from weekly incidence per 100k
% as in make_forecast_metrics, members that never reach onset right-censored at
% the first week past the series, lead bins -8..0 against each location's own
% truth onset as in make_forecast_group.

if nargin < 1 || isempty(experiment), experiment = '01-synth'; end
paths = setup_paths(experiment);
row = read_experiments(paths, experiment);
if nargin < 2 || isempty(realisations), realisations = 1:row.realisations; end

population  = load_var(paths.population,  'population');
truth_stats = load_var(paths.truth_stats, 'truth_stats');

out_csv = fullfile(paths.csv, 'onset_skill.csv');
assert_write_inside_repo(out_csv);

bins = -8:0;
targets    = {'onset100','onset150'};
thresholds = [100 150];

fid = fopen(out_csv,'w');
fprintf(fid,'file,realisation,truth,config,target,bin,n,sum_mae,sum_wis,sum_cens,sum_members\n');

for rk = realisations
    rp = setup_paths(sprintf('%s/r%d', experiment, rk));
    files = dir(fullfile(rp.model_runs, [rp.run_prefix '_*_synth_*.mat']));
    % forecast-ensemble companions are not run files
    files = files(~endsWith({files.name}, '_ens.mat'));
    if isempty(files)
        error('score_realisations:noFiles', 'no run files in %s', rp.model_runs);
    end
    fprintf('\n=== realisation %d: %d runs in %s ===\n', rk, numel(files), rp.model_runs);

    for fi = 1:numel(files)
        fpath = fullfile(files(fi).folder, files(fi).name);
        fprintf('[%d/%d] %s\n', fi, numel(files), files(fi).name); tic;
        S = load(fpath, 'forecast_struct', 'truth_id', 'nickname');
        fs = S.forecast_struct;
        ens_mf = open_forecast_ens(fpath);

        % configuration from the filename: flights f/nf x commuting n(etwork)/p(atch)
        nm = files(fi).name;
        if     contains(nm, '_nf_n_'), cfg = 'nf_n';
        elseif contains(nm, '_f_n_'),  cfg = 'f_n';
        elseif contains(nm, '_nf_p_'), cfg = 'nf_p';
        elseif contains(nm, '_f_p_'),  cfg = 'f_p';
        else,  error('score_realisations:config', 'unrecognised configuration: %s', nm);
        end

        tc = truth_stats(strcmp({truth_stats.id}, S.truth_id));
        onsets = {tc.onset100, tc.onset150};
        nloc = numel(onsets{1});

        n    = zeros(numel(bins), numel(targets));
        smae = zeros(size(n));
        swis = zeros(size(n));
        scen = zeros(size(n));
        smem = zeros(size(n));

        for t = 1:numel(fs)
            fwa = fs(t).week_counter + 1;                    % as make_forecast_metrics
            d = read_forecast_ens(fs, t, ens_mf);
            nweeks = floor(size(d,2)/7);
            wk = zeros(nloc, nweeks, size(d,3), 'single');
            for w = 1:nweeks
                wk(:,w,:) = single(sum(d(:,(w-1)*7+1:w*7,:),2) ./ population * 100000);
            end
            L = nweeks;
            for ti = 1:numel(targets)
                hit = wk >= thresholds(ti);
                [~, ons] = max(hit, [], 2);
                ons = double(squeeze(ons));
                never = squeeze(~any(hit, 2));
                truth_onset = onsets{ti};

                for loc = 1:nloc
                    tv = truth_onset(loc);
                    if isnan(tv), continue; end
                    bi = find(bins == (fwa - tv), 1);
                    if isempty(bi), continue; end
                    e = ons(loc,:); c = logical(never(loc,:));
                    scen(bi,ti) = scen(bi,ti) + sum(c);
                    smem(bi,ti) = smem(bi,ti) + numel(c);
                    e(c) = L+1;                              % right-censored
                    m = calculate_forecast_metrics(e, tv);
                    if ~isnan(m.mae)
                        n(bi,ti)    = n(bi,ti) + 1;
                        smae(bi,ti) = smae(bi,ti) + m.mae;
                        swis(bi,ti) = swis(bi,ti) + m.wis;
                    end
                end
            end
        end
        clear fs S;

        for ti = 1:numel(targets)
            for bi = 1:numel(bins)
                fprintf(fid,'%s,%d,%s,%s,%s,%d,%d,%.8f,%.8f,%d,%d\n', ...
                    files(fi).name, rk, tc.id, cfg, targets{ti}, ...
                    bins(bi), n(bi,ti), smae(bi,ti), swis(bi,ti), ...
                    scen(bi,ti), smem(bi,ti));
            end
        end
        fprintf('   %.1f s\n', toc);
    end
end
fclose(fid);
fprintf('Wrote %s\n', out_csv);
end
