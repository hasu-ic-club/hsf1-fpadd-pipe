#+FHDR--------------------------------------------------------------------
# Copyright 2025-2026 Hasunosora IC Design Club
# SPDX-License-Identifier: Apache-2.0
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
# http://www.apache.org/licenses/LICENSE-2.0
#-------------------------------------------------------------------------
# FILE NAME: fpadd_transactions.py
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
# PURPOSE: Input and output transaction types for the FPADD DUV interface.
#
#-FHDR--------------------------------------------------------------------

from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class FpaddInput:
    op_a: int
    op_b: int

    def as_tuple(self) -> tuple[int, int]:
        return self.op_a, self.op_b


@dataclass(frozen=True)
class FpaddOutput:
    result: int
    exception: int = 0
    is_nan: int = 0
    is_inf: int = 0

    def as_tuple(self) -> tuple[int, int, int, int]:
        return self.result, self.is_nan, self.is_inf, self.exception
