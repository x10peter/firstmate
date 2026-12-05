#!/usr/bin/env bash
# fm-agy-clone.sh - operate on an agy worker's private clone from outside it.
#
# Usage:
#   fm-agy-clone.sh bwrap
#       Resolve and probe the bubblewrap an agy launch would use now, and
#       print it, or print each candidate and why it failed (exit 1).
#   fm-agy-clone.sh signin
#       Run agy interactively, in a terminal, inside the same sandbox an agy
#       launch uses (no session bus, the home hidden), so its sign-in is saved
#       to the token file a launch needs instead of the desktop keyring. Sign
#       in when agy asks, then quit agy. Makes agy's token folder private
#       (mode 700) first and its token file private (mode 600) after, then
#       checks the token as a launch does (exit 1 when it is still missing).
#   fm-agy-clone.sh collect <task-id> [<sha>]
#       Copy the head an agy ship's done line names into its project and
#       record it, then remove the clone. <sha>, when given, must equal that
#       head. Prints the relaunch command that continues the task on a
#       trusted runtime.
#   fm-agy-clone.sh -h | --help
#
# FM_HOME must name the firstmate home that owns the task. bin/fm-agy-clone-lib.sh
# owns the clone, its sandbox, and the meta keys this script reads and writes.
#
# COLLECTION is the only way an agy ship's work reaches its project, and the
# only Git firstmate runs against a clone after agy had write access to it:
#   1. The head is the one full SHA the task's last done line names as
#      head=<sha>; anything else is refused.
#   2. The project fetches exactly that object from the clone's .git with every
#      repository-controlled program disabled: no protocol but file, no hooks,
#      no submodules, no tags, no FETCH_HEAD, no auto maintenance, and every
#      received object fsck-checked. Upload-pack reads no program from a
#      repository's own config, so nothing in the clone runs (verified with
#      planted programs and a positive control, docs/verification/agy.md).
#   3. The fetched commit must be that SHA. The task branch is then created at
#      it, or moved to it when that is a fast-forward of its current value, and
#      never while a worktree has it checked out.
#   4. agy_collected=<sha> is recorded in the task record under its lock. That
#      record is the landed-work proof for the clone, so bin/fm-teardown.sh and
#      the relaunch onto a trusted runtime both require it.
#   5. The clone and its settings file are removed.
# A re-run after a partial failure converges: an equal branch and an equal
# record are accepted, and a clone still present after recording is removed.
set -euo pipefail
unset CDPATH

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  '') usage >&2; exit 2 ;;
esac

if [ -z "${FM_HOME:-}" ]; then
  echo "error: FM_HOME is not set; fm-agy-clone refuses to resolve a task without an explicit firstmate home" >&2
  exit 1
fi
[ -d "$FM_HOME" ] || { echo "error: FM_HOME '$FM_HOME' is not a directory" >&2; exit 1; }
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
CONFIG="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}"

# shellcheck source=bin/fm-backend.sh
. "$SCRIPT_DIR/fm-backend.sh"
# shellcheck source=bin/fm-wake-lib.sh
. "$SCRIPT_DIR/fm-wake-lib.sh"
# shellcheck source=bin/fm-agy-clone-lib.sh
. "$SCRIPT_DIR/fm-agy-clone-lib.sh"

cmd=$1
shift
case "$cmd" in
  bwrap)
    [ "$#" -eq 0 ] || { usage >&2; exit 2; }
    fm_agy_bwrap_resolve "$CONFIG"
    exit
    ;;
  signin)
    [ "$#" -eq 0 ] || { usage >&2; exit 2; }
    [ -t 0 ] && [ -t 1 ] || {
      echo "error: fm-agy-clone.sh signin is interactive; run it in a terminal" >&2
      exit 1
    }
    SIGNIN_HOME=${HOME:?HOME is not set}
    SIGNIN_BWRAP=$(fm_agy_bwrap_resolve "$CONFIG") || {
      echo "error: refusing to run agy's sign-in without its sandbox" >&2
      exit 1
    }
    SIGNIN_AGY=$(command -v agy) || {
      echo "error: agy executable not found on PATH; install Antigravity CLI first" >&2
      exit 1
    }
    SIGNIN_TOKEN=$(fm_agy_token_path "$SIGNIN_HOME")
    mkdir -p "${SIGNIN_TOKEN%/*}" && chmod 700 "${SIGNIN_TOKEN%/*}" || exit 1
    SIGNIN_DIR=$(mktemp -d "${TMPDIR:-/tmp}/fm-agy-signin.XXXXXX") || exit 1
    trap 'rm -rf -- "$SIGNIN_DIR"' EXIT
    mkdir -p "$SIGNIN_DIR/tmp/work" || exit 1
    fm_agy_fence_words "$SIGNIN_BWRAP" "$SIGNIN_HOME" "$SIGNIN_DIR/tmp" "$SIGNIN_AGY" || exit 1
    echo "Starting agy in its sandbox. Sign in when it asks, then quit agy (Ctrl-C twice)."
    "${FM_AGY_FENCE[@]}" "${FM_AGY_FENCE_SEAL[@]}" --chdir /tmp/work -- "$SIGNIN_AGY" || true
    [ -f "$SIGNIN_TOKEN" ] && [ ! -L "$SIGNIN_TOKEN" ] && chmod 600 "$SIGNIN_TOKEN"
    if SIGNIN_REFUSAL=$(fm_agy_signin_check "$SIGNIN_HOME" "$FM_HOME"); then
      echo "signed in: agy launches can use $SIGNIN_TOKEN"
      exit 0
    fi
    echo "error: $SIGNIN_REFUSAL" >&2
    exit 1
    ;;
  collect) ;;
  *) usage >&2; exit 2 ;;
esac

[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { usage >&2; exit 2; }
ID=$1
WANT_SHA=${2:-}
case "$ID" in
  ''|*[!A-Za-z0-9._-]*|.|..) echo "error: '$ID' is not a task id" >&2; exit 2 ;;
esac
[ -d "$STATE" ] || { echo "error: state dir '$STATE' is missing" >&2; exit 1; }
STATE_REAL=$(cd "$STATE" && pwd -P)
META="$STATE_REAL/$ID.meta"
[ -f "$META" ] && [ ! -L "$META" ] || { echo "error: task $ID has no task record at $META" >&2; exit 1; }
CLONE=$(fm_agy_clone_path "$STATE_REAL" "$ID")
PROJECT=$(fm_meta_get "$META" project)
BRANCH=$(fm_meta_get "$META" branch)
KIND=$(fm_meta_get "$META" kind)
RECORDED=$(fm_agy_collected_head "$META")

fm_agy_clone_meta_is "$META" || {
  echo "error: task $ID's work does not live in a private agy clone, so there is nothing to collect" >&2
  exit 1
}
[ "$KIND" = ship ] || {
  echo "error: task $ID is a $KIND; only an agy ship's commits are collected, and a scout's deliverable is its report" >&2
  exit 1
}
[ -n "$BRANCH" ] || { echo "error: task $ID's record names no branch" >&2; exit 1; }
git check-ref-format "refs/heads/$BRANCH" || { echo "error: task $ID's branch '$BRANCH' is not a valid branch name" >&2; exit 1; }
[ -n "$PROJECT" ] && [ -d "$PROJECT" ] || { echo "error: task $ID's project '${PROJECT:-none}' is not a directory" >&2; exit 1; }

HEAD_SHA=$(fm_agy_status_done_head "$STATE_REAL/$ID.status") || {
  echo "error: task $ID's last done line names no head=<full sha>; the agy worker has not reported a collectable head" >&2
  exit 1
}
if [ -n "$WANT_SHA" ] && [ "$WANT_SHA" != "$HEAD_SHA" ]; then
  echo "error: task $ID's done line names head $HEAD_SHA, not $WANT_SHA; refusing to collect a head the worker did not report" >&2
  exit 1
fi

finish() {
  fm_agy_clone_remove "$STATE_REAL" "$ID" || exit 1
  echo "collected: task $ID head $HEAD_SHA is on branch $BRANCH in $PROJECT; the agy clone is removed"
  echo "next: FM_HOME=$FM_HOME $SCRIPT_DIR/fm-control.sh $ID relaunch --harness <trusted runtime>"
}

if [ -n "$RECORDED" ]; then
  [ "$RECORDED" = "$HEAD_SHA" ] || {
    echo "error: task $ID already recorded collected head $RECORDED, but its done line now names $HEAD_SHA; inspect before collecting again" >&2
    exit 1
  }
  finish
  exit 0
fi

fm_agy_clone_structural_ok "$STATE_REAL" "$ID" "$CLONE" || {
  echo "error: task $ID's agy clone '$CLONE' is missing or not a real repository directory" >&2
  exit 1
}

TMP_REF="refs/fm-agy-collect/$ID"
git -C "$PROJECT" \
  -c protocol.allow=never -c protocol.file.allow=always \
  -c transfer.fsckObjects=true -c core.hooksPath=/dev/null \
  fetch --quiet --no-tags --no-recurse-submodules --no-write-fetch-head \
  --no-auto-maintenance --no-auto-gc \
  -- "$CLONE/.git" "+$HEAD_SHA:$TMP_REF" </dev/null || {
  echo "error: could not fetch head $HEAD_SHA from task $ID's agy clone into $PROJECT" >&2
  exit 1
}
drop_tmp_ref() { git -C "$PROJECT" update-ref -d "$TMP_REF" </dev/null 2>/dev/null || true; }
trap drop_tmp_ref EXIT

GOT=$(git -C "$PROJECT" rev-parse --verify --quiet "$TMP_REF^{commit}" 2>/dev/null || true)
[ "$GOT" = "$HEAD_SHA" ] || {
  echo "error: the commit fetched from task $ID's clone is '${GOT:-not a commit}', not $HEAD_SHA" >&2
  exit 1
}

if git -C "$PROJECT" worktree list --porcelain | grep -qxF "branch refs/heads/$BRANCH"; then
  echo "error: branch $BRANCH is checked out in a worktree of $PROJECT; refusing to move it under that checkout" >&2
  exit 1
fi
CURRENT=$(git -C "$PROJECT" rev-parse --verify --quiet "refs/heads/$BRANCH^{commit}" 2>/dev/null || true)
if [ -z "$CURRENT" ]; then
  git -C "$PROJECT" update-ref "refs/heads/$BRANCH" "$HEAD_SHA" "" </dev/null
elif [ "$CURRENT" != "$HEAD_SHA" ]; then
  git -C "$PROJECT" merge-base --is-ancestor "$CURRENT" "$HEAD_SHA" || {
    echo "error: branch $BRANCH in $PROJECT is at $CURRENT, which $HEAD_SHA does not fast-forward; refusing to rewrite it" >&2
    exit 1
  }
  git -C "$PROJECT" update-ref "refs/heads/$BRANCH" "$HEAD_SHA" "$CURRENT" </dev/null
fi

LOCK=$(fm_meta_lock_path "$META")
fm_lock_acquire_wait "$LOCK" || { echo "error: could not lock task $ID's record" >&2; exit 1; }
TMP_META=$(mktemp "$STATE_REAL/.$ID.meta.collect.XXXXXX") || { fm_lock_release "$LOCK"; exit 1; }
if ! { grep -v '^agy_collected=' "$META" || true; } >"$TMP_META" \
  || ! printf 'agy_collected=%s\n' "$HEAD_SHA" >>"$TMP_META" \
  || ! mv -f "$TMP_META" "$META"; then
  rm -f "$TMP_META"
  fm_lock_release "$LOCK"
  echo "error: could not record task $ID's collected head" >&2
  exit 1
fi
fm_lock_release "$LOCK"
finish
