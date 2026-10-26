function plot_synthetic_truths()
%PLOT_SYNTHETIC_TRUTHS  Figure S2: weekly cases per 100,000 of the 35 synthetic truths.
%
%   plot_synthetic_truths()
%
% One line per location (96) per synthetic truth (35), coloured by the
% transmission rate of the truth. Reads data/truths/truth_tr01..tr35 and writes
% results/01-synth/figures/synthetic_truths_weekly.png.
%
% See also MAKE_TRUTH.

paths = setup_paths('01-synth');
population = load_var(paths.population, 'population');

base_colors = [
    144, 103, 167; % \beta = 0.8
    114, 147, 203; % \beta = 1
    132, 186,  91; % \beta = 2
    237, 177,  32; % \beta = 3
    211,  94,  96  % \beta = 4
] / 255;
color_map = repelem(base_colors, 7, 1);   % tr01-07 beta 0.8, tr08-14 beta 1, ...
alpha_val = 0.12;   % line transparency
thickness = 0.1;    % line width

files = dir(fullfile(paths.truths, 'truth_tr*.mat'));
files = sort({files.name});
if numel(files) ~= 35
    error('plot_synthetic_truths:files', 'expected 35 truth files, found %d', numel(files));
end

fig = figure('Visible', 'off');
hold on
for t = 1:numel(files)
    daily_all = load_var(fullfile(paths.truths, files{t}), 'truth_dailyIr_post_rec');
    for l = 1:96
        daily = daily_all(l, :);
        num_weeks = floor(length(daily) / 7);
        weekly = zeros(1, num_weeks);
        for week = 1:num_weeks
            weekly(week) = sum(daily((week-1)*7+1 : week*7)) / population(l) * 100000;
        end
        plot(1:num_weeks, weekly, 'Color', [color_map(t, :), alpha_val], ...
            'LineWidth', thickness);
    end
end

% invisible solid lines for a readable legend
h = zeros(5, 1);
for i = 1:5
    h(i) = plot(NaN, NaN, 'Color', base_colors(i, :), 'LineWidth', 3);
end

title("Synthetic truth weekly cases per 100,000", 'FontWeight', 'bold');
xlabel("Weeks", 'FontWeight', 'bold');
legend(h, {'\beta = 0.8', '\beta = 1', '\beta = 2', '\beta = 3', '\beta = 4'}, ...
    'Interpreter', 'tex', 'Location', 'northeast');
legend('boxoff');

fig.Position(3:4) = [800, 450];
out = fullfile(paths.figures, 'synthetic_truths_weekly.png');
exportgraphics(fig, out, 'Resolution', 500);
close(fig);
fprintf('Saved %s\n', out);
end
