function rx8_invalid()
% Both readers must reject the same malformed tables.
root = fileparts(fileparts(fileparts(fileparts(fileparts(mfilename('fullpath'))))));
addpath(fullfile(root,'matlab','link_fx'));
cases = dir(fullfile(root,'results','link-rx8','width','invalid','*.json'));
assert(~isempty(cases));
for item = cases.'
    try
        link_fx_config(struct('widthTable',fullfile(item.folder,item.name),'allFixed',true));
    catch err
        fprintf('PASS,%s,%s\n',item.name,err.message);
        continue;
    end
    error('Unexpected valid table %s',item.name);
end
end
