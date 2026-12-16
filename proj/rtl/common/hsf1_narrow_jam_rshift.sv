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
// FILE NAME: hsf1_narrow_jam_rshift.sv
// AUTHOR:    Onodera Tsusaki
// EMAIL:     apertureelectronic@outlook.com
//-------------------------------------------------------------------------
// RELEASE VERSION: 0.1
// VERSION DESCRIPTION: Cloned from hsf3_narrow_jam_rshift
//-------------------------------------------------------------------------
// RELEASES:
// VERSION    AUTHOR        RELEASE DATE  DESCRIPTION
// 0.1        O. Tsusaki    2026/12/16    Cloned from hsf3_narrow_jam_rshift
//-------------------------------------------------------------------------
// PURPOSE: Right-shift unit with sticky-bit generation for narrow input
//          The narrow input is anchored at the MSB of the output bus and
//          right-shifted. Output bit 0 includes the bit shifted into it
//          and all bits shifted out.
//-------------------------------------------------------------------------
// PARAMETERS:
// PARAMETER NAME      RANGE       DESCRIPTION                       DEFAULT VALUE
// IN_DATA_WIDTH       >=1         Width of data to shift            24
// OUT_DATA_WIDTH      >=IN        Shifted data and jam width        27
// SFT_AMOUNT_WIDTH    >=1         Shift amount width                8
// RADIX_EXP2          1..30       Radix of each shift stage (2^N)   2
// JAM_GRP_SIZE_EXP2   2..30       Bits in each sticky reduce group  2
//                                 (2^N)
//-FHDR--------------------------------------------------------------------

`include "hs_ifr_global.svh"

`ifndef USE_DEFAULT_NETTYPE_WIRE
`default_nettype none
`else
`default_nettype wire
`endif

// Right-shift unit with sticky-bit generation for narrow input
module hsf1_narrow_jam_rshift
#(
    parameter int IN_DATA_WIDTH     = 24,
    parameter int OUT_DATA_WIDTH    = 27,
    parameter int SFT_AMOUNT_WIDTH  = 8,
    parameter int RADIX_EXP2        = 2,
    parameter int JAM_GRP_SIZE_EXP2 = 2
)
(
    input  logic [IN_DATA_WIDTH - 1:0]    data_in,
    input  logic [SFT_AMOUNT_WIDTH - 1:0] sft_in,

    output logic [OUT_DATA_WIDTH - 1:0]   data_out
);

genvar             stage;
genvar             bit_idx;
genvar             dist_idx;
genvar             grp_idx;

// Keep widths and powers of two valid and representable as positive int values.
localparam     bit VALID_DATA_WIDTHS                   = (IN_DATA_WIDTH >= 1) && (OUT_DATA_WIDTH >= IN_DATA_WIDTH);
localparam     bit VALID_RADIX_EXP2                    = (RADIX_EXP2 >= 1) && (RADIX_EXP2 <= 30);
localparam     bit VALID_JAM_GRP_EXP2                  = (JAM_GRP_SIZE_EXP2 >= 2) && (JAM_GRP_SIZE_EXP2 <= 30);
localparam     int RADIX                               = 2 ** (VALID_RADIX_EXP2 ? RADIX_EXP2 : 1);
localparam     int SHIFT_LIMIT_WIDTH                   = $clog2(OUT_DATA_WIDTH + 1);
localparam     int LOW_SHIFT_WIDTH                     = (SFT_AMOUNT_WIDTH < SHIFT_LIMIT_WIDTH) ? SFT_AMOUNT_WIDTH : SHIFT_LIMIT_WIDTH;
localparam     int SFT_BIT_WIDTH                       = $clog2(RADIX);

// For radix-4 with an odd shift width, fold the trailing single bit into the final stage
// to avoid an extra full-width mux level while keeping <= 3 active candidates per output bit.
localparam     bit FOLD_FINAL_RADIX4_BIT               = (SFT_BIT_WIDTH == 2) &&
(LOW_SHIFT_WIDTH > 2) && ((LOW_SHIFT_WIDTH % 2) == 1);
localparam     int SFT_STAGES                          = FOLD_FINAL_RADIX4_BIT ?
(LOW_SHIFT_WIDTH / 2) : (1 + (LOW_SHIFT_WIDTH - 1) / SFT_BIT_WIDTH);

// Sticky reduction only needs to inspect the narrow input bits once the shift
// reaches or exceeds the trailing zero gap (FREE_SHIFT).
localparam     int FREE_SHIFT                          = VALID_DATA_WIDTHS ? (OUT_DATA_WIDTH - IN_DATA_WIDTH) : 0;
localparam     int IN_SHIFT_WIDTH                      = (IN_DATA_WIDTH > 1) ? $clog2(IN_DATA_WIDTH) : 1;
localparam     int JAM_GROUP_SIZE                      = 2 ** (VALID_JAM_GRP_EXP2 ? JAM_GRP_SIZE_EXP2 : 2);
localparam     int JAM_OFFSET_WIDTH                    = $clog2(JAM_GROUP_SIZE);
localparam     int JAM_GROUPS                          = 1 + (IN_DATA_WIDTH - 1) / JAM_GROUP_SIZE;
localparam     int JAM_INDEX_WIDTH                     = (IN_SHIFT_WIDTH > JAM_OFFSET_WIDTH) ?
(IN_SHIFT_WIDTH - JAM_OFFSET_WIDTH) : 1;
localparam     int JAM_MASK_WIDTH                      = (JAM_GROUP_SIZE < IN_DATA_WIDTH) ? JAM_GROUP_SIZE : IN_DATA_WIDTH;

typedef logic [OUT_DATA_WIDTH - 1:0]    out_data_t;
typedef logic [LOW_SHIFT_WIDTH - 1:0]   shift_select_t;
typedef logic [SHIFT_LIMIT_WIDTH - 1:0] shift_cmp_t;
typedef logic [IN_SHIFT_WIDTH - 1:0]    in_shift_t;
typedef logic [JAM_OFFSET_WIDTH - 1:0]  jam_offset_t;
typedef logic [JAM_INDEX_WIDTH - 1:0]   jam_index_t;
typedef logic [JAM_GROUPS - 1:0]        jam_groups_t;
typedef logic [JAM_MASK_WIDTH - 1:0]    jam_mask_t;

// For linter
logic              _unused_ok;

shift_select_t     shift_select;
shift_cmp_t        shift_select_ext;
logic              jam_active;
in_shift_t         jam_shift;
jam_offset_t       jam_offset;
jam_index_t        shift_group;
jam_mask_t         jam_mask;
jam_groups_t       jam_groups;
out_data_t         jammed_data;

assign shift_select                                    = sft_in[LOW_SHIFT_WIDTH - 1:0];
assign shift_select_ext                                = shift_cmp_t'(shift_select);
assign jam_offset                                      = jam_offset_t'(jam_shift);

`GENERATE_START
if (!VALID_DATA_WIDTHS) begin : g_invalid_widths
    initial $fatal(1, "hsf1_narrow_jam_rshift requires OUT_DATA_WIDTH (%0d) >= IN_DATA_WIDTH (%0d) >= 1",
            OUT_DATA_WIDTH, IN_DATA_WIDTH);
end : g_invalid_widths

if (!VALID_RADIX_EXP2) begin : g_invalid_radix
    initial $fatal(1, "hsf1_narrow_jam_rshift RADIX_EXP2 must be between 1 and 30, got %0d", RADIX_EXP2);
end : g_invalid_radix

if (!VALID_JAM_GRP_EXP2) begin : g_invalid_jam_group
    initial $fatal(1, "hsf1_narrow_jam_rshift JAM_GRP_SIZE_EXP2 must be between 2 and 30, got %0d", JAM_GRP_SIZE_EXP2);
end : g_invalid_jam_group

if (FREE_SHIFT > 0) begin : g_jam_active_cmp
    assign jam_active                        = (shift_select_ext >= shift_cmp_t'(FREE_SHIFT));
end : g_jam_active_cmp
else begin : g_jam_active_const
    assign jam_active                        = 1'b1;
end : g_jam_active_const

if (OUT_DATA_WIDTH > 1) begin : g_calc_jam_shift
    always_comb begin : calc_jam_shift
        if (shift_select_ext >= shift_cmp_t'(OUT_DATA_WIDTH - 1)) begin
            jam_shift = in_shift_t'(IN_DATA_WIDTH - 1);
        end
        else begin
            jam_shift = in_shift_t'(shift_select_ext - shift_cmp_t'(FREE_SHIFT));
        end
    end : calc_jam_shift
end : g_calc_jam_shift
else begin : g_const_jam_shift
    assign jam_shift                         = '0;
end : g_const_jam_shift

if (IN_SHIFT_WIDTH > JAM_OFFSET_WIDTH) begin : g_multi_jam_group
    assign shift_group                       = jam_index_t'(jam_shift >> JAM_OFFSET_WIDTH);
end : g_multi_jam_group
else begin : g_single_jam_group
    assign shift_group                       = '0;
end : g_single_jam_group

// Growing-width radix right shifter: each stage expands only as wide as the
// maximum reachable right shift so early stages avoid wide zero-padded muxes.
for (stage = 1; stage <= SFT_STAGES; stage++) begin : g_radix_stage
    localparam int BIT_OFFSET      = SFT_BIT_WIDTH * (stage - 1);
    localparam int REMAINING_BITS  = LOW_SHIFT_WIDTH - BIT_OFFSET;
    localparam int DIGIT_WIDTH     = (stage == SFT_STAGES) ? REMAINING_BITS : SFT_BIT_WIDTH;
    localparam int SFT_CANDIDATES  = 1 << DIGIT_WIDTH;

    localparam int PREV_MAX_SHIFT  = (1 << BIT_OFFSET) - 1;
    localparam int CUR_MAX_SHIFT   = (1 << (BIT_OFFSET + DIGIT_WIDTH)) - 1;
    localparam int RAW_PREV_WIDTH  = IN_DATA_WIDTH + PREV_MAX_SHIFT;
    localparam int PREV_WIDTH      = (RAW_PREV_WIDTH < OUT_DATA_WIDTH) ? RAW_PREV_WIDTH : OUT_DATA_WIDTH;
    localparam int RAW_CUR_WIDTH   = IN_DATA_WIDTH + CUR_MAX_SHIFT;
    localparam int CUR_WIDTH       = ((stage == SFT_STAGES) || (RAW_CUR_WIDTH > OUT_DATA_WIDTH)) ?
    OUT_DATA_WIDTH : RAW_CUR_WIDTH;

    logic [PREV_WIDTH - 1:0] prev_stage_data;
    logic [CUR_WIDTH - 1:0]  stage_data;
    logic [CUR_WIDTH - 1:0]  candidate [SFT_CANDIDATES];

    if (stage == 1) begin : g_first_stage
        assign prev_stage_data = data_in;
    end : g_first_stage
    else begin : g_later_stages
        assign prev_stage_data = g_radix_stage[stage - 1].stage_data;
    end : g_later_stages

    for (bit_idx = 0; bit_idx < SFT_CANDIDATES; bit_idx++) begin : g_fixed_shift
        localparam int SHIFT_COUNT = bit_idx << BIT_OFFSET;

        for (dist_idx = 0; dist_idx < CUR_WIDTH; dist_idx++) begin : g_shift_bit
            if ((dist_idx >= SHIFT_COUNT) && ((dist_idx - SHIFT_COUNT) < PREV_WIDTH)) begin : g_in_range
                assign candidate[bit_idx][CUR_WIDTH - 1 - dist_idx] =
                    prev_stage_data[PREV_WIDTH - 1 - (dist_idx - SHIFT_COUNT)];
            end : g_in_range
            else begin : g_out_of_range
                assign candidate[bit_idx][CUR_WIDTH - 1 - dist_idx] = 1'b0;
            end : g_out_of_range
        end : g_shift_bit
    end : g_fixed_shift

    assign stage_data              = candidate[shift_select[BIT_OFFSET +: DIGIT_WIDTH]];
end : g_radix_stage

// Reduce the narrow input in parallel with shifting. Groups below the jam
// boundary contribute all bits. The offset selects the prefix of the boundary group.
for (bit_idx = 0; bit_idx < JAM_MASK_WIDTH; bit_idx++) begin : g_jam_prefix_mask
    if (bit_idx == 0) begin : g_jam_prefix_bit0
        assign jam_mask[bit_idx] = 1'b1;
    end : g_jam_prefix_bit0
    else begin : g_jam_prefix_bits
        assign jam_mask[bit_idx] = (jam_offset_t'(bit_idx) <= jam_offset);
    end : g_jam_prefix_bits
end : g_jam_prefix_mask

for (grp_idx = 0; grp_idx < JAM_GROUPS; grp_idx++) begin : g_jam_grp
    localparam jam_index_t GROUP_INDEX    = jam_index_t'(grp_idx);
    localparam int         GRP_BASE       = JAM_GROUP_SIZE * grp_idx;
    localparam int         REMAINING_BITS = IN_DATA_WIDTH - GRP_BASE;
    localparam int         GRP_WIDTH      = (REMAINING_BITS < JAM_GROUP_SIZE) ? REMAINING_BITS : JAM_GROUP_SIZE;
    logic [GRP_WIDTH - 1:0] grp_data;
    logic grp_prefix;

    assign grp_data                       = data_in[GRP_BASE +: GRP_WIDTH];
    assign grp_prefix                     = |(grp_data & jam_mask[GRP_WIDTH - 1:0]);

    // Avoid lint warnings when shift_group cannot exceed GROUP_INDEX.
    if (grp_idx < ((1 << JAM_INDEX_WIDTH) - 1)) begin : g_grp_idx_in_range
        assign jam_groups[grp_idx] = ((shift_group > GROUP_INDEX) && (|grp_data)) ||
            ((shift_group == GROUP_INDEX) && grp_prefix);
    end : g_grp_idx_in_range
    else begin : g_grp_idx_out_range
        assign jam_groups[grp_idx] = ((shift_group == GROUP_INDEX) && grp_prefix);
    end : g_grp_idx_out_range
end : g_jam_grp

// Bit zero is the jam bit even when the output width is one.
assign jammed_data[0]                                  = jam_active && (|jam_groups);
if (OUT_DATA_WIDTH > 1) begin : g_shifted_upper_bits
    assign jammed_data[OUT_DATA_WIDTH - 1:1] = g_radix_stage[SFT_STAGES].stage_data[OUT_DATA_WIDTH - 1:1];
end : g_shifted_upper_bits

if (SFT_AMOUNT_WIDTH > LOW_SHIFT_WIDTH) begin : g_large_shift
    logic high_shift;

    assign high_shift                        = |sft_in[SFT_AMOUNT_WIDTH - 1:LOW_SHIFT_WIDTH];
    assign data_out                          = high_shift ? out_data_t'(|data_in) : jammed_data;
end : g_large_shift
else begin : g_low_shift
    assign data_out                          = jammed_data;
end : g_low_shift
`GENERATE_END

// For linter
assign _unused_ok                                      = &{1'b0, shift_select_ext, jam_offset,
        g_radix_stage[SFT_STAGES].stage_data};

endmodule : hsf1_narrow_jam_rshift
