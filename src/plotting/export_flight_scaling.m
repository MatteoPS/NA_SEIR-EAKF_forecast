function export_flight_scaling(experiment)
%EXPORT_FLIGHT_SCALING  Write the daily air-travel multipliers out for plotting.
%
%   export_flight_scaling()
%   export_flight_scaling(experiment)
%
% Evaluates FLIGHT_COVID_SCALING for every profile over the real-incidence
% window (20 January 2020 - 31 March 2021) and writes one long-format table to
% results/<experiment>/csv/flight_scaling.csv, with columns
%
%   date, variant, label, s
%
% The multipliers are model inputs rather than the output of any run, so they
% default to the 00-network subtree alongside the other input figures.
%
% Draw the figure with src/plotting/plot_flight_scaling.R.
%
% See also FLIGHT_COVID_SCALING, PLOT_FLIGHT_SCALING.

if nargin < 1 || isempty(experiment)
    experiment = '00-network';
end
paths = setup_paths(experiment);

num_times = 437;   % 20 Jan 2020 - 31 Mar 2021, the real-incidence window
variants  = ["none" "composite" "domestic" "international" "constant" "linear"];
labels    = ["Uncorrected" "Composite" "Domestic" "International" "Constant" "Linear"];

dates = datetime(2020,1,20) + caldays(0:num_times-1);
date_str = string(dates, 'yyyy-MM-dd');

parts = cell(numel(variants), 1);
for v = 1:numel(variants)
    s = flight_covid_scaling(num_times, variants(v));
    parts{v} = table(date_str(:), ...
                     repmat(variants(v), num_times, 1), ...
                     repmat(labels(v),   num_times, 1), ...
                     s(:), ...
                     'VariableNames', {'date','variant','label','s'});
    fprintf('  %-14s day 1 %.3f  mean %.3f  min %.3f\n', ...
        variants(v), s(1), mean(s), min(s));
end

T = vertcat(parts{:});
out_csv = fullfile(paths.csv, 'flight_scaling.csv');
writetable(T, out_csv);
fprintf('Wrote %s (%d rows)\n', out_csv, height(T));
end
