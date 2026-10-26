function blk = read_forecast_ens(forecast_struct, k, mf)
%READ_FORECAST_ENS  One forecast week's raw ensemble, from either storage layout.
%
%   blk = read_forecast_ens(forecast_struct, k, mf)
%
% forecast_struct  the struct array loaded from a model-run file
% k                forecast index, 1..numel(forecast_struct)
% mf               matfile handle from open_forecast_ens, or []
%
% blk              [num_loc x num_times x num_ens] uint32 daily reported
%                  incidence for forecast week k
%
% Two on-disk layouts have to be supported and the caller should not have to
% care which it has:
%
%   embedded     forecast_struct(k).dailyIr holds the block, so the run file
%                carries every ensemble
%   companion    the blocks live in a <run>_ens.mat companion as one 4-D
%                array indexed by forecast number, written a week at a time so
%                the full set is never held in memory
%
% Reading one week at a time keeps memory use to a single block.
%
% See also OPEN_FORECAST_ENS, MODEL_FORECAST_RUN.

% If the block is embedded, it is authoritative and there is nothing to read
% from disk.
if isfield(forecast_struct, 'dailyIr') && ~isempty(forecast_struct(k).dailyIr)
    blk = forecast_struct(k).dailyIr;
    return
end

if isempty(mf)
    error('read_forecast_ens:noSource', ...
        ['Forecast %d has no embedded dailyIr and no ensemble companion was ' ...
         'opened.\nEither the <run>_ens.mat file is missing next to the run ' ...
         'file, or open_forecast_ens was passed a path that does not match.'], k);
end

blk = mf.fore_dailyIr(:, :, :, k);
end
