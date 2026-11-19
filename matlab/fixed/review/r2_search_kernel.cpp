#include "mex.h"
#include <cstdint>
#include <algorithm>

using i64 = std::int64_t;
struct Quantizer {
    int shift;
    i64 lo, hi;
    i64 apply(i64 x, unsigned& overflow) const {
        if (shift > 0) x = (x + (i64(1) << (shift-1))) >> shift;
        if (shift < 0) x *= (i64(1) << -shift);
        if (x < lo || x > hi) ++overflow;
        return std::max(lo,std::min(hi,x));
    }
};
Quantizer make(int shift,int width) {
    const i64 limit = i64(1) << (width-1);
    return {shift,-limit,limit-1};
}
void mexFunction(int nlhs,mxArray *lhs[],int nrhs,const mxArray *rhs[]) {
    if (nrhs!=5 || nlhs!=2) mexErrMsgIdAndTxt("r2:args","Invalid arguments.");
    const auto* rx=mxGetComplexDoubles(rhs[0]);
    const auto* pn=mxGetComplexDoubles(rhs[1]);
    const double* delay=mxGetDoubles(rhs[2]);
    const double* v=mxGetDoubles(rhs[3]);
    const unsigned nc=v[0], segments=v[1], stride=v[2];
    const int mfW=v[3], mfF=v[4], accW=v[5], accF=v[6], enW=v[7], enF=v[8];
    const int pnF=mxGetScalar(rhs[4]);
    const mwSize nDelays=mxGetNumberOfElements(rhs[2]);
    const auto product = make(pnF,mfW);
    const auto acc = make(mfF-accF,accW);
    const auto clampAcc = make(0,accW);
    const auto scaled = make(accF+11-mfF,mfW);
    const auto square = make(2*mfF-enF,enW);
    const auto energy = make(0,enW);
    lhs[0]=mxCreateDoubleMatrix(nDelays,1,mxREAL);
    double* out=mxGetDoubles(lhs[0]);
    unsigned anyOverflow=0;
    for (mwSize d=0;d<nDelays;++d) {
        unsigned chip=0;
        unsigned pos=static_cast<unsigned>(delay[d]);
        i64 total=0;
        for(unsigned m=0;m<segments;++m) {
            i64 re=0, im=0;
            for(unsigned j=0;j<nc;++j) {
                const i64 ar=rx[pos].real, ai=rx[pos].imag;
                const i64 br=pn[chip].real, bi=pn[chip].imag;
                const i64 dr=product.apply(ar*br-ai*bi,anyOverflow);
                const i64 di=product.apply(ar*bi+ai*br,anyOverflow);
                re=clampAcc.apply(re+acc.apply(dr,anyOverflow),anyOverflow);
                im=clampAcc.apply(im+acc.apply(di,anyOverflow),anyOverflow);
                ++chip;
                pos+=stride;
            }
            re=scaled.apply(re,anyOverflow);
            im=scaled.apply(im,anyOverflow);
            total=energy.apply(total+square.apply(re*re+im*im,anyOverflow),anyOverflow);
        }
        out[d]=static_cast<double>(total);
    }
    lhs[1]=mxCreateDoubleScalar(anyOverflow);
}
