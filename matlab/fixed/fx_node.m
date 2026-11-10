function y=fx_node(x,fmt,name)
%FX_NODE Quantization boundary from physical values to integer payloads.
if isa(x,'fx_value'),y=fx_quant(x,fmt,name);return;end
y=fx_pack(fx_quant(x,fmt,name),fmt);
end
