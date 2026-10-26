function s = flight_covid_scaling(num_times, variant, baseline, shape)
%FLIGHT_COVID_SCALING  Daily COVID-19 multiplier for the air-travel matrix P.
%
%   s = flight_covid_scaling(num_times)
%   s = flight_covid_scaling(num_times, variant, baseline, shape)
%
% Returns a 1-by-NUM_TIMES vector of multipliers for model day 1 = 20 January
% 2020 (day 437 = 31 March 2021), to be applied to the annual passenger matrix
% P, which is built from 2016 origin-destination data:
%
%   P = P/365 .* s(t)
%
% VARIANT selects the profile. The first three are data; the last three are
% controls that deliberately discard part of the data, for sensitivity runs.
%   "composite"     (default) volume-weighted mix of the domestic and
%                   transborder profiles, using the shares of the modelled
%                   matrix itself: 75.2% domestic (US-US 62.2%, MX-MX 12.1%,
%                   CA-CA 0.9%) and 24.8% transborder (MX-US 15.2%, CA-US
%                   7.5%, CA-MX 2.0%).
%   "domestic"      US domestic enplanements only -- the mildest correction,
%                   an upper bound on how much traffic was left flying.
%   "international" US international enplanements only -- the harshest, a
%                   lower bound.
%   "constant"      the daily mean of "composite", held flat. Moves exactly
%                   the same total number of passengers over the window, so
%                   comparing it with "composite" isolates the effect of
%                   *when* the collapse happened from *how big* it was.
%   "linear"        a straight ramp between the first and last day of
%                   "composite": same endpoints, no crash-and-recover shape.
%                   It is a much weaker correction than the data (it moves
%                   roughly twice as many passengers as "composite"), which
%                   is the point -- it tests whether a monotone decline is
%                   enough.
%   "none"          all ones: the constant 2016 matrix.
%
% BASELINE is what the multiplier is measured against:
%   "2016"       (default) the same calendar month of 2016, matching the
%                year of P. This isolates the pandemic decline and leaves
%                the model's flat, non-seasonal air travel otherwise intact.
%   "2019"       the same calendar month of 2019, the conventional
%                pre-pandemic comparison used in the literature. Use this if
%                P has been re-based to 2019 volumes.
%   "2016annual" the 2016 annual mean daily rate, i.e. exactly what P/365
%                represents. This puts real month-to-month seasonality back
%                into the flight term along with the pandemic reduction, so
%                it changes two things at once -- use it as a sensitivity
%                check, not as the main run.
%
% SHAPE is how the monthly values are turned into daily ones:
%   "smooth" (default) shape-preserving interpolation (pchip) through the
%            month midpoints, so the factor varies continuously.
%   "step"   piecewise-constant within each calendar month.
%
% Source of the monthly values: US Bureau of Transportation Statistics,
% TranStats Data Elements, "Passengers - All U.S. and Foreign Carriers, All
% Airports", monthly enplanements at US airports, domestic and international
% (https://www.transtats.bts.gov/Data_Elements.aspx?Data=1). See S1 Text,
% "Time-varying Air Passenger Travel during the COVID-19 pandemic".

if nargin < 1 || isempty(num_times), num_times = 437; end
if nargin < 2 || isempty(variant),   variant  = "composite"; end
if nargin < 3 || isempty(baseline),  baseline = "2016"; end
if nargin < 4 || isempty(shape),     shape    = "smooth"; end

variant  = string(variant);
baseline = string(baseline);
shape    = string(shape);

% Monthly multipliers, January 2020 .. March 2021 (15 months).
switch baseline
    case "2016"
        table_ = struct( ...
            'composite',     [1.1684 1.1532 0.5480 0.0428 0.1214 0.1985 0.2822 0.3169 0.3390 0.3851 0.3899 0.4120 0.4161 0.4117 0.5462], ...
            'domestic',      [1.1747 1.1715 0.5588 0.0489 0.1545 0.2503 0.3466 0.3848 0.4069 0.4542 0.4436 0.4607 0.4632 0.4790 0.6388], ...
            'international', [1.1494 1.0976 0.5153 0.0242 0.0209 0.0416 0.0869 0.1113 0.1329 0.1757 0.2270 0.2644 0.2731 0.2076 0.2656]);
    case "2019"
        table_ = struct( ...
            'composite',     [1.0502 1.0501 0.4780 0.0373 0.1066 0.1762 0.2483 0.2771 0.3103 0.3402 0.3552 0.3535 0.3747 0.3763 0.4777], ...
            'domestic',      [1.0621 1.0754 0.4901 0.0430 0.1359 0.2227 0.3045 0.3359 0.3728 0.4008 0.4056 0.3910 0.4188 0.4397 0.5602], ...
            'international', [1.0142 0.9732 0.4413 0.0200 0.0178 0.0355 0.0779 0.0989 0.1210 0.1564 0.2022 0.2399 0.2410 0.1841 0.2275]);
    case "2016annual"
        table_ = struct( ...
            'composite',     [1.0219 1.0230 0.5482 0.0424 0.1247 0.2180 0.3084 0.3330 0.3365 0.3866 0.3858 0.4020 0.3619 0.3800 0.5489], ...
            'domestic',      [1.0107 1.0496 0.5644 0.0488 0.1590 0.2746 0.3759 0.4006 0.4042 0.4596 0.4455 0.4471 0.3986 0.4445 0.6452], ...
            'international', [1.0557 0.9424 0.4988 0.0231 0.0208 0.0464 0.1037 0.1280 0.1312 0.1654 0.2045 0.2653 0.2509 0.1846 0.2571]);
    otherwise
        error('baseline must be "2016", "2019" or "2016annual", got "%s"', baseline);
end

switch variant
    case "none"
        s = ones(1, num_times);
        return
    case {"composite", "domestic", "international"}
        monthly = table_.(variant);
    case {"constant", "linear"}
        monthly = table_.composite;   % derived from the composite curve below
    otherwise
        error(['variant must be "composite", "domestic", "international", ' ...
               '"constant", "linear" or "none", got "%s"'], variant);
end

% Model day 1 is 20 January 2020.
day_one     = datetime(2020,1,20);
month_start = datetime(2020,1,1) + calmonths(0:14);
month_end   = month_start + calmonths(1) - caldays(1);

days  = day_one + caldays(0:num_times-1);
if days(end) > month_end(end)
    error(['flight_covid_scaling covers 20 Jan 2020 to 31 Mar 2021 (437 days); ' ...
           'num_times = %d runs past the end of the table.'], num_times);
end

switch shape
    case "step"
        idx = discretize(days, [month_start, month_end(end)+caldays(1)]);
        s   = monthly(idx);
    case "smooth"
        mid = month_start + (month_end - month_start)/2;
        s   = interp1(datenum(mid), monthly, datenum(days), 'pchip'); %#ok<DATNM>
        s   = max(s, 0);
    otherwise
        error('shape must be "smooth" or "step", got "%s"', shape);
end

s = reshape(s, 1, []);

% The two controls are derived from the composite curve just built.
switch variant
    case "constant"
        % Daily mean, so sum(s) -- and hence total passengers moved -- is
        % unchanged relative to "composite".
        s = mean(s)*ones(1, num_times);
    case "linear"
        % Straight line between the same first and last day.
        s = linspace(s(1), s(end), num_times);
end
end
