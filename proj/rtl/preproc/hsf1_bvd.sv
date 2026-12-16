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
// FILE NAME: hsf1_bvd.sv
// AUTHOR:    Onodera Tsusaki
// EMAIL:     apertureelectronic@outlook.com
//-------------------------------------------------------------------------
// RELEASE VERSION: 0.2
// VERSION DESCRIPTION: Add EN_DAZ_FTZ_MODE support
//-------------------------------------------------------------------------
// RELEASES:
// VERSION    AUTHOR        RELEASE DATE  DESCRIPTION
// 0.1a0      O. Tsusaki    2025/11/26    First Edition
// 0.2        O. Tsusaki    2026/12/16    Add EN_DAZ_FTZ_MODE support
//-------------------------------------------------------------------------
// PURPOSE: Floating-point boundary value detector
//
//-------------------------------------------------------------------------
// PARAMETERS:
// PARAMETER NAME      RANGE       DESCRIPTION                 DEFAULT VALUE
// EXPONENT_WIDTH      1-32        Bit width of exponent       8
// MANTISSA_WIDTH      1-128       Bit width of mantissa       23
// EN_DAZ_FTZ_MODE     bool_e      Enable DAZ/FTZ mode         BOOL_FALSE
//-FHDR--------------------------------------------------------------------

`include "hs_ifr_global.svh"
`include "hsf1_macros.svh"

`ifndef USE_DEFAULT_NETTYPE_WIRE
`default_nettype none
`else
`default_nettype wire
`endif

// Floating-point boundary value detector
module hsf1_bvd
import hs_ifr_misc_typedefs_pkg::*;
#(
    parameter int    EXPONENT_WIDTH  = 8,
    parameter int    MANTISSA_WIDTH  = 23,
    parameter bool_e EN_DAZ_FTZ_MODE = BOOL_FALSE,
    `LP_MODULE int OP_WIDTH = 1 + EXPONENT_WIDTH + MANTISSA_WIDTH
)
(
    input  logic [OP_WIDTH - 1:0] op_in,

    output logic                  is_nan,
    output logic                  is_inf,
    output logic                  is_denorm,
    output logic                  is_zero
);

`HSF1_FP_TYPEDEF(EXPONENT_WIDTH, MANTISSA_WIDTH);

// For linter
logic _unused_ok;

// FP format structure
fp_s  op_in_fp;

// Sub-field flags
logic exp_all_ones;
logic exp_zero;
logic mantissa_not_zero;

// Assign to FP format structure
assign op_in_fp          = fp_s'(op_in);

// Sub-field all 0/1 detection
assign exp_all_ones      = &op_in_fp.exp;
assign exp_zero          = ~|op_in_fp.exp;
assign mantissa_not_zero = |op_in_fp.mantissa;

// Boundary value detection
assign is_nan            = exp_all_ones && mantissa_not_zero;   // Exponent max and mantissa not zero
assign is_inf            = exp_all_ones && ~mantissa_not_zero;  // Exponent max and mantissa zero

`GENERATE_START
if (EN_DAZ_FTZ_MODE == BOOL_FALSE) begin : g_prec_zero_det
    assign is_denorm = exp_zero && mantissa_not_zero;           // Exponent zero but mantissa not zero
    assign is_zero   = exp_zero && !mantissa_not_zero;          // Mantissa and exponent zero
end : g_prec_zero_det
else begin : g_daz_zero_det
    assign is_denorm = 1'b0;
    assign is_zero   = exp_zero;
end : g_daz_zero_det
`GENERATE_END

// For linter
assign _unused_ok        = &{1'b0, op_in_fp.sign};

endmodule : hsf1_bvd
