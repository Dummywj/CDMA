function out=fx_debug(action,name,path)
%FX_DEBUG Per-node proof-path call counts, independent of overflow statistics.
persistent rows
if isempty(rows) || strcmp(action,'reset'),rows=cell(0,3);end
if strcmp(action,'record')
 k=find(strcmp(rows(:,1),name)&strcmp(rows(:,2),path),1);
 if isempty(k),rows(end+1,:)={char(name),path,1};else,rows{k,3}=rows{k,3}+1;end
end
if nargout,out=cell2table(rows,'VariableNames',{'Node','Path','Calls'});end
end
