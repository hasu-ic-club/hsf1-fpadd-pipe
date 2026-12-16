#+FHDR--------------------------------------------------------------------
# Copyright 2025-2026 Hasunosora IC Design Club
# SPDX-License-Identifier: Apache-2.0
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
# http://www.apache.org/licenses/LICENSE-2.0
#-------------------------------------------------------------------------
# FILE NAME: cocotb_hsf1_fpadd_pipe.py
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
# PURPOSE: Cocotb unit tests for hsf1_fpadd_pipe RTL module.
#
#-FHDR--------------------------------------------------------------------

from __future__ import annotations

from dataclasses import dataclass
from itertools import product

import cocotb

from floating_point import FloatingPoint, FloatingPointRoundingMode as Rounding
from fpadd_testbench import FpaddTestbench
from fpadd_transactions import FpaddInput
from hs_test.cocotb_utils import read_uint, settle, start_clock
from hs_test.sim_config import SimConfig, get_sim_config


@dataclass(frozen=True)
class Format:
    exp_bits: int
    mant_bits: int
    mode: Rounding
    en_last_ctrl_pipe: bool
    en_daz_ftz_mode: bool
    latency: int

    @property
    def width(self) -> int:
        return 1 + self.exp_bits + self.mant_bits

    @property
    def exp_max(self) -> int:
        return (1 << self.exp_bits) - 1

    @property
    def min_normal(self) -> int:
        # Bit pattern of the smallest positive normal number (exp=1, frac=0).
        return 1 << self.mant_bits

    @property
    def sign_bit(self) -> int:
        return 1 << (self.exp_bits + self.mant_bits)

    @property
    def inf(self) -> int:
        return self.exp_max << self.mant_bits

    @property
    def capacity(self) -> int:
        # Enabling last-stage control pipe turns the final slice into a 2-entry skid buffer.
        return self.latency + int(self.en_last_ctrl_pipe)

    def encode_pow2(self, biased_exp: int) -> int:
        """Encode 2^(biased_exp - bias) as unsigned magnitude bits, or 0 on underflow."""
        if 1 <= biased_exp < self.exp_max:
            return biased_exp << self.mant_bits
        if 1 - self.mant_bits <= biased_exp <= 0:
            return self.min_normal >> (1 - biased_exp)
        return 0


async def _read_format(duv) -> Format:
    await settle()

    fmt = Format(
        exp_bits=read_uint(duv.tb_exponent_width),
        mant_bits=read_uint(duv.tb_mantissa_width),
        mode=Rounding(read_uint(duv.tb_fp_round_mode)),
        en_last_ctrl_pipe=bool(read_uint(duv.tb_en_last_ctrl_pipe)),
        en_daz_ftz_mode=bool(read_uint(duv.tb_en_daz_ftz_mode)),
        latency=read_uint(duv.tb_pipeline_latency),
    )

    assert 1 <= fmt.exp_bits <= 32 and 1 <= fmt.mant_bits <= 128, f"Unsupported RTL format {fmt}"
    assert fmt.latency > 0, f"Invalid pipeline latency {fmt.latency}"
    for port in (duv.op_a_in, duv.op_b_in, duv.result_out):
        assert len(port) == fmt.width, f"Port width {len(port)} disagrees with {fmt}"

    return fmt


async def _make_testbench(
    duv,
    tag: str,
    fmt: Format | None = None,
) -> tuple[FpaddTestbench, Format, SimConfig]:
    if fmt is None:
        fmt = await _read_format(duv)

    cfg = get_sim_config()
    context = (
        f"E={fmt.exp_bits} M={fmt.mant_bits} mode={fmt.mode.name} "
        f"ctrl_pipe={int(fmt.en_last_ctrl_pipe)} daz_ftz={int(fmt.en_daz_ftz_mode)} "
        f"lat={fmt.latency} seed={cfg.seed}"
    )
    cocotb.log.info("Test %s: %s", tag, context)

    def ref_model_add(a: int, b: int) -> int:
        fp_a = FloatingPoint(fmt.mant_bits, fmt.exp_bits, a)
        fp_b = FloatingPoint(fmt.mant_bits, fmt.exp_bits, b)
        return FloatingPoint.add(
            fp_a, fp_b, fmt.mode, en_daz_ftz=fmt.en_daz_ftz_mode
        ).get_binary()

    bench = FpaddTestbench(
        duv,
        exponent_width=fmt.exp_bits,
        mantissa_width=fmt.mant_bits,
        pipeline_latency=fmt.latency,
        predictor=ref_model_add,
        source_rng=cfg.make_rng(f"{tag}.source"),
        sink_rng=cfg.make_rng(f"{tag}.sink"),
        max_stall_cycles=int(cfg.extra.get("max_stall_cycles", 1024)),
        min_drain_cycles=int(cfg.extra.get("min_drain_cycles", 64)),
        context=context,
    )
    start_clock(duv.clk)
    return bench, fmt, cfg


def _directed_vectors(fmt: Format):
    # Part 1: Cartesian product of special values and boundary magnitudes (both signs).
    min_subnormal = 1
    max_subnormal = fmt.min_normal - 1
    max_finite = fmt.inf - 1
    min_nan = fmt.inf | 1
    max_nan = fmt.inf | max_subnormal
    magnitudes = {0, min_subnormal, max_subnormal, max_finite, fmt.inf, min_nan, max_nan}
    if fmt.exp_max > 1:
        one = fmt.encode_pow2(fmt.exp_max // 2)
        magnitudes.update((fmt.min_normal, fmt.min_normal + 1, max_finite - 1))
        magnitudes.update((one - 1, one, one + 1))
    signed = sorted(magnitudes | {value | fmt.sign_bit for value in magnitudes})
    for a, b in product(signed, repeat=2):
        yield FpaddInput(a, b)

    # Part 2: Rounding midpoints, sticky boundaries, cancellation, and overflow edges.
    for exp in sorted({fmt.exp_max - 1, fmt.exp_max // 2, min(fmt.exp_max - 1, fmt.mant_bits + 3)}):
        base = fmt.encode_pow2(exp) if exp else 0
        if not base:
            continue
        half = fmt.encode_pow2(exp - fmt.mant_bits - 1)
        y_values = {1}
        if half:
            y_values.update((half - 1, half, half + 1))
            quarter = fmt.encode_pow2(exp - fmt.mant_bits - 2)
            if quarter:
                y_values.add(quarter)
        if exp >= 5:
            y_values.add(((exp - 4) << fmt.mant_bits) | 1)
        for frac, y, sign_x, sign_y in product(
            sorted({0, 1, fmt.min_normal - 2, fmt.min_normal - 1}),
            sorted(y_values),
            (0, fmt.sign_bit),
            (0, fmt.sign_bit),
        ):
            a = base | frac | sign_x
            b = y | sign_y
            yield FpaddInput(a, b)
            yield FpaddInput(b, a)


def _random_finite_vectors(fmt: Format, rng, count: int):
    # Mix 4 equal buckets:
    #   0: uniform finite exponents
    #   1: boundary exponents (subnormal / min normal / bias / max normal)
    #   2: targeted exponent gaps (0..4, M+1, M+3, M+4, max_exp)
    #   3: near-cancellation pairs with opposite signs
    max_exp = fmt.exp_max - 1
    bias = fmt.exp_max // 2
    edges = sorted({0, min(1, max_exp), bias, max(0, max_exp - 1), max_exp})
    gaps = (0, 1, 2, 3, 4, fmt.mant_bits + 1, fmt.mant_bits + 3, fmt.mant_bits + 4, max_exp)

    for index in range(count):
        exp_a = rng.randint(0, max_exp)
        exp_b = rng.randint(0, max_exp)
        sign_a = rng.choice((0, fmt.sign_bit))
        sign_b = rng.choice((0, fmt.sign_bit))
        bucket = index % 4
        if bucket == 1:
            exp_a, exp_b = rng.choice(edges), rng.choice(edges)
        elif bucket == 2:
            exp_b = max(0, exp_a - rng.choice(gaps))

        a = (exp_a << fmt.mant_bits) | rng.getrandbits(fmt.mant_bits)
        b = (exp_b << fmt.mant_bits) | rng.getrandbits(fmt.mant_bits)
        if bucket == 3:
            b = max(0, min(fmt.inf - 1, a + rng.randint(-4, 4)))
            sign_b = sign_a ^ fmt.sign_bit
        yield FpaddInput(a | sign_a, b | sign_b)


@cocotb.test()
async def directed_extremes(duv) -> None:
    bench, fmt, cfg = await _make_testbench(duv, "fpadd.directed_extremes")
    await bench.reset(cycles=cfg.reset_cycles)
    await bench.run(_directed_vectors(fmt))


@cocotb.test()
async def random_binary(duv) -> None:
    bench, fmt, cfg = await _make_testbench(duv, "fpadd.random_binary")
    rng = cfg.make_rng("fpadd.random_binary.vectors")
    vectors = (
        FpaddInput(*(rng.getrandbits(fmt.width) for _ in range(2)))
        for _ in range(cfg.random_cycles)
    )
    await bench.reset(cycles=cfg.reset_cycles)
    await bench.run(vectors)


@cocotb.test()
async def random_finite(duv) -> None:
    bench, fmt, cfg = await _make_testbench(duv, "fpadd.random_finite")
    rng = cfg.make_rng("fpadd.random_finite.vectors")
    await bench.reset(cycles=cfg.reset_cycles)
    await bench.run(
        _random_finite_vectors(fmt, rng, cfg.random_cycles),
        source_probability=0.85,
        ready_probability=0.70,
    )


@cocotb.test()
async def exhaustive_small_width(duv) -> None:
    fmt = await _read_format(duv)
    cfg = get_sim_config()
    limit = int(cfg.extra.get("exhaustive_bits", 5))
    assert 0 <= limit <= 8, f"exhaustive_bits must be between 0 and 8, got {limit}"

    if fmt.width > limit:
        cocotb.log.info(
            "E=%d M=%d width=%d exceeds %d-bit exhaustive limit; skipping",
            fmt.exp_bits,
            fmt.mant_bits,
            fmt.width,
            limit,
        )
        return

    bench, _, _ = await _make_testbench(duv, "fpadd.exhaustive_small", fmt)
    await bench.reset(cycles=cfg.reset_cycles)
    await bench.run(
        FpaddInput(a, b) for a, b in product(range(1 << fmt.width), repeat=2)
    )


@cocotb.test()
async def flow_control(duv) -> None:
    bench, fmt, cfg = await _make_testbench(duv, "fpadd.flow_control")
    base_stall_vectors = (
        FpaddInput(fmt.inf, 0),
        FpaddInput(fmt.inf, fmt.inf | fmt.sign_bit),
        FpaddInput(1, 1),
        FpaddInput(1, fmt.sign_bit),
        FpaddInput(fmt.inf | 1, fmt.min_normal),
        FpaddInput(fmt.inf - 1, fmt.inf - 1),
        FpaddInput(fmt.min_normal, fmt.min_normal | fmt.sign_bit),
        FpaddInput(fmt.inf - 1, fmt.sign_bit | 1),
    )
    stall_count = max(len(base_stall_vectors), fmt.capacity + 2)
    stall_vectors = [
        base_stall_vectors[idx % len(base_stall_vectors)] for idx in range(stall_count)
    ]

    # 1. Full-throughput streaming without backpressure: verify exact latency and II = 1.
    await bench.reset(cycles=cfg.reset_cycles)
    stream_rng = cfg.make_rng("fpadd.flow_control.stream")
    await bench.run(_random_finite_vectors(fmt, stream_rng, 32))
    assert bench.scoreboard.checked == 32 and bench.stalled_input == 0, bench.context
    assert bench.first_out_cycle - bench.first_in_cycle == fmt.latency, bench.context
    assert bench.last_out_cycle - bench.first_out_cycle + 1 == bench.scoreboard.checked, (
        bench.context
    )

    # 2. Fill pipeline under output backpressure until stalled, hold 4 cycles, then release.
    await bench.reset(cycles=cfg.reset_cycles)
    pending: FpaddInput | None = None
    remaining: list[FpaddInput] = []
    for idx, vector in enumerate(stall_vectors):
        if not await bench.step(vector, ready=False):
            pending = vector
            remaining = stall_vectors[idx + 1 :]
            break
    assert pending is not None, f"{bench.context}: pipeline did not stall under backpressure"
    for _ in range(4):
        assert not await bench.step(pending, ready=False), bench.context
    assert (
        bench.accepted == fmt.capacity and bench.stalled_input and bench.stalled_output
    ), bench.context
    await bench.run([pending, *remaining])
    assert bench.scoreboard.checked == len(stall_vectors), bench.context

    # 3. Reset with transactions in flight and confirm stale results are flushed.
    await bench.reset(cycles=cfg.reset_cycles)
    for vector in stall_vectors[: fmt.capacity]:
        assert await bench.step(vector, ready=False), bench.context
    assert bench.scoreboard.pending == fmt.capacity and bench.scoreboard.checked == 0, bench.context
    await bench.reset(cycles=cfg.reset_cycles)
    await bench.run(
        [
            FpaddInput(0, 0),
            FpaddInput(1 | fmt.sign_bit, 0),
            FpaddInput(fmt.inf | 1, 1),
        ]
    )
    assert bench.scoreboard.checked == 3, bench.context
