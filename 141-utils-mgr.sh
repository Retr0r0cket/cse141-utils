#!/usr/bin/env bash
# Share the CSE 141 project tools between repos (see README.md).
#
#   141-utils-mgr.sh install [--force] [--no-hook] [REPO]   copy the shared files into REPO (pull)
#   141-utils-mgr.sh adopt   [--force] [--no-hook] [REPO]   install after the fact: copy nothing in
#   141-utils-mgr.sh push    [--force] [--no-remote] [REPO] copy REPO's committed changes back here
#   141-utils-mgr.sh status  [REPO]                         what differs, file by file
#   141-utils-mgr.sh share   PATH...                        share these files or folders too
#   141-utils-mgr.sh unshare PATH...                        stop picking up new files there
#   141-utils-mgr.sh paths                                  what's shared (shared-paths)
#
# REPO is a project repo (default: the one you're in). files/ here mirrors a project's layout:
# files/tools/score.py is tools/score.py there. A project keeps its own committed copies, so
# nothing it builds or grades depends on this repo being around.
#
# install copies every shared file in. A file you've changed in REPO since it last synced is
# kept, unless --force. It links REPO/141-utils-mgr.sh to this script (and lists the link in
# REPO's .git/info/exclude, so it's never committed), and adds a post-commit hook to REPO, which
# runs `push` after every commit on REPO's main branch, so changes made there come back here (and
# to this repo's remote) by themselves. Commits on other branches aren't shared: what was last
# synced is kept per repo, not per branch, so a branch with older shared files would push them
# over newer ones. The branch is `git config cse141-utils.branch` in REPO if set, else the
# default branch of REPO's origin, else main. Pulling into other repos is up to you: run install
# there when you want them.
#
# Deletions sync too (a rename is one, and an addition). A file deleted here since REPO last
# synced it is deleted from REPO by install, if REPO hasn't changed it; one REPO's last commit
# doesn't have any more is deleted here by push, if it hasn't changed here. Otherwise it's kept,
# and reported. install leaves what REPO has deleted deleted, unless --force.
#
# adopt is install for a repo that already has the files, and has changed, moved or deleted some
# before the manager was ever installed there. It adds the hook and the link but leaves every
# shared file as it is, and works out what each was last synced at: the newest version of it here
# that's also in REPO's history. (A file with none is left unrecorded: status calls it changed in
# both, and push leaves it alone.) What's already recorded is kept, unless --force.
#
# push takes REPO's files as of its last commit (not uncommitted edits): every shared file it
# changed, and new files where shared files live: the paths in shared-paths (this repo's root),
# files or folders, one a line. testbench/ shares only *_tb.sv that aren't the course's. The
# course's own files (justfile, scripts/, rtl/, its testbenches, workflows) and test_programs/submit/
# (each week's own) can't be shared. It commits them
# here, and pushes this repo unless --no-remote or `git config cse141-utils.autopush false`.
# A file changed both here and in REPO since they last synced is left alone, unless --force.
#
# share adds paths to shared-paths, commits that here, then pushes the current repo, so the files
# there go up at once (if they're committed). unshare only takes paths out of the list: files
# already in files/ stay shared, and deleting one from files/ deletes it from every repo that
# hasn't changed it, on its next install.
#
# What was last synced is kept per repo, in REPO/.git/cse141-utils/lock (sha256 and path).

set -euo pipefail

# Resolve symlinks: install links REPO/141-utils-mgr.sh back to this file
self=$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || echo "${BASH_SOURCE[0]}")
UTILS=$(cd "$(dirname "$self")" && pwd)
FILES=$UTILS/files

# The course's own testbenches: never shared, never touched
COURSE_FILES='testbench/program_tb.sv testbench/manager_tb.sv testbench/counter_apb_tb.sv'

usage() { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

cmd=${1:-}; [ -n "$cmd" ] || usage; shift
force=0 hook=1 remote=1 quiet=0 repo=
paths=()
SHARED=$UTILS/shared-paths
while [ $# -gt 0 ]; do
  case "$1" in
    --force)     force=1 ;;
    --no-hook)   hook=0 ;;
    --no-remote) remote=0 ;;
    --hook)      quiet=1 ;;   # run by the post-commit hook: say only what it did
    -*)          usage ;;
    *)           case "$cmd" in share|unshare) paths+=("$1") ;; *) repo=$1 ;; esac ;;
  esac
  shift
done

repo=$(git -C "${repo:-.}" rev-parse --show-toplevel 2>/dev/null) || { echo "not in a git repo: ${repo:-.}" >&2; exit 1; }
[ "$repo" != "$UTILS" ] || { echo "run this from a project repo (or name one), not from cse141-utils" >&2; exit 1; }
gitdir=$(cd "$repo" && cd "$(git rev-parse --git-dir)" && pwd)
lock=$gitdir/cse141-utils/lock
mkdir -p "$(dirname "$lock")"
touch "$lock"

say() { [ "$quiet" = 1 ] || echo "$@"; }

# The branch whose commits the hook shares: cse141-utils.branch, else origin's default, else main
sync_branch() {
  local b
  b=$(git -C "$repo" config cse141-utils.branch || true)
  [ -n "$b" ] || b=$(git -C "$repo" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||' || true)
  echo "${b:-main}"
}
hash_file() { shasum -a 256 < "$1" | cut -d' ' -f1; }
hash_head() { git -C "$repo" show "HEAD:$1" | shasum -a 256 | cut -d' ' -f1; }
in_head()   { git -C "$repo" cat-file -e "HEAD:$1" 2>/dev/null; }
lock_get()  { awk -F'\t' -v p="$1" '$2 == p { print $1 }' "$lock"; }
lock_del() { awk -F'\t' -v p="$1" '$2 != p' "$lock" > "$lock.new" && mv "$lock.new" "$lock"; }
locked() { cut -f2 "$lock"; }
lock_set() {
  awk -F'\t' -v p="$1" '$2 != p' "$lock" > "$lock.new"
  printf '%s\t%s\n' "$2" "$1" >> "$lock.new"
  sort -t "$(printf '\t')" -k2 "$lock.new" > "$lock"
  rm -f "$lock.new"
}

# Files this repo shares: everything under files/ (but iCloud's "name 2" copies and caches)
shared_here() {
  (cd "$FILES" && find . -type f ! -name '.DS_Store' ! -name '* [0-9]' ! -name '* [0-9].*' \
     ! -path '*/__pycache__/*' | sed 's|^\./||' | sort)
}

# The shared paths: shared-paths, without comments and blank lines
shared_paths() { grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$SHARED"; }

# Paths that can never be shared: the course's own, and each week's submission
forbidden() {
  case "$1" in
    justfile|scripts|scripts/*|rtl|rtl/*|startup|startup/*|c|c/*|.github|.github/*|test_programs/submit|test_programs/submit/*|\
    test_programs|testbench|141-utils-mgr.sh|README.md|REPORT.md|.git|.git/*) return 0 ;;
  esac
  case " $COURSE_FILES " in *" $1 "*) return 0 ;; esac
  return 1
}

# Files in REPO's last commit that are shared, or would be if they were new
shareable_there() {
  local list=()
  while read -r p; do list+=("$p"); done < <(shared_paths)
  git -C "$repo" ls-tree -r --name-only HEAD -- "${list[@]}" 2>/dev/null |
    grep -v -e '/__pycache__/' -e '\.DS_Store$' |
    while read -r p; do
      case "$p" in
        testbench/*) case " $COURSE_FILES " in *" $p "*) continue ;; esac
                     case "$p" in *_tb.sv) ;; *) continue ;; esac ;;
      esac
      echo "$p"
    done
}

install_hook() {
  local h=$gitdir/hooks/post-commit marker='# cse141-utils'
  mkdir -p "$gitdir/hooks"
  git -C "$repo" config cse141-utils.path "$UTILS"
  if [ -f "$h" ] && grep -q "$marker" "$h"; then
    sed -i.bak 's|/setup\.sh|/141-utils-mgr.sh|g' "$h" && rm -f "$h.bak"   # hooks from before the rename
    return
  fi
  if [ ! -f "$h" ]; then printf '#!/bin/sh\n' > "$h"; fi
  cat >> "$h" <<'EOF'
# cse141-utils: share this commit's changes to the shared tools (see cse141-utils/README.md)
utils=$(git config cse141-utils.path) && [ -x "$utils/141-utils-mgr.sh" ] && "$utils/141-utils-mgr.sh" push --hook || true
EOF
  chmod +x "$h"
  say "post-commit hook added: commits on $(sync_branch) here share their tool changes with $UTILS"
}

# REPO/141-utils-mgr.sh -> this script, so a project can run ./141-utils-mgr.sh push/status without the path
link_self() {
  local l=$repo/141-utils-mgr.sh
  # the link's old name, from before the rename
  if [ -L "$repo/setup.sh" ] && [ "$(readlink "$repo/setup.sh")" = "$UTILS/setup.sh" ]; then rm "$repo/setup.sh"; fi
  if [ -L "$l" ]; then
    [ "$(readlink "$l")" = "$UTILS/141-utils-mgr.sh" ] || ln -sf "$UTILS/141-utils-mgr.sh" "$l"
  elif [ -e "$l" ]; then
    say "kept    141-utils-mgr.sh (a regular file is in the way of the symlink)"
  else
    ln -s "$UTILS/141-utils-mgr.sh" "$l"
    say "symlink added: $l -> $UTILS/141-utils-mgr.sh"
  fi
  # The link points into this checkout, so it's no use to anyone else: keep it out of commits
  # (`git add -A` included). .git/info/exclude is never committed itself.
  local exclude
  exclude=$(cd "$repo" && cd "$(git rev-parse --git-common-dir)" && pwd)/info/exclude
  mkdir -p "$(dirname "$exclude")"
  grep -qxF '/141-utils-mgr.sh' "$exclude" 2>/dev/null || printf '/141-utils-mgr.sh\n' >> "$exclude"
  if git -C "$repo" ls-files --error-unmatch 141-utils-mgr.sh > /dev/null 2>&1; then
    say "note    141-utils-mgr.sh is committed in $repo: \`git rm --cached 141-utils-mgr.sh\` and commit, so it isn't"
  fi
}

do_install() {
  local rel src dst up cur was n_new=0 n_upd=0 n_kept=0 n_gone=0 n_del=0
  while read -r rel; do
    src=$FILES/$rel dst=$repo/$rel
    up=$(hash_file "$src")
    if [ ! -e "$dst" ]; then
      if [ -n "$(lock_get "$rel")" ] && [ "$force" = 0 ]; then n_gone=$((n_gone + 1)); continue; fi
      mkdir -p "$(dirname "$dst")"; cp -p "$src" "$dst"; lock_set "$rel" "$up"
      n_new=$((n_new + 1)); continue
    fi
    cur=$(hash_file "$dst")
    if [ "$cur" = "$up" ]; then lock_set "$rel" "$up"; continue; fi
    was=$(lock_get "$rel")
    if [ "$cur" = "$was" ] || [ "$force" = 1 ]; then
      cp -p "$src" "$dst"; lock_set "$rel" "$up"; n_upd=$((n_upd + 1))
    else
      say "kept    $rel (changed here: --force to overwrite, or commit it to push it)"
      n_kept=$((n_kept + 1))
    fi
  done < <(shared_here)
  # What's gone from here since REPO synced it
  while read -r rel; do
    [ ! -e "$FILES/$rel" ] || continue
    dst=$repo/$rel
    # (Recorded until REPO commits the deletion: else its next push would share the file again)
    if [ ! -e "$dst" ]; then in_head "$rel" || lock_del "$rel"
    elif [ "$(hash_file "$dst")" = "$(lock_get "$rel")" ] || [ "$force" = 1 ]; then
      rm "$dst"; in_head "$rel" || lock_del "$rel"; n_del=$((n_del + 1))
      say "deleted $rel (deleted in cse141-utils)"
      ( cd "$repo" && rmdir -p "$(dirname "$rel")" 2> /dev/null ) || true
    else
      say "kept    $rel (deleted in cse141-utils, but changed here: --force to delete it)"
      n_kept=$((n_kept + 1))
    fi
  done < <(locked)
  say "installed into $repo: $n_del deleted, $n_new new, $n_upd updated, $n_kept kept as they were, $n_gone left deleted"
  link_self
  if [ "$hook" = 1 ]; then install_hook; fi
}

# Every version of a path in a repo's history (the newest first), as blob ids
versions() {
  git -C "$1" log --format= --raw --no-abbrev --no-renames -m HEAD -- "$2" | awk '$4 !~ /^0+$/ && !seen[$4]++ { print $4 }'
}

do_adopt() {
  local rel theirs blob base n=0 n_none=0 n_had=0
  theirs=$(mktemp)
  while read -r rel; do
    if [ -n "$(lock_get "$rel")" ] && [ "$force" = 0 ]; then n_had=$((n_had + 1)); continue; fi
    versions "$repo" "$rel" > "$theirs"
    [ -s "$theirs" ] || continue        # REPO never had it: install adds it
    base=$(versions "$UTILS" "files/$rel" | while read -r blob; do
      if grep -qxF "$blob" "$theirs"; then echo "$blob"; break; fi
    done)
    if [ -n "$base" ]; then
      lock_set "$rel" "$(git -C "$UTILS" cat-file blob "$base" | shasum -a 256 | cut -d' ' -f1)"; n=$((n + 1))
    else
      say "unknown $rel (no version in common: status says it changed in both)"; n_none=$((n_none + 1))
    fi
  done < <(shared_here)
  rm -f "$theirs"
  say "adopted $repo: $n recorded, $n_had already were, $n_none with no common version; no file changed"
  link_self
  if [ "$hook" = 1 ]; then install_hook; fi
}

do_push() {
  local rel src cur up was mode conflicts=0
  local changed=()
  git -C "$repo" rev-parse -q --verify HEAD > /dev/null || { say "nothing committed yet"; return 0; }
  # The hook shares only the main branch's commits (see the top of this file); a push you run
  # yourself works from any branch
  if [ "$quiet" = 1 ]; then
    local branch main
    branch=$(git -C "$repo" symbolic-ref -q --short HEAD || true)
    main=$(sync_branch)
    if [ "$branch" != "$main" ]; then
      echo "cse141-utils: not shared (on ${branch:-a detached HEAD}, not $main; \`./141-utils-mgr.sh push\` shares it anyway)" >&2
      return 0
    fi
  fi
  while read -r rel; do
    in_head "$rel" || continue
    src=$FILES/$rel
    cur=$(hash_head "$rel")
    up=; if [ -f "$src" ]; then up=$(hash_file "$src"); fi
    if [ "$cur" = "$up" ]; then lock_set "$rel" "$cur"; continue; fi
    was=$(lock_get "$rel")
    if [ -n "$was" ] && [ "$cur" = "$was" ]; then continue; fi   # not changed here: newer upstream
    if [ -z "$up" ] && [ -n "$was" ] && [ "$force" = 0 ]; then
      echo "cse141-utils: $rel deleted in cse141-utils but changed here: not pushed (push --force brings it back)" >&2
      conflicts=$((conflicts + 1)); continue
    fi
    if [ -n "$up" ] && [ "$up" != "$was" ] && [ "$force" = 0 ]; then
      echo "cse141-utils: $rel changed both here and in cse141-utils: not pushed (install, or push --force)" >&2
      conflicts=$((conflicts + 1)); continue
    fi
    mkdir -p "$(dirname "$src")"
    git -C "$repo" show "HEAD:$rel" > "$src"
    mode=$(git -C "$repo" ls-tree HEAD -- "$rel" | cut -d' ' -f1)
    if [ "$mode" = 100755 ]; then chmod +x "$src"; else chmod -x "$src"; fi
    lock_set "$rel" "$cur"
    changed+=("files/$rel")
  done < <({ shared_here; shareable_there; } | sort -u)
  # What REPO had synced and its last commit no longer has. (Deleted but not committed yet: not now.)
  while read -r rel; do
    if in_head "$rel"; then continue; fi
    src=$FILES/$rel
    if [ ! -f "$src" ]; then lock_del "$rel"; continue; fi
    if [ "$(hash_file "$src")" = "$(lock_get "$rel")" ] || [ "$force" = 1 ]; then
      git -C "$UTILS" rm -q -f -- "files/$rel"; lock_del "$rel"; changed+=("files/$rel")
    else
      echo "cse141-utils: $rel deleted in REPO but changed in cse141-utils: kept (push --force deletes it)" >&2
      conflicts=$((conflicts + 1))
    fi
  done < <(locked)
  if [ ${#changed[@]} -eq 0 ]; then say "nothing to push"; return "$((conflicts > 0))"; fi
  local name sha
  name=$(basename "$repo"); sha=$(git -C "$repo" rev-parse --short HEAD)
  local f
  for f in "${changed[@]}"; do if [ -f "$UTILS/$f" ]; then git -C "$UTILS" add -- "$f"; fi; done
  git -C "$UTILS" commit -q -m "Sync ${#changed[@]} file(s) from $name $sha" \
      -m "$(printf '%s\n' "${changed[@]}" | sed 's|^files/||')" -- "${changed[@]}"
  echo "cse141-utils: ${#changed[@]} shared file(s) from $name committed to $UTILS"
  push_remote
  return "$((conflicts > 0))"
}

# Push this repo, unless --no-remote or autopush is off. In the background, so a slow or missing
# network never holds up a commit.
push_remote() {
  if [ "$remote" = 1 ] && [ "$(git -C "$repo" config cse141-utils.autopush || echo true)" != false ] &&
     [ -n "$(git -C "$UTILS" remote)" ]; then
    ( git -C "$UTILS" push -q > "$gitdir/cse141-utils/push.log" 2>&1 ||
      echo "cse141-utils: push failed (see $gitdir/cse141-utils/push.log)" >&2 ) &
  fi
}

# share/unshare: edit shared-paths and commit it here
edit_paths() {
  local p kind=$1 changed=0 done=(); shift
  [ $# -gt 0 ] || usage
  for p in "$@"; do
    p=${p#./}; p=${p%/}
    case "$p" in /*|*..*|'') echo "not a path inside the repo: $p" >&2; exit 2 ;; esac
    if [ "$kind" = share ]; then
      if forbidden "$p"; then echo "can't share $p: it's the course's, a week's own, or too broad" >&2; exit 2; fi
      if shared_paths | grep -qxF "$p"; then say "already shared: $p"; continue; fi
      if [ -z "$(git -C "$repo" ls-files -- "$p")" ] && [ ! -e "$repo/$p" ]; then
        echo "note: $p isn't in $(basename "$repo") yet (it's shared once something there is committed)" >&2
      fi
      printf '%s\n' "$p" >> "$SHARED"; say "shared: $p"
    else
      if ! shared_paths | grep -qxF "$p"; then say "not in shared-paths: $p"; continue; fi
      grep -vxF "$p" "$SHARED" > "$SHARED.new" && mv "$SHARED.new" "$SHARED"
      say "unshared: $p (what's already in files/$p stays shared: delete it there to stop that)"
    fi
    changed=1; done+=("$p")
  done
  [ "$changed" = 1 ] || return 0
  git -C "$UTILS" commit -q -m "$( [ "$kind" = share ] && echo Share || echo Unshare ) ${done[*]}" -- shared-paths
  if [ "$kind" = share ]; then do_push || true; fi
  push_remote
}

do_status() {
  local rel src dst cur up was st
  while read -r rel; do
    src=$FILES/$rel dst=$repo/$rel
    up=; if [ -f "$src" ]; then up=$(hash_file "$src"); fi
    cur=; if [ -f "$dst" ]; then cur=$(hash_file "$dst"); fi
    was=$(lock_get "$rel")
    if   [ -z "$up" ] && [ -n "$was" ] && [ -z "$cur" ]; then st="deleted in both (commit it)"
    elif [ -z "$up" ] && [ -n "$was" ] && [ -n "$cur" ]; then st="deleted in cse141-utils (install deletes it, unless changed here)"
    elif [ -z "$up" ];        then st="only here (shared once committed)"
    elif [ -z "$cur" ] && [ -n "$was" ]; then st="deleted here (deleted there once committed)"
    elif [ -z "$cur" ];       then st="missing here (install adds it)"
    elif [ "$cur" = "$up" ];  then continue
    elif [ "$cur" = "$was" ]; then st="newer in cse141-utils (install updates it)"
    elif [ "$up" = "$was" ];  then st="changed here (shared once committed)"
    else                           st="changed in both"
    fi
    printf '%-56s %s\n' "$rel" "$st"
  done < <({ shared_here; shareable_there; } | sort -u)
}

case "$cmd" in
  install|pull) do_install ;;
  adopt)        do_adopt ;;
  push)         do_push ;;
  status)       do_status ;;
  share)        edit_paths share ${paths[@]+"${paths[@]}"} ;;
  unshare)      edit_paths unshare ${paths[@]+"${paths[@]}"} ;;
  paths)        shared_paths ;;
  *)            usage ;;
esac
