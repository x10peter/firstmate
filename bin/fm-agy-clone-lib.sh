#!/usr/bin/env bash
# fm-agy-clone-lib.sh - the single owner of an agy worker's private clone and
# of the sandbox that confines it.
#
# Sourced, never executed. No side effects on source beyond its sourced library.
#
# WHY A PRIVATE CLONE. An agy (Antigravity CLI) ship or scout worker gets full
# write access, Git included, to a standalone clone of its project, and nothing
# else. A linked worktree cannot give that: its Git directory lives inside the
# project's shared common directory, so Git write access there is write access
# to every other worker's refs and objects. The clone is a plain `git init`
# repository filled by one local fetch (no hardlinks, no alternates, no
# remote), so no inode, object store, or config is shared with the project.
# agy never delivers: bin/fm-agy-clone.sh collect copies the named head into
# the project with a fetch that runs nothing from the clone, and a trusted
# worker on another runtime reviews and delivers it (the harness-adapters agy
# reference owns that lifecycle).
#
# THE SANDBOX. agy 1.5.17's file tool runs outside its own shell sandbox, and
# its settings file cannot express "nothing else is writable", so agy runs
# inside an outer bubblewrap namespace (fm_agy_wrap_words):
#   - / read-only, a fresh /dev and /proc, and its own PID namespace, so no
#     process it starts outlives the launch;
#   - the per-task temp root bound on /tmp;
#   - read-write only for the clone, the task's status file, steering inbox,
#     and data folder, and agy's own three folders (its trust store, auth, and
#     cache), which the settings file's deny rules keep the model from writing;
#   - the firstmate-owned instruction files inside the data folder and the
#     settings file read-only, each bound at its own path;
#   - the network left shared, because agy reaches its model through it; agy's
#     own auto-mode shell sandbox has no network.
# The settings file (fm_agy_settings_write) grants the file tool the four task
# paths, denies agy's own folders, and sets allowNonWorkspaceAccess so an
# outside write meets the kernel's read-only mount instead of parking the
# worker on a prompt.
#
# BWRAP RESOLUTION (fm_agy_bwrap_resolve). The first candidate whose namespace
# probe passes wins: config/agy-bwrap when that file names one (and then only
# it), else the stable Codex path, else every bwrap on PATH. Ubuntu's
# unprivileged-userns restriction makes a stock /usr/bin/bwrap fail the probe;
# Codex's bundled copy passes under its own AppArmor profile, which matches
# any */codex-resources/bwrap path, so the stable path survives Codex updates.
# The probe runs on every launch and relaunch; with no passing candidate the
# launch is refused with each candidate and its failure named.
#
# Layout under <state>:
#   agy-clones/<id>/          the private clone (state is per-home and
#                             gitignored, so the clone never enters a project)
#   <id>.agy-settings.json    the agy settings for this launch, rewritten on
#                             every launch and relaunch, removed at cleanup
# Meta keys (state/<id>.meta, last value wins):
#   workspace=agy-clone       the task's worktree= is a private agy clone
#   agy_collected=<sha>       collection copied this head into the project

_FM_AGY_CLONE_LIB_DIR=$(d=${BASH_SOURCE[0]%/*}; [ "$d" != "${BASH_SOURCE[0]}" ] || d=.; cd "${d:-/}" && pwd)
# shellcheck source=bin/fm-timeout-lib.sh
. "$_FM_AGY_CLONE_LIB_DIR/fm-timeout-lib.sh"

FM_AGY_WORKSPACE=agy-clone
FM_AGY_BWRAP_PROBE_SECS=${FM_AGY_BWRAP_PROBE_SECS:-10}

fm_agy_clone_root() {  # <state>
  printf '%s/agy-clones' "$1"
}

fm_agy_clone_path() {  # <state> <id>
  printf '%s/agy-clones/%s' "$1" "$2"
}

fm_agy_settings_path() {  # <state> <id>
  printf '%s/%s.agy-settings.json' "$1" "$2"
}

# An absent key or file prints nothing and still succeeds, so callers under
# `set -euo pipefail` read it as empty.
_fm_agy_meta_value() {  # <meta> <key>
  { grep "^$2=" "$1" 2>/dev/null || true; } | tail -1 | cut -d= -f2-
}

# 0 when the task record says its worktree= is a private agy clone.
fm_agy_clone_meta_is() {  # <meta>
  [ "$(_fm_agy_meta_value "$1" workspace)" = "$FM_AGY_WORKSPACE" ]
}

# Prints the head collection recorded, or nothing.
fm_agy_collected_head() {  # <meta>
  _fm_agy_meta_value "$1" agy_collected
}

# 0 when <sha> is a full 40-hex object name.
fm_agy_sha_valid() {  # <sha>
  case "$1" in
    *[!0-9a-f]*|'') return 1 ;;
  esac
  [ "${#1}" -eq 40 ]
}

# Prints the head=<40-hex> an agy done line names, or fails. Only the note's
# own head= token counts, never a SHA that happens to appear elsewhere.
fm_agy_done_line_head() {  # <status-line>
  local line=$1 note word head=
  case "$line" in done*) ;; *) return 1 ;; esac
  note=${line#*: }
  [ "$note" != "$line" ] || return 1
  for word in $note; do
    case "$word" in
      head=*)
        [ -z "$head" ] || return 1
        head=${word#head=}
        ;;
    esac
  done
  fm_agy_sha_valid "$head" || return 1
  printf '%s' "$head"
}

# Prints the head the LAST done line in <status-file> names, or fails.
fm_agy_status_done_head() {  # <status-file>
  local line
  line=$(grep '^done' "$1" 2>/dev/null | tail -1) || return 1
  [ -n "$line" ] || return 1
  fm_agy_done_line_head "$line"
}

# 0 when <bwrap> can create the namespace shape the wrap uses.
fm_agy_bwrap_probe() {  # <bwrap>
  [ -x "$1" ] || return 1
  fm_run_timed "$FM_AGY_BWRAP_PROBE_SECS" "$1" --die-with-parent --unshare-pid \
    --ro-bind / / --dev /dev --proc /proc --tmpfs /tmp -- /bin/true \
    </dev/null >/dev/null 2>&1
}

# Prints the first bwrap whose probe passes; otherwise prints nothing, names
# every candidate tried and why it failed on stderr, and returns 1.
fm_agy_bwrap_resolve() {  # <config-dir>
  local config=$1 file pinned candidate seen=$'\n' tried='' found=0
  local -a candidates=()
  file="$config/agy-bwrap"
  if [ -e "$file" ] || [ -L "$file" ]; then
    pinned=$(sed -n '/^[[:space:]]*#/d; /^[[:space:]]*$/d; p' "$file" 2>/dev/null | head -1)
    pinned=${pinned#"${pinned%%[![:space:]]*}"}
    pinned=${pinned%"${pinned##*[![:space:]]}"}
    case "$pinned" in
      /*) candidates=("$pinned") ;;
      *)
        echo "error: $file must name one absolute bwrap path (got '${pinned:-nothing}'); refusing to launch agy without a working sandbox" >&2
        return 1
        ;;
    esac
  else
    [ -z "${HOME:-}" ] || candidates+=("$HOME/.codex/packages/standalone/current/codex-resources/bwrap")
    while IFS= read -r candidate; do
      [ -n "$candidate" ] && candidates+=("$candidate")
    done < <(type -aP bwrap 2>/dev/null || true)
  fi
  for candidate in "${candidates[@]+"${candidates[@]}"}"; do
    case "$seen" in *$'\n'"$candidate"$'\n'*) continue ;; esac
    seen+="$candidate"$'\n'
    if [ ! -e "$candidate" ]; then
      tried+="; $candidate (absent)"
    elif [ ! -x "$candidate" ]; then
      tried+="; $candidate (not executable)"
    elif fm_agy_bwrap_probe "$candidate"; then
      found=1
      break
    else
      tried+="; $candidate (namespace probe failed)"
    fi
  done
  if [ "$found" = 1 ]; then
    printf '%s' "$candidate"
    return 0
  fi
  echo "error: no bwrap on this host can create agy's sandbox (tried: ${tried#; }); refusing to launch agy outside its sandbox. Install a bwrap that may create user namespaces and name it in $file" >&2
  [ -n "$tried" ] || echo "error: no bwrap candidate was found at all (no $file, no Codex bwrap, none on PATH)" >&2
  return 1
}

# Writes the agy settings for one launch: the file tool may write each
# <allow-path> (the clone's .git and the task's status file, inbox, and data
# folder, in every spelling the brief uses); agy's own folders under <home> are
# denied to the model; allowNonWorkspaceAccess lets an outside write meet the
# read-only mount instead of a prompt. The file is replaced atomically.
fm_agy_settings_write() {  # <file> <home> <allow-path>...
  local file=$1 home=$2 tmp
  shift 2
  command -v node >/dev/null 2>&1 || {
    echo "error: node is required to write agy's sandbox settings and was not found on PATH" >&2
    return 1
  }
  tmp=$(mktemp "${file%/*}/.${file##*/}.XXXXXX") || return 1
  if ! node -e '
const fs = require("node:fs");
const [file, home, ...allow] = process.argv.slice(1);
const settings = {
  permissions: {
    allow: [...new Set(allow)].map((p) => "write_file(" + p + ")"),
    ask: [],
    deny: [".gemini", ".config/antigravity", ".cache/antigravity"].map((p) => "write_file(" + home + "/" + p + ")"),
  },
  allowNonWorkspaceAccess: true,
};
fs.writeFileSync(file, JSON.stringify(settings, null, 2) + "\n");
' "$tmp" "$home" "$@"; then
    rm -f "$tmp"
    echo "error: could not write agy's sandbox settings to $file" >&2
    return 1
  fi
  mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
}

_fm_agy_quote() {
  printf "'%s'" "${1//\'/\'\\\'\'}"
}

# Prints the shell-quoted bwrap words that prefix the agy command, ending in
# "-- ". Every bind source must already exist; agy's own folders are created
# when absent. The data folder's firstmate-owned instruction files that exist
# are bound read-only over the writable data folder, so the worker can neither
# edit nor replace what a relaunch re-renders its brief from. The settings file
# is bound read-only at its own path, so agy can read it even when it lives
# under /tmp, which the private task /tmp replaces.
fm_agy_wrap_words() {  # <bwrap> <clone> <status> <inbox> <data-dir> <task-tmp> <home> <settings>
  local bwrap=$1 clone=$2 status=$3 inbox=$4 data=$5 tmp=$6 home=$7 settings=$8 path f
  local -a words
  for path in "$clone" "$inbox" "$data" "$tmp"; do
    [ -d "$path" ] && [ ! -L "$path" ] || {
      echo "error: agy sandbox bind '$path' is not a real directory; refusing to launch" >&2
      return 1
    }
  done
  for path in "$status" "$settings"; do
    [ -f "$path" ] && [ ! -L "$path" ] || {
      echo "error: agy sandbox bind '$path' is not a regular file; refusing to launch" >&2
      return 1
    }
  done
  mkdir -p "$tmp/gotmp" "$home/.gemini/antigravity-cli" "$home/.config/antigravity" "$home/.cache/antigravity" || return 1
  words=("$bwrap" --die-with-parent --unshare-pid
    --ro-bind / / --dev /dev --proc /proc
    --bind "$tmp" /tmp --setenv TMPDIR /tmp --setenv GOTMPDIR /tmp/gotmp
    --bind "$clone" "$clone"
    --bind "$status" "$status"
    --bind "$inbox" "$inbox"
    --bind "$data" "$data"
    --ro-bind "$settings" "$settings")
  for f in brief.md launch-brief.md ship-instructions.md; do
    [ -f "$data/$f" ] && [ ! -L "$data/$f" ] && words+=(--ro-bind "$data/$f" "$data/$f")
  done
  for path in "$home/.gemini/antigravity-cli" "$home/.config/antigravity" "$home/.cache/antigravity"; do
    words+=(--bind "$path" "$path")
  done
  words+=(--chdir "$clone" --)
  for f in "${words[@]}"; do
    _fm_agy_quote "$f"
    printf ' '
  done
}

# Pane-text proof that agy runs in sandboxed auto mode: the startup banner or
# the footer's mode segment, either alone carrying the verdict, so no single
# vendor string is load-bearing. tests/fm-agy-signals-live-e2e.test.sh proves
# both against the real TUI.
fm_agy_pane_auto_active() {  # <plain-pane-capture>
  printf '%s\n' "$1" | grep -Eq 'Auto mode: edits|(^|[^[:alnum:]])auto · '
}

# 0 when the pane shows agy's warning that auto mode, or the terminal sandbox
# it needs, is not available, which means agy fell back to asking. Spaces and
# line breaks are removed first, so a warning the TUI wraps at any column
# still matches.
fm_agy_pane_auto_fallback() {  # <plain-pane-capture>
  printf '%s' "$1" | tr -d ' \n' | grep -Eq 'modeautoisnotavailable|terminalsandboxisnotavailable'
}

# 0 when <path> is exactly this task's clone under <state> as a real directory
# holding a real .git directory. Structural only: firstmate never runs git in
# a clone agy has had write access to.
fm_agy_clone_structural_ok() {  # <state> <id> <path>
  local want
  want=$(fm_agy_clone_path "$1" "$2")
  [ "$3" = "$want" ] || return 1
  [ -d "$want" ] && [ ! -L "$want" ] && [ -d "$want/.git" ] && [ ! -L "$want/.git" ]
}

# The agy workspace rules for relaunching task <id> onto <target-harness>.
# Returns 0 when they allow it; otherwise prints the reason and returns 1.
# bin/fm-spawn.sh enforces this, and bin/fm-control.sh asks it before stopping
# the running agent, so a refused relaunch changes nothing:
#   - agy runs only in a private clone, never in a task's pool worktree;
#   - a relaunch on agy reuses the task's intact clone, and only until
#     collection, after which the work continues on a trusted runtime;
#   - leaving agy needs collection's record and an already removed clone, and
#     only a ship leaves: a scout's clone is scratch and its report the result.
fm_agy_relaunch_check() {  # <state> <id> <meta> <kind> <target-harness>
  local state=$1 id=$2 meta=$3 kind=$4 target=$5 clone wt head
  [ "$kind" != secondmate ] || return 0
  if ! fm_agy_clone_meta_is "$meta"; then
    [ "$target" = agy ] || return 0
    echo "task $id's work lives in a shared pool worktree, and agy runs only in a private clone; relaunch it on another runtime, or dispatch a new agy task"
    return 1
  fi
  clone=$(fm_agy_clone_path "$state" "$id")
  head=$(fm_agy_collected_head "$meta")
  if [ "$target" = agy ]; then
    if [ -n "$head" ]; then
      echo "task $id's agy work was already collected into the project; relaunch it with --harness on a trusted runtime to review and deliver it"
      return 1
    fi
    wt=$(_fm_agy_meta_value "$meta" worktree)
    fm_agy_clone_structural_ok "$state" "$id" "$wt" && return 0
    echo "task $id's recorded agy clone '${wt:-none}' is not its intact private clone '$clone'; refusing to relaunch without the copy its work lives in"
    return 1
  fi
  if [ "$kind" != ship ]; then
    echo "agy scout $id finishes on agy: its clone is scratch and its deliverable is the report; tear it down and dispatch a new scout to continue on another runtime"
    return 1
  fi
  if ! fm_agy_sha_valid "$head"; then
    echo "task $id's agy work has not been collected; run bin/fm-agy-clone.sh collect $id before relaunching it on $target"
    return 1
  fi
  if [ -e "$clone" ] || [ -L "$clone" ]; then
    echo "task $id's agy clone '$clone' is still present, so collection did not finish; re-run bin/fm-agy-clone.sh collect $id"
    return 1
  fi
  return 0
}

# Moves a task's steering inbox aside and starts an empty one. Used when a
# task leaves an agy sandbox: every record in the old inbox could have been
# written by the worker, so none may reach a trusted worker as an instruction.
# Prints the quarantine path.
fm_agy_inbox_quarantine() {  # <state> <id>
  local state=$1 id=$2 inbox quarantine
  inbox="$state/$id.inbox"
  quarantine="$state/$id.inbox.agy-quarantine.$(date -u +%Y%m%dT%H%M%SZ).$$"
  if [ -e "$inbox" ] || [ -L "$inbox" ]; then
    mv -- "$inbox" "$quarantine" || return 1
  fi
  mkdir -p "$inbox/handled" || return 1
  printf '%s' "$quarantine"
}

# Removes a task's clone directory and settings file. The caller owns the
# landed-work decision; this only refuses a path that is not the task's clone.
fm_agy_clone_remove() {  # <state> <id>
  local state=$1 id=$2 clone
  clone=$(fm_agy_clone_path "$state" "$id")
  rm -f -- "$(fm_agy_settings_path "$state" "$id")"
  [ -e "$clone" ] || [ -L "$clone" ] || return 0
  [ -d "$clone" ] && [ ! -L "$clone" ] || {
    echo "error: agy clone path '$clone' is not a real directory; refusing to remove it" >&2
    return 1
  }
  chmod -R u+w -- "$clone" 2>/dev/null || true
  rm -rf -- "$clone"
}
