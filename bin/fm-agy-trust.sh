#!/usr/bin/env bash
# Pre-register Antigravity CLI's workspace trust for the private clone a
# ship/scout spawn is about to launch an agy crewmate into, so the worker
# reaches its brief in the clone instead of parking on the folder-trust dialog
# and running its turn in agy's own scratch directory.
#
# Usage: fm-agy-trust.sh <clone> <state-dir> <task-id>
#        fm-agy-trust.sh --secondmate-home <home> <id>
#   <clone>      the task's private agy clone (bin/fm-agy-clone-lib.sh)
#   <state-dir>  the home's state directory that holds agy-clones/
#   <task-id>    the task the clone belongs to
#   <home>       the seeded secondmate home a --secondmate launch starts in
#   <id>         the secondmate's task id, matched against <home>/.fm-secondmate-home
# Prints one line naming what it registered; refuses loudly on anything else.
#
# WHY THIS EXISTS. agy gates a folder it has never seen behind
# "Do you trust the contents of this project?" and no launch flag suppresses
# it (`agy --help` lists none). Answering appends the folder to the
# `trustedWorkspaces` array of ${HOME}/.gemini/antigravity-cli/settings.json,
# and agy honours an entry written there ahead of launch: verified live under a
# throwaway HOME, a pre-registered folder launched straight into its turn while
# an unregistered sibling parked on the dialog (docs/verification/agy.md). agy
# compares the pane's LOGICAL working directory, not its resolved path (a
# symlinked cwd with only the real path registered still parked), so both the
# logical path and its resolved form are recorded when they differ.
#
# bin/fm-spawn.sh keeps a post-launch gate as the backstop: it answers the
# dialog if one renders anyway and never counts a busy turn as ready on a path
# that was neither pre-registered here nor answered there.
#
# THE SCOPE TEST IS THE SAFETY PROPERTY. <clone> must resolve to exactly
# <state-dir>/agy-clones/<task-id>, be a real directory rather than a symlink,
# and hold a real .git directory. The test is structural only and runs no git:
# the clone is written by a sandboxed worker, and firstmate never runs git in
# it. Anything else - a project checkout, a linked worktree, a subdirectory, a
# home directory - is refused with a non-zero exit, never a warning and never
# a silent skip. Only the launching user's own store is written, it must be a
# regular file this uid owns and not a symlink (the sandboxed agy can write its
# own folder, so a planted link must not redirect this write), every unrelated
# key and entry is preserved, and the replacement is atomic.
set -u
unset CDPATH

usage() {
  echo "usage: fm-agy-trust.sh <clone> <state-dir> <task-id>" >&2
  echo "       fm-agy-trust.sh --secondmate-home <home> <id>" >&2
  exit 2
}

case "${1:-}" in
  --secondmate-home)
    [ "$#" -eq 3 ] || usage
    MODE=secondmate-home
    WT_ARG=$2
    SUB_ID=$3
    SCOPE_NOUN="secondmate home"
    ;;
  '' | -h | --help)
    usage
    ;;
  *)
    [ "$#" -eq 3 ] || usage
    MODE=clone
    WT_ARG=$1
    STATE_ARG=$2
    ID_ARG=$3
    SUB_ID=
    SCOPE_NOUN="agy clone"
    ;;
esac

refuse() { echo "error: refusing to pre-register agy trust: $1" >&2; exit 1; }

real_dir() { (cd -P -- "$1" 2>/dev/null && pwd -P); }
logical_dir() { (cd -- "$1" 2>/dev/null && pwd -L); }

if [ "$MODE" = clone ]; then
  case "$ID_ARG" in
    ''|*/*|.|..) refuse "task id '$ID_ARG' is not a plain name" ;;
  esac
  STATE_REAL=$(real_dir "$STATE_ARG") || true
  [ -n "$STATE_REAL" ] || refuse "state directory '$STATE_ARG' is not an accessible directory"
  WANT="$STATE_REAL/agy-clones/$ID_ARG"
  [ -d "$WANT" ] && [ ! -L "$WANT" ] || refuse "'$WANT' is not a real directory"
  [ -d "$WANT/.git" ] && [ ! -L "$WANT/.git" ] || refuse "'$WANT' holds no real .git directory, so it is not an agy clone"
fi
WT_REAL=$(real_dir "$WT_ARG") || true
[ -n "$WT_REAL" ] || refuse "$SCOPE_NOUN '$WT_ARG' is not an accessible directory"
if [ "$MODE" = clone ]; then
  [ "$WT_REAL" = "$WANT" ] || refuse "'$WT_ARG' is not task $ID_ARG's agy clone '$WANT'"
fi
WT_LOGICAL=$(logical_dir "$WT_ARG") || true
[ -n "$WT_LOGICAL" ] || WT_LOGICAL=$WT_REAL

[ -n "${HOME:-}" ] || refuse "HOME is not set, so agy's settings store cannot be located"
HOME_REAL=$(real_dir "$HOME") || true
[ -n "$HOME_REAL" ] || refuse "HOME '$HOME' is not an accessible directory"
[ "$WT_REAL" != / ] || refuse "'/' is the filesystem root, not a $SCOPE_NOUN"
[ "$WT_REAL" != "$HOME_REAL" ] || refuse "'$WT_REAL' is the home directory, not a $SCOPE_NOUN"

if [ "$MODE" = secondmate-home ]; then
  [ -n "$SUB_ID" ] || refuse "no secondmate id was supplied, so '$WT_REAL' cannot be matched against its seed marker"
  SUB_MARKER="$WT_REAL/.fm-secondmate-home"
  [ ! -L "$SUB_MARKER" ] || refuse "'$SUB_MARKER' is a symlink; a seeded secondmate home carries the marker as a regular file"
  [ -f "$SUB_MARKER" ] || refuse "'$WT_REAL' carries no .fm-secondmate-home marker, so it is not a seeded secondmate home"
  [ -O "$SUB_MARKER" ] || refuse "'$SUB_MARKER' is not owned by this user"
  SUB_MARKER_ID=$(cat "$SUB_MARKER" 2>/dev/null) || true
  [ "$SUB_MARKER_ID" = "$SUB_ID" ] || refuse "'$WT_REAL' is marked for secondmate '${SUB_MARKER_ID:-unknown}', not '$SUB_ID'"
  [ -f "$WT_REAL/AGENTS.md" ] || refuse "'$WT_REAL' has no AGENTS.md, so it is not a firstmate home"
  [ -d "$WT_REAL/bin" ] || refuse "'$WT_REAL' has no bin/, so it is not a firstmate home"
  for sub_dir_name in data state config projects; do
    sub_dir="$WT_REAL/$sub_dir_name"
    if [ -L "$sub_dir" ] && [ ! -e "$sub_dir" ]; then
      refuse "'$sub_dir' is a broken symlink, so this home's $sub_dir_name directory cannot be shown to stay inside it"
    fi
    [ -e "$sub_dir" ] || continue
    [ -d "$sub_dir" ] || refuse "'$sub_dir' is not a directory, so '$WT_REAL' is not a seeded secondmate home"
    sub_dir_real=$(real_dir "$sub_dir") || true
    [ -n "$sub_dir_real" ] || refuse "'$sub_dir' cannot be resolved"
    case "$sub_dir_real" in
      "$WT_REAL"/*) ;;
      *) refuse "'$sub_dir' resolves to '$sub_dir_real', outside the home, so '$WT_REAL' is not a safe secondmate home" ;;
    esac
  done
fi

command -v node >/dev/null 2>&1 || refuse "node is required to record workspace trust and was not found on PATH"

STORE_DIR="$HOME_REAL/.gemini/antigravity-cli"
mkdir -p "$STORE_DIR" 2>/dev/null || true
STORE_DIR_REAL=$(real_dir "$STORE_DIR") || true
[ -n "$STORE_DIR_REAL" ] || refuse "agy settings directory '$STORE_DIR' does not exist and could not be created"
STORE="$STORE_DIR_REAL/settings.json"
[ ! -L "$STORE" ] || refuse "'$STORE' is a symlink; agy's store must be a regular file"
if [ -e "$STORE" ]; then
  [ -f "$STORE" ] || refuse "'$STORE' is not a regular file"
  [ -O "$STORE" ] || refuse "'$STORE' is not owned by this user"
  [ -w "$STORE" ] || refuse "'$STORE' is not writable"
fi

# Read-modify-write with a fingerprint check before the rename and a readback
# after it, the bin/fm-claude-trust.sh shape: agy itself rewrites this file
# when a worker answers a dialog or changes a setting, so a store that moved
# under us is retried once and then refused rather than clobbered.
if ! node - "$STORE" "$WT_LOGICAL" "$WT_REAL" <<'NODE'
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const [store, ...wanted] = process.argv.slice(2);
const paths = [...new Set(wanted)];
const readStore = () => {
  try {
    return fs.readFileSync(store);
  } catch (err) {
    if (err.code === "ENOENT") return null;
    throw err;
  }
};
const fingerprint = (buf) =>
  buf === null ? "absent" : crypto.createHash("sha256").update(buf).digest("hex");
const listed = (root) =>
  Array.isArray(root.trustedWorkspaces) && paths.every((p) => root.trustedWorkspaces.includes(p));
const attempt = () => {
  const original = readStore();
  const before = fingerprint(original);
  let root = {};
  if (original !== null) {
    const raw = original.toString("utf8");
    if (raw.trim() !== "") {
      root = JSON.parse(raw);
      if (root === null || typeof root !== "object" || Array.isArray(root)) {
        throw new Error(`${store} is not a JSON object`);
      }
    }
  }
  if (root.trustedWorkspaces === undefined || root.trustedWorkspaces === null) root.trustedWorkspaces = [];
  if (!Array.isArray(root.trustedWorkspaces)) {
    throw new Error(`${store} has a non-array "trustedWorkspaces" value`);
  }
  if (listed(root)) return "recorded";
  for (const p of paths) {
    if (!root.trustedWorkspaces.includes(p)) root.trustedWorkspaces.push(p);
  }
  const unique = `${process.pid}.${crypto.randomBytes(8).toString("hex")}`;
  const tmp = path.join(path.dirname(store), `.settings.json.fm-trust.${unique}`);
  fs.writeFileSync(tmp, `${JSON.stringify(root, null, 2)}\n`, { mode: 0o600, flag: "wx" });
  let renamed = false;
  try {
    if (fingerprint(readStore()) !== before) return "moved";
    fs.renameSync(tmp, store);
    renamed = true;
  } finally {
    if (!renamed) fs.rmSync(tmp, { force: true });
  }
  return listed(JSON.parse(fs.readFileSync(store, "utf8"))) ? "recorded" : "dropped";
};
try {
  for (let i = 0; i < 3; i += 1) {
    const result = attempt();
    if (result === "recorded") process.exit(0);
    if (result === "moved" && i >= 1) {
      console.error(`error: ${store} was modified while trust was being recorded; refusing to overwrite it`);
      process.exit(1);
    }
  }
} catch (err) {
  console.error(`error: ${err.message}`);
  process.exit(1);
}
console.error(`error: ${store} did not retain trust for ${paths.join(", ")} after 3 attempts`);
process.exit(1);
NODE
then
  refuse "could not record trust for '$WT_LOGICAL' in '$STORE'"
fi

if [ "$WT_LOGICAL" != "$WT_REAL" ]; then
  echo "trusted: $WT_LOGICAL ($WT_REAL)"
else
  echo "trusted: $WT_REAL"
fi
