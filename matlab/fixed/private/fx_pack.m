function y=fx_pack(v,fmt)
% Preserve MATLAB's complex storage flag even for zero imaginary components.
q=real(v)*2^fmt.F;
if ~isreal(v),q=complex(q,imag(v)*2^fmt.F);end
y=fx_value(q,fmt);
end
