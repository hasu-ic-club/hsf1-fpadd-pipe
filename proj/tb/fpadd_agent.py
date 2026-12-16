#+FHDR--------------------------------------------------------------------
# Copyright 2025-2026 Hasunosora IC Design Club
# SPDX-License-Identifier: Apache-2.0
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
# http://www.apache.org/licenses/LICENSE-2.0
#-------------------------------------------------------------------------
# FILE NAME: fpadd_agent.py
# AUTHOR:    Onodera Tsusaki
# EMAIL:     apertureelectronic@outlook.com
#-------------------------------------------------------------------------
# RELEASE VERSION: 1.0
# VERSION DESCRIPTION: First Edition
#-------------------------------------------------------------------------
# RELEASES:
# VERSION    AUTHOR        RELEASE DATE  DESCRIPTION
# 1.0        O. Tsusaki    2026/12/16    First Edition
#-------------------------------------------------------------------------
# PURPOSE: Handshake driver/monitor agent for the FPADD DUV interface.
#
#-FHDR--------------------------------------------------------------------

from __future__ import annotations

from cocotb.triggers import FallingEdge, ReadOnly, RisingEdge

from fpadd_transactions import FpaddInput, FpaddOutput
from hs_test.cocotb_utils import read_uint


class FpaddAgent:
    """Drives input operands, controls result_ready, and checks stall stability."""

    def __init__(self, duv, context: str = ""):
        self.duv = duv
        self.context = context
        self.cycle = 0
        self.held_input: tuple[int, int] | None = None
        self.held_output: tuple[int, int, int, int] | None = None

    def _drive_input(self, item: FpaddInput | None) -> None:
        self.duv.op_valid.value = int(item is not None)
        if item is not None:
            self.duv.op_a_in.value = item.op_a
            self.duv.op_b_in.value = item.op_b

    def _sample_output(self) -> FpaddOutput | None:
        if not read_uint(self.duv.result_valid):
            return None
        return FpaddOutput(
            result=read_uint(self.duv.result_out),
            exception=read_uint(self.duv.exception_out),
            is_nan=read_uint(self.duv.nan_out),
            is_inf=read_uint(self.duv.inf_out),
        )

    async def reset(self, cycles: int = 1) -> None:
        assert cycles > 0, f"reset cycles must be > 0, got {cycles}"
        self.duv.aresetn.value = 0
        self.duv.op_a_in.value = 0
        self.duv.op_b_in.value = 0
        self._drive_input(None)
        self.duv.result_ready.value = 0

        await FallingEdge(self.duv.clk)
        await ReadOnly()
        assert not read_uint(self.duv.result_valid), f"{self.context}: valid stayed high in reset"
        for _ in range(cycles):
            await RisingEdge(self.duv.clk)
        await FallingEdge(self.duv.clk)
        self.duv.aresetn.value = 1
        await ReadOnly()
        assert not read_uint(self.duv.result_valid), f"{self.context}: stale output after reset"
        self.held_input = None
        self.held_output = None

    async def step(
        self,
        inputs: FpaddInput | None = None,
        ready: bool = True,
    ) -> tuple[bool, FpaddOutput | None]:
        input_bits = inputs.as_tuple() if inputs is not None else None
        if self.held_input is not None:
            assert input_bits == self.held_input, (
                f"{self.context}: input changed during stall at cycle {self.cycle + 1}"
            )

        await FallingEdge(self.duv.clk)
        self._drive_input(inputs)
        self.duv.result_ready.value = int(ready)
        await ReadOnly()

        # Sample signals just before the rising edge consumes the handshake.
        accepted = inputs is not None and bool(read_uint(self.duv.op_ready))
        output = self._sample_output()
        output_bits = output.as_tuple() if output is not None else None
        if self.held_output is not None:
            assert output_bits == self.held_output, (
                f"{self.context}: output changed during stall at cycle {self.cycle + 1}"
            )
        self.held_input = None if accepted else input_bits
        self.held_output = None if ready else output_bits

        await RisingEdge(self.duv.clk)
        self.cycle += 1
        return accepted, output
