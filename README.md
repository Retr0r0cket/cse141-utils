# cse141-utils

Utilities for ARMv6-M core being designed in CSE-141: tools, testbenches and test programs,
shared between project repos. Each repo keeps its own committed copies, so nothing it builds or
grades depends on this repo.

## Quick start

```sh
# In a project repo (this repo sits next to it, e.g. Project/cse141-utils):
../cse141-utils/141-utils-mgr.sh install
git add -A && git commit -m "Add cse141-utils"
just --list                  # the shared recipes are in student.just
```

`install` copies everything in `files/` to the same place in the project. For example,
`files/tools/fpga/compute_score.py` goes to `tools/fpga/compute_score.py`. It also adds a post-commit hook, and links
`141-utils-mgr.sh` in the project to this repo's script. The link points into your own checkout,
so `install` lists it in the project's `.git/info/exclude`: `git add -A` skips it.

In a repo that already has the files (copied in, perhaps changed, moved or deleted since), use
`adopt` instead of `install`: it adds the hook and the link, and works out from both histories
what each file was last synced at, without touching any of them.

From then on:

- **Your changes on `main` are shared on commit.** After each commit on the project's main
  branch, the hook copies every shared file that commit changed back into `files/` here. That
  includes new files where shared files live, and deletions and renames. It commits them here and pushes this repo, in the
  background. Only committed content goes up, not uncommitted edits.
- **Commits on other branches aren't shared.** The hook says so and does nothing. A branch can
  have older shared files than the last sync (say, one cut from `main` before a teammate's
  change), and sharing them would overwrite the newer ones here. They're shared once the branch
  is merged into `main` and you commit there, or run `./141-utils-mgr.sh push` yourself.
- **Pulling others' changes is up to you.** Run `just utils pull` (or `141-utils-mgr.sh install`) when
  you want them. A file you've changed locally is kept, and one you've deleted stays deleted,
  unless you pass `--force`. One deleted here is deleted there, unless you've changed it.
  Commit the result.
- `just utils status` lists every shared file that differs, and how.

## What's shared

These are the paths in `shared-paths` (`141-utils-mgr.sh paths` lists them):

| Path | What |
|---|---|
| `student.just` | The recipes (the course's `justfile` imports it): `test-all`, `testing`, `fpga`, `diagram`, `utils`, each taking a command |
| `tools/` | `testing/` (the program runner and `test_all.sh`, the program generator, the fuzzer, the golden model), `fpga/` (area, fmax, timing, score, the heavy-job lock, the Docker image), `diagram/` (its checks), `oneoff/` (made for one job) |
| `testbench/` | `ahb_lite_tb` (AHB-Lite protocol checker around `program_tb`), `peripherals_tb` (bus, memory, bridge, LEDs, counter), and the unit testbenches `alu_tb`, `fetch_tb`, `decode_tb` |
| `test_programs/` | `stress/` (generated, with expected outputs) and `custom/`. Not `submit/`: what's submitted is each week's own (`tools/oneoff/week6_generate_led_exact.py` still writes week 6's `ledExact` there when run) |
| `docs/` | `testing.md`, `tools.md`: how all of the above works. `hard_block_timing.md`: every hard block's timing, as `tools/fpga/fmax.py` uses it. `missing_cell_data.md`: which cells have no simulation model or no timing |

The course's own files are never shared or touched: `justfile`, `scripts/`, `rtl/`, `program_tb`,
`manager_tb`, `counter_apb_tb`, the workflows.

## Works in any repo

- **Course interfaces only.** Everything but the unit testbenches uses just what every group's
  repo has: `top_level`, `cpu_core`'s ports, the bus, the course's recipes and test-program
  formats.
- **Unit testbenches skip themselves.** `alu_tb`, `fetch_tb` and `decode_tb` test modules of one
  particular core (`arithmetic_logic_unit`, `fetch_stage`, `decode_stage`, ...). `test_all.sh`
  runs every `testbench/*_tb.sv`, and skips one whose module isn't in the repo's RTL rather than
  failing it.
- **Generated programs depend on the golden model, not on a core.** The stress programs'
  expected outputs come from `tools/testing/model/golden_model.py`, so they're right for any correct core.
  `just testing generate stress --check` confirms they're up to date.

## 141-utils-mgr.sh

```
141-utils-mgr.sh install [--force] [--no-hook] [REPO]   copy the shared files into REPO (pull)
141-utils-mgr.sh adopt   [--force] [--no-hook] [REPO]   install after the fact: copy nothing in
141-utils-mgr.sh push    [--force] [--no-remote] [REPO] copy REPO's committed changes back here
141-utils-mgr.sh status  [REPO]                         what differs, file by file
141-utils-mgr.sh share   PATH...                        share these files or folders too
141-utils-mgr.sh unshare PATH...                        stop picking up new files there
141-utils-mgr.sh paths                                  what's shared (shared-paths)
```

**Adding a path.** What's shared is listed in `shared-paths`, a file or folder a line. From a project
repo, `./141-utils-mgr.sh share docs/new_notes.md tools/newtool` adds them, commits `shared-paths`
here, and pushes that repo's committed copies up at once. From then on its hook shares changes there
like any others. The course's own files (`justfile`, `scripts/`, `rtl/`, `startup/`, `c/`, its testbenches,
workflows) and `test_programs/submit/` can't be shared. `unshare` takes a path out of the list, so new
files there aren't picked up; files already in `files/` stay shared until you delete them there, and
deleting one there deletes it from each repo that hasn't changed it, on its next install.

REPO defaults to the repo you're in. What each repo last synced is kept in
`REPO/.git/cse141-utils/lock`, a sha256 and a path per file. That's how `install` tells a file
you changed from one that's just older, and how `push` tells a change of yours from one that came
from another repo.

- **`adopt`** is for a repo that had the files before the manager was installed there. For each
  one, it records the newest version here that's also in REPO's history as the last synced, so
  `status`, `push` and `install` then behave as if it had been installed all along. A file with no
  version in common is left unrecorded ("changed in both"). It changes no file, keeps what's
  already recorded unless `--force`, and takes about half a minute for a few hundred files.
- **A file changed in both places since it last synced** isn't overwritten either way. `status`
  says "changed in both". Settle it with `install --force` (take this repo's) or `push --force`
  (take yours).
- **Turning off the automatic push to the remote:** `git config cse141-utils.autopush false` in
  the project. Commits here still happen.
- **Which branch the hook shares:** `git config cse141-utils.branch <name>` in the project. If
  that isn't set, it's the default branch of the project's `origin`, else `main`. A
  `push` you run yourself shares from whatever branch you're on, so run it only from a branch
  that has the newest shared files.
- **A different location for this repo:** `install` records its path in the project's git config
  (`cse141-utils.path`). The recipes and the hook use that.
- **Deletions and renames sync too.** A shared file your last commit no longer has is deleted here
  by `push` (so by the hook). `install` in another repo then deletes its copy. A copy that was
  changed since it last synced is kept and reported, on either side: `--force` on `install` or
  `push` takes that side's deletion, and `push --force` from the repo that changed the file
  brings it back.
