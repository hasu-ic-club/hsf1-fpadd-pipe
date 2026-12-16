#+FHDR--------------------------------------------------------------------
# Copyright 2025-2026 Hasunosora IC Design Club
# SPDX-License-Identifier: Apache-2.0
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
# http://www.apache.org/licenses/LICENSE-2.0
#-------------------------------------------------------------------------
# FILE NAME: fpadd_testbench.py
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
# PURPOSE: Testbench coordinator for streaming FPADD DUV verification.
#
#-FHDR--------------------------------------------------------------------

from __future__ import annotations

import random

import cocotb

from fpadd_agent import FpaddAgent
from fpadd_scoreboard import FpaddScoreboard
from fpadd_transactions import FpaddInput


class FpaddTestbench:
    def __init__(
        self,
        duv,
        *,
        exponent_width: int,
        mantissa_width: int,
        pipeline_latency: int,
        predictor,
        source_rng: random.Random,
        sink_rng: random.Random,
        max_stall_cycles: int = 1024,
        min_drain_cycles: int = 64,
        context: str = "",
    ):
        assert max_stall_cycles > 0, f"max_stall_cycles must be > 0, got {max_stall_cycles}"
        assert min_drain_cycles > 0, f"min_drain_cycles must be > 0, got {min_drain_cycles}"
        self.duv = duv
        self.pipeline_latency = pipeline_latency
        self.max_stall_cycles = max_stall_cycles
        self.min_drain_cycles = min_drain_cycles
        self.context = context or f"E={exponent_width} M={mantissa_width}"
        self.source_rng = source_rng
        self.sink_rng = sink_rng
        self.agent = FpaddAgent(duv, self.context)
        self.scoreboard = FpaddScoreboard(exponent_width, mantissa_width, predictor, self.context)
        self._reset_counts()

    def _reset_counts(self) -> None:
        self.accepted = self.stalled_output = self.stalled_input = 0
        self.first_in_cycle = self.first_out_cycle = self.last_out_cycle = None

    async def reset(self, cycles: int = 1) -> None:
        await self.agent.reset(cycles=cycles)
        self.scoreboard.reset()
        self._reset_counts()

    async def step(self, inputs: FpaddInput | None = None, ready: bool = True) -> bool:
        accepted, output = await self.agent.step(inputs, ready)
        cycle = self.agent.cycle
        self.stalled_input += int(inputs is not None and not accepted)
        self.stalled_output += int(output is not None and not ready)

        if output is not None and ready:
            self.scoreboard.check_one(output, cycle)
            if self.first_out_cycle is None:
                self.first_out_cycle = cycle
            self.last_out_cycle = cycle
        if accepted:
            if self.first_in_cycle is None:
                self.first_in_cycle = cycle
            self.accepted += 1
            self.scoreboard.push_expected(inputs)
        return accepted

    async def run(
        self,
        vectors,
        *,
        source_probability: float = 1.0,
        ready_probability: float = 1.0,
    ) -> None:
        cases = iter(vectors)
        current = next(cases, None)
        offered = False
        last_progress = self.agent.cycle

        while current is not None:
            offered = offered or self.source_rng.random() < source_probability
            ready = self.sink_rng.random() < ready_probability
            if await self.step(current if offered else None, ready):
                current = next(cases, None)
                offered = False
                last_progress = self.agent.cycle
            assert self.agent.cycle - last_progress < self.max_stall_cycles, (
                f"{self.context}: input handshake stalled for {self.max_stall_cycles} cycles"
            )

        drain_limit = max(self.min_drain_cycles, self.pipeline_latency + 2)
        for _ in range(drain_limit):
            if not self.scoreboard.pending:
                break
            await self.step()
        assert not self.scoreboard.pending, (
            f"{self.context}: drain timeout with {self.scoreboard.pending} pending"
        )
        assert self.scoreboard.checked == self.accepted, (
            f"{self.context}: accepted={self.accepted}, checked={self.scoreboard.checked}"
        )

        # Run extra idle cycles after drain to verify no spurious result_valid pulses appear.
        for _ in range(self.pipeline_latency + 1):
            await self.step()

        cocotb.log.info(
            "%s checked=%d input_stalls=%d output_stalls=%d class_combos=%d",
            self.context,
            self.scoreboard.checked,
            self.stalled_input,
            self.stalled_output,
            len(self.scoreboard.coverage),
        )
        cocotb.log.debug(
            "%s coverage=%s",
            self.context,
            dict(sorted(self.scoreboard.coverage.items())),
        )
