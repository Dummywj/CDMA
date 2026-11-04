function audit = audit_syncrake_shaping_reference()
% Confirm archived A/B results match their current source configurations.
root=fileparts(mfilename('fullpath')); repo=fileparts(fileparts(root));
addpath(root,fullfile(repo,'matlab','baseline'));
hadCfg=evalin('base',"exist('cfg','var') ~= 0"); previousCfg=[];
if hadCfg, previousCfg=evalin('base','cfg'); end
cleanup=onCleanup(@() restore_cfg(hadCfg,previousCfg));
common={'chipRate','batchSeconds','chipsPerBatch','payloadPerFrame', ...
    'framesPerBatch','pilotAmplitude','syncAmplitude','trafficAmplitude', ...
    'trellis','pn','trafficWalsh','syncWalsh','trafficPermutation','syncPermutation'};
audit=struct();
for k=1:2
    assignin('base','cfg',struct());
    if k==1, name='baseline'; current=init_baseline();
    else, name='syncrake'; current=init_syncrake(); end
    archived=load(fullfile(repo,'results',name,'diagnostic.mat'),'cfg','elapsedSeconds');
    data=readtable(fullfile(repo,'results',name,'ber.csv'));
    assert(isequal(data.EbNo_dB,(-4:0.25:6).'));
    assert(all(data.Bits==768000));
    for f=[common,{'seed'}]
        assert(isequal(archived.cfg.(f{1}),current.(f{1})), ...
            '%s archived parameter mismatch: %s',name,f{1});
    end
    if k==2
        for f={'pathDelays','pathGains','searchLength','searchMinDelay', ...
                'searchMaxDelay','minPathSeparation','peakToFloorThreshold'}
            assert(isequal(archived.cfg.(f{1}),current.(f{1})), ...
                'Original Rake archived parameter mismatch: %s',f{1});
        end
        assert(all(data.Batches==1000));
    else
        baselineCfg=archived.cfg;
    end
    if k==2
        for f=common
            assert(isequal(baselineCfg.(f{1}),archived.cfg.(f{1})), ...
                'A/B physical parameter mismatch: %s',f{1});
        end
    end
    audit.(name)=rmfield(archived.cfg,intersect(fieldnames(archived.cfg), ...
        {'trellis','pn','trafficPermutation','syncPermutation','trafficWalsh','syncWalsh'}));
    audit.(name).historicalElapsedSeconds=sum(archived.elapsedSeconds);
    if isfield(audit.(name),'pathGains')
        gains=audit.(name).pathGains;
        audit.(name)=rmfield(audit.(name),'pathGains');
        audit.(name).pathGainsReal=real(gains);
        audit.(name).pathGainsImag=imag(gains);
    end
end
dest=fullfile(repo,'results','syncrake-shaping');
if ~exist(dest,'dir'), mkdir(dest); end
fid=fopen(fullfile(dest,'parameter-audit.json'),'w');
assert(fid>=0); fileCleanup=onCleanup(@() fclose(fid));
fprintf(fid,'%s\n',jsonencode(audit,'PrettyPrint',true));
fprintf('Archived A/B parameters and grid checks passed; A seed=%d, B seed=%d.\n', ...
    audit.baseline.seed,audit.syncrake.seed);
fprintf('A retains historical shared-noise points; B/C/D/D-int use independent per-point noise seed blocks.\n');
end

function restore_cfg(hadCfg,previousCfg)
if hadCfg, assignin('base','cfg',previousCfg); else, evalin('base','clear cfg'); end
end
