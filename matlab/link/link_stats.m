function s = link_stats(frameErrors, payloadPerFrame, frameSeconds, blockSeconds, nBoot, seed)
% Compute BER, FER, and 95% confidence intervals via moving/non-overlapping
% block bootstrap (block length >= 1 s to preserve fading correlation).
if nargin < 2 || isempty(payloadPerFrame), payloadPerFrame = 192; end
if nargin < 3 || isempty(frameSeconds), frameSeconds = 0.02; end
if nargin < 4 || isempty(blockSeconds), blockSeconds = 1.0; end
if nargin < 5 || isempty(nBoot), nBoot = 2000; end
if nargin < 6 || isempty(seed), seed = 20261120; end

fe = double(frameErrors(:));
nFrames = numel(fe);
totalBits = nFrames * payloadPerFrame;
s = struct();
s.nFrames = nFrames;
s.totalBits = totalBits;
s.bitErrors = sum(fe);
s.frameErrorCount = sum(fe > 0);
s.ber = s.bitErrors / totalBits;
s.fer = s.frameErrorCount / nFrames;

blockFrames = max(1, round(blockSeconds / frameSeconds));
nBlocks = floor(nFrames / blockFrames);
assert(nBlocks >= 2, 'Need at least 2 blocks for block bootstrap.');

% Trim any trailing partial block (or keep full blocks; standard when nFrames is a multiple)
usedFrames = nBlocks * blockFrames;
feMat = reshape(fe(1:usedFrames), blockFrames, nBlocks);
blkBitErr = sum(feMat, 1).';
blkFrmErr = sum(feMat > 0, 1).';
blkBits = blockFrames * payloadPerFrame;

rngStream = RandStream('mt19937ar', 'Seed', seed);
idx = randi(rngStream, nBlocks, nBlocks, nBoot);
bootBer = sum(blkBitErr(idx), 1) / (nBlocks * blkBits);
bootFer = sum(blkFrmErr(idx), 1) / (nBlocks * blockFrames);

berQ = quantile_simple(bootBer, [0.025, 0.975]);
ferQ = quantile_simple(bootFer, [0.025, 0.975]);

s.blockSeconds = blockFrames * frameSeconds;
s.nBlocks = nBlocks;
s.berCi = berQ;
s.ferCi = ferQ;
end

function q = quantile_simple(x, probs)
xs = sort(x(:));
n = numel(xs);
q = zeros(size(probs));
for k = 1:numel(probs)
    pos = 1 + probs(k) * (n - 1);
    lo = floor(pos);
    hi = ceil(pos);
    if lo == hi
        q(k) = xs(lo);
    else
        q(k) = xs(lo) + (pos - lo) * (xs(hi) - xs(lo));
    end
end
end
