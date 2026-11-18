// Central fixed-point configuration for the stage-1 RTL.
// Widths include the sign bit. Values are stored as two's-complement integers.
package cdma_params_pkg;
  // Selected MATLAB preset: tx=6, adc=2, mf=4, search=3,
  // pilot=4, rake=4, soft=8 fractional bits where applicable.
  parameter int TX_SUM_W       = 5;
  parameter int TX_SUM_F       = 2;
  parameter int SIGNAL_W       = 9;
  parameter int SIGNAL_F       = 6;
  parameter int COEF_W         = 11;
  parameter int COEF_F         = 10;
  parameter int FIR_PRODUCT_W  = SIGNAL_W + COEF_W;
  parameter int FIR_PRODUCT_F  = SIGNAL_F + COEF_F;
  parameter int FIR_ACC_W      = 20;
  parameter int FIR_ACC_F      = FIR_PRODUCT_F;
  parameter int FIR_OUT_W      = 10;
  parameter int FIR_OUT_F      = 8;

  parameter int PILOT_ACC_W    = 23;
  parameter int PILOT_ACC_F    = SIGNAL_F;
  parameter int PILOT_OUT_W    = 9;
  parameter int PILOT_OUT_F    = SIGNAL_F;
  parameter int RAKE_ACC_W     = 16;
  parameter int RAKE_ACC_F     = SIGNAL_F;
  parameter int SOFT_W         = 14;
  parameter int SOFT_F         = 8;

  parameter int FIR_TAPS       = 48;
  parameter int WALSH_LEN      = 64;
  parameter int CHIPS_PER_BATCH = 98304;
endpackage
