# Hard-block timing (GW2A-18C, C8/I7)

How long each of the FPGA's hard blocks takes, as `tools/fpga/fmax.py` times them. The course's
`scripts/fmax.py` times only fabric, LUT RAM, block RAM read straight through, and the three plain
multipliers; `tools/fpga/hard_blocks.py` adds the rest. `python3 tools/fpga/hard_blocks.py` prints the
same numbers from the code that uses them.

What has no simulation model or no timing at all, cell by cell, is in [missing_cell_data.md](missing_cell_data.md).

All figures are nanoseconds at our part's speed grade, C8/I7, worst case (max).

## Summary

| Block | The number to remember |
|---|---|
| LUT RAM | about 0.4–0.6 ns from read address to data (one LUT) |
| Block RAM, read straight through | 2.26 ns from the clock |
| Block RAM, output register | 0.31 ns from the clock, a cycle later |
| DSP multiply, 9×9 or 18×18 | 3.64 ns |
| DSP multiply-add, 18×18 | 3.77 ns |
| DSP multiply, 36×36 | 6.0 ns, the slowest block on the chip |

## Fabric, for comparison

| Path | ns | Source |
|---|---|---|
| LUT4, by input (I3 fastest, I1 slowest) | 0.37–0.57 | apycula; nextpnr |
| Flip-flop, clock to output | 0.23 | datasheet tCO_CFU |
| Flip-flop set-up | 0.035 | apycula |
| Set/reset to flip-flop output | 1.15 | datasheet tSR_CFU |

## LUT RAM

`RAM16SDP4`: 16 words × 4 bits, written on the clock, read asynchronously. nextpnr places only this
width, so `RAM16S1`, `RAM16S2`, `RAM16S4`, `RAM16SDP1` and `RAM16SDP2` are rewritten as one before place
and route (same timing). Free in the area count; has netlist simulation models.

| Path | ns | Source |
|---|---|---|
| Read address bit 0 → data | 0.549 | apycula |
| Read address bit 1 → data | 0.570 | apycula |
| Read address bit 2 → data | 0.462 | apycula |
| Read address bit 3 → data | 0.371 | apycula |
| Clock → data (a write showing through) | 0.314 | apycula |
| Set-up: write address, data, write enable | 0.035 | apycula |

## Block RAM

`SP`, `SPX9` (single port), `SDPB`, `SDPX9B` (one write port, one read port), `DPB`, `DPX9B` (two
read-write ports), `pROM`, `pROMX9` (read-only). `SDP`, `SDPX9`, `DP`, `DPX9`, `ROM` and `ROMX9` are
rewritten as their `B` or `p` forms before place and route. Both ports have the same timing. Free in the
area count; **no netlist simulation models** (see [missing_cell_data.md](missing_cell_data.md)).

| Path | ns | Source |
|---|---|---|
| Clock → data, read straight through (`READ_MODE` 0) | **2.26** | datasheet tCOAD_BSRAM |
| Clock → data, from the output register (`READ_MODE` 1) | **0.31** | datasheet tCOOR_BSRAM |
| With the output register: array → output register, inside the block | 2.30 | datasheet + apycula |
| Set-up: address (`AD`, `ADA`, `ADB`) | 0.035 | apycula |
| Set-up: data in (`DI`, `DIA`, `DIB`) | 0.035 | apycula |
| Set-up: write enable (`WRE`, `WREA`, `WREB`) | 0.035 | apycula |
| Set-up: block select (`BLKSEL*`) | 0.035 | apycula |
| Set-up: clock enable (`CE*`) | 0.087 | apycula |
| Set-up: output clock enable (`OCE*`) | 0.096 | apycula |
| Set-up: `RESET*`, `RESET_MODE` synchronous | 0.035 | apycula |
| Set-up: `RESET*`, `RESET_MODE` asynchronous | 0.438 | apycula |

- **The output register trades a cycle for time:** the data comes 0.31 ns after the clock instead of
  2.26, one cycle later. The 2.30 ns array read is then a path of its own, which the clock period must
  still cover.
- The course's script times read-through only, and times an output-register read as 2.26 ns.

## DSP

All nine kinds: `MULT9X9`, `MULT18X18`, `MULT36X36`, `MULTALU18X18`, `MULTALU36X18`,
`MULTADDALU18X18`, `ALU54D`, `PADD9`, `PADD18`, with any combination of input registers (`AREG`,
`BREG`, `CREG`, `DREG`, the sign and `ACCLOAD` registers, and their numbered forms), pipeline registers
(`PIPE_REG`, `PIPE0_REG`, `PIPE1_REG`) and output registers (`OUT_REG`, `OUT0_REG`, `OUT1_REG`). Free in
the area count. The course's simulation models cover only the unregistered `MULT9X9`, `MULT18X18` and
`MULT36X36`.

### One stage of logic

Operand to output with no registers, or between two ranks of registers:

| Block | ns | Source |
|---|---|---|
| `MULT9X9` | 3.64 | datasheet: 275 MHz |
| `MULT18X18` | 3.64 | datasheet: 275 MHz |
| `MULTALU18X18` | 3.77 | datasheet: 265 MHz (18×18 multiply-add) |
| `MULTADDALU18X18` | 3.77 | datasheet: 265 MHz |
| `MULT36X36` | 6.0 | course: Gowin gives 3.78; a board measured about this |
| `MULTALU36X18` | ≤ 6.0 | bound: no figure; no slower than `MULT36X36` |
| `ALU54D` | ≤ 3.77 | bound: no figure; the adder alone, at most the multiply-add |
| `PADD9`, `PADD18` | ≤ 3.64 | bound: no figure; a pre-adder, at most a multiplier |

### Registers

| Path | ns | Source |
|---|---|---|
| Clock → output, from the output register | 0.04 | datasheet tCOOR_DSP |
| Clock → output, from the pipeline register | 0.08, plus one stage | datasheet tCOPR_DSP |
| Clock → output, from the input registers | 0.25, plus one stage | datasheet tCOIR_DSP |
| Sign and select inputs (`ASIGN`, `BSIGN`, `ASEL`, `BSEL`) → output, unregistered | 0.43 | course |
| Set-up into any DSP register, and `CE`, `RESET` | ≤ 0.44 | bound: no figure; the largest set-up of any block on the chip |
| Input registers → pipeline or output register, inside the block | 0.25 + one stage + 0.44 | from the rows above |
| Pipeline → output register, inside the block | 0.08 + one stage + 0.44 | from the rows above |

- **Registering the output is almost free** at the output (0.04 ns), but the stage before it still takes
  3.6 to 6 ns inside the block.
- For `MULTADDALU18X18`, an input counts as registered only if both halves' registers are on (`A0REG` and
  `A1REG`, and so on). If only one is, it's timed as unregistered, which can only be slower.
- Cascade outputs (`CASO`, `SOA`, `SOB`, `SO`, `SBO`) may only go to another DSP: nextpnr stops otherwise.

## Which cells have a simulation model

The netlist tests (`just test-programs-synth`) simulate the synthesized core with yosys's Gowin library,
`share/yosys/gowin/cells_sim.v`, plus the course's `scripts/gowin_dsp_sim.v`. A cell without a model there
can't pass them, however well it's timed. Checked by simulating each cell and reading the library (yosys
0.69+276, oss-cad-suite 2026-10-12):

| | Cells |
|---|---|
| **Simulate** (56) | `LUT1`–`LUT4`; `MUX2`, `MUX2_LUT5`–`MUX2_LUT8`; `ALU` (carry chain); every flip-flop (`DFF`, `DFFE`, `DFFS`, `DFFSE`, `DFFR`, `DFFRE`, `DFFP`, `DFFPE`, `DFFC`, `DFFCE` and their falling-edge `DFFN*` forms); latches (`DL*`); LUT RAM (`RAM16S1`, `RAM16S2`, `RAM16S4`, `RAM16SDP1`, `RAM16SDP2`, `RAM16SDP4`); `VCC`, `GND`; buffers `IBUF`, `OBUF`, `TBUF`, `IOBUF`, `ELVDS_OBUF`, `TLVDS_OBUF` |
| **Simulate through the course's file** (3) | `MULT9X9`, `MULT18X18`, `MULT36X36`, **unregistered only**: a register parameter stops the simulation with an error |
| **Empty in `cells_sim.v`** (38): the cell exists, its outputs are never driven | block RAM `SP`, `SPX9`, `SDP`, `SDPX9`, `DP`, `DPX9`; clocks `rPLL`, `PLLVR`, `OSC`, `OSCZ`, `OSCF`, `OSCH`, `OSCW`, `OSCO`; I/O `IDDR`, `IDDRC`, `ODDR`, `ODDRC`, `IDES4`, `IDES8`, `IDES10`, `IDES16`, `IVIDEO`, `OSER4`, `OSER8`, `OSER10`, `OSER16`, `OVIDEO`, `IDES4_MEM`, `OSER4_MEM`, `DQS`; others `GSR`, `BANDGAP`, `EMCU`, `__APICULA_LUT5`–`8` |
| **Not in `cells_sim.v` at all** (53): a port list in `cells_xtra_gw2a.v`; the netlist doesn't elaborate ("unknown module") | block RAM `SDPB`, `SDPX9B`, `DPB`, `DPX9B`, `pROM`, `pROMX9`, `ROM`, `ROMX9`; LUT ROM `ROM16`; DSP `MULTALU18X18`, `MULTALU36X18`, `MULTADDALU18X18`, `ALU54D`, `PADD9`, `PADD18` (and the three multipliers, which the course's file supplies); `INV`; `LUT5`–`LUT8`; clocks `PLL`, `BUFG`, `BUFS`, `CLKDIV`, `CLKDIV2`, `DCS`, `DQCE`, `DHCEN`, `DLLDLY`; I/O `IODELAY`, `IEM`, `IDDR_MEM`, `ODDR_MEM`, `IDES8_MEM`, `OSER8_MEM`, `TLVDS_IBUF`, `TLVDS_TBUF`, `TLVDS_IOBUF`, `ELVDS_IBUF`, `ELVDS_TBUF`, `ELVDS_IOBUF`, `IBUF_R`, `IOBUF_R`, `ELVDS_IBUF_R`, `ELVDS_IOBUF_R`, `ELVDS_IBUF_MIPI`, `MIPI_IBUF`, `I3C_IOBUF`; `OTP`, `SAMB` |

**What that means for a core,** by what yosys makes from ordinary RTL:

| RTL | Cell yosys makes | Netlist tests |
|---|---|---|
| logic, `+`, comparisons, flip-flops, wide muxes | `LUT*`, `ALU`, `DFF*`, `MUX2_LUT*` | pass |
| a small array read asynchronously | `RAM16SDP*` (LUT RAM) | pass |
| `a * b`, combinational | `MULT9X9`, `MULT18X18`, `MULT36X36` | pass (the course's models) |
| a multiplier instantiated with its registers on (yosys itself only makes combinational ones) | `MULT*` with `AREG` and the like | **fail**: the course's model stops |
| an instantiated `MULTALU*`, `MULTADDALU18X18`, `ALU54D` or `PADD*` (yosys doesn't make them from RTL) | those cells | **fail**: no model |
| a larger array, or one read on the clock | `SP`, `SPX9` | **fail**: empty, so reads are wrong |
| the same, two ports | `SDPB`, `SDPX9B`, `DPB`, `DPX9B` | **fail**: doesn't elaborate |
| a constant table read on the clock | `pROM`, `pROMX9` | **fail**: doesn't elaborate |
| a clock made inside the design | `rPLL`, `CLKDIV`, `DQCE`... | **fail**, and against the course's clock rule |

So for a core that must pass the netlist tests, the usable hard blocks are **LUT RAM and the three
unregistered multipliers**. Everything else is timed by `tools/fpga/fmax.py`, but needs a model from the
course staff before it can be used.

## Not timed

`fmax.py` stops on these and names them:

| Kind | Blocks | Why |
|---|---|---|
| Clock | `rPLL`, `PLL`, `PLLVR`, `CLKDIV`, `CLKDIV2`, `DQCE`, `DCS`, `DHCEN`, `DLLDLY`, `BUFG`, `OSC*` | the course allows one clock, straight from its pin |
| I/O | `IDDR*`, `ODDR*`, `IDES*`, `OSER*`, `IVIDEO`, `OVIDEO`, `IODELAY`, `IEM`, `DQS`, `*_MEM` | they need a pin, and `fmax_top` has three |
| Not on this chip | `OTP`, `SAMB`, `BANDGAP`, `EMCU`, `FLASH*` | nextpnr has nowhere to place them |

`BUFS` is a wire to nextpnr: it's removed before place and route. `ROM16` becomes a LUT4, and `INV` a LUT.

## Sources

| Tag | What |
|---|---|
| datasheet | Gowin [DS226](https://cdn.gowinsemi.com.cn/DS226E.pdf) (GW2AR, the Tang Nano 20K's part) and [DS102](https://cdn.gowinsemi.com.cn/DS102E.pdf) (GW2A), tables 3-13 to 3-16, C8/I7 max. The two agree |
| apycula | the chip database in oss-cad-suite 2026-10-12 (`apycula/GW2A-18C.msgpack.xz`), C8/I7. Its block RAM numbers match the datasheet's, and nextpnr writes the same set-ups |
| course | `scripts/fmax.py`'s `LUT_ARCS` and `DSP_ARCS` (Gowin EDA's own analysis) |
| bound | Gowin publishes no figure. Built from the published ones so it can only make an estimate slower than the chip |

## How it was checked

- **Week 9's full core:** the same periods as the course's script, to the picosecond, on four seeds
  (19.468, 18.893, 17.160, 18.016 ns).
- **One small design per block** (every kind above, registered and unregistered): each places, routes and
  is timed. The course's script stops on the DSPs other than the three plain multipliers, on `ROM`,
  `SP`, `SDPB`, `SDPX9B` and registered modes. Where both can time a design, they agree exactly, except
  block RAM's output-register read (0.31 here, 2.26 there).
- **Not checked on a board.** The bounds are untested, and nothing here adds simulation models: a design
  using block RAM or a registered DSP still can't pass the netlist tests (see [above](#which-cells-have-a-simulation-model)).
