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
// FILE NAME: hsf1_cadder.sv
// AUTHOR:    Onodera Tsusaki
// EMAIL:     apertureelectronic@outlook.com
//-------------------------------------------------------------------------
// RELEASE VERSION: 1.0
// VERSION DESCRIPTION: Cloned from hsf3_cadder
//-------------------------------------------------------------------------
// RELEASES:
// VERSION    AUTHOR        RELEASE DATE  DESCRIPTION
// 0.1a0      O. Tsusaki    2025/11/26    First Edition
// 1.0        O. Tsusaki    2026/12/16    Cloned from hsf3_cadder
//-------------------------------------------------------------------------
// PURPOSE: Core adder for mantissas in floating point adder
//
//-------------------------------------------------------------------------
// PARAMETERS:
// PARAMETER NAME      RANGE       DESCRIPTION                 DEFAULT VALUE
// DATA_WIDTH          1-1024      Operand data bit width      27
//-FHDR--------------------------------------------------------------------

`include "hs_ifr_global.svh"

`ifndef USE_DEFAULT_NETTYPE_WIRE
`default_nettype none
`else
`default_nettype wire
`endif

// Core adder for mantissas in floating point adder
module hsf1_cadder
#(
    parameter int DATA_WIDTH = 27
)
(
    input  logic [DATA_WIDTH - 1:0] op_a_in,
    input  logic [DATA_WIDTH - 1:0] op_b_in,
    input  logic                    carry_in,
    input  logic                    invert_a,

    output logic [DATA_WIDTH - 1:0] result_out,
    output logic                    carry_out
);

typedef logic [DATA_WIDTH + 1 - 1:0] adder_op_t;

// Invert operand A and supply carry_in = 1 to form two's complement subtraction.
adder_op_t adder_op_a;
adder_op_t adder_op_b;
adder_op_t adder_cin;

assign adder_op_a              = {1'b0, invert_a ? ~op_a_in : op_a_in};
assign adder_op_b              = {1'b0, op_b_in};
assign adder_cin               = {{DATA_WIDTH{1'b0}}, carry_in};

assign {carry_out, result_out} = adder_op_a + adder_op_b + adder_cin;

endmodule : hsf1_cadder
