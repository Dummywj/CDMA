// Hardware-friendly Searcher primitives. The coherent correlator itself is
// fed by a streaming despreader. Energy is Re^2+Im^2 and contains no sqrt.
module cdma_searcher_energy #(
  parameter int COHERENT_W = 18,
  parameter int COHERENT_F = 4,
  parameter int ENERGY_W = 32,
  parameter int ENERGY_F = 8
) (
  input  logic signed [COHERENT_W-1:0] coherent_re,
  input  logic signed [COHERENT_W-1:0] coherent_im,
  input  logic                         coherent_valid,
  output logic                         energy_valid,
  output logic signed [ENERGY_W-1:0]   energy,
  output logic                         saturated
);
  localparam int SQUARE_W = 2*COHERENT_W + 1;
  localparam int DROP = 2*COHERENT_F - ENERGY_F;
  logic signed [2*COHERENT_W-1:0] re_sq, im_sq;
  logic signed [SQUARE_W-1:0] raw_energy;
  logic signed [ENERGY_W-1:0] quant_energy;
  logic sat_q;
  always_comb begin
    re_sq = coherent_re * coherent_re;
    im_sq = coherent_im * coherent_im;
    raw_energy = {{(SQUARE_W-2*COHERENT_W){1'b0}}, re_sq} +
                 {{(SQUARE_W-2*COHERENT_W){1'b0}}, im_sq};
  end
  cdma_quantize #(.IN_W(SQUARE_W),.OUT_W(ENERGY_W),.DROP(DROP)) qenergy(
    .din(raw_energy), .dout(quant_energy), .saturated(sat_q)
  );
  always_comb begin
    energy_valid = coherent_valid;
    energy = quant_energy;
    saturated = coherent_valid & sat_q;
  end
endmodule

// Peak detector for candidate energies. floor_energy is the non-coherent
// noise-floor mean supplied by the segment accumulator. The lock threshold is
// a power-of-two multiplier, so the decision path uses only a shift/compare.
module cdma_searcher_peak #(
  parameter int ENERGY_W = 32,
  parameter int INDEX_W = 12,
  parameter int THRESH_SHIFT = 1,
  parameter int MIN_SEPARATION = 4
) (
  input  logic                         clk,
  input  logic                         rst,
  input  logic                         candidate_valid,
  input  logic                         candidate_last,
  input  logic [INDEX_W-1:0]           candidate_index,
  input  logic signed [ENERGY_W-1:0]   candidate_energy,
  input  logic signed [ENERGY_W-1:0]   floor_energy,
  output logic                         result_valid,
  output logic                         lock,
  output logic [INDEX_W-1:0]           peak_index,
  output logic [INDEX_W-1:0]           second_index,
  output logic [INDEX_W-1:0]           strongest_index
);
  logic signed [ENERGY_W-1:0] peak_value, second_value;
  logic [INDEX_W-1:0] peak_idx_reg, second_idx_reg, strongest_idx_reg;
  logic signed [ENERGY_W-1:0] threshold;
  logic signed [ENERGY_W-1:0] peak_for_result, second_for_result;
  logic [INDEX_W-1:0] peak_idx_next, second_idx_next;
  logic signed [ENERGY_W-1:0] peak_value_next, second_value_next;
  integer separation;

  always_comb begin
    threshold = floor_energy <<< THRESH_SHIFT;
    peak_value_next = peak_value;
    second_value_next = second_value;
    peak_idx_next = peak_idx_reg;
    second_idx_next = second_idx_reg;
    if (candidate_valid) begin
      if (candidate_index >= peak_idx_reg)
        separation = $unsigned(candidate_index) - $unsigned(peak_idx_reg);
      else
        separation = -($unsigned(peak_idx_reg) - $unsigned(candidate_index));
      if (candidate_energy > peak_value) begin
        second_value_next = peak_value;
        second_idx_next = peak_idx_reg;
        peak_value_next = candidate_energy;
        peak_idx_next = candidate_index;
      end else if ((candidate_energy > second_value) &&
                   ((separation >= MIN_SEPARATION) || (separation <= -MIN_SEPARATION))) begin
        second_value_next = candidate_energy;
        second_idx_next = candidate_index;
      end
    end
    peak_for_result = candidate_last ? peak_value_next : peak_value;
    second_for_result = candidate_last ? second_value_next : second_value;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      peak_value <= '0;
      second_value <= '0;
      peak_idx_reg <= '0;
      second_idx_reg <= '0;
      strongest_idx_reg <= '0;
      result_valid <= 1'b0;
      lock <= 1'b0;
      peak_index <= '0;
      second_index <= '0;
      strongest_index <= '0;
    end else begin
      result_valid <= 1'b0;
      if (candidate_valid) begin
        peak_value <= peak_value_next;
        second_value <= second_value_next;
        peak_idx_reg <= peak_idx_next;
        second_idx_reg <= second_idx_next;
        strongest_idx_reg <= peak_idx_next;
        if (candidate_last) begin
          result_valid <= 1'b1;
          peak_index <= peak_idx_next;
          second_index <= second_idx_next;
          strongest_index <= peak_idx_next;
          lock <= (peak_for_result >= threshold);
          peak_value <= '0;
          second_value <= '0;
          peak_idx_reg <= '0;
          second_idx_reg <= '0;
        end
      end
    end
  end
endmodule
