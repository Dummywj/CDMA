function result=fixed_sweep_merge(out)
% Fold batches in canonical point/batch order, independent of shard layout.
m=load(fullfile(out,'manifest.mat'));m=m.manifest;d=load(fullfile(out,'dispatch.mat'));
records={};seconds=[];
for id=1:size(d.shards,1)
 a=load(fullfile(out,sprintf('shard_%06d.mat',id)));
 assert(isequal(a.range,d.shards(id,:)) && numel(a.records)==diff(a.range(2:3))+1);
 records=[records a.records];seconds=[seconds;a.seconds]; %#ok<AGROW>
end
rows=zeros(numel(records),8);identity=zeros(numel(records),6);errors=struct();ber=zeros(numel(m.points),7);
for i=1:numel(records)
 r=records{i};p=m.points{r.point};
 rows(i,:)=[r.point p.cfg.EbNoDb r.batch r.bitErrors r.bits r.decision(1)>=0.5 r.bitDifferences sum(r.overflow.Count)];
 identity(i,:)=[p.cfg.pathDelays(end) p.cfg.EbNoDb r.batch seconds(i,:) r.bitDifferences];
 names=fieldnames(r.errors);
 for k=1:numel(names)
  key=names{k};v=r.errors.(key);if ~isfield(errors,key),errors.(key)=[0 0 0];end
  q=errors.(key);errors.(key)=[max(q(1),v(1)) q(2)+v(2) q(3)+v(3)];
 end
end
for k=1:numel(m.points)
 a=rows(rows(:,1)==k,:);b=sum(a(:,4));bits=sum(a(:,5));locks=sum(a(:,6));
 ber(k,:)=[m.points{k}.cfg.EbNoDb b bits b/bits locks size(a,1) locks/size(a,1)];
end
result=struct('records',{records},'errors',errors,'results',array2table(ber,'VariableNames', ...
 {'EbNo_dB','BitErrors','Bits','BER','SyncLocks','Batches','SyncLockRate'}));
result.batches=array2table(rows,'VariableNames',{'Point','EbNo','Batch','BitErrors','Bits','Locked','BitDifferences','Overflows'});
writetable(result.results,fullfile(out,'ber.csv'));writetable(result.batches,fullfile(out,'batch-results.csv'));
writetable(array2table(identity,'VariableNames',{'Delay','EbNo','Batch','FloatSeconds','FixedSeconds','BitDifferences'}),fullfile(out,'batches.csv'));
if ~isempty(fieldnames(errors))
 names=fieldnames(errors);er=cell(numel(names),3);
 for k=1:numel(names),v=errors.(names{k});er(k,:)={names{k},v(1),10*log10(v(2)/v(3))};end
 writetable(cell2table(er,'VariableNames',{'Node','MaxAbsError','SQNRdB'}),fullfile(out,'errors.csv'));
 save(fullfile(out,'errors.mat'),'errors');
end
writetable(records{end}.overflow,fullfile(out,'overflow-last.csv'));
save(fullfile(out,'result.mat.tmp'),'result','-v7');movefile(fullfile(out,'result.mat.tmp'),fullfile(out,'result.mat'),'f');
fprintf('Sweep complete: %d batches, differences=%d, overflows=%d\n',numel(records),sum(rows(:,7)),sum(rows(:,8)));
end
