#!/usr/bin/env bash
# Live drift guard for the Antigravity CLI adapter's vendor-controlled surface:
# process name, trust dialog, sandboxed auto-mode proof, rendered
# busy/interrupt behavior, and guarded exit. agy launches the way bin/fm-spawn.sh launches
# it: inside the outer bubblewrap from bin/fm-agy-clone-lib.sh, in auto mode
# with a per-launch settings file.
# Opt-in because it submits real prompts (no echo provider exists for agy).
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AGY_BIN=$(command -v agy 2>/dev/null || true)
REAL_TMUX=$(command -v tmux 2>/dev/null || true)
LAB=
SOCKET="fm-agy-signals-$$"
SESSION=agy-signals
TARGET="$SESSION:fm-agy"
AGY_VERSION=unknown

cleanup() {
  [ -n "$REAL_TMUX" ] && "$REAL_TMUX" -L "$SOCKET" kill-server >/dev/null 2>&1 || true
  [ -z "$LAB" ] || rm -rf -- "$LAB"
}

fail() {
  printf 'not ok - agy %s: %s\n' "$AGY_VERSION" "$1" >&2
  cleanup
  exit 1
}

pass() {
  printf 'ok - %s\n' "$1"
}

fm_live_gate opt-in FM_AGY_SIGNALS_LIVE agy tmux
[ -n "$AGY_BIN" ] || fail "agy is not installed"
AGY_VERSION=$("$AGY_BIN" --version) || fail "could not read the agy version"

LAB=$(mktemp -d "${TMPDIR:-/tmp}/fm-agy-signals.XXXXXX") || fail "could not create the isolated agy lab"
trap cleanup EXIT
mkdir -p "$LAB/workspace"
git -C "$LAB/workspace" init -q || fail "could not initialize the isolated agy workspace"
git -C "$LAB/workspace" config user.email "guard@local" || fail "could not configure the isolated agy workspace"
git -C "$LAB/workspace" config user.name "guard" || fail "could not configure the isolated agy workspace"
git -C "$LAB/workspace" commit -q --allow-empty -m init || fail "could not seed the isolated agy workspace"
WORKSPACE=$(cd "$LAB/workspace" && pwd -P) || fail "could not resolve the isolated agy workspace"

# The worker runs under a throwaway HOME holding a copy of ~/.gemini (the
# method recorded in docs/verification/agy.md), so its trust answer and every
# other agy write land in the lab store, never the operator's real one.
AGY_HOME="$LAB/home"
mkdir -p "$AGY_HOME" || fail "could not create the throwaway agy HOME"
[ -d "$HOME/.gemini" ] || fail "no ~/.gemini to stage for the throwaway agy HOME"
cp -R "$HOME/.gemini" "$AGY_HOME/.gemini" || fail "could not stage the throwaway agy credential copy"

# shellcheck source=/dev/null
. "$ROOT/bin/fm-busy-lib.sh"
# shellcheck source=/dev/null
. "$ROOT/bin/fm-composer-lib.sh"
# shellcheck source=/dev/null
. "$ROOT/bin/fm-agy-clone-lib.sh"

# The sandbox binds exist in the lab the way a spawn creates them: a status
# file, a steering inbox, a data folder, and a per-task /tmp. The bwrap is the
# one a spawn on this host would resolve; an empty lab config dir means the
# default candidates (the stable Codex path, then PATH).
mkdir -p "$LAB/config" "$LAB/inbox" "$LAB/data" "$LAB/tmp" || fail "could not create the agy sandbox binds"
: > "$LAB/status" || fail "could not create the agy sandbox status file"
LAB_REAL=$(cd "$LAB" && pwd -P) || fail "could not resolve the agy lab"
AGY_BWRAP=$(fm_agy_bwrap_resolve "$LAB/config") || fail "no bwrap on this host can create agy's sandbox"
# The sandbox hides the session bus, so agy signs in only from the token file
# the staged copy carries.
SIGNIN_REFUSAL=$(fm_agy_signin_check "$AGY_HOME" "$ROOT") || fail "$SIGNIN_REFUSAL"
SETTINGS="$LAB_REAL/agy-settings.json"
fm_agy_settings_write "$SETTINGS" "$AGY_HOME" "$WORKSPACE/.git" "$LAB_REAL/status" "$LAB_REAL/inbox" "$LAB_REAL/data" \
  || fail "could not write the agy sandbox settings"
WRAP=$(fm_agy_wrap_words "$AGY_BWRAP" "$AGY_BIN" "$WORKSPACE" "$LAB_REAL/status" "$LAB_REAL/inbox" "$LAB_REAL/data" "$LAB_REAL/tmp" "$AGY_HOME" "$SETTINGS") \
  || fail "could not build the agy sandbox wrap"

"$REAL_TMUX" -L "$SOCKET" new-session -d -s "$SESSION" -n control -c "$WORKSPACE" \
  || fail "could not start the isolated tmux server"
"$REAL_TMUX" -L "$SOCKET" new-window -d -t "$SESSION:" -n fm-agy -c "$WORKSPACE" \
  || fail "could not open the isolated agy window"

capture() {
  "$REAL_TMUX" -L "$SOCKET" capture-pane -p -t "$TARGET" -S -100 2>/dev/null || true
}

visible_capture() {
  "$REAL_TMUX" -L "$SOCKET" capture-pane -p -t "$TARGET" -S -0
}

# The launch prompt asks for a computed answer (12345+67890=80235) so the
# awaited token never appears in the echoed launch line itself, where a plain
# reply token would false-positive on the shell echo (including across tmux
# wrapped rows).
"$REAL_TMUX" -L "$SOCKET" send-keys -t "$TARGET" -l \
  "HOME=\"$AGY_HOME\" $WRAP$AGY_BIN --prompt-interactive \"Add 12345 and 67890. Reply with exactly the sum and nothing else\" --model gemini-3.8-flash-low --effort low --mode auto --settings '$SETTINGS'" \
  || fail "could not type the agy launch line"
"$REAL_TMUX" -L "$SOCKET" send-keys -t "$TARGET" Enter \
  || fail "could not submit the agy launch line"

# A fresh workspace stops on the folder-trust dialog. Answer the preselected
# safe choice once it renders. The answer appends the workspace to
# trustedWorkspaces in the throwaway HOME's copy of the agy settings store.
screen=
for _ in $(seq 1 150); do
  screen=$(capture)
  case "$screen" in
    *"Do you trust the contents of this project?"*|*80235*|*80,235*) break ;;
  esac
  sleep 0.5
done
case "$screen" in
  *"Do you trust the contents of this project?"*)
    "$REAL_TMUX" -L "$SOCKET" send-keys -t "$TARGET" Enter \
      || fail "could not answer the agy trust dialog"
    ;;
esac

# The initial turn executes and its reply lands; the busy footer must render
# while it is in flight so the portable matcher has live text to prove.
# Trivial turns were observed taking one to two minutes (cold start plus model
# latency), so these windows are generous; the guard is opt-in.
busy_live=
for _ in $(seq 1 240); do
  screen=$(capture)
  if printf '%s' "$screen" | fm_busy_agy_tail_busy; then busy_live=1; break; fi
  case "$screen" in *80235*|*80,235*) break ;; esac
  sleep 1
done
[ -n "$busy_live" ] || fail "fm_busy_agy_tail_busy never matched the real agy turn in flight"
pass "the real agy busy footer matches fm_busy_agy_tail_busy in flight"

# The spawn's readiness gate needs auto-mode proof and fails on the fallback
# warning. Prove the matcher on the real screen, and name which of its two
# independent signals rendered, so a vendor change to one shows up here before
# the other one also drifts.
fm_agy_pane_auto_fallback "$screen" && fail "the sandboxed agy launch showed the auto-mode fallback warning"
fm_agy_pane_auto_active "$screen" || fail "fm_agy_pane_auto_active never matched the real sandboxed auto-mode screen"
auto_signals=
printf '%s\n' "$screen" | grep -Fq 'Auto mode: edits' && auto_signals="$auto_signals banner"
printf '%s\n' "$screen" | grep -Eq '(^|[^[:alnum:]])auto · ' && auto_signals="$auto_signals footer"
pass "the real sandboxed agy screen proves auto mode (signals:$auto_signals)"

for _ in $(seq 1 480); do
  screen=$(capture)
  case "$screen" in *80235*|*80,235*) break ;; esac
  sleep 0.5
done
reply=$(capture)
case "$reply" in
  *80235*|*80,235*) pass "the real agy worker processed its launch prompt" ;;
  *) fail "the real agy worker never answered its launch prompt" ;;
esac
# The reply can render while the turn is still finishing: the busy footer stays
# pinned until the idle composer replaces it, so wait for the settled idle row
# before asserting what the settled pane must not match. The wait itself
# refreshes $screen: the reply-wait loop above can legitimately break on a
# frame that still carries the pinned busy footer, and asserting on that stale
# frame would fail every run whose reply lands mid-turn.
idle_settled=
for _ in $(seq 1 120); do
  screen=$(capture)
  case "$screen" in *"? for shortcuts"*) idle_settled=1; break ;; esac
  sleep 0.5
done
[ -n "$idle_settled" ] || fail "the agy composer never settled to its idle footer after the reply"
# Scope to the visible tail the same way the owners do: mid-turn busy rows stay
# in scrollback after the turn settles and must not count as still busy.
printf '%s' "$screen" | grep -v '^[[:space:]]*$' | tail -12 | fm_busy_lines_match agy \
  && fail "harness=agy matched its own idle footer as busy" || true
printf '%s' "$screen" | fm_busy_agy_tail_busy \
  && fail "the settled agy footer still matches the busy signature" || true

# The dialog can outlive the turn it gated, so a still-rendered dialog must be
# dismissed before steering anything: typed text would land in it instead of
# the composer.
if case "$(capture)" in *"Do you trust the contents of this project?"*) true ;; *) false ;; esac; then
  "$REAL_TMUX" -L "$SOCKET" send-keys -t "$TARGET" Enter \
    || fail "could not dismiss the residual agy trust dialog"
  idle=
  for _ in $(seq 1 120); do
    case "$(capture)" in *"? for shortcuts"*) idle=1; break ;; esac
    sleep 0.5
  done
  [ -n "$idle" ] || fail "the agy composer never went idle after the trust answer"
fi

[ "$(fm_composer_classify_agy_exit_screen "$(visible_capture)")" = empty ] \
  || fail "the idle agy viewport must prove an empty composer for exit"
pass "the idle agy viewport proves an empty composer for exit"

draft='Auto mode: edits & safe commands auto-approved (shift+tab to cycle)'
"$REAL_TMUX" -L "$SOCKET" send-keys -t "$TARGET" -l "$draft" \
  || fail "could not type a draft matching the agy idle hint"
for _ in $(seq 1 60); do
  screen=$(visible_capture)
  case "$screen" in *"$draft"*) [[ "$screen" != *'? for shortcuts'* ]] && break ;; esac
  sleep 0.1
done
[[ "$screen" == *"$draft"* && "$screen" != *'? for shortcuts'* ]] \
  || fail "the draft never rendered with the idle shortcuts cell removed"
[ "$(fm_composer_classify_agy_exit_screen "$screen")" != empty ] \
  || fail "a real draft matching the agy idle hint must refuse exit"
pass "typing the exact agy idle hint does not prove an empty composer"
"$REAL_TMUX" -L "$SOCKET" send-keys -t "$TARGET" C-u \
  || fail "could not clear the isolated test draft"
for _ in $(seq 1 60); do
  screen=$(visible_capture)
  [ "$(fm_composer_classify_agy_exit_screen "$screen")" = empty ] && break
  sleep 0.1
done
[ "$(fm_composer_classify_agy_exit_screen "$screen")" = empty ] \
  || fail "the isolated test draft did not clear"

# Interrupt a genuinely long turn: poll until busy is observed, then send
# exactly one Escape and wait only for the Interrupted row it prints; a busy
# footer that merely disappears is not cancellation and no further Escape is
# sent, so a turn that survives one Escape fails this guard.
"$REAL_TMUX" -L "$SOCKET" send-keys -t "$TARGET" -l \
  "Write a 1500-word essay on the history of glass" \
  || fail "could not type the long agy prompt"
"$REAL_TMUX" -L "$SOCKET" send-keys -t "$TARGET" Enter \
  || fail "could not submit the long agy prompt"
for _ in $(seq 1 100); do
  screen=$(visible_capture)
  printf '%s' "$screen" | fm_busy_agy_tail_busy && break
  sleep 0.5
done
printf '%s' "$screen" | fm_busy_agy_tail_busy \
  || fail "the long agy turn never showed its busy footer"
[ "$(fm_composer_classify_agy_exit_screen "$screen")" != empty ] \
  || fail "the busy agy viewport must refuse exit"
"$REAL_TMUX" -L "$SOCKET" send-keys -t "$TARGET" Escape \
  || fail "could not send Escape to the real agy turn"
cancelled=
for _ in $(seq 1 120); do
  screen=$(capture)
  case "$screen" in *Interrupted*) cancelled=1; break ;; esac
  sleep 0.5
done
[ -n "$cancelled" ] || fail "a single Escape never cancelled the real agy turn"
pass "a single Escape cancels the real agy turn"

fm_home="$LAB/firstmate"
mkdir -p "$fm_home/state"
cat > "$fm_home/state/agy.meta" <<EOF
backend=tmux
window=$TARGET
endpoint_task_id=agy
project=$WORKSPACE
worktree=$WORKSPACE
harness=agy
kind=scout
EOF
socket_path=$("$REAL_TMUX" -L "$SOCKET" display-message -p '#{socket_path}') \
  || fail "could not resolve the isolated tmux socket"
out=$(TMUX="$socket_path,0,0" FM_HOME="$fm_home" FM_STATE_OVERRIDE="$fm_home/state" \
  "$ROOT/bin/fm-control.sh" agy exit 2>&1) || fail "fm-control exit refused: $out"
case "$out" in
  'stopped agy harness=agy '*) pass "fm-control exit stops the real agy process" ;;
  *) fail "fm-control exit did not stop the real agy process: $out" ;;
esac

cleanup
trap - EXIT
