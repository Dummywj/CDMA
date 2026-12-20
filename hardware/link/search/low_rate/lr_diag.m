function lr_diag(schedule)
lr_paths();
jobs=jsondecode(fileread(schedule));
for j=1:numel(jobs)
    t=jobs(j);
    rows=cell(1,numel(t.files));
    for i=1:numel(t.files)
        a=load(t.files{i});
        r=9600/t.rate;
        [~,o]=lr_tail(a.z,a.h,a.active,a.perm,r,t.option);
        calls=numel(a.active)/t.frames;
        rows{i}=zeros(calls,4+32+129+32+16+1);
        for k=1:calls
            idx=(k-1)*t.frames+(1:t.frames);
            p=o.pre(:,idx)*512;
            s=o.rep(:,idx)*512;
            c=o.post(:,idx)*512;
            q=o.code(:,idx);
            before=floor(o.m(:,idx)*512+.5);
            if isfield(t.option,'gain') && t.option.gain
                middle=floor(s*t.option.gain/8+.5);
            else
                middle=floor(s*2^-t.option.down+.5);
            end
            after=floor(8-c*2^(t.option.vit(2)-9));
            counts=[nnz(before>15|before< -16),0,nnz(middle>15|middle< -16)*(r>1), ...
                nnz(after>15|after<0)];
            assert(o.clip(2)==0 && all(s==floor(s),'all'));
            rows{i}(k,:)=[counts,histcounts(p,-16.5:15.5),histcounts(s,-64.5:64.5), ...
                histcounts(c,-16.5:15.5),histcounts(q,-.5:15.5),nnz(a.active(idx))];
        end
        assert(isequal(sum(rows{i}(:,1:4),1),o.clip));
    end
    data=struct('coef',o.coef,'rows',vertcat(rows{:}));
    f=fopen(t.output,'w'); fprintf(f,'%s\n',jsonencode(data)); fclose(f);
end
end
