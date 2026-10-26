function f = find_one(pattern, what)
%FIND_ONE  Resolve a glob to exactly one file, or fail loudly.
%
%   f = find_one(pattern)
%   f = find_one(pattern, 'the TX run')     % label used in the error
%
% Returns the full path of the single file matching `pattern`. Errors if none
% match, and - the point of this function - errors if more than one does.
%
% Taking dir()'s first hit would silently pick an arbitrary file when a glob
% is ambiguous; this makes that an error instead.
%
% See also SETUP_PATHS.

if nargin < 2 || isempty(what), what = 'file'; end

d = dir(pattern);
d = d(~[d.isdir]);
% companions sit beside their run file and match the same globs; they are never
% what a caller means by "the run"
d = d(~endsWith({d.name}, '_ens.mat'));

if isempty(d)
    error('find_one:none', 'No %s matched:\n  %s', what, pattern);
end
if numel(d) > 1
    names = sprintf('\n  %s', d.name);
    error('find_one:ambiguous', ...
        ['%d files matched %s:\n  %s\nMatched:%s\n\n' ...
         'Globs over results/ must resolve to exactly one file.'], ...
        numel(d), what, pattern, names);
end
f = fullfile(d(1).folder, d(1).name);
end
