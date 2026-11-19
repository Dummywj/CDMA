function export_frontend_rtl_golden(out, txDrop, mfDrop, adcDrop)
% Export complete Phase 6 C/D front-end batches for the RTL replay.
if nargin < 2, txDrop = 0; end
if nargin < 3, mfDrop = 0; end
if nargin < 4, adcDrop = 0; end
if ~isfolder(out), mkdir(out); end
addpath('matlab/syncrake');
settings = fixed_quant_config('selected', [6-txDrop 2-adcDrop 4-mfDrop 3 4 4 8]);
extra = struct('shaping', true, 'streaming', false, 'searcherMode', 'hw', 'EbNoDb', 2, ...
    'seed', 1, 'noiseSeedOffset', 2, 'pathDelays', [2;7]);
assignin('base', 'cfg', struct());
cfg = init_syncrake(extra);
cfg.fixed = settings.fixed;
cfg.fx = settings.fx;
cfg.viterbi = settings.viterbi;
cfg = fixed_config(cfg);
assignin('base', 'cfg', cfg);

bits = syncrake_step('TrafficSource', 0);
a = syncrake_step('TrafficWalsh', syncrake_step('Interleave', syncrake_step('ConvEncode', bits)));
b = syncrake_step('SyncWalsh', syncrake_step('SyncRepeatInterleave', ...
    syncrake_step('SyncEncode', syncrake_step('SyncSource', 0))));
p = syncrake_step('PilotWalsh', cfg.pilotAmplitude);
summed = syncrake_step('ChannelSum', [a;b;p]);
pn = node(cfg.pn, 'tx.pn', cfg);
spread = double(fx_cmul(fx_node(summed, fixed_fmt(cfg, 'tx.input', cfg.fx.signal), 'tx.input'), ...
    pn, fixed_fmt(cfg, 'tx.spread', cfg.fx.signal), 'tx.spread'));
taps = node(cfg.matchFilterTaps(:), 'tx.fir.coef', cfg);
tx = syncrake_step('IQSpread', summed);
fspread = fixed_fmt(cfg, 'tx.spread', cfg.fx.signal);
write_hex(out, 'coeff', taps.q, 3, 11);
write_hex(out, 'tx_chips', [4*double(a) 4*double(b) 4*double(p) real(pn.q) imag(pn.q) ...
    4*summed iq(spread, fspread.F)], 4, 16);
write_hex(out, 'tx_fir', iq(tx, 8), 4, 16);

for scenario = ["c" "d"]
    if scenario == "d"
        cfg.pathDelays = [2;7.5];
        cfg = init_syncrake(cfg);
    end
    y = syncrake_step('TwoPathAWGN', [tx;0]);
    mf = syncrake_step('MatchFilter', y);
    export_rx(out, scenario, cfg, y, mf, adcDrop);
    fprintf('%s front-end golden tx=%d channel=%d matched=%d\n', ...
        upper(scenario), numel(tx), numel(y), numel(mf));
end

lowerTie = repmat(complex(0.5, -0.5), 64, 1);
upperTie = repmat(complex(1, -1), 64, 1);
gainLimit = zeros(4100, 1);
gainLimit(end-3:end) = complex([-1; 1; -3; 3], [1; -1; 3; -3]) * 2^-19;
edgeCases = {lowerTie, upperTie, gainLimit};
names = ["lower_tie", "upper_tie", "gain_limit"];
for k=1:numel(edgeCases)
    y = edgeCases{k};
    physical = fixed_adc(y, cfg);
    raw = fixed_fir(physical, cfg, 'mf');
    export_rx(out, names(k), cfg, y, raw(cfg.matchFilterGroupDelay+1:end), adcDrop);
end
end

function export_rx(out, scenario, cfg, y, mf, adcDrop)
[physical, exponent, code] = fixed_adc(y, cfg);
fmf = fixed_fmt(cfg, 'mf.out', cfg.fx.signal);
% Floor preserves which side of each dyadic decision threshold the sample lies on.
write_hex(out, "channel_" + scenario, floor(iq(y, 24)), 10, 40);
write_hex(out, "adc_" + scenario, [iq(code, 2-adcDrop) iq(physical, 12)], [2 2 5 5], [8 8 20 20]);
write_hex(out, "exponent_" + scenario, exponent, 2, 6);
write_hex(out, "mf_" + scenario, iq(mf, fmf.F), 4, 16);
end

function value = node(x, name, cfg)
value = fx_node(x, fixed_fmt(cfg, name, cfg.fx.signal), name);
end

function words = iq(x, f)
words = 2^f * [real(x) imag(x)];
end

function write_hex(out, name, values, digits, widths)
fid = fopen(fullfile(out, name + ".mem"), 'w');
assert(fid >= 0, 'Cannot open golden vector %s', name);
closeFile = onCleanup(@() fclose(fid));
if isscalar(digits)
    digits = repmat(digits, 1, size(values, 2));
end
fmt = compose("%%0%dx", digits);
assert(all(values == floor(values), 'all'));
assert(all(values >= -2.^(widths-1) & values < 2.^(widths-1), 'all'));
fprintf(fid, char(join(fmt, "") + newline), mod(values, 2.^widths).');
end
