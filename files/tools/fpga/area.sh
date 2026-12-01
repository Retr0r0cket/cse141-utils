#!/bin/bash
# area.sh [<repo> [<outdir>]]: synthesize cpu_core, and print its area and each module's.
#
# The area is `just area`'s, where yosys has no Tcl (as on Diego's M1 MacBook Air):
# scripts/synth.tcl's commands via yosys -p, then scripts/area.py. Beside it, a second synthesis
# without flattening (<outdir>/modules/) gives each module's LUT1-4, ALU and DFF*: compare
# modules, not totals, since keeping the hierarchy costs area.
set -e
# One heavy job at a time, in any worktree: this waits its turn
[ -n "${HEAVY_HELD:-}" ] || exec "$(dirname "$0")/run_exclusive.sh" "$0" "$@"
R=$(cd "${1:-.}" && pwd); O=${2:-$R/build/synth-fpga}; mkdir -p "$O/modules"
# The justfile's order: defines, ahb_pkg, cpu_pkg, the other packages, then
# rtl/*.sv and rtl/*/*.sv (rtl/cpu/pkg/ is a folder inside one, so not again)
PKGS=$(ls $R/rtl/cpu/pkg/*.sv | grep -v '/cpu_pkg.sv$' | tr '\n' ' ')
FILES="$R/rtl/config_defines.vh $R/rtl/ahb/pkg/ahb_pkg.sv $R/rtl/cpu/pkg/cpu_pkg.sv $PKGS $(ls $R/rtl/*.sv $R/rtl/*/*.sv | tr '\n' ' ')"
cd "$O"
rm -f 1_synth_netlist.v 1_synth_netlist.json 1_synth_stat.json modules/stat.json
( cd modules && yosys -q -p "plugin -i slang; read_slang --keep-hierarchy --single-unit -D TARGET_FPGA -top cpu_core $FILES; synth_gowin -noiopads -noflatten -family gw2a; tee -q -o stat.json stat -json" > yosys.log 2>&1 ) &
modules=$!
yosys -q -p "plugin -i slang; read_slang --single-unit -D TARGET_FPGA -top cpu_core $FILES; synth_gowin -noiopads -family gw2a -json 1_synth_netlist.json; write_verilog 1_synth_netlist.v; tee -q -o 1_synth_stat.json stat -top cpu_core -json" > yosys.log 2>&1 || { tail -20 yosys.log; kill $modules 2>/dev/null; exit 1; }
wait $modules || { tail -20 modules/yosys.log; exit 1; }
python3 "$R/scripts/area.py" 1_synth_stat.json
echo
echo "Per module (hierarchy kept):"
cd modules
python3 - <<'PY'
import json, fnmatch
mods = json.load(open("stat.json"))["modules"]
def area(c): return sum(v for k, v in c.items() if isinstance(v, int) and (k in ("LUT1","LUT2","LUT3","LUT4","ALU") or k.startswith("DFF")))
tot = 0
for name, m in sorted(mods.items(), key=lambda kv: -area(kv[1].get("num_cells_by_type", {}))):
    c = m.get("num_cells_by_type", {})
    a = area(c); tot += a
    if a == 0: continue
    luts = sum(c.get(k, 0) for k in ("LUT1","LUT2","LUT3","LUT4")); ffs = sum(v for k, v in c.items() if k.startswith("DFF")); alu = c.get("ALU", 0)
    print(f"{name.strip(chr(92)).split('$')[0]:28} {a:5}   LUT {luts:4}  FF {ffs:4}  ALU {alu:3}")
print(f"{'total':28} {tot:5}")
PY
