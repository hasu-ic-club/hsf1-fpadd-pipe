# HSF1 Pipelined Floating Point Adder (FPADD-PIPE)

[![License: SHL-2.1](https://img.shields.io/badge/License-SHL--2.1-blue.svg)](LICENSE.SHL-2.1)
[![Language: SystemVerilog](https://img.shields.io/badge/Language-SystemVerilog-informational.svg)](proj)
[![Package Manager: FuseSoC](https://img.shields.io/badge/Package%20Manager-FuseSoC-success.svg)](https://github.com/olofk/fusesoc)
[![CI Lint & Sim](https://github.com/hasu-ic-club/hsf1-fpadd-pipe/actions/workflows/ci-lint-sim-verilator.yml/badge.svg)](https://github.com/hasu-ic-club/hsf1-fpadd-pipe/actions/workflows/ci-lint-sim-verilator.yml)

HSF1 is a pipelined parameterized ANY-precision floating point adder designed for high-performance computing applications.
It can be configured to support various floating point formats by adjusting the parameters for exponent and mantissa widths.

This IP is pipelined to achieve high throughput, making it suitable for applications requiring fast floating point arithmetic operations.

## Recent Updates
See the [CHANGES](CHANGES.md) file for the full update log.

## Features
- Fully pipelined architecture with II = 1
- Parameterized exponent and mantissa widths (`EXPONENT_WIDTH`: 1–32, `MANTISSA_WIDTH`: 1–128)
- Parameterized IEEE 754 rounding modes (`FP_ROUND_MODE`):
  - Round to Nearest, Ties to Even (`0`)
  - Round Toward Zero (`1`)
  - Round Toward Positive Infinity (`2`)
  - Round Toward Negative Infinity (`3`)
- Optional last-stage control pipeline registers (`EN_LAST_CTRL_PIPE`) to break `READY` timing paths
- Optional DAZ/FTZ mode (`EN_DAZ_FTZ_MODE`) to flush subnormal inputs and underflowing results to signed zero
- Full IEEE 754 exception handling for NaN, Infinity, signed zeros, and subnormal operands/results
- Multi-simulator Cocotb verification (Verilator, Cadence Xcelium, Synopsys VCS) and multi-tool static lint (Slang, Verilator, Verible)

## Getting Started

### Environment Requirements
This IP is organized with [FuseSoC](https://github.com/olofk/fusesoc) and verified using **Pytest + FuseSoC + Edalize + Cocotb 2.0** (requires Python `>= 3.10`).

Install the Python environment with `uv` (recommended) or `pip`:

```bash
# Recommended: uv
uv sync

# Or standard pip inside a virtual environment
pip install -e .
```

External EDA tools expected on `PATH`:
- **Simulation**: `verilator` (default, `>= 5.x`), `xrun` (Cadence Xcelium), `vcs` (Synopsys VCS)
- **Static Lint**: `slang`, `verilator`, `verible-verilog-lint` (missing linters are automatically skipped)
- **Synthesis (optional)**: `synplify_premier_dp` (FPGA), `dc_shell-t` (ASIC, Synopsys Design Compiler)

### RTL Infrastructure Dependencies
This IP core depends on the [Hasunosora HDL Infrastructure Library](https://github.com/hasu-ic-club/hasunosora-hdl-infra).
The library is pre-configured in [`fusesoc.conf`](fusesoc.conf). Fetch or update it before running lint or simulation:

```bash
uv run fusesoc --config=fusesoc.conf library update
```

### Running Lint and Simulation with Pytest

Run commands from the repository root:

```bash
# Run everything (static lint + all Cocotb simulations on Verilator)
uv run pytest

# Run static lint only (Slang, Verilator, Verible)
uv run pytest -m lint
uv run pytest -m lint --lint-tools=slang,verilator

# Run Cocotb simulations only (default simulator: Verilator)
uv run pytest -m sim

# Filter by format, rounding mode, or special case name
uv run pytest -m sim -k "fp32_rne"
uv run pytest -m sim -k "fp8"
uv run pytest -m sim -k "rtn"
uv run pytest -m sim -k "last_ctrl_pipe"

# Switch simulator backend to Cadence Xcelium or Synopsys VCS
uv run pytest -m sim --tool=xcelium -k "fp32_rne"
uv run pytest -m sim --tool=vcs -k "fp32_rne"

# Choose a stimulus profile (defined in test/sim_config.yaml: quick, default, long)
uv run pytest -m sim --profile=quick
uv run pytest -m sim --profile=long -k "fp32_rne"

# Override RNG seed, random vector count, or extra simulation options
uv run pytest -m sim -k "fp32_rne" --seed=12345 --cycles=500
uv run pytest -m sim -k "e1m3_rne" --sim-opt exhaustive_bits=5 --sim-opt max_stall_cycles=2048

# Run a single Cocotb test function inside a case
COCOTB_TEST_FILTER=directed_extremes uv run pytest -m sim -k "fp32_rne"

# Dump waveforms (auto-selects format per simulator, saved under build/pytest/)
#   verilator -> dump.vcd | xcelium -> ida.db (fallback: waves.shm) | vcs -> waves.fsdb (fallback: waves.vpd)
uv run pytest -m sim -k "fp32_rne" --waves
uv run pytest -m sim -k "fp32_rne" --wave-format=fst
uv run pytest -m sim -k "fp32_rne" --tool=xcelium --waves
uv run pytest -m sim -k "fp32_rne" --tool=vcs --wave-format=vpd
```

#### Pytest CLI Options

| Option | Default | Description |
| --- | --- | --- |
| `--tool` | `verilator` | Simulator backend (`verilator`, `xcelium`, `vcs`, ...) |
| `--profile` | `default` | Stimulus profile in [`test/sim_config.yaml`](test/sim_config.yaml) (`quick`, `default`, `long`) |
| `--seed` | *(from config)* | Global RNG seed (integer or `random`) |
| `--cycles` | *(from config)* | Override `random_cycles` (number of random vectors per test) |
| `--sim-opt KEY=VALUE` | *(none)* | Repeatable override for `sim_config.yaml` options (e.g. `exhaustive_bits=6`, `max_stall_cycles=2048`, `min_drain_cycles=128`) |
| `--waves` | `false` | Enable waveform capture (`vcd` / `ida` / `shm` / `fsdb` / `vpd`) |
| `--wave-format` | `auto` | Explicit waveform format (`vcd`, `fst`, `ida`, `shm`, `fsdb`, `vpd`); implies `--waves` |
| `--lint-tools` | `slang,verilator,verible` | Comma-separated linters enabled for [`test/test_ip.py`](test/test_ip.py) (`test_core_lint`) |
| `--sim-config` | `test/sim_config.yaml` | Path to global simulation config YAML |
| `--cases` | `proj/tb/cases.yaml` | Comma-separated path(s) to custom `cases.yaml` manifest(s) |

### Standalone Execution via FuseSoC

You can also invoke the `lint`, `sim`, `synth`, or `synth_dc` targets directly through FuseSoC for arbitrary parameter combinations:

```bash
# Static Verilator lint
uv run fusesoc --config=fusesoc.conf run --target=lint hasunosora:arith:fpadd_pipe

# Standalone Cocotb simulation with Verilator
PYTHONPATH="$PWD/proj/tb" \
  uv run fusesoc --config=fusesoc.conf run --target=sim hasunosora:arith:fpadd_pipe \
  --tool=verilator --EXPONENT_WIDTH=8 --MANTISSA_WIDTH=23 --FP_ROUND_MODE=0

# ASIC synthesis with Synopsys Design Compiler (provide your own .db standard cell library)
uv run fusesoc --config=fusesoc.conf run --target=synth_dc \
  --build-root=build/dc_fp32_rne hasunosora:arith:fpadd_pipe \
  --EXPONENT_WIDTH=8 --MANTISSA_WIDTH=23 --FP_ROUND_MODE=0 \
  --target_library=/path/to/stdcell.db
```

For `synth_dc`, [`proj/scripts/dc/synth.tcl`](proj/scripts/dc/synth.tcl) also recognizes optional environment variables: `DC_TARGET_LIB` (fallback if `--target_library` is omitted), `DC_LINK_LIBS`, `DC_CLK_PERIOD` (clock period in ns), `DC_SDC_FILE` (custom SDC path), `DC_MAX_CORES` (default `8`), `DC_RETIME_MODE` (`off` [default] / `full`), and `DC_GATE_CLOCK` (`0` [default] / `1`). Reports, gate-level netlist, and `.ddc` are generated under `<build-root>/hasunosora_arith_fpadd_pipe_*/synth_dc-design_compiler/reports/`.

#### Core Parameters (`sim` / `synth` / `synth_dc` Targets)

| Parameter | Default | Description |
| --- | --- | --- |
| `EXPONENT_WIDTH` | `8` | Exponent bit width (1–32) |
| `MANTISSA_WIDTH` | `23` | Mantissa bit width (1–128) |
| `FP_ROUND_MODE` | `0` | `0`: RNE (ties to even), `1`: RTZ, `2`: RTP (+inf), `3`: RTN (-inf) |
| `EN_LAST_CTRL_PIPE` | `0` | `0`: combinational `READY`, `1`: register `READY` on the last stage |
| `EN_DAZ_FTZ_MODE` | `0` | `0`: IEEE 754 subnormals, `1`: flush subnormal inputs (DAZ) and underflowing results (FTZ) to signed zero |

## Testing

The regression manifest [`proj/tb/cases.yaml`](proj/tb/cases.yaml) covers:
- **Formats across all 4 rounding modes**: FP64 (`11:52`), FP32 (`8:23`), FP16 (`5:10`), BF16 (`8:7`), FP8 E4M3 (`4:3`), FP8 E5M2 (`5:2`), FP4 E2M1 (`2:1`), `E=1` edge (`1:3`), and `M=1` edge (`3:1`)
- **Control-pipe coverage**: `fp32_rne_last_ctrl_pipe` (`EN_LAST_CTRL_PIPE = 1`)
- **DAZ/FTZ coverage**: `EN_DAZ_FTZ_MODE = 1` across FP32 (all 4 rounding modes), BF16, FP4 E2M1 (all 4 rounding modes), `E=1`, `M=1`, and narrow-exponent (`2:6`) formats

Each configuration runs the same 5 Cocotb tests in [`proj/tb/cocotb_hsf1_fpadd_pipe.py`](proj/tb/cocotb_hsf1_fpadd_pipe.py) against the arbitrary-precision Python reference model [`proj/tb/floating_point.py`](proj/tb/floating_point.py), checking the sum bits along with the NaN, infinity, and exception flags:

| Test Function | Description |
| --- | --- |
| `directed_extremes` | Checks signed zeros, NaNs, infinities, and boundary cases for cancellation, subnormal results, rounding midpoints, and overflow. |
| `random_binary` | Generates uniform random operand bit patterns across the entire encoding space, including special values. |
| `random_finite` | Generates finite operands biased toward boundary exponents, large exponent gaps, and near cancellation, with random input gaps and output backpressure. |
| `exhaustive_small_width` | Checks every ordered pair of operand encodings for small formats up to `exhaustive_bits` total width (default `5` bits, covering `fp4_e2m1`, `e1m3`, and `e3m1`). |
| `flow_control` | Verifies exact pipeline latency and II = 1 streaming, stall stability and full-capacity buffering under output backpressure, and mid-flight reset flushing. |

Stimulus profiles (`quick`, `default`, `long`), `seed`, `reset_cycles`, `clk_period_ns`, `exhaustive_bits`, `max_stall_cycles`, and `min_drain_cycles` are configured in [`test/sim_config.yaml`](test/sim_config.yaml).

## Known Issues
Currently, we have not found any known functional issues with this IP core. If you encounter any problems or bugs, please report them by opening an issue in this repository.

## License
All hardware designs, RTL sources, constraints, and scripts in this repository are licensed under the Solderpad Hardware License, Version 2.1 (`Apache-2.0 WITH SHL-2.1`).

- See [LICENSE.SHL-2.1](LICENSE.SHL-2.1) for the Solderpad Hardware License v2.1 terms.
- See [LICENSE](LICENSE) for the underlying Apache License, Version 2.0 terms.

At your option, you may also treat this work as licensed under the standard Apache License, Version 2.0.

## Contributing
Contributions are welcome! If you find any issues or have suggestions for improvements, please open an issue or submit a pull request.
