function out=fx_trace(action,name,value)
%FX_TRACE Optional verification-only streaming SHA-256 of every node output.
persistent enabled names hashes counts
if isempty(enabled),enabled=false;end
out=[];
if strcmp(action,'enabled'),out=enabled;return;end
if strcmp(action,'start'),enabled=true;names={};hashes={};counts=[];return;end
if strcmp(action,'stop'),enabled=false;return;end
if ~enabled,return;end
if strcmp(action,'record')
 k=find(strcmp(names,name),1);
 if isempty(k),k=numel(names)+1;names{k}=char(name);hashes{k}=java.security.MessageDigest.getInstance('SHA-256');counts(k)=0;end
 hashes{k}.update(typecast(double(value(:)),'int8'));counts(k)=counts(k)+numel(value);
elseif strcmp(action,'report')
 out=cell(numel(names),3);
 for k=1:numel(names),out(k,:)={names{k},counts(k),reshape(dec2hex(typecast(hashes{k}.digest(),'uint8'),2).',1,[])};end
 out=sortrows(out,1);
end
end
