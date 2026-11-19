function make_golden()
% Freeze numeric arrays; v6 header is normalized for byte reproducibility.
addpath('matlab/syncrake'); addpath('matlab/fixed');
dest='results/fixed/golden'; if ~isfolder(dest), mkdir(dest); end
for d=[7 7.5]
 for snr=[Inf 0 2]
  assignin('base','cfg',struct());
  cfg=init_syncrake(struct('shaping',true,'streaming',false,'searcherMode','hw','pathDelays',[2;d], ...
   'noiseEnabled',isfinite(snr),'EbNoDb',snr,'seed',20261018));
  for b=0:2
   nodes=fixed_batch(cfg,b);
   file=fullfile(dest,sprintf('d%g_snr%g_b%d.mat',d,snr,b));
   before=[];
   if isfile(file)
    old=load(file); assert(isequaln(old.nodes,nodes));
    fid=fopen(file,'r'); before=fread(fid,Inf,'*uint8'); fclose(fid);
   end
   save(file,'nodes','-v6');
   fid=fopen(file,'r+'); fwrite(fid,[uint8('CDMA reproducible golden numeric data') repmat(uint8(' '),1,80)],'uint8'); fclose(fid);
   if ~isempty(before)
    fid=fopen(file,'r'); after=fread(fid,Inf,'*uint8'); fclose(fid);
    assert(isequal(before,after),'Golden file bytes changed');
   end
  end
 end
end
fprintf('Golden: 18 batches saved; existing arrays compared bit-exact.\n');
end
