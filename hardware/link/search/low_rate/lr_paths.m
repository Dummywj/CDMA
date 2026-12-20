function root=lr_paths()
root=fileparts(fileparts(fileparts(fileparts(fileparts(mfilename('fullpath'))))));
paths={'matlab/link','matlab/link_fx','matlab/link_noise','results/link-verify/fast', ...
    'hardware/link/search/bisect_extreme','results/link-search/bisect_extreme/fast', ...
    'hardware/link/search/eight_bit','results/link-8bit/model','results/link-low-rate/model'};
for i=1:numel(paths), addpath(fullfile(root,paths{i})); end
end
