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
// FILE NAME: hsf1_preproc.sv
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
//                                        to pre-proc stage for performance
//                                        optimization
// 0.2        O. Tsusaki    2026/11/23    Fix the output sign of both zero operands
//                                        in all rounding modes
// 0.3        O. Tsusaki    2026/12/16    Preprocess datapath optimization
//                                        - Swap operands by exponent only instead
//                                          of full magnitude, removing the mantissa
//                                          comparator from this stage.
//                                        - Compute both exponent differences in
//                                          parallel and select after compare to
//                                          shorten the path to the right shifter.
//                                        - Switch to a radix-4 narrow-input jam
//                                          right shifter for lower area and depth.
//                                        - Pre-invert the aligned Y operand for
//                                          subtraction at the end of this stage to
//                                          reduce logic depth in ALU.
//                                        - Multiplex packed special/bypass results
//                                          onto the X path so no separate bypass
//                                          bus is needed.
// 0.4        O. Tsusaki    2026/12/16    Add EN_DAZ_FTZ_MODE support
//-------------------------------------------------------------------------
// PURPOSE: Preprocess stage of pipelined floating point adder
//
//-------------------------------------------------------------------------
// PARAMETERS:
// PARAMETER NAME      RANGE           DESCRIPTION                 DEFAULT VALUE
// EXPONENT_WIDTH      1-32            Exponent bit width          8
// MANTISSA_WIDTH      1-128           Mantissa bit width          23
// FP_ROUND_MODE       fp_round_mode_e Floating point rounding     FP_ROUND_MODE_TIES_TO_EVEN
// EN_DAZ_FTZ_MODE     bool_e          Enable DAZ/FTZ mode         BOOL_FALSE
//-FHDR--------------------------------------------------------------------

`include "hs_ifr_global.svh"
`include "hsf1_macros.svh"

`ifndef USE_DEFAULT_NETTYPE_WIRE
`default_nettype none
`else
`default_nettype wire
`endif

// Preprocess stage of pipelined floating point adder
module hsf1_preproc
import hsf1_typedef_pkg::*;
import hs_ifr_misc_typedefs_pkg::*;
#(
    parameter int             EXPONENT_WIDTH  = 8,
    parameter int             MANTISSA_WIDTH  = 23,
    parameter fp_round_mode_e FP_ROUND_MODE   = FP_ROUND_MODE_TIES_TO_EVEN,
    parameter bool_e          EN_DAZ_FTZ_MODE = BOOL_FALSE,
    `LP_MODULE int OP_WIDTH      = 1 + EXPONENT_WIDTH + MANTISSA_WIDTH,
    `LP_MODULE int ALIGNED_WIDTH = MANTISSA_WIDTH + 1 + $bits(grs_s)
)
(
    // Input operands
    input  logic           [OP_WIDTH - 1:0]       op_a_in,
    input  logic           [OP_WIDTH - 1:0]       op_b_in,

    // Output operands
    // X: larger-exponent operand (or bypass mantissa)
    // Y: right-aligned effective operand (inverted for subtraction)
    output logic           [MANTISSA_WIDTH:0]     mant_x_out,
    output logic           [ALIGNED_WIDTH - 1:0]  mant_y_eff_out,

    // Exponent of X, or bypass exponent when result_pass = 1
    output logic           [EXPONENT_WIDTH - 1:0] exp_result_out,

    output preproc_flags_s                        flags_out
);

`HSF1_EXPONENT_TYPEDEF(EXPONENT_WIDTH);
`HSF1_FP_TYPEDEF(EXPONENT_WIDTH, MANTISSA_WIDTH);
`HSF1_EXT_MANT_TYPEDEF(MANTISSA_WIDTH);

typedef logic [ALIGNED_WIDTH - 1:0] aligned_mant_t;

// FP format structures
fp_s           op_a_fp;
fp_s           op_b_fp;
fp_s           pass_result_fp;

// Special/bypass resolution
logic          result_pass;
logic          pass_nan;
logic          pass_inf;

// Extended mantissa and fixed exponent
fp_ext_mant_t  ext_mant_a;
fp_ext_mant_t  ext_mant_b;
fp_exp_t       fixed_exp_a;
fp_exp_t       fixed_exp_b;

// Exponent comparison and differences
logic          b_exp_gt_a;
fp_exp_t       diff_ab;
fp_exp_t       diff_ba;
fp_exp_t       exp_diff;

// Swapped operands
fp_ext_mant_t  mant_x_swap;
fp_ext_mant_t  mant_y_swap;
fp_exp_t       exp_x_swap;
logic          sign_x_swap;
logic          sign_y_swap;
logic          add_sub;
aligned_mant_t mant_y_aligned;

assign op_a_fp               = fp_s'(op_a_in);
assign op_b_fp               = fp_s'(op_b_in);

// Special result generator for NaN / Inf / Zero bypasses
hsf1_sp_result_gen
#(
    .EXPONENT_WIDTH (EXPONENT_WIDTH ),
    .MANTISSA_WIDTH (MANTISSA_WIDTH ),
    .FP_ROUND_MODE  (FP_ROUND_MODE  ),
    .EN_DAZ_FTZ_MODE(EN_DAZ_FTZ_MODE)
)
sp_result_gen_inst
(
    .op_a_in    (op_a_in       ),
    .op_b_in    (op_b_in       ),
    .result_pass(result_pass   ),
    .pass_result(pass_result_fp),
    .pass_nan   (pass_nan      ),
    .pass_inf   (pass_inf      )
);

// Extract hidden bit and subnormal exponent
`GENERATE_START
if (EN_DAZ_FTZ_MODE == BOOL_FALSE) begin : g_prec_ext_mant
    logic exp_a_nonzero;
    logic exp_b_nonzero;

    assign exp_a_nonzero = |op_a_fp.exp;
    assign exp_b_nonzero = |op_b_fp.exp;
    assign ext_mant_a    = {exp_a_nonzero, op_a_fp.mantissa};
    assign ext_mant_b    = {exp_b_nonzero, op_b_fp.mantissa};
    assign fixed_exp_a   = exp_a_nonzero ? op_a_fp.exp : fp_exp_t'(1);
    assign fixed_exp_b   = exp_b_nonzero ? op_b_fp.exp : fp_exp_t'(1);
end : g_prec_ext_mant
else begin : g_daz_ext_mant
    assign ext_mant_a    = {1'b1, op_a_fp.mantissa};
    assign ext_mant_b    = {1'b1, op_b_fp.mantissa};
    assign fixed_exp_a   = op_a_fp.exp;
    assign fixed_exp_b   = op_b_fp.exp;
end : g_daz_ext_mant
`GENERATE_END

// Exponent comparison and parallel differences
assign b_exp_gt_a            = op_a_fp.exp < op_b_fp.exp;
assign diff_ab               = fixed_exp_a - fixed_exp_b;
assign diff_ba               = fixed_exp_b - fixed_exp_a;
assign exp_diff              = b_exp_gt_a ? diff_ba : diff_ab;

always_comb begin : op_swap
    if (b_exp_gt_a) begin
        mant_x_swap = ext_mant_b;
        mant_y_swap = ext_mant_a;
        exp_x_swap  = fixed_exp_b;
        sign_x_swap = op_b_fp.sign;
        sign_y_swap = op_a_fp.sign;
    end
    else begin
        mant_x_swap = ext_mant_a;
        mant_y_swap = ext_mant_b;
        exp_x_swap  = fixed_exp_a;
        sign_x_swap = op_a_fp.sign;
        sign_y_swap = op_b_fp.sign;
    end
end : op_swap

// Pre-align right shifter
hsf1_narrow_jam_rshift
#(
    .IN_DATA_WIDTH    (MANTISSA_WIDTH + 1),
    .OUT_DATA_WIDTH   (ALIGNED_WIDTH     ),
    .SFT_AMOUNT_WIDTH (EXPONENT_WIDTH    ),
    .RADIX_EXP2       (2                 ),
    .JAM_GRP_SIZE_EXP2(2                 )
)
pre_align_rshift_inst
(
    .data_in (mant_y_swap   ),
    .sft_in  (exp_diff      ),
    .data_out(mant_y_aligned)
);

// Subtraction pre-inversion on Y path
assign add_sub               = op_a_fp.sign ^ op_b_fp.sign;
assign mant_y_eff_out        = add_sub ? ~mant_y_aligned : mant_y_aligned;

// Bypass mux on X path
assign mant_x_out            = result_pass ? {1'b0, pass_result_fp.mantissa} : mant_x_swap;
assign exp_result_out        = result_pass ? pass_result_fp.exp : exp_x_swap;

assign flags_out.sign_x      = result_pass ? pass_result_fp.sign : sign_x_swap;
assign flags_out.sign_y      = sign_y_swap;
assign flags_out.add_sub     = add_sub;
assign flags_out.result_pass = result_pass;
assign flags_out.pass_nan    = pass_nan;
assign flags_out.pass_inf    = pass_inf;

endmodule : hsf1_preproc
