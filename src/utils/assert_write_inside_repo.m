function assert_write_inside_repo(target)
%ASSERT_WRITE_INSIDE_REPO  Refuse to write anywhere outside this repository.
%
%   assert_write_inside_repo(file_or_folder)
%
% Resolves the real path of the folder that would receive the write - following
% any symbolic link along the way - and errors if it lies outside the
% repository root. Call it before saving any .mat output.

root = fileparts(fileparts(fileparts(mfilename('fullpath'))));

target = char(target);
if isfolder(target)
    folder = target;
else
    folder = fileparts(target);
end

real_root   = canonical(root);
real_folder = canonical(folder);

if ~(strcmp(real_folder, real_root) || startsWith(real_folder, [real_root filesep]))
    error('assert_write_inside_repo:outside', ...
        '%s resolves outside this repository; refusing to write.', folder);
end
end

function p = canonical(p)
p = char(java.io.File(p).getCanonicalPath());
end
