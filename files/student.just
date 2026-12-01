# Our own recipes. The course's justfile imports this file. Each takes a command and its
# arguments; with none, it lists them. Everything runs in parallel by default.

_python3 := require("python3")
_dot := require("dot")  # oss-cad-suite's own Graphviz

# Everything that tests the core: --quick | --netlist-only, --fuzz N, --netlist-fuzz N, --seed S, --jobs N
[group("Ours")]
[positional-arguments]
test-all *args:
  tools/testing/run/test_all.sh "$@"

# One kind of test: programs [--restart | --ahb] [--netlist] [names], fuzz, generate, model
[group("Ours")]
[positional-arguments]
testing *args:
  "{{_python3}}" tools/testing "$@"

# Synthesis and timing: area, fmax SEEDS [--official], timing paths|depth, score, heavy COMMAND
[group("Ours")]
[positional-arguments]
fpga *args:
  "{{_python}}" tools/fpga "$@"

# The block diagram: render (to diagrams/), check (against rtl/), or both
[group("Ours")]
[arg("what", pattern='render|check|both')]
diagram what="both":
  #!/usr/bin/env bash
  set -euo pipefail
  if [ "{{what}}" != check ]; then
    "{{_dot}}" -Tsvg diagrams/block_diagram.dot -o diagrams/block_diagram.svg
    "{{_dot}}" -Tpdf diagrams/block_diagram.dot -o diagrams/block_diagram.pdf
  fi
  if [ "{{what}}" != render ]; then
    # Its own environment: neither Python here has PyYAML
    [ -x build/venv/bin/python ] || "{{_python3}}" -m venv build/venv
    build/venv/bin/python -c 'import yaml' 2>/dev/null || build/venv/bin/pip install -q pyyaml==6.0.2
    build/venv/bin/python tools/diagram/check_diagram.py
  fi

# The tools shared through cse141-utils (next to this repo, or `git config cse141-utils.path`): pull, push, status, adopt (install after the fact)
[group("Ours")]
[arg("what", pattern='pull|push|status|adopt')]
[positional-arguments]
utils what *args:
  #!/usr/bin/env bash
  mgr=$(git config cse141-utils.path 2>/dev/null || echo ../cse141-utils)/141-utils-mgr.sh
  what=$1; shift
  case $what in
    pull)   "$mgr" install "$@" . ;;
    push)   "$mgr" push "$@" . ;;
    status) "$mgr" status . ;;
    adopt)  "$mgr" adopt "$@" . ;;
  esac
