function verify_prepare_fast()
% Build the N3 simulator in the verification output directory.
here = fileparts(mfilename('fullpath'));
root = fileparts(fileparts(here));
addpath(fullfile(root, 'matlab', 'link_noise'));
out = fullfile(root, 'results', 'link-verify', 'fast');
if ~isfolder(out), mkdir(out); end
% N3 takes a path relative to results/link-noise/n3.
base = fullfile(root, 'results', 'link-noise', 'n3');
if ~isfolder(base), mkdir(base); end
n3_prepare_fast('../../link-verify/fast');
decodePath = fullfile(out, 'n3_fast_decode_frame.m');
decode = fileread(decodePath);
old = '    assert(nTotal == 192 && nPayload == 184 && vCfg.scale == 1 && vCfg.terminated);';
assert(contains(decode, old));
decode = replace(decode, old, sprintf([ ...
    '    if nTotal ~= 192 || nPayload ~= 184\n' ...
    '        [decFull, vitInfo] = vit_decode(softCombined, vCfg);\n' ...
    '        decoded = decFull(1:nPayload);\n' ...
    '        return;\n' ...
    '    end\n' ...
    '    assert(vCfg.scale == 1 && vCfg.terminated);']));
fid = fopen(decodePath, 'w');
assert(fid >= 0, 'Cannot open %s', decodePath);
fprintf(fid, '%s', decode);
fclose(fid);
end
