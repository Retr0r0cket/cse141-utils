# Cells with missing data (GW2A-18C)

Which of the FPGA's cells have no **simulation model** (so a netlist using them can't pass `just
test-programs-synth`) and which have no **timing** (so `just fmax` can't estimate a design using them).
Checked on yosys 0.69+276 and nextpnr in oss-cad-suite 2026-10-12. The timing numbers we do have, and
where they come from, are in [hard_block_timing.md](hard_block_timing.md).

## At a glance

| Cell | Simulation model | Timing in nextpnr | Timing in our `tools/fpga/fmax.py` |
|---|---|---|---|
| `LUT1`–`LUT4`, `MUX2_LUT5`–`8`, `ALU`, flip-flops | yes | yes (LUT1–3 patched by the course) | yes |
| LUT RAM `RAM16SDP4` | yes | yes | yes |
| LUT RAM `RAM16S1`, `RAM16S2`, `RAM16S4`, `RAM16SDP1`, `RAM16SDP2` | yes | **can't place them** | yes (rewritten as `RAM16SDP4`) |
| `MULT9X9`, `MULT18X18`, `MULT36X36`, unregistered | course's file | **none** | yes (course's numbers) |
| The same with registers on | **no** (the course's model stops) | **none** | yes |
| `MULTALU18X18`, `MULTADDALU18X18` | **no** | **none** | yes |
| `MULTALU36X18`, `ALU54D`, `PADD9`, `PADD18` | **no** | **none** | **bound only** (no published figure) |
| Block RAM `SP`, `SPX9` | **empty** | read-through only | yes |
| Block RAM `SDPB`, `SDPX9B`, `DPB`, `DPX9B` | **no** | read-through, port A, some set-ups | yes |
| Block RAM `SDP`, `SDPX9`, `DP`, `DPX9` | **empty** | **can't place them** | yes (as their `B` forms) |
| ROM `pROM`, `pROMX9` | **no** | **none** | yes |
| ROM `ROM`, `ROMX9` | **no** | **can't place them** | yes (as `pROM`, `pROMX9`) |
| LUT ROM `ROM16` | **no** | yes (as a LUT4) | yes |
| `INV` | **no** | yes (as a LUT) | yes |
| `BUFS` | **no** | **can't place it** | yes (removed: a wire) |
| Clock blocks | **no** | partly | **refused** |
| I/O blocks | **no** | need a pin | **refused** |
| `OTP`, `SAMB`, `BANDGAP`, `EMCU`, `FLASH*` | **no** | **can't place them** | **refused** |

## No simulation model

**Empty in `cells_sim.v`** (38): the module exists, but nothing drives its outputs, so a simulation reads
undriven values (X in Icarus, wrong data in Verilator):

| Kind | Cells |
|---|---|
| Block RAM | `SP`, `SPX9`, `SDP`, `SDPX9`, `DP`, `DPX9` |
| Clock | `rPLL`, `PLLVR`, `OSC`, `OSCZ`, `OSCF`, `OSCH`, `OSCW`, `OSCO` |
| I/O | `IDDR`, `IDDRC`, `ODDR`, `ODDRC`, `IDES4`, `IDES8`, `IDES10`, `IDES16`, `IVIDEO`, `OSER4`, `OSER8`, `OSER10`, `OSER16`, `OVIDEO`, `IDES4_MEM`, `OSER4_MEM`, `DQS` |
| Other | `GSR`, `BANDGAP`, `EMCU`, `__APICULA_LUT5`–`__APICULA_LUT8` |

**Not in `cells_sim.v` at all** (53): only a port list in `cells_xtra_gw2a.v`, so the netlist doesn't
elaborate ("unknown module"):

| Kind | Cells |
|---|---|
| Block RAM and ROM | `SDPB`, `SDPX9B`, `DPB`, `DPX9B`, `pROM`, `pROMX9`, `ROM`, `ROMX9` |
| LUT ROM | `ROM16` |
| DSP | `MULTALU18X18`, `MULTALU36X18`, `MULTADDALU18X18`, `ALU54D`, `PADD9`, `PADD18`; and `MULT9X9`, `MULT18X18`, `MULT36X36`, which the course's `scripts/gowin_dsp_sim.v` supplies for unregistered use only |
| Logic | `INV`, `LUT5`–`LUT8` |
| Clock | `PLL`, `BUFG`, `BUFS`, `CLKDIV`, `CLKDIV2`, `DCS`, `DQCE`, `DHCEN`, `DLLDLY` |
| I/O | `IODELAY`, `IEM`, `IDDR_MEM`, `ODDR_MEM`, `IDES8_MEM`, `OSER8_MEM`, `TLVDS_IBUF`, `TLVDS_TBUF`, `TLVDS_IOBUF`, `ELVDS_IBUF`, `ELVDS_TBUF`, `ELVDS_IOBUF`, `IBUF_R`, `IOBUF_R`, `ELVDS_IBUF_R`, `ELVDS_IOBUF_R`, `ELVDS_IBUF_MIPI`, `MIPI_IBUF`, `I3C_IOBUF` |
| Other | `OTP`, `SAMB` |

**For a core:** of the hard blocks, only **LUT RAM** and the **three unregistered multipliers** pass the
netlist tests. yosys doesn't make the other DSPs, `INV` or `LUT5`–`8` from ordinary RTL, but it does make
block RAM (`SP`, `SPX9`, `SDPB`, `SDPX9B`, `DPB`, `DPX9B`, `pROM`, `pROMX9`) for a large array or one read on
the clock: keep arrays small and read them asynchronously, or they fail.

## No timing

**In nextpnr's SDF** (what the course's `scripts/fmax.py` sees), these are missing; the course patches
the first two rows itself:

| Missing | Cells |
|---|---|
| Some LUT inputs | `LUT1`–`LUT3`, pass-through LUTs |
| Everything | `MULT9X9`, `MULT18X18`, `MULT36X36` |
| Everything | `MULTALU18X18`, `MULTALU36X18`, `MULTADDALU18X18`, `ALU54D`, `PADD9`, `PADD18`; `pROM`, `pROMX9` (as `ROM`) |
| The output-register read mode (timed as 2.26 ns, not 0.31) | every block RAM |
| Port B's read, and set-ups (some ports) | `DPB`, `DPX9B`, `SDPB`, `SDPX9B`, `SP`, `SPX9` |
| Can't be placed at all | `RAM16S1`, `RAM16S2`, `RAM16S4`, `RAM16SDP1`, `RAM16SDP2`, `SDP`, `SDPX9`, `DP`, `DPX9`, `ROM`, `ROMX9`, `BUFS` (and the `OTP`, `SAMB`, `BANDGAP`, `EMCU`, `FLASH*` it has no place for) |
| Unregistered DSPs' `CE` and `RESET` (wired, but do nothing) | every DSP |

**In our `tools/fpga/fmax.py`**, everything above is filled in from the datasheet or apycula's chip
database. What's left:

| Still missing | Cells | Instead |
|---|---|---|
| No published figure | `MULTALU36X18`, `ALU54D`, `PADD9`, `PADD18` (one stage); DSP register set-up | a bound that can only make an estimate slower: see [hard_block_timing.md](hard_block_timing.md) |
| Refused: a clock made inside the design, against the course's rule | `rPLL`, `PLL`, `PLLVR`, `CLKDIV`, `CLKDIV2`, `DQCE`, `DCS`, `DHCEN`, `DLLDLY`, `BUFG`, `OSC`, `OSCA`, `OSCF`, `OSCH`, `OSCO`, `OSCW`, `OSCZ` | none |
| Refused: needs a pin (`fmax_top` has three) | `IDDR`, `IDDRC`, `ODDR`, `ODDRC`, `IDES4`, `IDES8`, `IDES10`, `IDES16`, `IVIDEO`, `OSER4`, `OSER8`, `OSER10`, `OSER16`, `OVIDEO`, `IODELAY`, `IEM`, `DQS`, `*_MEM` | none |
| Refused: not on this chip | `OTP`, `SAMB`, `BANDGAP`, `EMCU`, `FLASH*` | none |

## How this was checked

- **Simulation models:** each module in yosys's `cells_sim.v` and `cells_xtra_gw2a.v` read for any logic,
  and the borderline cases simulated (`MUX2_LUT5`, `RAM16SDP2` behave; `SPX9` read wrong on 348 of 348
  loads in a test cache).
- **Timing:** one small design per cell, synthesized, placed and routed, and its SDF read for every arc
  and set-up; then timed by the course's script and by ours.
