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
// FILE NAME: hsf1_postproc.sv
// AUTHOR:    Onodera Tsusaki
// EMAIL:     apertureelectronic@outlook.com
//-------------------------------------------------------------------------
// RELEASE VERSION: 0.4
// VERSION DESCRIPTION: Add EN_DAZ_FTZ_MODE support
//-------------------------------------------------------------------------
// RELEASES:
// VERSION    AUTHOR        RELEASE DATE  DESCRIPTION
// 0.1a0      O. Tsusaki    2025/11/27    First Edition
// 0.1a1      O. Tsusaki    2025/11/30    Move LZC to ALU stage
// 0.2        O. Tsusaki    2026/11/23    Move overflow handling to post-proc
// 0.3        O. Tsusaki    2026/12/16    Postprocess datapath optimization
//                                        - Run radix-4 left shifting (shift >= 2)
//                                          in parallel with GRS rounding and
//                                          exponent carry (shift <= 1) instead of
//                                          chaining them serially.
//                                        - Move lzc < exp comparison to this stage
//                                          and decode shift-path selection directly
//                                          from hidden bit, exponent, and LZC.
//                                        - Check overflow directly from exponent
//                                          input and rounding carry without waiting
//                                          for exponent subtraction.
//                                        - Drive NaN/Inf exception outputs from
//                                          propagated flags instead of running BVD
//                                          on the packed result.
// 0.4        O. Tsusaki    2026/12/16    Add EN_DAZ_FTZ_MODE support
//                                        - Flush underflowing results (lzc >= exp)
//                                          to signed zero when DAZ/FTZ is enabled.
//                                        - Drive left-shift amount directly from
//                                          LZC, removing exp range checks and
//                                          lzc < exp from the shifter path.
//-------------------------------------------------------------------------
// PURPOSE: Postprocess stage of pipelined floating point adder
//
//-------------------------------------------------------------------------
// PARAMETERS:
// PARAMETER NAME  RANGE           DESCRIPTION             DEFAULT VALUE
// EXPONENT_WIDTH  1-32            Exponent bit width      8
// MANTISSA_WIDTH  1-128           Mantissa bit width      23
// FP_ROUND_MODE   fp_round_mode_e Floating point rounding FP_ROUND_MODE_TIES_TO_EVEN
//                                 mode
// EN_DAZ_FTZ_MODE bool_e          Enable DAZ/FTZ mode     BOOL_FALSE
//-FHDR--------------------------------------------------------------------

`include "hs_ifr_global.svh"
`include "hsf1_macros.svh"

`ifndef USE_DEFAULT_NETTYPE_WIRE
`default_nettype none
`else
`default_nettype wire
`endif

// Postprocess stage of pipelined floating point adder
module hsf1_postproc
import hsf1_typedef_pkg::*;
import hs_ifr_misc_typedefs_pkg::*;
#(
    parameter int             EXPONENT_WIDTH  = 8,
    parameter int             MANTISSA_WIDTH  = 23,
    parameter fp_round_mode_e FP_ROUND_MODE   = FP_ROUND_MODE_TIES_TO_EVEN,
    parameter bool_e          EN_DAZ_FTZ_MODE = BOOL_FALSE,
    `LP_MODULE int OP_WIDTH       = 1 + EXPONENT_WIDTH + MANTISSA_WIDTH,
    `LP_MODULE int LZC_DATA_WIDTH = MANTISSA_WIDTH + 2,
    `LP_MODULE int LZC_WIDTH      = $clog2(LZC_DATA_WIDTH + 1),
    `LP_MODULE int SFT_WIDTH      = (EXPONENT_WIDTH < LZC_WIDTH) ? EXPONENT_WIDTH : LZC_WIDTH
)
(
    // Result under process input from ALU
    input  logic             [MANTISSA_WIDTH:0]     mant_in,
    input  logic             [EXPONENT_WIDTH - 1:0] exp_in,
    input  logic             [SFT_WIDTH - 1:0]      exp_limit_in,

    // LZC input
    input  logic             [LZC_WIDTH - 1:0]      lzc_in,

    // Flags
    input  alu_flags_s                              flags_in,

    // Output
    output logic             [OP_WIDTH - 1:0]       result_out,
    output exception_flags_s                        exception_out
);

`HSF1_FP_TYPEDEF(EXPONENT_WIDTH, MANTISSA_WIDTH);
`HSF1_MANTISSA_TYPEDEF(MANTISSA_WIDTH);
`HSF1_EXPONENT_TYPEDEF(EXPONENT_WIDTH);
`HSF1_EXT_MANT_TYPEDEF(MANTISSA_WIDTH);

localparam       fp_exp_t MAX_EXPONENT  = {EXPONENT_WIDTH{1'b1}};
localparam       fp_exp_t EDGE_EXPONENT = MAX_EXPONENT - fp_exp_t'(1);

typedef logic [LZC_WIDTH - 1:0]          lzc_t;
typedef logic [SFT_WIDTH - 1:0]          sft_t;
typedef logic [$bits(fp_ext_mant_t) : 0] sft_guard_mant_t;

// For linter
logic                     _unused_ok;

// Normalization shift control
logic                     hidden_bit;
logic                     lzc_lt_exp;
sft_t                     lshift_amount;
logic                     sft_ge_2;
logic                     sft_eq_1;

// Rounding path (shift <= 1)
fp_ext_mant_t             mant_sft01;
grs_s                     grs_sft01;
fp_ext_mant_t             rnd_mant;
logic                     grs_rnd_up;
logic                     exp_carry;
logic                     eff_exp_carry;

// Left-shift path (shift >= 2)
sft_guard_mant_t          lshifted_ext;
fp_mant_t                 lshifted_mant;

// Exponent, overflow/underflow, and packed result
fp_exp_t                  ralign_exp;
fp_exp_t                  result_exp;
fp_mant_t                 result_mant;
logic                     finite_udfl;
logic                     finite_ovfl;
logic                     ovfl_to_inf;
fp_s                      result_fp;

assign hidden_bit           = mant_in[MANTISSA_WIDTH];

// Compare LZC against exponent
`GENERATE_START
if (EXPONENT_WIDTH > LZC_WIDTH) begin : g_exp_wider_than_lzc
    logic exp_high_nonzero;

    assign exp_high_nonzero = |exp_in[EXPONENT_WIDTH - 1:LZC_WIDTH];
    assign lzc_lt_exp       = exp_high_nonzero || (lzc_in < exp_in[LZC_WIDTH - 1:0]);
end : g_exp_wider_than_lzc
else begin : g_exp_narrower_or_eq_lzc
    assign lzc_lt_exp       = lzc_in < lzc_t'(exp_in);
end : g_exp_narrower_or_eq_lzc

if (EN_DAZ_FTZ_MODE == BOOL_FALSE) begin : g_prec_norm_ctrl
    logic exp_gt_one;
    logic exp_ge_3;
    logic need_lshift;

    if (EXPONENT_WIDTH > 1) begin : g_exp_range_gt1
        assign exp_gt_one = exp_in >= fp_exp_t'(2);
        assign exp_ge_3   = exp_in >= fp_exp_t'(3);
    end : g_exp_range_gt1
    else begin : g_exp_range_eq1
        assign exp_gt_one = 1'b0;
        assign exp_ge_3   = 1'b0;
    end : g_exp_range_eq1

    assign need_lshift      = !hidden_bit && exp_gt_one;
    assign sft_ge_2         = !hidden_bit && exp_ge_3 && (|lzc_in[LZC_WIDTH - 1:1]);
    assign sft_eq_1         = need_lshift && !sft_ge_2;
    assign finite_udfl      = 1'b0;

    always_comb begin : lshift_amount_sel
        if (need_lshift) begin
            lshift_amount = lzc_lt_exp ? lzc_in[SFT_WIDTH - 1:0] : exp_limit_in;
        end
        else begin
            lshift_amount = '0;
        end
    end : lshift_amount_sel
end : g_prec_norm_ctrl
else begin : g_ftz_norm_ctrl
    assign sft_ge_2         = !hidden_bit && (|lzc_in[LZC_WIDTH - 1:1]);
    assign sft_eq_1         = !hidden_bit && !(|lzc_in[LZC_WIDTH - 1:1]);
    assign lshift_amount    = lzc_in[SFT_WIDTH - 1:0];
    assign finite_udfl      = !hidden_bit && !lzc_lt_exp;
end : g_ftz_norm_ctrl
`GENERATE_END

// Rounding path (shift <= 1)
assign mant_sft01           = sft_eq_1 ?
    {mant_in[MANTISSA_WIDTH - 1:0], flags_in.grs.guard} : mant_in;

assign grs_sft01            = sft_eq_1 ?
    '{guard: flags_in.grs.round, round: flags_in.grs.sticky, sticky: 1'b0} : flags_in.grs;

hsf1_grs_round
#(
    .MANTISSA_WIDTH(MANTISSA_WIDTH),
    .FP_ROUND_MODE (FP_ROUND_MODE )
)
grs_round_inst
(
    .sign_in     (flags_in.result_sign),
    .ext_mant_in (mant_sft01          ),
    .grs_in      (grs_sft01           ),
    .rnd_mant_out(rnd_mant            ),
    .rnd_cout    (                    ),
    .rnd_up_out  (grs_rnd_up          )
);

// Exponent carry from rounding
assign exp_carry            = (&mant_sft01[MANTISSA_WIDTH - 1:0]) && grs_rnd_up;
assign eff_exp_carry        = !sft_ge_2 && exp_carry;

// Left shifter for shift >= 2
hsf1_lshift
#(
    .DATA_WIDTH      (LZC_DATA_WIDTH),
    .SFT_AMOUNT_WIDTH(SFT_WIDTH     ),
    .RADIX_EXP2      (2             )
)
lshift_inst
(
    .data_in ({mant_in, flags_in.grs.guard}),
    .sft_in  (lshift_amount                ),
    .data_out(lshifted_ext                 )
);

assign lshifted_mant        = lshifted_ext[1 +: MANTISSA_WIDTH];

// Normalized exponent prior to rounding carry
`GENERATE_START
if (EN_DAZ_FTZ_MODE == BOOL_FALSE) begin : g_prec_ralign_exp
    always_comb begin : ralign_exp_sel
        if (hidden_bit) begin
            ralign_exp = exp_in;
        end
        else if (lzc_lt_exp) begin
            ralign_exp = exp_in - fp_exp_t'(lzc_in);
        end
        else begin
            // Subnormal result
            ralign_exp = '0;
        end
    end : ralign_exp_sel
end : g_prec_ralign_exp
else begin : g_ftz_ralign_exp
    assign ralign_exp       = hidden_bit ? exp_in : (exp_in - fp_exp_t'(lzc_in));
end : g_ftz_ralign_exp
`GENERATE_END

// Overflow detection
`GENERATE_START
if (EXPONENT_WIDTH > 1) begin : g_multi_bit_exp_ovfl
    assign finite_ovfl      = !flags_in.result_pass && !flags_in.mant_sum_zero && hidden_bit &&
        ((exp_in == MAX_EXPONENT) || (exp_carry && (exp_in == EDGE_EXPONENT)));
end : g_multi_bit_exp_ovfl
else begin : g_single_bit_exp_ovfl
    assign finite_ovfl      = !flags_in.result_pass && !flags_in.mant_sum_zero &&
        (hidden_bit ? (exp_in == MAX_EXPONENT) : eff_exp_carry);
end : g_single_bit_exp_ovfl
`GENERATE_END

assign ovfl_to_inf          = (FP_ROUND_MODE == FP_ROUND_MODE_TIES_TO_EVEN) ||
    ((FP_ROUND_MODE == FP_ROUND_MODE_TOWARD_POSITIVE) && !flags_in.result_sign) ||
    ((FP_ROUND_MODE == FP_ROUND_MODE_TOWARD_NEGATIVE) && flags_in.result_sign);

// Final exponent and mantissa
assign result_exp           = ralign_exp + fp_exp_t'(eff_exp_carry);
assign result_mant          = sft_ge_2 ? lshifted_mant : rnd_mant[MANTISSA_WIDTH - 1:0];

// Final packed output selection
always_comb begin : result_mux
    if (flags_in.result_pass) begin
        result_fp.sign     = flags_in.result_sign;
        result_fp.exp      = exp_in;
        result_fp.mantissa = mant_in[MANTISSA_WIDTH - 1:0];
    end
    else if (flags_in.mant_sum_zero) begin
        result_fp.sign     = (FP_ROUND_MODE == FP_ROUND_MODE_TOWARD_NEGATIVE);
        result_fp.exp      = '0;
        result_fp.mantissa = '0;
    end
    else if (finite_udfl) begin
        result_fp.sign     = flags_in.result_sign;
        result_fp.exp      = '0;
        result_fp.mantissa = '0;
    end
    else if (finite_ovfl) begin
        result_fp.sign     = flags_in.result_sign;
        result_fp.exp      = ovfl_to_inf ? MAX_EXPONENT : EDGE_EXPONENT;
        result_fp.mantissa = ovfl_to_inf ? '0 : '1;
    end
    else begin
        result_fp.sign     = flags_in.result_sign;
        result_fp.exp      = result_exp;
        result_fp.mantissa = result_mant;
    end
end : result_mux

assign result_out           = result_fp;

// Exception flags output
assign exception_out.is_nan = flags_in.result_pass && flags_in.pass_nan;
assign exception_out.is_inf = (flags_in.result_pass && flags_in.pass_inf) ||
    (!finite_udfl && finite_ovfl && ovfl_to_inf);

// For linter
`GENERATE_START
if (EN_DAZ_FTZ_MODE == BOOL_FALSE) begin : g_prec_unused_ok
    assign _unused_ok       = &{1'b0, rnd_mant[MANTISSA_WIDTH],
            lshifted_ext[MANTISSA_WIDTH + 1], lshifted_ext[0]};
end : g_prec_unused_ok
else begin : g_ftz_unused_ok
    assign _unused_ok       = &{1'b0, exp_limit_in, rnd_mant[MANTISSA_WIDTH],
            lshifted_ext[MANTISSA_WIDTH + 1], lshifted_ext[0]};
end : g_ftz_unused_ok
`GENERATE_END

endmodule : hsf1_postproc
