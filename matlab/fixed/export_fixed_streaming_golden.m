function golden = export_fixed_streaming_golden(outDir,caseName,ebnoDb,batch,widthConfig)
%EXPORT_FIXED_STREAMING_GOLDEN Export R3 streaming stage interfaces.
if nargin < 1 || isempty(outDir), outDir='ai_docs/archive/r2-fixed-hw/golden'; end
if nargin < 2 || isempty(caseName), caseName='C'; end
if nargin < 3 || isempty(ebnoDb), ebnoDb=2; end
if nargin < 4 || isempty(batch), batch=0; end
if nargin < 5, widthConfig=struct(); end
if ~isfolder(outDir), mkdir(outDir); end
addpath('matlab/syncrake'); addpath('matlab/fixed');
d=[2;7]; if strcmp(caseName,'D'), d(2)=7.5; end
assignin('base','cfg',struct());
cfg=init_syncrake(struct('shaping',true,'searcherMode','hw','streaming',true, ...
    'pathDelays',d,'EbNoDb',ebnoDb));
cfg.hw=fixed_hw_config(cfg).hw;
fields=fieldnames(widthConfig);
for k=1:numel(fields), cfg.hw.groups.(fields{k})=widthConfig.(fields{k}); end
cfg=fixed_hw_config(cfg);
n=fixed_streaming_batch(cfg,batch);
golden=struct('caseName',caseName,'EbNoDb',ebnoDb,'batch',batch,'cfg',cfg, ...
    'txChips',n.txChips,'txFirOut',n.txFIR,'vgaGainCommand',n.vgaGainCommand, ...
    'adcCodes',n.adcCodes,'mfOut',n.mf,'searchMetrics',n.metric, ...
    'searchDecision',n.decision,'pilotH',n.h,'rakeSoft',n.rakeSoft, ...
    'rakeDenInt',n.rakeDenInt,'rakeInvQ',n.rakeInvQ, ...
    'deinterleavedSoft',n.deinterleavedSoft,'decodedBits',n.decoded);
save(fullfile(outDir,sprintf('%s-batch-%04d.mat',caseName,batch)),'-struct','golden','-v7');
write_vector(outDir,sprintf('%s-batch-%04d-txchips.csv',caseName,batch),n.txChips);
write_vector(outDir,sprintf('%s-batch-%04d-adccodes.csv',caseName,batch),n.adcCodes);
write_vector(outDir,sprintf('%s-batch-%04d-mf.csv',caseName,batch),n.mf);
write_vector(outDir,sprintf('%s-batch-%04d-soft.csv',caseName,batch),n.deinterleavedSoft);
end

function write_vector(outDir,name,x)
v=[real(x(:)) imag(x(:))];
writematrix(v,fullfile(outDir,name));
end
