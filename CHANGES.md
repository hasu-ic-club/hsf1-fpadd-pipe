# Changes of HSF1-FPADD-PIPE

## v0.4, Dec 16, 2026
Added optional DAZ/FTZ mode (`EN_DAZ_FTZ_MODE`) to reduce area and shorten critical paths when subnormal support is not needed.

- Preproc: Classified `exp == 0` inputs as zero directly in boundary detection without input mantissa masking, and removed hidden-bit zero checks and subnormal exponent muxes from the main path.
- ALU: Tied `exp_limit_out` to zero in DAZ/FTZ mode to drop the subnormal shift-limit subtractor and pipeline registers.
- Postproc: Flushed underflowing results (`lzc >= exp`) to signed zero and drove the left-shift amount directly from LZC, removing exponent range checks and `lzc < exp` from the shifter path.
- Verification: Updated reference model and extended the Cocotb regression matrix with DAZ/FTZ cases.

## v0.3, Dec 16, 2026

### Optimization
Optimized the datapath and pipeline control for better timing and area.

Datapath:
- Preproc: Swapped operands by exponent only. Computed exponent differences in parallel, Use a radix-4 narrow-input jam right shifter for align. Moved subtraction pre-inversion into PreProc, and muxed special/bypass results onto the operand X's path.
- ALU: Used dual parallel adders for add/subtract magnitude resolution, switched to a hierarchical block LZC, precomputed exponent increments and shift limits in parallel, and narrowed the bypass mux.
- Postproc: Ran radix-4 left shifting in parallel with GRS rounding and exponent carry, moved `lzc < exp` comparison into this stage, simplified overflow detection, and drove exception flags directly from propagated flags.

Pipeline control:
- Replaced intermediate skid buffers with shared-enable DFF stages and a valid shift register, keeping a single output skid buffer.
- Added `EN_LAST_CTRL_PIPE` to optionally register `READY` at the output stage.

### New Pytest-driven Framework
Migrated the project with new Pytest-driven verification framework.

Added FPGA and ASIC synthesis evaluation targets via FuseSoC.

### Linting and Bug Fix
- Cleaned up naming and static lint compliance.
- Fixed `LZC_WIDTH` off-by-one width mismatch for `MANTISSA_WIDTH = 1` and resolved Verilator (`-Wall`) and Verible lint issues.


### License Migration
We've migrated from the MIT License to the **SHL-2.1 License**!

Don't worry, SHL-2.1 is a hardware-focused license based on Apache License 2.0, designed to remain just as permissive as the MIT License while addressing the specific needs of hardware design.

For more details, please refer to the [License](README.md#license) section.

## v0.2, Nov 23, 2026
- Fixed the sign of zero when adding signed zeros or when two nonzero operands cancel exactly.
- Fixed overflow handling for all four rounding modes. The adder now returns infinity or the largest finite value with the correct sign and sets the result flags accordingly.
- Fixed out-of-range bit selections in the barrel shifters and ALU for small exponent and mantissa widths.
- Updated the Python reference model and expanded parameterized regression across exponent widths, mantissa widths, and all four rounding modes.
