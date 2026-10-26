function T = read_experiments(paths, id)
%READ_EXPERIMENTS  The experiment registry, config/experiments.csv.
%
%   T   = read_experiments(paths)        % all experiments
%   row = read_experiments(paths, id)    % one, erroring if unknown
%
% An experiment is a set of runs sharing an ensemble size and an air-travel
% setting, and owns one subtree of results/. Columns:
%
%   id, kind, description, run_ids, num_ens,
%   realisations   number of stochastic realisations
%   seeds          seed rule per realisation, ';'-separated: 'run_id' seeds
%                  each run with its own run id, a number seeds every run of
%                  that realisation with the same value
%   prefixes       run-file prefix per realisation, ';'-separated
%   flight_scaling air-travel profile for real-incidence runs (see
%                  FLIGHT_COVID_SCALING), 'none' for the constant matrix
%   paper_ref
%
% A realisation suffix ('01-synth/r2') is accepted and ignored here.
%
% See also SETUP_PATHS.

T = readtable(fullfile(paths.config, 'experiments.csv'), ...
              'Delimiter', ',', 'TextType', 'string');

if nargin < 2 || isempty(id), return; end

id  = extractBefore(string(id) + "/", "/");
hit = T.id == id;
if ~any(hit)
    error('read_experiments:unknown', ...
        'Unknown experiment "%s". Declared experiments are:\n  %s', ...
        id, strjoin(cellstr(T.id), sprintf('\n  ')));
end
T = T(hit, :);
end
