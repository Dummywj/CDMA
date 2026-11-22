function n3_prepare_fast(buildName)
% Build an isolated simulation path with the original state machines.
% No code in matlab/link_fx is modified.
arguments
    buildName = 'fast'
end
here = fileparts(mfilename('fullpath'));
root = fileparts(fileparts(here));
ref = fullfile(root, 'matlab', 'link_fx');
out = fullfile(root, 'results', 'link-noise', 'n3', buildName);
if ~isfolder(out), mkdir(out); end
mex('-R2018a', 'CXXFLAGS=$CXXFLAGS -std=c++17 -O3 -march=native -ffp-contract=off', ...
    fullfile(here, 'n3_frontend_mex.cpp'), '-outdir', out);
decoderKernel = fullfile(root, 'hardware', 'link', 'noise', 'n3_vit_replay.cpp');
mex('-R2018a', 'CXXFLAGS=$CXXFLAGS -std=c++17 -O3 -march=native -ffp-contract=off', ...
    fullfile(here, 'n3_decoder_mex.cpp'), decoderKernel, '-outdir', out);

decode = fileread(fullfile(ref, 'link_fx_decode_frame.m'));
decode = replace(decode, 'function [decoded, softCombined, vitInfo] = link_fx_decode_frame(', ...
    'function [decoded, softCombined, vitInfo] = n3_fast_decode_frame(');
instruction = '    [decFull, vitInfo] = vit_decode(softCombined, vCfg);';
assert(contains(decode, instruction));
decode = replace(decode, instruction, sprintf([ ...
    '    assert(nTotal == 192 && nPayload == 184 && vCfg.scale == 1 && vCfg.terminated);\n' ...
    '    assert(strcmp(vCfg.normalization, ''minimum'') && vCfg.branchWidth >= vCfg.q + 1);\n' ...
    '    decoded = n3_decoder_mex(softCombined, vCfg.q, vCfg.shift, ...\n' ...
    '        vCfg.branchWidth, vCfg.metricWidth, vCfg.depth);\n' ...
    '    return;']));
write_text(fullfile(out, 'n3_fast_decode_frame.m'), decode);

run = fileread(fullfile(ref, 'link_fx_run.m'));
from = strfind(run, 'function [walshOut, desMax, pilAccMax, rkAccMax] = finger_despread(');
through = strfind(run, 'function [hHat, maBuf, maSegBuf, iirH, iirInit] = legacy_pilot_filter(');
assert(isscalar(from) && isscalar(through) && from < through);
run = [run(1:from-1), run(through:end)];
run = replace(run, {'function out = link_fx_run(', 'link_fx_fir(', ...
    'link_fx_agc_step(', 'link_fx_searcher_step(', 'link_fx_decode_frame(', ...
    'finger_despread(', 'link_fx_pilot_ma('}, ...
    {'function out = n3_fast_run(', 'n3_fast_fir(', ...
    'n3_fast_agc(', 'n3_fast_searcher(', 'n3_fast_decode_frame(', ...
    'n3_fast_fingers(', 'n3_fast_pilot('});
write_text(fullfile(out, 'n3_fast_run.m'), run);

search = fileread(fullfile(ref, 'link_fx_searcher_step.m'));
search = replace(search, 'function [state, info] = link_fx_searcher_step(', ...
    'function [state, info] = n3_fast_searcher(');
startMarker = '    rxFx = fx_node(rxFrame, fIn,';
endMarker = '    instFx = fx_value(instQ, fEn);';
from = strfind(search, startMarker);
through = strfind(search, endMarker);
assert(isscalar(from) && isscalar(through) && from < through);
search = [search(1:from-1), sprintf([ ...
    '    spec = n3_format_matrix({fIn, fDes, fCoh, fScl, fSq, fEn});\n' ...
    '    instQ = n3_frontend_mex(''search'', rxFrame, spec, pnI, pnQ, delays, osr, Nc);\n']), ...
    search(through:end)];
write_text(fullfile(out, 'n3_fast_searcher.m'), search);
end

function write_text(path, content)
fid = fopen(path, 'w');
fprintf(fid, '%s', content);
fclose(fid);
end
