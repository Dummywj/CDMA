function race_prepare(txOnly)
% Build the existing N3 runner and a separate FIR-accelerated variant.
here = fileparts(mfilename('fullpath'));
root = fileparts(fileparts(fileparts(fileparts(here))));
addpath(fullfile(root, 'matlab', 'link_verify'));
out = fullfile(root, 'results', 'link-search', 'bisect_extreme', 'fast');
if nargin && txOnly
    prepare_constellation(fileread(fullfile(out, 'race_searcher_run.m')), out);
    return;
end
base = fullfile(root, 'results', 'link-verify', 'fast');
if ~isfile(fullfile(base, 'n3_fast_run.m')) || ~isfile(fullfile(base, 'n3_fast_decode_frame.m')) ...
        || ~isfile(fullfile(base, ['n3_frontend_mex.' mexext])) ...
        || ~isfile(fullfile(base, ['n3_decoder_mex.' mexext]))
    verify_prepare_fast();
end
if ~isfolder(out), mkdir(out); end
mex('-R2018a', 'CXXFLAGS=$CXXFLAGS -std=c++17 -O3 -march=native -ffp-contract=off', ...
    fullfile(here, 'race_fir_mex.cpp'), '-outdir', out);
source = fileread(fullfile(base, 'n3_fast_run.m'));
assert(contains(source, 'function out = n3_fast_run(') && contains(source, 'n3_fast_fir('));
source = replace(source, {'function out = n3_fast_run(', 'n3_fast_fir('}, ...
    {'function out = race_fast_run(', 'race_fast_fir('});
fid = fopen(fullfile(out, 'race_fast_run.m'), 'w');
assert(fid >= 0);
fprintf(fid, '%s', source);
fclose(fid);

mex('-R2018a', 'CXXFLAGS=$CXXFLAGS -std=c++17 -O3 -march=native -ffp-contract=off', ...
    fullfile(here, 'race_search_mex.cpp'), '-outdir', out);
source = replace(source, {'function out = race_fast_run(', 'n3_fast_searcher('}, ...
    {'function out = race_searcher_run(', 'race_fast_searcher('});
fid = fopen(fullfile(out, 'race_searcher_run.m'), 'w');
assert(fid >= 0);
fprintf(fid, '%s', source);
fclose(fid);
prepare_constellation(source, out);
source = fileread(fullfile(base, 'n3_fast_searcher.m'));
needle = '    instQ = n3_frontend_mex(''search'', rxFrame, spec, pnI, pnQ, delays, osr, Nc);';
assert(contains(source, needle));
source = replace(source, {'= n3_fast_searcher(', needle}, {'= race_fast_searcher(', ...
    sprintf(['    instQ = race_search_mex(rxFrame, spec, pnI, pnQ, delays, osr, Nc);\n' ...
    '    if isempty(instQ)\n    %s\n    end'], needle)});
fid = fopen(fullfile(out, 'race_fast_searcher.m'), 'w');
assert(fid >= 0);
fprintf(fid, '%s', source);
fclose(fid);
end

function prepare_constellation(source, out)
constellation = replace(source, 'function out = race_searcher_run(', 'function out = race_constellation_run(');
guard = ['if cfg.fixed.Tx && (~all(abs(cfg.syncWaveUnit(:)) == 1) || ' ...
    '~all(abs(cfg.trafficWalsh(:)) == 1) || ~all(abs(cfg.shortPnI(:)) == 1) || ' ...
    '~all(abs(cfg.shortPnQ(:)) == 1))'];
constellation = replace(constellation, 'tStart = tic;', sprintf([guard '\n' ...
    '    out = race_searcher_run(cfg);\n    return;\nend\ntStart = tic;']));
txFormat = ', ''tx.trafficAmp'');';
assert(contains(constellation, txFormat));
constellation = replace(constellation, txFormat, [txFormat newline ...
    '    [txCodes, txComposite] = race_tx_constellation(txPilotAmpFx, txSyncAmpFx, txTrafficAmpFx, fSum12, fSig, fPnOut);']);
first = strfind(constellation, '        pVec = fx_value(');
last = strfind(constellation, '        txChips = double(txChipsFx);');
assert(isscalar(first) && isscalar(last) && first < last);
constellation = [constellation(1:first-1), sprintf([ ...
    '        signs = 1 + 2*(sSync > 0) + (trafficChips > 0);\n' ...
    '        txChips = complex(txCodes(signs + 4*(cfg.shortPnI(pnIdx) < 0)), ...\n' ...
    '                          txCodes(signs + 4*(cfg.shortPnQ(pnIdx) < 0)));']), ...
    constellation(last + strlength('        txChips = double(txChipsFx);'):end)];
constellation = replace(constellation, 'double(compFx)', 'txComposite(signs)');
temporary = [tempname(out), '.m'];
fid = fopen(temporary, 'w');
assert(fid >= 0);
fprintf(fid, '%s', constellation);
fclose(fid);
movefile(temporary, fullfile(out, 'race_constellation_run.m'), 'f');
end
