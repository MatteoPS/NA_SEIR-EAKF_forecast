function plot_reported_incidence()
%PLOT_REPORTED_INCIDENCE  Figure S3: reported weekly incidence per 100,000.
%
%   plot_reported_incidence()
%
% Total over the 96 locations of the weekly reported cases per 100,000, 20
% January 2020 - 31 March 2021, with the dates delimiting the epidemic waves.
% Reads data/incidence/dailyincidence_real.csv and writes
% results/02-real/figures/reported_incidence_weekly.png.

paths = setup_paths('02-real');
population = load_var(paths.population, 'population');
dailyincidence_real = readmatrix(paths.incidence_real);

orange = [226 149 29]/255;

startday = '20-Jan-2020';
endday   = '31-Mar-2021';
dailyincidence_real = dailyincidence_real(:, 1:length(datetime(startday):datetime(endday)));
estdays = {'06-Jun-2020', '07-Sep-2020', '15-Mar-2021'};
estlabels = ["6 June 2020", "7 September 2020", "15 March 2021"];

num_times = size(dailyincidence_real, 2);

% weekly cases per 100,000 per location
num_weeks = floor(num_times / 7);
weekly_100K = zeros(size(dailyincidence_real, 1), num_weeks);
for week = 1:num_weeks
    start_day = (week - 1) * 7 + 1;
    end_day   = week * 7;
    weekly_100K(:, week) = sum(dailyincidence_real(:, start_day:end_day), 2) ./ population * 100000;
end

% date of the start of each week, and the week each wave date falls in
week_dates = datetime(startday) + days(0:7:(num_weeks-1)*7);
estday_weeks = zeros(1, numel(estdays));
for k = 1:numel(estdays)
    estday_weeks(k) = floor(days(datetime(estdays{k}) - datetime(startday)) / 7) + 1;
end
estday_week_dates = week_dates(estday_weeks);

fig = figure('Visible', 'off');
hold on
plot(week_dates, sum(weekly_100K, 1), 'LineWidth', 3, 'Color', orange);
for k = 1:numel(estdays)
    xline(estday_week_dates(k), "--", 'HandleVisibility', 'off', 'LineWidth', 2)
end
yl = ylim;
ytop = yl(2) * 0.99;
for k = 1:numel(estdays)
    text(estday_week_dates(k), ytop, estlabels(k), ...
        'Rotation', 90, 'HorizontalAlignment', 'right', ...
        'VerticalAlignment', 'top', 'FontSize', 12);
end

set(gca, 'xtick', datetime(startday):30:datetime(endday), ...
    'xticklabel', string(datestr(datetime(startday):30:datetime(endday), "mmm yyyy")), ...
    'fontsize', 11);
xtickangle(45);
title("Weekly cases per 100,000 population");
subtitle(" ")
hold off

set(fig, 'PaperUnits', 'inches', 'PaperPosition', [0 0 12 5])
out = fullfile(paths.figures, 'reported_incidence_weekly.png');
print(fig, out, '-dpng', '-r400');
close(fig);
fprintf('Saved %s\n', out);
end
