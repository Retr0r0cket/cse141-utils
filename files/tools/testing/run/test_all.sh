#!/usr/bin/env bash
# Everything that checks the core, in one run, with a summary at the end (just test-all).
#
#   tools/testing/run/test_all.sh [--quick | --netlist-only] [--fuzz N] [--netlist-fuzz N] [--seed S] [--jobs N]
#
#   1. lint                     verilator -Wall over the core
#   2. golden model             tools/testing/model/check_golden_model.py: tools/testing/model/golden_model.py against every program
#                               with a .pcs whose expected files it didn't make; custom/
#                               21_mulStalls's (made by it) still match; 10 hand-computed
#                               MULS products (20 runs)
#   3. stress up to date        test_programs/stress/ is what tools/testing/generate/generate_programs.py stress makes
#   4. unit tests               every testbench/*_tb.sv but program_tb and ahb_lite_tb, e.g.
#                               alu_tb.sv (the ALU against ARM's definitions), fetch_tb.sv,
#                               decode_tb.sv, peripherals_tb.sv, and the course's manager_tb
#                               and counter_apb_tb. One for a module this repo doesn't have
#                               is skipped, so the shared testbenches work in any repo.
#   5. test programs            every program in RTL (course, custom, stress), within budget
#   6. reset and rerun          every program twice, with a reset between
#   7. AHB-Lite (RTL)           tools/testing/run/run_test_programs.py --ahb: every program with memory waits, under
#                               testbench/ahb_lite_tb.sv's protocol checker
#   8. random programs (RTL)    tools/testing/fuzz/fuzz_random_programs.py against the golden model
#   9. netlist                  every program on the synthesized core
#  10. AHB-Lite (netlist)       the same as 7, on the synthesized core
#  11. random programs (netlist) the same as 8, on the netlist's simulator
#
# --netlist-only runs only the synthesis and 9 to 11. --quick skips 9 to 11 (synthesis takes a while). Exits 1 if anything fails.
#
# Steps 1 to 4 and the synthesis run in the background while the rest run one after another,
# each with --jobs simulations at a time (default: every core). --jobs 1 runs everything in
# turn (an 8 GB machine, or a clean log). Lines print as steps end; the summary is in order.
# Programs run through tools/testing/run/run_test_programs.py, not `just test-programs`: same checks.

set -u
# One heavy job at a time, in any worktree: this waits its turn (see run_exclusive.sh)
[ -n "${HEAVY_HELD:-}" ] || exec "$(dirname "$0")/../../fpga/run_exclusive.sh" "$0" "$@"
cd "$(dirname "$0")/../../.."

quick=0 netlist_only=0 fuzz=500 netfuzz=200 seed=1 jobs=$(sysctl -n hw.ncpu 2>/dev/null || nproc)
while [ $# -gt 0 ]; do
  case "$1" in
    --quick)        quick=1 ;;
    --netlist-only) netlist_only=1 ;;
    --fuzz)         fuzz=$2; shift ;;
    --netlist-fuzz) netfuzz=$2; shift ;;
    --seed)         seed=$2; shift ;;
    --jobs)         jobs=$2; shift ;;
    *) echo "usage: $0 [--quick | --netlist-only] [--fuzz N] [--netlist-fuzz N] [--seed S] [--jobs N]" >&2; exit 2 ;;
  esac
  shift
done
[[ "$jobs" =~ ^[1-9][0-9]*$ ]] || { echo "$0: --jobs must be a positive number, not '$jobs'" >&2; exit 2; }

[ $((quick + netlist_only)) -lt 2 ] || { echo "$0: --quick and --netlist-only leave nothing to run" >&2; exit 2; }

log_dir=build/test-all
mkdir -p "$log_dir"

rm -f "$log_dir"/*.status      # an earlier run's verdicts
names=() logs=() pids=()
status=0

# Ctrl-C: stop the background steps too (and what they started)
trap 'trap - INT TERM; echo "Interrupted"; kill 0; exit 130' INT TERM

# run_step <name> <log> <command...>: run it, keep its output in the log, note PASS/FAIL
run_step() {
  local name=$1 log="$log_dir/$2"; shift 2
  local start=$SECONDS verdict=FAIL
  if "$@" > "$log" 2>&1; then verdict=PASS; fi
  echo "$verdict" > "$log.status"
  if [ "$verdict" = PASS ]; then
    printf '%-38s PASS  (%ds)\n' "$name" $((SECONDS - start))
  else
    printf '%-38s FAIL  (%ds; see %s)\n' "$name" $((SECONDS - start)) "$log"
  fi
}

# step: now. background_step: alongside what follows (with --jobs 1, now).
step() { names+=("$1"); logs+=("$2"); run_step "$@"; }
background_step() {
  names+=("$1"); logs+=("$2")
  if [ "$jobs" = 1 ]; then run_step "$@"; else run_step "$@" & pids+=($!); fi
}

lint() { just lint cpu_core; }

# Every testbench/*_tb.sv, but program_tb (the test programs use it) and ahb_lite_tb (the
# AHB-Lite step runs it). A testbench passes when it prints PASSED (ours) or ALL TESTS PASSED
# (the course's). One that doesn't build because a module it tests isn't in this repo's RTL
# (iverilog's "Unknown module type") is skipped, not failed.
unit_test() {
  just test "$1" 2>&1 | grep -v ': sorry: ' > "$log_dir/$1.log"
}
unit_tests() {
  local f tb missing fails=0 ran=0 tbs=""
  for f in testbench/*_tb.sv; do
    tb=$(basename "$f" .sv)
    case "$tb" in program_tb|ahb_lite_tb) continue ;; esac
    tbs="$tbs $tb"
    rm -f "$log_dir/$tb.log"
    if [ "$jobs" = 1 ]; then unit_test "$tb"; else unit_test "$tb" & fi
  done
  wait
  for tb in $tbs; do
    echo "== $tb"
    missing=$(grep -o 'Unknown module type: [A-Za-z0-9_]*' "$log_dir/$tb.log" | sed 's/.*: //' | sort -u | tr '\n' ' ')
    if [ -n "$missing" ]; then
      echo "SKIPPED: $tb (no ${missing% } in this repo)"
      continue
    fi
    tail -20 "$log_dir/$tb.log"
    ran=$((ran + 1))
    grep -qE '^PASSED|ALL TESTS PASSED' "$log_dir/$tb.log" || { echo "FAILED: $tb"; fails=$((fails + 1)); }
  done
  echo "unit tests: $ran run, $fails failed"
  [ "$fails" -eq 0 ]
}

test_programs() { python3 tools/testing/run/run_test_programs.py --jobs "$jobs"; }
restarts() { python3 tools/testing/run/run_test_programs.py --restart --jobs "$jobs"; }

ahb() { python3 tools/testing/run/run_test_programs.py --ahb --waits '0 50' --seeds 1 --jobs "$jobs" "$@"; }
ahb_rtl() { ahb; }
ahb_netlist() { ahb --netlist; }

fuzz_rtl() { python3 tools/testing/fuzz/fuzz_random_programs.py --ref iss --count "$fuzz" --seed "$seed" --jobs "$jobs" --keep build/fuzz-rtl; }
fuzz_netlist() {
  python3 tools/testing/fuzz/fuzz_random_programs.py --ref iss --dut-exe build/synth-fpga/program_tb_synth \
    --count "$netfuzz" --seed $((seed + 100000)) --jobs "$jobs" --keep build/fuzz-netlist
}

synth() { tools/fpga/area.sh . build/synth-fpga && just --no-deps _build-synth; }
netlist() { python3 tools/testing/run/run_test_programs.py --netlist --jobs "$jobs"; }

# A failed synthesis must not leave an older netlist to be tested in its place
no_netlist() { echo "no netlist: synthesis failed (see $log_dir/synth.log)"; return 1; }

echo "Testing the core (logs in $log_dir/)"
if [ "$netlist_only" -eq 0 ]; then
  background_step 'lint'              lint.log          lint
  background_step 'golden model'      golden.log        python3 tools/testing/model/check_golden_model.py
  background_step 'stress up to date' stress-check.log  python3 tools/testing/generate/generate_programs.py stress --check
  background_step 'unit tests'        unit.log          unit_tests
fi
if [ "$quick" -eq 0 ]; then
  background_step 'synthesis'       synth.log         synth
  synth_pid=${!:-}             # (--jobs 1: none, it's done already)
fi
if [ "$netlist_only" -eq 0 ]; then
  step 'test programs (RTL)'          programs.log      test_programs
  step 'reset and rerun'              restarts.log      restarts
  step 'AHB-Lite, with waits (RTL)'   ahb-rtl.log       ahb_rtl
  step "random programs x$fuzz (RTL)" fuzz-rtl.log      fuzz_rtl
fi
if [ "$quick" -eq 0 ]; then
  [ -z "$synth_pid" ] || wait "$synth_pid"
  ok=0
  [ "$(cat "$log_dir/synth.log.status" 2>/dev/null)" = PASS ] && ok=1
  if [ "$ok" = 1 ]; then n1=netlist n2=ahb_netlist n3=fuzz_netlist; else n1=no_netlist n2=no_netlist n3=no_netlist; fi
  step 'netlist (every program)'       netlist.log      $n1
  step 'AHB-Lite, with waits (netlist)' ahb-netlist.log $n2
  step "random programs x$netfuzz (netlist)" fuzz-netlist.log $n3
fi
for p in ${pids[@]+"${pids[@]}"}; do wait "$p"; done

echo
echo "Summary:"
for i in "${!names[@]}"; do
  # A step with no verdict (killed, say) failed
  verdict=$(cat "$log_dir/${logs[$i]}.status" 2>/dev/null)
  if [ "$verdict" = PASS ]; then
    echo "  PASS  ${names[$i]}"
  else
    echo "  FAIL  ${names[$i]}  ($log_dir/${logs[$i]})"
    status=1
  fi
done
if [ "$status" -eq 0 ]; then echo "ALL PASSED"; else echo "SOMETHING FAILED"; fi
exit $status
