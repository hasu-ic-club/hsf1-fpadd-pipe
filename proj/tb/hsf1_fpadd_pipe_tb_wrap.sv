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
// FILE NAME: hsf1_fpadd_pipe_tb_wrap.sv
// AUTHOR:    Onodera Tsusaki
// EMAIL:     apertureelectronic@outlook.com
//-------------------------------------------------------------------------
// RELEASE VERSION: 0.3
// VERSION DESCRIPTION: Add EN_DAZ_FTZ_MODE parameter
//-------------------------------------------------------------------------
// RELEASES:
// VERSION    AUTHOR        RELEASE DATE  DESCRIPTION
// 0.1        O. Tsusaki    2026/11/23    Initial version
// 0.2        O. Tsusaki    2026/12/16    Add debug parameter outputs
// 0.3        O. Tsusaki    2026/12/16    Add EN_DAZ_FTZ_MODE parameter and output
//-------------------------------------------------------------------------
// PURPOSE: Cocotb testbench DUV wrapper for HSF1
//          This wrapper solves the problem that FP_ROUND_MODE cannot be passed
//          as an enumerated item in some simulators
//-------------------------------------------------------------------------
// PARAMETERS:
// PARAMETER NAME    RANGE           DESCRIPTION                    DEFAULT VALUE
// EXPONENT_WIDTH    1-32            Exponent bit width             8
// MANTISSA_WIDTH    1-128           Mantissa bit width             23
// FP_ROUND_MODE     int             Floating point rounding mode   0 (RNE)
// EN_LAST_CTRL_PIPE int             Register READY on last stage   0
// EN_DAZ_FTZ_MODE   int             Enable DAZ/FTZ mode            0
//-FHDR--------------------------------------------------------------------

`include "hs_ifr_global.svh"
`include "hsf1_macros.svh"

`ifndef USE_DEFAULT_NETTYPE_WIRE
`default_nettype none
`else
`default_nettype wire
`endif

module hsf1_fpadd_pipe_tb_wrap
import hs_ifr_misc_typedefs_pkg::bool_e;
import hsf1_typedef_pkg::fp_round_mode_e;
#(
    parameter int EXPONENT_WIDTH    = 8,
    parameter int MANTISSA_WIDTH    = 23,
    parameter int FP_ROUND_MODE     = 0,
    parameter int EN_LAST_CTRL_PIPE = 0,
    parameter int EN_DAZ_FTZ_MODE   = 0,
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
    output logic                  exception_out,    // Indicate the result has exception value (NaN/infinite)
    output logic                  nan_out,          // Indicate the result is NaN
    output logic                  inf_out,          // Indicate the result is infinite

    // Following signals are for debug/testbench inspection only
    output logic [31:0]           tb_exponent_width,
    output logic [31:0]           tb_mantissa_width,
    output logic [31:0]           tb_fp_round_mode,
    output logic [31:0]           tb_en_last_ctrl_pipe,
    output logic [31:0]           tb_en_daz_ftz_mode,
    output logic [31:0]           tb_pipeline_latency
);

hsf1_fpadd_pipe #(
    .EXPONENT_WIDTH   (EXPONENT_WIDTH                 ),
    .MANTISSA_WIDTH   (MANTISSA_WIDTH                 ),
    .FP_ROUND_MODE    (fp_round_mode_e'(FP_ROUND_MODE)),
    .EN_LAST_CTRL_PIPE(bool_e'(EN_LAST_CTRL_PIPE)     ),
    .EN_DAZ_FTZ_MODE  (bool_e'(EN_DAZ_FTZ_MODE)       )
) duv
(
    .clk          (clk          ),
    .aresetn      (aresetn      ),
    .op_a_in      (op_a_in      ),
    .op_b_in      (op_b_in      ),
    .op_valid     (op_valid     ),
    .op_ready     (op_ready     ),
    .result_out   (result_out   ),
    .result_valid (result_valid ),
    .result_ready (result_ready ),
    .exception_out(exception_out),
    .nan_out      (nan_out      ),
    .inf_out      (inf_out      )
);

localparam int PIPELINE_LATENCY = 3;

assign tb_exponent_width    = 32'(EXPONENT_WIDTH);
assign tb_mantissa_width    = 32'(MANTISSA_WIDTH);
assign tb_fp_round_mode     = 32'(FP_ROUND_MODE);
assign tb_en_last_ctrl_pipe = 32'(EN_LAST_CTRL_PIPE);
assign tb_en_daz_ftz_mode   = 32'(EN_DAZ_FTZ_MODE);
assign tb_pipeline_latency  = 32'(PIPELINE_LATENCY);

endmodule : hsf1_fpadd_pipe_tb_wrap
