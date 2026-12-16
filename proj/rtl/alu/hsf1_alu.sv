//+FHDR--------------------------------------------------------------------
// Copyright 2025-2026 Hasunosora IC Design Club
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
// Licensed under the Solderpad Hardware License v 2.1 (the "License");
// you may not use this file except in compliance with the License, or,
// at your option, the Apache License version 2.0.
// You may obtain a copy of the License at
// https://solderpad.org/licenses/SHL-2.1/
//-------------------------------------------------------------------------
// FILE NAME: hsf1_alu.sv
// AUTHOR:    Onodera Tsusaki
// EMAIL:     apertureelectronic@outlook.com
//-------------------------------------------------------------------------
// RELEASE VERSION: 0.4
// VERSION DESCRIPTION: Add EN_DAZ_FTZ_MODE support
//-------------------------------------------------------------------------
// RELEASES:
// VERSION    AUTHOR        RELEASE DATE  DESCRIPTION
// 0.1a0      O. Tsusaki    2025/11/26    First Edition
// 0.1a1      O. Tsusaki    2025/11/30    Move right pre-align of Y's mantissa
//                                        to pre-proc stage; move LZC to ALU stage
// 0.2        O. Tsusaki    2026/11/23    Defer overflow-to-infinity handling to post-proc
// 0.3        O. Tsusaki    2026/12/16    ALU datapath optimization
//                                        - Use two parallel adders (cin = 0/1) to
//                                          resolve add/subtract magnitude without
//                                          pre-comparing mantissas in preproc.
//                                        - Switch to a hierarchical block LZC run
//                                          directly on the sum magnitude, removing
//                                          the carry-out mux before LZC.
//                                        - Precompute exp + 1 and shift limit in
//                                          parallel with mantissa addition.
//                                        - Narrow the bypass mux to only the
//                                          mantissa fraction bits.
// 0.4        O. Tsusaki    2026/12/16    Add EN_DAZ_FTZ_MODE support
//-------------------------------------------------------------------------
// PURPOSE: Arithmetic logic unit (stage) for pipelined floating point adder
//
//-------------------------------------------------------------------------
// PARAMETERS:
// PARAMETER NAME  RANGE           DESCRIPTION             DEFAULT VALUE
// EXPONENT_WIDTH  1-32            Exponent bit width      8
// MANTISSA_WIDTH  1-128           Mantissa bit width      23
// EN_DAZ_FTZ_MODE bool_e          Enable DAZ/FTZ mode     BOOL_FALSE
//-FHDR--------------------------------------------------------------------

`include "hs_ifr_global.svh"
`include "hsf1_macros.svh"

`ifndef USE_DEFAULT_NETTYPE_WIRE
`default_nettype none
`else
`default_nettype wire
`endif

// Arithmetic logic unit (stage) for pipelined floating point adder
module hsf1_alu
import hsf1_typedef_pkg::*;
import hs_ifr_misc_typedefs_pkg::*;
#(
    parameter int    EXPONENT_WIDTH  = 8,
    parameter int    MANTISSA_WIDTH  = 23,
    parameter bool_e EN_DAZ_FTZ_MODE = BOOL_FALSE,
    `LP_MODULE int ALIGNED_WIDTH  = MANTISSA_WIDTH + 1 + $bits(grs_s),
    `LP_MODULE int LZC_DATA_WIDTH = MANTISSA_WIDTH + 2,
    `LP_MODULE int LZC_WIDTH      = $clog2(LZC_DATA_WIDTH + 1),
    `LP_MODULE int SFT_WIDTH      = (EXPONENT_WIDTH < LZC_WIDTH) ? EXPONENT_WIDTH : LZC_WIDTH
)
(
    // Input operands from Preproc
    input  logic           [MANTISSA_WIDTH:0]     mant_x_in,
    input  logic           [ALIGNED_WIDTH - 1:0]  mant_y_eff_in,
    input  logic           [EXPONENT_WIDTH - 1:0] exp_result_in,
    input  preproc_flags_s                        flags_in,

    // Outputs to Postproc
    output logic           [EXPONENT_WIDTH - 1:0] exp_result_out,
    output logic           [SFT_WIDTH - 1:0]      exp_limit_out,
    output logic           [MANTISSA_WIDTH:0]     mant_result_out,
    output logic           [LZC_WIDTH - 1:0]      mant_lzc_out,
    output alu_flags_s                            flags_out
);

`HSF1_EXT_MANT_TYPEDEF(MANTISSA_WIDTH);
`HSF1_EXPONENT_TYPEDEF(EXPONENT_WIDTH);

typedef logic [ALIGNED_WIDTH - 1:0] aligned_mant_t;
typedef logic [LZC_WIDTH - 1:0]     lzc_t;
typedef logic [SFT_WIDTH - 1:0]     sft_t;

// Core adder operands and results
aligned_mant_t op_x_ext;
aligned_mant_t sum_non_carry;
aligned_mant_t sum_carry;
logic          adder_cout_0;

// Sign-magnitude resolution
logic          sum_carry_out;
logic          mant_is_neg;
aligned_mant_t sum_mag;

// Precomputed exponent candidate
fp_exp_t       exp_plus1;

// Leading-zero counter outputs
lzc_t          mant_sum_lzc;
logic          lzc_all_zero;

// Mantissa sum prior to bypass mux
fp_ext_mant_t  mant_sum;

assign op_x_ext                              = {mant_x_in, {$bits(grs_s){1'b0}}};

// Dual parallel core adders (cin = 0 and cin = 1)
hsf1_cadder
#(
    .DATA_WIDTH(ALIGNED_WIDTH)
)
cadder_non_carry_inst
(
    .op_a_in   (mant_y_eff_in),
    .op_b_in   (op_x_ext     ),
    .carry_in  (1'b0         ),
    .invert_a  (1'b0         ),
    .result_out(sum_non_carry),
    .carry_out (adder_cout_0 )
);

hsf1_cadder
#(
    .DATA_WIDTH(ALIGNED_WIDTH)
)
cadder_carry_inst
(
    .op_a_in   (mant_y_eff_in),
    .op_b_in   (op_x_ext     ),
    .carry_in  (1'b1         ),
    .invert_a  (1'b0         ),
    .result_out(sum_carry    ),
    .carry_out (             )
);

// Resolve carry-out, negation flag, and magnitude
assign sum_carry_out                         = !flags_in.add_sub && adder_cout_0;
assign mant_is_neg                           = flags_in.add_sub && !adder_cout_0;

always_comb begin : sum_mag_sel
    if (mant_is_neg) begin
        sum_mag = ~sum_non_carry;
    end
    else if (flags_in.add_sub) begin
        sum_mag = sum_carry;
    end
    else begin
        sum_mag = sum_non_carry;
    end
end : sum_mag_sel

// Leading-zero counter
hsf1_hblzc
#(
    .DATA_WIDTH        (LZC_DATA_WIDTH),
    .LZC_BLK_WIDTH_EXP2(3             )
)
lzc_inst
(
    .din     (sum_mag[ALIGNED_WIDTH - 1:2]),
    .lzc     (mant_sum_lzc                ),
    .all_zero(lzc_all_zero                )
);

assign mant_lzc_out                          = mant_sum_lzc;
assign flags_out.mant_sum_zero               = lzc_all_zero && !sum_carry_out;

// Exponent adjustment and shift limit
assign exp_plus1                             = exp_result_in + fp_exp_t'(1);
assign exp_result_out                        = (!flags_in.result_pass && sum_carry_out) ? exp_plus1 : exp_result_in;

`GENERATE_START
if (EN_DAZ_FTZ_MODE == BOOL_FALSE) begin : g_prec_exp_limit
    assign exp_limit_out = exp_result_in[SFT_WIDTH - 1:0] - sft_t'(1);
end : g_prec_exp_limit
else begin : g_ftz_exp_limit
    assign exp_limit_out = '0;
end : g_ftz_exp_limit
`GENERATE_END

// Mantissa sum and GRS extraction
always_comb begin : mant_grs_sel
    if (sum_carry_out) begin
        // Right shift by 1 bit on addition carry-out
        mant_sum             = {1'b1, sum_mag[$bits(grs_s) + 1 +: MANTISSA_WIDTH]};
        flags_out.grs.guard  = sum_mag[3];
        flags_out.grs.round  = sum_mag[2];
        flags_out.grs.sticky = |sum_mag[1:0];
    end
    else begin
        mant_sum             = sum_mag[$bits(grs_s) +: (MANTISSA_WIDTH + 1)];
        flags_out.grs.guard  = sum_mag[2];
        flags_out.grs.round  = sum_mag[1];
        flags_out.grs.sticky = sum_mag[0];
    end
end : mant_grs_sel

// Bypass mantissa mux
assign mant_result_out[MANTISSA_WIDTH]       = mant_sum[MANTISSA_WIDTH];
assign mant_result_out[MANTISSA_WIDTH - 1:0] = flags_in.result_pass ?
    mant_x_in[MANTISSA_WIDTH - 1:0] : mant_sum[MANTISSA_WIDTH - 1:0];

// Pass flags
assign flags_out.result_pass                 = flags_in.result_pass;
assign flags_out.result_sign                 = (!flags_in.result_pass && mant_is_neg) ? flags_in.sign_y : flags_in.sign_x;
assign flags_out.pass_nan                    = flags_in.pass_nan;
assign flags_out.pass_inf                    = flags_in.pass_inf;

endmodule : hsf1_alu
