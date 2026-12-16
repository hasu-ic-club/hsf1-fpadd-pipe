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
// FILE NAME: hsf1_sp_result_gen.sv
// AUTHOR:    Onodera Tsusaki
// EMAIL:     apertureelectronic@outlook.com
//-------------------------------------------------------------------------
// RELEASE VERSION: 0.4
// VERSION DESCRIPTION: Add EN_DAZ_FTZ_MODE support
//-------------------------------------------------------------------------
// RELEASES:
// VERSION    AUTHOR        RELEASE DATE  DESCRIPTION
// 0.1a0      O. Tsusaki    2025/11/26    First Edition
// 0.2        O. Tsusaki    2026/11/23    Add both operands zero output
// 0.3        O. Tsusaki    2026/12/16    Output packed bypass result and NaN/Inf flags
// 0.4        O. Tsusaki    2026/12/16    Add EN_DAZ_FTZ_MODE support
//-------------------------------------------------------------------------
// PURPOSE: Special result generator for floating point adder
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

// Special result generator for floating point adder
module hsf1_sp_result_gen
import hsf1_typedef_pkg::*;
import hs_ifr_misc_typedefs_pkg::*;
#(
    parameter int             EXPONENT_WIDTH  = 8,
    parameter int             MANTISSA_WIDTH  = 23,
    parameter fp_round_mode_e FP_ROUND_MODE   = FP_ROUND_MODE_TIES_TO_EVEN,
    parameter bool_e          EN_DAZ_FTZ_MODE = BOOL_FALSE,
    `LP_MODULE int OP_WIDTH = 1 + EXPONENT_WIDTH + MANTISSA_WIDTH
)
(
    // Input operands
    input  logic [OP_WIDTH - 1:0] op_a_in,
    input  logic [OP_WIDTH - 1:0] op_b_in,

    // Special/bypass result output
    output logic                  result_pass,  // Bypass normal datapath with pass_result
    output logic [OP_WIDTH - 1:0] pass_result,  // Pre-packed IEEE 754 special/bypass result
    output logic                  pass_nan,     // Bypass result is NaN
    output logic                  pass_inf      // Bypass result is Infinity
);

`HSF1_FP_TYPEDEF(EXPONENT_WIDTH, MANTISSA_WIDTH);
`HSF1_MANTISSA_TYPEDEF(MANTISSA_WIDTH);

// For linter
logic _unused_ok;

fp_s  op_a_fp;
fp_s  op_b_fp;
fp_s  pass_result_fp;

// Boundary flags of operands
logic op_a_nan;
logic op_a_inf;
logic op_a_denorm;
logic op_a_zero;
logic op_b_nan;
logic op_b_inf;
logic op_b_denorm;
logic op_b_zero;

logic both_zero_sign;

assign op_a_fp     = fp_s'(op_a_in);
assign op_b_fp     = fp_s'(op_b_in);

// Boundary value detectors
hsf1_bvd
#(
    .EXPONENT_WIDTH (EXPONENT_WIDTH ),
    .MANTISSA_WIDTH (MANTISSA_WIDTH ),
    .EN_DAZ_FTZ_MODE(EN_DAZ_FTZ_MODE)
)
bvd_op_a_inst
(
    .op_in    (op_a_in    ),
    .is_nan   (op_a_nan   ),
    .is_inf   (op_a_inf   ),
    .is_denorm(op_a_denorm),
    .is_zero  (op_a_zero  )
);

hsf1_bvd
#(
    .EXPONENT_WIDTH (EXPONENT_WIDTH ),
    .MANTISSA_WIDTH (MANTISSA_WIDTH ),
    .EN_DAZ_FTZ_MODE(EN_DAZ_FTZ_MODE)
)
bvd_op_b_inst
(
    .op_in    (op_b_in    ),
    .is_nan   (op_b_nan   ),
    .is_inf   (op_b_inf   ),
    .is_denorm(op_b_denorm),
    .is_zero  (op_b_zero  )
);

// IEEE 754 sign of (+0) + (-0) depends on rounding mode
`GENERATE_START
if (FP_ROUND_MODE == FP_ROUND_MODE_TOWARD_NEGATIVE) begin : g_zero_sign_rtn
    assign both_zero_sign = op_a_fp.sign | op_b_fp.sign;
end : g_zero_sign_rtn
else begin : g_zero_sign_other
    assign both_zero_sign = op_a_fp.sign & op_b_fp.sign;
end : g_zero_sign_other
`GENERATE_END

// Special and bypass result resolution
always_comb begin : sp_result_resolve
    if (op_a_nan || op_b_nan || (op_a_inf && op_b_inf && (op_a_fp.sign ^ op_b_fp.sign))) begin
        // NaN or (+Inf) + (-Inf)
        result_pass    = 1'b1;
        pass_nan       = 1'b1;
        pass_inf       = 1'b0;
        pass_result_fp = '{sign: 1'b0, exp: '1, mantissa: fp_mant_t'(1)};
    end
    else if (op_a_inf) begin
        result_pass    = 1'b1;
        pass_nan       = 1'b0;
        pass_inf       = 1'b1;
        pass_result_fp = '{sign: op_a_fp.sign, exp: '1, mantissa: '0};
    end
    else if (op_b_inf) begin
        result_pass    = 1'b1;
        pass_nan       = 1'b0;
        pass_inf       = 1'b1;
        pass_result_fp = '{sign: op_b_fp.sign, exp: '1, mantissa: '0};
    end
    else if (op_a_zero && op_b_zero) begin
        result_pass    = 1'b1;
        pass_nan       = 1'b0;
        pass_inf       = 1'b0;
        pass_result_fp = '{sign: both_zero_sign, exp: '0, mantissa: '0};
    end
    else if (op_a_zero) begin
        result_pass    = 1'b1;
        pass_nan       = 1'b0;
        pass_inf       = 1'b0;
        pass_result_fp = op_b_fp;
    end
    else if (op_b_zero) begin
        result_pass    = 1'b1;
        pass_nan       = 1'b0;
        pass_inf       = 1'b0;
        pass_result_fp = op_a_fp;
    end
    else begin
        result_pass    = 1'b0;
        pass_nan       = 1'b0;
        pass_inf       = 1'b0;
        pass_result_fp = '0;
    end
end : sp_result_resolve

assign pass_result = pass_result_fp;

// For linter
assign _unused_ok  = &{1'b0, op_a_denorm, op_b_denorm};

endmodule : hsf1_sp_result_gen
