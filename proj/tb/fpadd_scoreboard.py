#+FHDR--------------------------------------------------------------------
# Copyright 2025-2026 Hasunosora IC Design Club
# SPDX-License-Identifier: Apache-2.0
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
# http://www.apache.org/licenses/LICENSE-2.0
#-------------------------------------------------------------------------
# FILE NAME: fpadd_scoreboard.py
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
# PURPOSE: Reference-model scoreboard for the FPADD DUV in cocotb tests.
#
#-FHDR--------------------------------------------------------------------

from __future__ import annotations

from collections import Counter, deque

from fpadd_transactions import FpaddInput, FpaddOutput


class FpaddScoreboard:
    def __init__(self, exponent_width: int, mantissa_width: int, predictor, context: str = ""):
        assert predictor is not None, "FpaddScoreboard requires a predictor"
        width = 1 + exponent_width + mantissa_width
        self.hex_digits = (width + 3) // 4
        self.magnitude_mask = (1 << (width - 1)) - 1
        self.min_normal = 1 << mantissa_width
        self.inf_mag = ((1 << exponent_width) - 1) << mantissa_width
        self.predictor = predictor
        self.context = context
        self.expected_queue: deque[tuple[FpaddInput, int]] = deque()
        self.coverage: Counter[tuple[str, str, str]] = Counter()
        self.checked = 0

    @property
    def pending(self) -> int:
        return len(self.expected_queue)

    def reset(self) -> None:
        self.expected_queue.clear()
        self.coverage.clear()
        self.checked = 0

    def push_expected(self, inputs: FpaddInput) -> None:
        expected = self.predictor(inputs.op_a, inputs.op_b)
        self.expected_queue.append((inputs, expected))

    def check_one(self, actual: FpaddOutput, cycle: int) -> None:
        assert self.expected_queue, (
            f"{self.context}: unexpected output at cycle {cycle}: {actual.as_tuple()}"
        )
        inputs, bits = self.expected_queue.popleft()
        category = self._classify(bits)
        nan, inf = int(category == "nan"), int(category == "inf")
        expected = (bits, nan, inf, nan | inf)
        actual_bits = actual.as_tuple()
        assert actual_bits == expected, (
            f"{self.context} transaction={self.checked + 1} cycle={cycle}: "
            f"{self._hex(inputs.op_a)} + {self._hex(inputs.op_b)} "
            f"got {self._hex(actual.result)} flags={actual_bits[1:]} "
            f"expected {self._hex(bits)} flags={expected[1:]} (NaN, Inf, exception)"
        )
        classes = tuple(self._classify(operand) for operand in inputs.as_tuple())
        self.coverage[(*classes, category)] += 1
        self.checked += 1

    def _classify(self, bits: int) -> str:
        magnitude = bits & self.magnitude_mask
        if magnitude >= self.inf_mag:
            return "nan" if magnitude > self.inf_mag else "inf"
        if magnitude < self.min_normal:
            return "subnormal" if magnitude else "zero"
        return "normal"

    def _hex(self, bits: int) -> str:
        return f"0x{bits:0{self.hex_digits}X}"
