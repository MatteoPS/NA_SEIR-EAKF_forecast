function mf = open_forecast_ens(run_file)
%OPEN_FORECAST_ENS  Open the forecast-ensemble companion of a model-run file.
%
%   mf = open_forecast_ens(run_file)
%
% run_file  path to a results/<experiment>/model_runs/<run>.mat, or directly to its
%           <run>_ens.mat companion
% mf        matfile handle, or [] when there is no companion
%
% Returning [] rather than erroring is deliberate: some run files keep their
% ensembles inside forecast_struct.dailyIr instead of a companion. Pass the
% result to read_forecast_ens, which picks whichever source is present.
%
% Open it ONCE outside the forecast-week loop. A matfile handle is a live file
% handle; reopening it 51 times per run costs real time on a multi-GB file.
%
% The path is derived from run_file rather than from the ens_file_name stored
% inside it, so run files stay readable after being moved.
%
% See also READ_FORECAST_ENS, MODEL_FORECAST_RUN.

run_file = char(run_file);

if endsWith(run_file, '_ens.mat')
    ens_file = run_file;
else
    ens_file = regexprep(run_file, '\.mat$', '_ens.mat');
end

if ~isfile(ens_file)
    mf = [];
    return
end

mf = matfile(ens_file);
end
