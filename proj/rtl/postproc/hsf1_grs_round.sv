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
// FILE NAME: hsf1_grs_round.sv
// AUTHOR:    Onodera Tsusaki
// EMAIL:     apertureelectronic@outlook.com
//-------------------------------------------------------------------------
// RELEASE VERSION: 0.2
// VERSION DESCRIPTION: Cloned from hsf2_grs_round
//-------------------------------------------------------------------------
// RELEASES:
// VERSION    AUTHOR        RELEASE DATE  DESCRIPTION
// 0.1a0      O. Tsusaki    2025/11/27    First Edition
// 0.2        O. Tsusaki    2026/12/16    Cloned from hsf2_grs_round.
//                                        Add rnd_up_out output.
//-------------------------------------------------------------------------
// PURPOSE: Floating point rounding with GRS
//
//-------------------------------------------------------------------------
// PARAMETERS:
// PARAMETER NAME      RANGE           DESCRIPTION              DEFAULT VALUE
// MANTISSA_WIDTH      1-128           Mantissa bit width       23
// FP_ROUND_MODE       fp_round_mode_e Floating point rounding  FP_ROUND_MODE_TIES_TO_EVEN
//                                     mode
//-FHDR--------------------------------------------------------------------

`include "hs_ifr_global.svh"

`ifndef USE_DEFAULT_NETTYPE_WIRE
`default_nettype none
`else
`default_nettype wire
`endif

// Floating point rounding with GRS
module hsf1_grs_round
import hsf1_typedef_pkg::*;
#(
    parameter int             MANTISSA_WIDTH = 23,
    parameter fp_round_mode_e FP_ROUND_MODE  = FP_ROUND_MODE_TIES_TO_EVEN
)
(
    input  logic                            sign_in,
    input  logic [MANTISSA_WIDTH + 1 - 1:0] ext_mant_in,
    input  grs_s                            grs_in,

    output logic [MANTISSA_WIDTH + 1 - 1:0] rnd_mant_out,
    output logic                            rnd_cout,
    output logic                            rnd_up_out
);

logic rnd_up;

`GENERATE_START
if (FP_ROUND_MODE == FP_ROUND_MODE_TIES_TO_EVEN) begin : g_round_tte
    // For linter
    logic _unused_ok;

    logic lsb_mant;

    assign lsb_mant   = ext_mant_in[0];
    assign rnd_up     = grs_in.guard && (grs_in.round || grs_in.sticky || lsb_mant);

    // For linter
    assign _unused_ok = &{1'b0, sign_in};
end : g_round_tte
else if (FP_ROUND_MODE == FP_ROUND_MODE_TOWARD_ZERO) begin : g_round_tz
    // For linter
    logic _unused_ok;

    assign rnd_up     = 1'b0;

    // For linter
    assign _unused_ok = &{1'b0, sign_in, grs_in};
end : g_round_tz
else if (FP_ROUND_MODE == FP_ROUND_MODE_TOWARD_POSITIVE) begin : g_round_tp
    assign rnd_up     = !sign_in && (grs_in.guard || grs_in.round || grs_in.sticky);
end : g_round_tp
else begin : g_round_tn
    assign rnd_up     = sign_in && (grs_in.guard || grs_in.round || grs_in.sticky);
end : g_round_tn
`GENERATE_END

assign {rnd_cout, rnd_mant_out} = ext_mant_in + (rnd_up ? 'd1 : 'd0);
assign rnd_up_out               = rnd_up;

endmodule : hsf1_grs_round
