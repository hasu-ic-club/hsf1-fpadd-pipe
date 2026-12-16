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
// FILE NAME: hsf1_fpadd_pipe.sv
// AUTHOR:    Onodera Tsusaki
// EMAIL:     apertureelectronic@outlook.com
//-------------------------------------------------------------------------
// RELEASE VERSION: 0.4
// VERSION DESCRIPTION: Add EN_DAZ_FTZ_MODE support
//-------------------------------------------------------------------------
// RELEASES:
// VERSION    AUTHOR        RELEASE DATE  DESCRIPTION
// 0.1a0      O. Tsusaki    2025/11/26    First Edition
// 0.1a1      O. Tsusaki    2025/11/30    Move right pre-align to preproc and
//                                        LZC to ALU stage
// 0.2        O. Tsusaki    2026/11/23    Fix corner cases for zero sign and overflow
// 0.3        O. Tsusaki    2026/12/16    Datapath and pipeline control optimization
//                                        - Replace intermediate skid buffers with
//                                          shared-enable DFF stages and a valid
//                                          shift register, keeping only one skid
//                                          buffer at the output to reduce area
//                                          and control fanout.
//                                        - Add EN_LAST_CTRL_PIPE to register READY
//                                          at the output stage for timing closure
//                                          in cascaded pipelines.
//                                        - Update inter-stage connections for the
//                                          optimized preproc, ALU, and postproc
//                                          stages.
// 0.4        O. Tsusaki    2026/12/16    Add EN_DAZ_FTZ_MODE support
//                                        - Add optional DAZ/FTZ parameter and
//                                          propagate it to preproc, ALU, and
//                                          postproc stages.
//-------------------------------------------------------------------------
// PURPOSE: Pipelined floating-point adder
//
//-------------------------------------------------------------------------
// PARAMETERS:
// PARAMETER NAME    RANGE           DESCRIPTION                    DEFAULT VALUE
// EXPONENT_WIDTH    1-32            Exponent bit width             8
// MANTISSA_WIDTH    1-128           Mantissa bit width             23
// FP_ROUND_MODE     fp_round_mode_e Floating point rounding mode   FP_ROUND_MODE_TIES_TO_EVEN
// EN_LAST_CTRL_PIPE bool_e          Register READY on last stage   BOOL_FALSE
// EN_DAZ_FTZ_MODE   bool_e          Enable DAZ/FTZ mode            BOOL_FALSE
//-FHDR--------------------------------------------------------------------

`include "hs_ifr_global.svh"
`include "hsf1_macros.svh"

`ifndef USE_DEFAULT_NETTYPE_WIRE
`default_nettype none
`else
`default_nettype wire
`endif

// Pipelined floating-point adder
module hsf1_fpadd_pipe
import hs_ifr_misc_typedefs_pkg::*;
import hsf1_typedef_pkg::*;
#(
    parameter int             EXPONENT_WIDTH    = 8,
    parameter int             MANTISSA_WIDTH    = 23,
    parameter fp_round_mode_e FP_ROUND_MODE     = FP_ROUND_MODE_TIES_TO_EVEN,
    parameter bool_e          EN_LAST_CTRL_PIPE = BOOL_FALSE,
    parameter bool_e          EN_DAZ_FTZ_MODE   = BOOL_FALSE,
    `LP_MODULE int OP_WIDTH = 1 + EXPONENT_WIDTH + MANTISSA_WIDTH
)
(
    // Clock & reset
    input  logic                  clk,
    input  logic                  aresetn,

    // Operators input (handshake)
    input  logic [OP_WIDTH - 1:0] op_a_in,
    input  logic [OP_WIDTH - 1:0] op_b_in,
    input  logic                  op_valid,
    output logic                  op_ready,

    // Result output (handshake)
    output logic [OP_WIDTH - 1:0] result_out,
    output logic                  result_valid,
    input  logic                  result_ready,

    // Exception output (sync with result)
    output logic                  exception_out,    // Indicate the result has exception value (NaN/Infinite)
    output logic                  nan_out,          // Indicate the result is NaN
    output logic                  inf_out           // Indicate the result is infinite
);

`HSF1_FP_TYPEDEF(EXPONENT_WIDTH, MANTISSA_WIDTH);
`HSF1_EXPONENT_TYPEDEF(EXPONENT_WIDTH);
`HSF1_EXT_MANT_TYPEDEF(MANTISSA_WIDTH);

localparam        int NUM_STAGES            = 3;
localparam        int NUM_STAGE_EXCEPT_SKID = NUM_STAGES - 1;
localparam        int ALIGNED_WIDTH         = MANTISSA_WIDTH + 1 + $bits(grs_s);
localparam        int LZC_DATA_WIDTH        = MANTISSA_WIDTH + 2;
localparam        int LZC_WIDTH             = $clog2(LZC_DATA_WIDTH + 1);
localparam        int SFT_WIDTH             = (EXPONENT_WIDTH < LZC_WIDTH) ? EXPONENT_WIDTH : LZC_WIDTH;

typedef logic [ALIGNED_WIDTH - 1:0] aligned_mant_t;
typedef logic [LZC_WIDTH - 1:0]     lzc_t;
typedef logic [SFT_WIDTH - 1:0]     sft_t;

// Packed structures for inter-stage data path
typedef struct packed
{
    fp_exp_t        exp_result;
    fp_ext_mant_t   mant_x;
    aligned_mant_t  mant_y_eff;
    preproc_flags_s flags;
} preproc_alu_dp_s;

typedef struct packed
{
    fp_exp_t      exp_result;
    sft_t         exp_limit;
    fp_ext_mant_t mant_result;
    lzc_t         lzc;
    alu_flags_s   flags;
} alu_postproc_dp_s;

typedef struct packed
{
    fp_s              result;
    exception_flags_s exception_flags;
} postproc_out_dp_s;

// Pipeline global enable
logic                 pipe_en;

// Inter-stage handshake
logic                 out_skid_valid;
logic                 out_skid_ready;

// Inter-stage data path
preproc_alu_dp_s      preproc_out;
preproc_alu_dp_s      alu_in;

alu_postproc_dp_s     alu_out;
alu_postproc_dp_s     postproc_in;

postproc_out_dp_s     postproc_out;
postproc_out_dp_s     output_dp;

// Pipeline control
hs_dpath_sfr_ce #(
    .RESET_VALUE(1'b0                 ),
    .LATENCY    (NUM_STAGE_EXCEPT_SKID),
    .DATA_TYPE  (logic                )
)
in_valid_sfr_inst (
    .clk    (clk           ),
    .aresetn(aresetn       ),
    .ce     (pipe_en       ),
    .din    (op_valid      ),
    .dout   (out_skid_valid)
);

assign pipe_en       = out_skid_ready || !out_skid_valid;
assign op_ready      = pipe_en;

// Stage I: Pre-process stage
hsf1_preproc
#(
    .EXPONENT_WIDTH (EXPONENT_WIDTH ),
    .MANTISSA_WIDTH (MANTISSA_WIDTH ),
    .FP_ROUND_MODE  (FP_ROUND_MODE  ),
    .EN_DAZ_FTZ_MODE(EN_DAZ_FTZ_MODE)
)
preproc_inst
(
    .op_a_in       (op_a_in               ),
    .op_b_in       (op_b_in               ),
    .mant_x_out    (preproc_out.mant_x    ),
    .mant_y_eff_out(preproc_out.mant_y_eff),
    .exp_result_out(preproc_out.exp_result),
    .flags_out     (preproc_out.flags     )
);

// Pipeline slice between pre-process and ALU
hs_unit_dff_noreset_ce #(
    .DATA_TYPE(preproc_alu_dp_s)
)
preproc_alu_pipe_inst
(
    .clk (clk        ),
    .ce  (pipe_en    ),
    .din (preproc_out),
    .dout(alu_in     )
);

// Stage II: ALU
hsf1_alu
#(
    .EXPONENT_WIDTH (EXPONENT_WIDTH ),
    .MANTISSA_WIDTH (MANTISSA_WIDTH ),
    .EN_DAZ_FTZ_MODE(EN_DAZ_FTZ_MODE)
)
alu_inst
(
    .mant_x_in      (alu_in.mant_x     ),
    .mant_y_eff_in  (alu_in.mant_y_eff ),
    .exp_result_in  (alu_in.exp_result ),
    .flags_in       (alu_in.flags      ),
    .exp_result_out (alu_out.exp_result),
    .exp_limit_out  (alu_out.exp_limit ),
    .mant_result_out(alu_out.mant_result),
    .mant_lzc_out   (alu_out.lzc       ),
    .flags_out      (alu_out.flags     )
);

// Pipeline slice between ALU and post-process
hs_unit_dff_noreset_ce #(
    .DATA_TYPE(alu_postproc_dp_s)
)
alu_postproc_pipe_inst
(
    .clk (clk        ),
    .ce  (pipe_en    ),
    .din (alu_out    ),
    .dout(postproc_in)
);

// Stage III: Post-process
hsf1_postproc
#(
    .EXPONENT_WIDTH (EXPONENT_WIDTH ),
    .MANTISSA_WIDTH (MANTISSA_WIDTH ),
    .FP_ROUND_MODE  (FP_ROUND_MODE  ),
    .EN_DAZ_FTZ_MODE(EN_DAZ_FTZ_MODE)
)
postproc_inst
(
    .mant_in      (postproc_in.mant_result     ),
    .exp_in       (postproc_in.exp_result      ),
    .exp_limit_in (postproc_in.exp_limit       ),
    .lzc_in       (postproc_in.lzc             ),
    .flags_in     (postproc_in.flags           ),
    .result_out   (postproc_out.result         ),
    .exception_out(postproc_out.exception_flags)
);

// Pipeline slice (final skid buffer) between post-process and output
hs_dpath_skid_buffer
#(
    .FULL_THROUGHPUT(BOOL_TRUE               ),
    .CTRL_PIPE      (EN_LAST_CTRL_PIPE       ),
    .DATA_PIPE      (BOOL_TRUE               ),
    .STROBE_UNIT    ($bits(postproc_out_dp_s)),
    .DATA_TYPE      (postproc_out_dp_s       )
)
postproc_out_pipe_inst
(
    .clk       (clk           ),
    .aresetn   (aresetn       ),
    .in_data   (postproc_out  ),
    .in_valid  (out_skid_valid),
    .in_last   ('0            ),
    .in_ready  (out_skid_ready),
    .in_strobe ('0            ),
    .out_data  (output_dp     ),
    .out_valid (result_valid  ),
    .out_last  (              ),
    .out_ready (result_ready  ),
    .out_strobe(              )
);

assign result_out    = output_dp.result;
assign exception_out = |output_dp.exception_flags;
assign nan_out       = output_dp.exception_flags.is_nan;
assign inf_out       = output_dp.exception_flags.is_inf;

endmodule : hsf1_fpadd_pipe
