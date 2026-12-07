#!/usr/bin/env bash
# Behavior tests for the verified Antigravity CLI crewmate/scout adapter.
#
# The facts pinned here are the ones an agy release could silently change and
# the ones a wrong guess would make dangerous:
#   1. agy publishes no harness-identity marker of its own (a live 1.2.0 TUI
#      carries no AGY_* variable; AGENT=1 there is inherited launcher state),
#      so detection is ancestry alone on the anchored process names `agy` and
#      `antigravity`.
#   2. The anchored match must never claim unrelated commands containing the
#      fragment, and a structural agy ancestor now outranks a retained or
#      inherited CLAUDECODE - tests/fm-harness-precedence.test.sh owns the
#      general boundary.
#   3. The launch carries the brief via --prompt-interactive with --model and
#      --effort, always in sandboxed auto mode (`--mode auto --settings
#      <per-task settings>`, never --dangerously-skip-permissions), inside an
#      outer bubblewrap that the spawn probes first and that makes only the
#      task's private clone, status file, inbox, data folder, a private /tmp,
#      and agy's own folders writable; a bwrap that fails its probe, or a raw
#      launch command, refuses before anything is created. A requested model a
#      reachable `agy models` omits refuses loudly instead of wedging a pane,
#      while a hung or unreachable listing is cut off and never blocks.
#   4. The workspace is a private clone under state/agy-clones/<id> with its
#      own .git, no remote, and no alternates. A fresh clone would park agy on
#      its folder-trust dialog, so the spawn pre-registers it in agy's own
#      trustedWorkspaces store through bin/fm-agy-trust.sh (scope-refused for
#      anything but this task's clone) and the post-launch gate is the
#      backstop: it answers a dialog that renders anyway exactly once, never
#      counts a busy turn as ready on an unregistered path until the dialog
#      has been answered (the Herdr native-busy-before-dialog race), requires
#      proof of auto mode (the footer's mode segment or the startup banner,
#      either alone), fails on agy's auto-mode fallback warning, and fails the
#      spawn with endpoint cleanup when the brief cannot be confirmed to run
#      in the clone.
#   5. agy is a crewmate/scout adapter only: a secondmate launch is refused,
#      and nothing is armed as busy wiring because no writer could clear it.
#   6. The busy signature is the pinned `esc to cancel` status row alone; the
#      free-floating `Generating...` word must never read busy on its own.
#   7. Herdr's registry already tracks agy, and exit detection proves the
#      agent at process level before trusting any registration (the shared
#      post-#4115 contract in bin/backends/herdr.sh): a registered status plus
#      a process view naming agy or antigravity is live and refuses replacement, a registered
#      status over a proven shell-only pane is the explicit stale-agent state,
#      and nothing short of that shared proof flips an agy pane to agent-free.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# bin/fm-harness.sh checks verified ENV markers before ancestry. A suite run
# from inside another harness inherits those markers, which outrank the fake
# ancestry the detection cases set up. Drop the ambient markers so the asserted
# verdict does not depend on which harness launched the suite.
unset CLAUDECODE PI_CODING_AGENT FM_PI_HARNESS GROK_AGENT CURSOR_AGENT CURSOR_INVOKED_AS \
  ATLASSIAN_AGENT_TYPE ROVODEV_CLI GEMINI_CLI AGENT FM_OMP_HARNESS

# shellcheck source=/dev/null
. "$ROOT/bin/fm-control-lib.sh"
# shellcheck source=/dev/null
. "$ROOT/bin/fm-busy-lib.sh"
# shellcheck source=/dev/null
. "$ROOT/bin/fm-composer-lib.sh"

HARNESS="$ROOT/bin/fm-harness.sh"
SPAWN="$ROOT/bin/fm-spawn.sh"
TRUST="$ROOT/bin/fm-agy-trust.sh"
TMP_ROOT=$(fm_test_tmproot fm-agy-harness)

# The store is agy's own persisted settings JSON, so trust is asserted against
# the parsed trustedWorkspaces array and preservation against parsed values.
agy_trusted_paths() {  # <store>
  node -e 'const fs=require("node:fs");const j=fs.existsSync(process.argv[1])?JSON.parse(fs.readFileSync(process.argv[1],"utf8")):{};for(const p of (j.trustedWorkspaces||[]))console.log(p);' "$1"
}

agy_store_value() {  # <store> <key>
  node -e 'const j=JSON.parse(require("node:fs").readFileSync(process.argv[1],"utf8"));console.log(JSON.stringify(j[process.argv[2]]));' "$1" "$2"
}

assert_agy_trusted() {  # <store> <path> <msg>
  agy_trusted_paths "$1" | grep -Fqx "$2" || fail "$3"
}

assert_agy_not_trusted() {  # <store> <path> <msg>
  agy_trusted_paths "$1" | grep -Fqx "$2" && fail "$3"
  return 0
}

test_agy_ancestry_detects_the_native_command_name() {
  local fakebin out
  fakebin=$(fm_fakebin "$TMP_ROOT/anc-native")
  cat > "$fakebin/ps" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *"comm="*) printf '%s\n' '/usr/local/bin/agy'; exit 0 ;;
  *"args="*) printf '%s\n' 'agy --prompt-interactive hello'; exit 0 ;;
esac
exit 1
SH
  chmod +x "$fakebin/ps"
  out=$(PATH="$fakebin:$PATH" "$HARNESS")
  [ "$out" = agy ] \
    || fail "a natively-named agy command must be detected by ancestry, got '$out'"
  pass "fm-harness.sh: ancestry detects a natively-named agy command"
}

test_agy_ancestry_detects_the_antigravity_command_name() {
  local fakebin out
  fakebin=$(fm_fakebin "$TMP_ROOT/anc-antigravity")
  cat > "$fakebin/ps" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *"comm="*) printf '%s\n' '/opt/homebrew/Caskroom/antigravity-cli/1.5.20/antigravity'; exit 0 ;;
  *"args="*) printf '%s\n' 'antigravity --prompt-interactive hello'; exit 0 ;;
esac
exit 1
SH
  chmod +x "$fakebin/ps"
  out=$(PATH="$fakebin:$PATH" "$HARNESS")
  [ "$out" = agy ] \
    || fail "a natively-named antigravity command must be detected as agy, got '$out'"
  pass "fm-harness.sh: ancestry detects the antigravity command name"
}

test_agy_ancestry_rejects_unrelated_mentions() {
  local fakebin out
  fakebin=$(fm_fakebin "$TMP_ROOT/anc-negatives")
  cat > "$fakebin/ps" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *"comm="*) printf '%s\n' "${FAKE_PS_COMM:?}"; exit 0 ;;
  *"args="*) printf '%s\n' "${FAKE_PS_ARGS:?}"; exit 0 ;;
esac
exit 1
SH
  chmod +x "$fakebin/ps"

  out=$(FAKE_PS_COMM=magyk FAKE_PS_ARGS='magyk --serve' \
    PATH="$fakebin:$PATH" "$HARNESS")
  [ "$out" != agy ] \
    || fail "an unrelated magyk command must not detect agy, got '$out'"

  out=$(FAKE_PS_COMM=bash FAKE_PS_ARGS='bash -c "echo agy --help"' \
    PATH="$fakebin:$PATH" "$HARNESS")
  [ "$out" != agy ] \
    || fail "a later shell argument naming agy must not detect agy, got '$out'"
  pass "fm-harness.sh: ancestry rejects unrelated agy mentions"
}

test_agy_claims_no_inherited_launcher_marker() {
  local fakebin out
  # AGENT=1 was observed on a live agy TUI as inherited launcher state, so it
  # must never promote to an agy identity the way GEMINI_CLI does for gemini.
  out=$(AGENT=1 "$HARNESS")
  [ "$out" != agy ] \
    || fail "an inherited AGENT=1 must never claim the agy identity, got '$out'"
  # Drive the hazard the other way: agy does not clear an inherited CLAUDECODE,
  # so a structural agy ancestor must still outrank the retained marker rather
  # than being renamed away from it. Pin both halves so neither can rot
  # silently.
  fakebin=$(fm_fakebin "$TMP_ROOT/anc-claude")
  cat > "$fakebin/ps" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *"comm="*) printf '%s\n' agy; exit 0 ;;
  *"args="*) printf '%s\n' 'agy --prompt-interactive hi'; exit 0 ;;
esac
exit 1
SH
  chmod +x "$fakebin/ps"
  out=$(CLAUDECODE=1 PATH="$fakebin:$PATH" "$HARNESS")
  [ "$out" = agy ] \
    || fail "a structural agy ancestor must outrank an inherited CLAUDECODE, got '$out'"
  pass "fm-harness.sh: no inherited launcher marker claims the agy identity"
}

test_agy_control_mechanics_are_the_verified_ones() {
  fm_control_harness_supported agy || fail "agy must be a supported control harness"
  [ "$(fm_control_harness_family agy)" = agy ] || fail "agy must map to its own family"
  fm_control_harness_supports_kind agy scout || fail "agy must run scouts"
  fm_control_harness_supports_kind agy ship || fail "agy must run ships"
  fm_control_harness_supports_kind agy secondmate || fail "agy must run secondmates"
  [ "$(fm_control_interrupt_key agy)" = Escape ] || fail "agy must interrupt on Escape"
  [ "$(fm_control_interrupt_repeat agy)" = 1 ] || fail "agy must interrupt on a single press"
  [ -z "$(fm_control_interrupt_clear_key agy)" ] || fail "agy must need no clear key"
  [ "$(fm_control_interrupt_ack_source agy)" = none ] || fail "agy must have no ack source"
  [ "$(fm_control_exit_command agy)" = /quit ] || fail "agy must exit on /quit"
  pass "fm-control-lib: agy mechanics are Escape once, no clear key, and /quit"
}

test_agy_busy_tail_needs_the_pinned_status_row() {
  printf 'working\nesc to cancel\n' | fm_busy_agy_tail_busy \
    || fail "the esc-to-cancel status row must read busy"
  printf 'working\n  Generating...\n' | fm_busy_agy_tail_busy \
    && fail "the free-floating Generating word alone must not read busy" || true
  printf 'Generating report...\ndone\n? for shortcuts\n>\n' | fm_busy_agy_tail_busy \
    && fail "echoed worker output naming Generating must not read busy" || true
  printf 'idle\n? for shortcuts\n>\n' | fm_busy_agy_tail_busy \
    && fail "an idle footer must not read busy" || true
  printf 'Generating report...\ndone\n? for shortcuts\n>\n' | fm_busy_lines_match agy \
    && fail "the delivery guard must not acknowledge on echoed Generating output" || true
  FM_BUSY_AGY_REGEX='idle' bash -c '. "$0/bin/fm-busy-lib.sh"; printf "idle\n" | fm_busy_agy_tail_busy' "$ROOT" \
    && fail "an environment override must not change the agy busy signature" || true
  pass "fm-busy-lib: only the pinned esc-to-cancel row carries the agy busy verdict"
}

test_agy_busy_signatures_are_harness_scoped() {
  printf 'esc to cancel\n' | fm_busy_lines_match agy \
    || fail "harness=agy must match its own esc token"
  printf 'esc to cancel\n' | fm_busy_lines_match grok \
    && fail "harness=grok must never borrow agy's esc token" || true
  printf 'Ctrl+c:cancel\n' | fm_busy_lines_match agy \
    && fail "harness=agy must never borrow grok's token" || true
  printf 'esc to cancel\n' | fm_busy_lines_match kimi \
    && fail "harness=kimi must never borrow agy's token" || true
  printf 'esc to cancel\n' | fm_busy_lines_match spaceship \
    && fail "an unverified harness must match nothing" || true
  pass "fm-composer-lib: agy delivery signatures never cross harnesses"
}

test_agy_classify_reports_unknown_when_the_marker_scrolls_out() {
  local statedir busy idle
  statedir="$TMP_ROOT/classify"; mkdir -p "$statedir"
  busy=$(fm_busy_classify tmux fake:win agy agy-case-1 "$statedir" 'turn running
esc to cancel                                                           Gemini 3.8 Flash · low')
  [ "$busy" = "busy agy-regex" ] || fail "a busy tail must classify busy agy-regex, got '$busy'"
  idle=$(fm_busy_classify tmux fake:win agy agy-case-2 "$statedir" 'reply landed
? for shortcuts                                                         Gemini 3.8 Flash · low')
  [ "$idle" = "unknown agy-regex" ] || fail "a scrolled-out marker must classify unknown, got '$idle'"
  pass "fm-busy-lib: agy classifies busy on its marker and unknown without it"
}

test_agy_tmux_names_the_native_binary_an_agent() {
  local got
  # shellcheck source=/dev/null
  . "$ROOT/bin/fm-backend.sh"
  fm_backend_source tmux || fail "fm_backend_source tmux failed"
  got=$(fm_agent_process_classify_name agy)
  [ "$got" = agent ] || fail "tmux liveness must read the agy binary as an agent, got '$got'"
  got=$(fm_agent_process_classify_name antigravity)
  [ "$got" = agent ] || fail "tmux liveness must read the antigravity binary as an agent, got '$got'"
  fm_harness_process_matches antigravity '' \
    || fail "session-lock liveness must accept the antigravity binary"
  ! fm_harness_process_matches antigravity-helper '' \
    || fail "session-lock liveness must reject antigravity fragments"
  got=$(fm_agent_process_classify_name magyk)
  [ "$got" = other ] || fail "tmux liveness must not read magyk as an agent, got '$got'"
  got=$(fm_agent_process_classify_name bash)
  [ "$got" = shell ] || fail "tmux liveness must still read bash as a shell, got '$got'"
  pass "bin/fm-agent-process-lib.sh: agy is an agent, fragments are not"
}

# Canned `pane process-info` bodies for the herdr fixtures. The shared
# exit-detection contract proves a registered agent at process level before
# trusting it (bin/backends/herdr.sh fm_backend_herdr_pane_process_state), so
# every registered-status fixture pairs its `agent get` body with a process
# view. The agy-shaped body names the foreground process exactly `agy`, which
# is the same identity surface the tmux liveness probe and the ancestry
# detector use - no real agy process is needed because the foreground branch
# answers before the descendant walk touches the process table.
agy_herdr_process_info_body() {  # <shell-pid> <foreground-name> -> JSON
  printf '%s\n' "{\"result\":{\"type\":\"pane_process_info\",\"process_info\":{\"pane_id\":\"w9:p1\",\"shell_pid\":$1,\"foreground_processes\":[{\"pid\":$(( $1 + 1 )),\"name\":\"$2\",\"argv\":[\"$2\",\"--prompt-interactive\"],\"argv0\":\"$2\",\"cmdline\":\"$2 --prompt-interactive\"}]}}}"
}

agy_herdr_agent_state() {  # <fixture-dir> -> verdict; logs every CLI call
  local dir=$1
  : > "$dir/calls.log"
  AGY_FIX_RESP="$dir/agent-get.json" AGY_FIX_PROC="$dir/process-info.json" \
    AGY_FIX_LOG="$dir/calls.log" bash -c '
    . "$0/bin/backends/herdr.sh"
    fm_backend_herdr_pane_presence_state() { printf "present"; }
    fm_backend_herdr_cli() {
      printf "%s\n" "$*" >> "$AGY_FIX_LOG"
      case "$*" in
        *"agent get"*) cat "$AGY_FIX_RESP" ;;
        *"pane process-info"*) cat "$AGY_FIX_PROC" ;;
        *) exit 0 ;;
      esac
    }
    fm_backend_herdr_pane_agent_state testsession w9:p1' "$ROOT" 2>&1
}

test_herdr_done_with_live_registry_stays_live() {
  local dir out
  dir="$TMP_ROOT/herdr-done"; mkdir -p "$dir"
  printf '%s\n' '{"result":{"agent":{"agent":"agy","agent_status":"done","pane_id":"w9:p1"}}}' > "$dir/agent-get.json"
  agy_herdr_process_info_body 424242 agy > "$dir/process-info.json"
  out=$(agy_herdr_agent_state "$dir")
  [ "$out" = live ] || fail "a registered done status with an agy process view must stay live, got '$out'"
  grep -q "process-info" "$dir/calls.log" \
    || fail "the shared contract proves a registered agent at process level; the verdict trusted the registration alone"
  out=$(AGY_FIX_RESP="$dir/agent-get.json" AGY_FIX_PROC="$dir/process-info.json" AGY_FIX_LOG="$dir/calls.log" bash -c '
    . "$0/bin/backends/herdr.sh"
    fm_backend_herdr_pane_presence_state() { printf "present"; }
    fm_backend_herdr_cli() {
      case "$*" in
        *"agent get"*) cat "$AGY_FIX_RESP" ;;
        *"pane process-info"*) cat "$AGY_FIX_PROC" ;;
        *) exit 0 ;;
      esac
    }
    fm_backend_herdr_tab_is_husk testsession w9:p1 && printf husk || printf refused' "$ROOT" 2>&1)
  [ "$out" = refused ] || fail "a live pane must refuse husk replacement, got '$out'"
  pass "herdr exit detection: done with a live registry and an agy process view stays live and refuses replacement"
}

test_herdr_registered_status_over_a_shell_only_pane_is_stale_not_live() {
  local dir out shell_pid
  dir="$TMP_ROOT/herdr-stale"; mkdir -p "$dir"
  # The descendant walk reads the REAL process table, so the canned pane shell
  # must be a process this test owns and can prove alive: a short-lived sleep.
  sleep 30 & shell_pid=$!
  printf '%s\n' '{"result":{"agent":{"agent":"agy","agent_status":"done","pane_id":"w9:p1"}}}' > "$dir/agent-get.json"
  agy_herdr_process_info_body "$shell_pid" bash > "$dir/process-info.json"
  out=$(agy_herdr_agent_state "$dir")
  kill "$shell_pid" 2>/dev/null || true
  [ "$out" = stale-agent ] || fail "a registered status over a proven shell-only pane must read stale-agent, got '$out'"
  out=$(AGY_FIX_RESP="$dir/agent-get.json" AGY_FIX_PROC="$dir/process-info.json" AGY_FIX_LOG="$dir/calls.log" bash -c '
    . "$0/bin/backends/herdr.sh"
    fm_backend_herdr_pane_presence_state() { printf "present"; }
    fm_backend_herdr_cli() {
      case "$*" in
        *"agent get"*) cat "$AGY_FIX_RESP" ;;
        *"pane process-info"*) cat "$AGY_FIX_PROC" ;;
        *) exit 0 ;;
      esac
    }
    fm_backend_herdr_tab_is_husk testsession w9:p1 && printf husk || printf refused' "$ROOT" 2>&1)
  [ "$out" = refused ] || fail "a stale registration must still refuse husk replacement, got '$out'"
  pass "herdr exit detection: a registered status over a shell-only pane is stale-agent and still refuses closing"
}

test_herdr_shell_first_with_live_registry_stays_live() {
  local dir out
  dir="$TMP_ROOT/herdr-idle"; mkdir -p "$dir"
  printf '%s\n' '{"result":{"agent":{"agent":"agy","agent_status":"idle","pane_id":"w9:p1"}}}' > "$dir/agent-get.json"
  # The pane shell is present in the process view too (shell_pid), but the
  # foreground names agy: the verified harness identity outranks shell-first
  # ranking, and the shared contract's process proof is satisfied.
  agy_herdr_process_info_body 424242 agy > "$dir/process-info.json"
  out=$(agy_herdr_agent_state "$dir")
  [ "$out" = live ] || fail "a registered idle status with an agy foreground must stay live, got '$out'"
  grep -q "process-info" "$dir/calls.log" \
    || fail "the shared contract proves a registered agent at process level; the verdict trusted the registration alone"
  pass "herdr exit detection: a registered pane with an agy foreground stays live however its shell ranks"
}

test_herdr_lone_unregistered_pane_is_agent_free() {
  local dir out
  dir="$TMP_ROOT/herdr-gone"; mkdir -p "$dir"
  printf '%s\n' '{"error":{"code":"agent_not_found","message":"agent target w9:p1 not found"}}' > "$dir/agent-get.json"
  out=$(agy_herdr_agent_state "$dir")
  [ "$out" = no-agent ] || fail "an unregistered pane must read no-agent, got '$out'"
  out=$(AGY_FIX_RESP="$dir/agent-get.json" AGY_FIX_LOG="$dir/calls.log" bash -c '
    . "$0/bin/backends/herdr.sh"
    fm_backend_herdr_pane_presence_state() { printf "present"; }
    fm_backend_herdr_cli() {
      case "$*" in *"agent get"*) cat "$AGY_FIX_RESP" ;; *) exit 0 ;; esac
    }
    fm_backend_herdr_tab_is_husk testsession w9:p1 && printf husk || printf refused' "$ROOT" 2>&1)
  [ "$out" = husk ] || fail "an agent-free pane must allow husk replacement, got '$out'"
  pass "herdr exit detection: only a positively unregistered pane is agent-free"
}

test_herdr_malformed_and_failed_reads_stay_unknown() {
  local dir out
  dir="$TMP_ROOT/herdr-malformed"; mkdir -p "$dir"
  printf '%s\n' '{not json at all' > "$dir/agent-get.json"
  out=$(agy_herdr_agent_state "$dir")
  [ "$out" = unknown ] || fail "a malformed registry response must read unknown, got '$out'"
  dir="$TMP_ROOT/herdr-failed"; mkdir -p "$dir"
  printf '%s\n' '{"result":{}}' > "$dir/agent-get.json"
  export AGY_FIX_FAIL=1
  out=$(AGY_FIX_RESP="$dir/agent-get.json" AGY_FIX_LOG="$dir/calls.log" bash -c '
    . "$0/bin/backends/herdr.sh"
    fm_backend_herdr_pane_presence_state() { printf "present"; }
    fm_backend_herdr_cli() {
      printf "%s\n" "$*" >> "$AGY_FIX_LOG"
      case "$*" in *"agent get"*) [ "${AGY_FIX_FAIL:-0}" = 1 ] && exit 3; cat "$AGY_FIX_RESP" ;; *) exit 0 ;; esac
    }
    fm_backend_herdr_pane_agent_state testsession w9:p1' "$ROOT" 2>&1)
  unset AGY_FIX_FAIL
  [ "$out" = unknown ] || fail "a failed registry query must read unknown, got '$out'"
  pass "herdr exit detection: malformed and failed reads stay unknown"
}

# The spawn drives the real bin/fm-agy-trust.sh and the fake tmux's trust
# lookup under this base PATH, and both read agy's settings store with node,
# which runners do not keep in the system bin dirs. Carry the directory the
# invoking environment resolves node from, the fm-kimi-harness shape.
NODE_BIN=$(command -v node) || fail "test needs node"
NODE_BIN_DIR=$(dirname "$NODE_BIN")
BASE_PATH=${FM_TEST_BASE_PATH:-$NODE_BIN_DIR:/usr/bin:/bin:/usr/sbin:/sbin}

make_agy_trust_case() {  # <name> -> "<case>|<proj>|<clone>|<home>|<state>|<id>"
  local name=$1 case_dir proj wt home state id clone
  case_dir="$TMP_ROOT/trust-$name"
  proj="$case_dir/project"
  wt="$case_dir/wt"
  home="$case_dir/home"
  state="$case_dir/state"
  id="trust-$name"
  clone="$state/agy-clones/$id"
  mkdir -p "$home" "$clone"
  fm_git_worktree "$proj" "$wt" "wt-trust-$name"
  git init --quiet "$clone"
  printf '%s|%s|%s|%s|%s|%s\n' "$case_dir" "$proj" "$clone" "$home" "$state" "$id"
}

read_agy_trust_case() {
  IFS='|' read -r CASE_DIR PROJ_DIR CLONE_DIR HOME_DIR STATE_DIR TASK_ID <<EOF
$1
EOF
}

run_agy_trust() {  # <home> <clone> <state> <id>
  HOME="$1" PATH="$BASE_PATH" "$TRUST" "$2" "$3" "$4" 2>&1
}

test_agy_trust_registers_the_logical_and_resolved_clone_paths() {
  local rec store out link
  rec=$(make_agy_trust_case fresh)
  read_agy_trust_case "$rec"
  store="$HOME_DIR/.gemini/antigravity-cli/settings.json"
  mkdir -p "$(dirname "$store")"
  printf '%s\n' '{"model":"Gemini 3.8 Flash (High)","allowNonWorkspaceAccess":true,"trustedWorkspaces":["/home/someone/elsewhere"]}' > "$store"
  link="$CASE_DIR/clone-link"
  ln -s "$CLONE_DIR" "$link"
  out=$(run_agy_trust "$HOME_DIR" "$link" "$STATE_DIR" "$TASK_ID") || fail "a fresh agy clone must be trusted: $out"
  assert_agy_trusted "$store" "$link" "the logical (symlinked) pane path agy compares against was not registered"
  assert_agy_trusted "$store" "$CLONE_DIR" "the resolved clone path was not registered alongside the logical one"
  assert_agy_trusted "$store" "/home/someone/elsewhere" "registration dropped an existing trustedWorkspaces entry"
  [ "$(agy_store_value "$store" model)" = '"Gemini 3.8 Flash (High)"' ] \
    || fail "registration did not preserve an unrelated store key"
  [ "$(agy_store_value "$store" allowNonWorkspaceAccess)" = true ] \
    || fail "registration did not preserve an unrelated boolean key"
  out=$(run_agy_trust "$HOME_DIR" "$link" "$STATE_DIR" "$TASK_ID") || fail "repeat registration must succeed: $out"
  [ "$(agy_trusted_paths "$store" | grep -Fcx "$CLONE_DIR")" -eq 1 ] \
    || fail "repeat registration duplicated the clone entry"
  pass "fm-agy-trust.sh: registers the logical and resolved clone paths and preserves the store"
}

test_agy_trust_creates_a_missing_store() {
  local rec store out
  rec=$(make_agy_trust_case nostore)
  read_agy_trust_case "$rec"
  store="$HOME_DIR/.gemini/antigravity-cli/settings.json"
  out=$(run_agy_trust "$HOME_DIR" "$CLONE_DIR" "$STATE_DIR" "$TASK_ID") || fail "a missing store must be created: $out"
  [ -f "$store" ] || fail "no settings store was created at $store"
  assert_agy_trusted "$store" "$CLONE_DIR" "the clone was not registered in the created store"
  pass "fm-agy-trust.sh: creates agy's settings store when none exists"
}

test_agy_trust_refuses_out_of_scope_paths() {
  local rec store out rc plain before after other real
  rec=$(make_agy_trust_case scope)
  read_agy_trust_case "$rec"
  store="$HOME_DIR/.gemini/antigravity-cli/settings.json"
  mkdir -p "$(dirname "$store")"
  printf '%s\n' '{"trustedWorkspaces":[]}' > "$store"
  for other in "$PROJ_DIR" "$CASE_DIR/wt" "$HOME_DIR" "$CLONE_DIR/.git"; do
    rc=0; out=$(run_agy_trust "$HOME_DIR" "$other" "$STATE_DIR" "$TASK_ID") || rc=$?
    [ "$rc" -ne 0 ] || fail "'$other' is not the task's agy clone and must be refused"
    assert_contains "$out" "refusing to pre-register agy trust" "the refusal of '$other' lacked its reason"
    assert_agy_not_trusted "$store" "$other" "a refused path '$other' was still registered"
  done
  rc=0; out=$(run_agy_trust "$HOME_DIR" "$CLONE_DIR" "$STATE_DIR" other-task) || rc=$?
  [ "$rc" -ne 0 ] || fail "another task's id must not register this task's clone"
  plain="$STATE_DIR/agy-clones/plain"; mkdir -p "$plain"
  rc=0; out=$(run_agy_trust "$HOME_DIR" "$plain" "$STATE_DIR" plain) || rc=$?
  [ "$rc" -ne 0 ] || fail "a clone directory with no .git must be refused"
  assert_agy_not_trusted "$store" "$plain" "a refused plain directory was still registered"
  real="$CASE_DIR/elsewhere-clone"
  git init --quiet "$real"
  ln -s "$real" "$STATE_DIR/agy-clones/linked"
  rc=0; out=$(run_agy_trust "$HOME_DIR" "$STATE_DIR/agy-clones/linked" "$STATE_DIR" linked) || rc=$?
  [ "$rc" -ne 0 ] || fail "a symlinked clone slot must be refused"
  assert_agy_not_trusted "$store" "$real" "a symlink target outside the clone root was registered"
  printf '%s\n' '{not json' > "$store"
  before=$(cat "$store")
  rc=0; out=$(run_agy_trust "$HOME_DIR" "$CLONE_DIR" "$STATE_DIR" "$TASK_ID") || rc=$?
  [ "$rc" -ne 0 ] || fail "an unparseable store must be refused"
  after=$(cat "$store")
  [ "$before" = "$after" ] || fail "an unparseable store was rewritten"
  rm -f "$store"
  printf '%s\n' '{"trustedWorkspaces":[]}' > "$CASE_DIR/decoy.json"
  ln -s "$CASE_DIR/decoy.json" "$store"
  rc=0; out=$(run_agy_trust "$HOME_DIR" "$CLONE_DIR" "$STATE_DIR" "$TASK_ID") || rc=$?
  [ "$rc" -ne 0 ] || fail "a symlinked agy store must be refused"
  assert_contains "$out" "is a symlink" "the symlinked-store refusal lacked its reason"
  assert_agy_not_trusted "$CASE_DIR/decoy.json" "$CLONE_DIR" "a symlinked store redirected the write"
  pass "fm-agy-trust.sh: refuses every path but the task's own clone and never writes a broken or linked store"
}

# The fake tmux renders an agy-shaped screen that advances through
# launched -> (trust dialog ->) busy as the real spawn drives it, so the launch
# command, the pre-registration, the single Enter that answers a dialog, and
# the readiness gate are exercised through their real code paths. Whether the
# dialog renders is decided the way agy decides it: the pane path is looked up
# in the trustedWorkspaces array of the store the spawn just wrote.
# FM_FAKE_AGY_IGNORE_TRUST=1 models a vendor that stopped honouring the store;
# FM_FAKE_AGY_ASSUME_TRUSTED=1 models a pane that never shows the dialog even
# though firstmate could not register the path (a busy verdict with no proof
# of where the turn runs);
# FM_FAKE_AGY_RACE=1 models Herdr's native busy verdict rendering one capture
# before the dialog paints; FM_FAKE_AGY_ANSWER=stuck models a dialog whose
# answer never turns into a busy turn.
# FM_FAKE_AGY_AUTO picks the auto-mode proof the busy screen shows: footer (the
# default: the footer's `auto · ` mode segment), banner (the startup banner
# only), none (neither), or fallback (agy's warning that auto mode is not
# available, wrapped across two lines the way a narrow pane wraps it).
# The fake bwrap stands in for a userns-capable bubblewrap: the spawn only
# probes it (FM_FAKE_BWRAP_RC sets the probe's exit) and sends the wrapped
# launch command as text, which the fake tmux records.
make_agy_fakebin() {
  local dir=$1 fakebin
  fakebin=$(fm_fakebin "$dir")
  cat > "$fakebin/tmux" <<'SH'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "$FM_FAKE_TMUX_CALL_LOG"
state=$(cat "$FM_FAKE_AGY_STATE" 2>/dev/null || true)
fake_footer() {
  case "${FM_FAKE_AGY_AUTO:-footer}" in
    footer) printf 'esc to cancel                         auto · Gemini 3.8 Flash · low\n' ;;
    *) printf 'esc to cancel                                Gemini 3.8 Flash · low\n' ;;
  esac
}
fake_screen() {
  case "$state" in
    dialog)
      printf 'Accessing workspace:\n\n%s\n\nDo you trust the contents of this project?\n\nAntigravity CLI requires permission to read, edit, and execute files here.\n\n> Yes, I trust this folder\n  No, exit\n' "$FM_FAKE_PANE_PATH"
      ;;
    busy)
      case "${FM_FAKE_AGY_AUTO:-footer}" in
        banner) printf 'Auto mode: edits & safe commands auto-approved\n' ;;
        fallback) printf 'Warning: --mode auto is not available because the\nterminal sandbox is not available on this host\n' ;;
      esac
      printf 'Generating...\n└ Tip: press f to see the full diff.\n\n'
      fake_footer
      ;;
    racing)
      fake_footer
      printf 'dialog\n' > "$FM_FAKE_AGY_STATE"
      ;;
    *)
      printf 'shell starting\n$ \n'
      ;;
  esac
}
fake_path_trusted() {
  [ "${FM_FAKE_AGY_ASSUME_TRUSTED:-0}" = 1 ] && return 0
  [ "${FM_FAKE_AGY_IGNORE_TRUST:-0}" = 1 ] && return 1
  node -e 'const fs=require("node:fs");let j={};try{j=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));}catch(e){process.exit(1);}process.exit(Array.isArray(j.trustedWorkspaces)&&j.trustedWorkspaces.includes(process.argv[2])?0:1);' \
    "$FM_FAKE_AGY_SETTINGS" "$FM_FAKE_PANE_PATH"
}
case "$*" in
  *"#{pane_current_path}"*) printf '%s\n' "$FM_FAKE_PANE_PATH"; exit 0 ;;
  *"#{cursor_y}"*) printf '1\n'; exit 0 ;;
esac
case "${1:-}" in
  display-message) printf 'firstmate\n'; exit 0 ;;
  list-windows)
    [ ! -s "$FM_FAKE_AGY_STATE.window" ] || cat "$FM_FAKE_AGY_STATE.window"
    exit 0 ;;
  new-window)
    name=
    previous=
    for arg in "$@"; do
      [ "$previous" = -n ] && name=$arg
      previous=$arg
    done
    printf '%s\n' "$name" > "$FM_FAKE_AGY_STATE.window"
    exit 0 ;;
  has-session|new-session|kill-window) exit 0 ;;
  send-keys)
    literal=
    prev=
    for arg in "$@"; do
      if [ "$prev" = -l ]; then literal=$arg; break; fi
      prev=$arg
    done
    if [ -n "$literal" ]; then
      case "$literal" in
        ". '"*"'") staged=${literal#". '"}; staged=${staged%"'"}; [ ! -f "$staged" ] || literal=$(cat "$staged") ;;
      esac
      case "$literal" in
        *--prompt-interactive*)
          printf '%s\n' "$literal" >> "$FM_FAKE_LAUNCH_LOG"
          printf 'launched\n' > "$FM_FAKE_AGY_STATE"
          ;;
      esac
      exit 0
    fi
    case " $* " in
      *' Enter '*)
        case "$state" in
          launched)
            if fake_path_trusted; then
              printf 'busy\n' > "$FM_FAKE_AGY_STATE"
            elif [ "${FM_FAKE_AGY_RACE:-0}" = 1 ]; then
              printf 'racing\n' > "$FM_FAKE_AGY_STATE"
            else
              printf 'dialog\n' > "$FM_FAKE_AGY_STATE"
            fi
            ;;
          dialog)
            if [ "${FM_FAKE_AGY_ANSWER:-works}" = works ]; then
              printf 'busy\n' > "$FM_FAKE_AGY_STATE"
            fi
            ;;
        esac
        ;;
    esac
    exit 0
    ;;
  capture-pane) fake_screen; exit 0 ;;
esac
exit 0
SH
  chmod +x "$fakebin/tmux"
  cat > "$fakebin/agy" <<'SH'
#!/usr/bin/env bash
set -u
if [ "${1:-}" = models ]; then
  if [ "${FM_FAKE_AGY_MODELS_FAIL:-0}" = 1 ]; then exit 3; fi
  if [ "${FM_FAKE_AGY_MODELS_HANG:-0}" = 1 ]; then cat > /dev/null; sleep 30; exit 0; fi
  printf 'gemini-3.8-flash-high\tGemini 3.8 Flash (High)\n'
  printf 'gemini-3.8-flash-medium\tGemini 3.8 Flash (Medium)\n'
  printf 'gemini-3.8-flash-low\tGemini 3.8 Flash (Low)\n'
  exit 0
fi
echo "fake agy must never execute" >&2
exit 9
SH
  chmod +x "$fakebin/agy"
  cat > "$dir/bwrap" <<'SH'
#!/usr/bin/env bash
exit "${FM_FAKE_BWRAP_RC:-0}"
SH
  chmod +x "$dir/bwrap"
  fm_fake_exit0 "$fakebin" treehouse gh-axi gh
  printf '%s\n' "$fakebin"
}

make_agy_spawn_case() {
  local name=$1 id=$2 case_dir home proj wt fakebin clone
  case_dir="$TMP_ROOT/$name"
  home="$case_dir/home"
  proj="$case_dir/project"
  wt="$case_dir/wt"
  fakebin=$(make_agy_fakebin "$case_dir/fake")
  mkdir -p "$home/data/$id" "$home/projects" "$home/state" "$home/config"
  cat > "$home/data/$id/brief.md" <<'EOF'
# Task
## Captain's intent
Exercise Antigravity dispatch.

## Firstmate spec
Verify launch and delivery behavior.
EOF
  printf 'agy\n' > "$home/config/crew-harness"
  printf '%s\n' "$case_dir/fake/bwrap" > "$home/config/agy-bwrap"
  mkdir -p "$home/.gemini/antigravity-cli"
  chmod 700 "$home/.gemini/antigravity-cli"
  printf '%s\n' '{"model":"Gemini 3.8 Flash (High)","trustedWorkspaces":["/home/someone/elsewhere"]}' \
    > "$home/.gemini/antigravity-cli/settings.json"
  printf 'fake-token\n' > "$home/.gemini/antigravity-cli/antigravity-oauth-token"
  chmod 600 "$home/.gemini/antigravity-cli/antigravity-oauth-token"
  fm_git_worktree "$proj" "$wt" "wt-$name"
  clone="$home/state/agy-clones/$id"
  touch "$home/state/.last-watcher-beat"
  : > "$case_dir/launch.log"
  : > "$case_dir/tmux-calls.log"
  : > "$case_dir/agy.state"
  printf '%s\n' "$case_dir|$home|$proj|$clone|$fakebin"
}

read_agy_spawn_record() {
  IFS='|' read -r CASE_DIR HOME_DIR PROJ_DIR CLONE_DIR FAKEBIN_DIR <<EOF
$1
EOF
}

run_agy_spawn() {
  local case_dir=$1 home=$2 proj=$3 clone=$4 fakebin=$5 id=$6
  shift 6
  HOME="$home" FM_ROOT_OVERRIDE='' FM_HOME="$home" \
    FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
    FM_PROJECTS_OVERRIDE="$home/projects" FM_CONFIG_OVERRIDE="$home/config" \
    FM_SPAWN_NO_GUARD=1 FM_FAKE_PANE_PATH="$clone" TMUX="fake,1,0" \
    FM_FAKE_LAUNCH_LOG="$case_dir/launch.log" \
    FM_FAKE_TMUX_CALL_LOG="$case_dir/tmux-calls.log" \
    FM_FAKE_AGY_STATE="$case_dir/agy.state" \
    FM_FAKE_AGY_SETTINGS="$home/.gemini/antigravity-cli/settings.json" \
    FM_FAKE_AGY_MODELS_FAIL="${FM_FAKE_AGY_MODELS_FAIL:-0}" \
    FM_FAKE_AGY_MODELS_HANG="${FM_FAKE_AGY_MODELS_HANG:-0}" \
    FM_FAKE_AGY_IGNORE_TRUST="${FM_FAKE_AGY_IGNORE_TRUST:-0}" \
    FM_FAKE_AGY_ASSUME_TRUSTED="${FM_FAKE_AGY_ASSUME_TRUSTED:-0}" \
    FM_FAKE_AGY_RACE="${FM_FAKE_AGY_RACE:-0}" \
    FM_FAKE_AGY_ANSWER="${FM_FAKE_AGY_ANSWER:-works}" \
    FM_FAKE_AGY_AUTO="${FM_FAKE_AGY_AUTO:-footer}" \
    FM_FAKE_BWRAP_RC="${FM_FAKE_BWRAP_RC:-0}" \
    FM_AGY_READY_POLLS=4 FM_AGY_POLL_INTERVAL=0 FM_AGY_MODELS_TIMEOUT=${FM_AGY_MODELS_TIMEOUT:-1} \
    PATH="$fakebin:$BASE_PATH" \
    "$SPAWN" "$id" "$proj" --harness agy --mode no-mistakes --yolo off "$@" 2>&1
}

test_agy_launch_runs_sandboxed_auto_mode_in_a_private_clone() {
  local id rec out rc launch meta settings
  id="agy-launch-z1-$$"
  rec=$(make_agy_spawn_case launch "$id")
  read_agy_spawn_record "$rec"
  out=$(run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id" \
    --model gemini-3.8-flash-low --effort low)
  rc=$?
  expect_code 0 "$rc" "agy spawn with a listed model should succeed: $out"
  launch=$(cat "$CASE_DIR/launch.log")
  assert_contains "$launch" "'$CASE_DIR/fake/bwrap' '--die-with-parent' '--unshare-pid' '--ro-bind' '/' '/'" \
    "agy launch did not run inside the probed outer sandbox with a read-only root"
  assert_contains "$launch" "'--bind' '$CLONE_DIR' '$CLONE_DIR'" "agy launch did not make its private clone writable"
  assert_contains "$launch" "'--bind' '$HOME_DIR/state/$id.status' '$HOME_DIR/state/$id.status'" \
    "agy launch did not make its status file writable"
  assert_contains "$launch" "'--bind' '$HOME_DIR/state/$id.inbox' '$HOME_DIR/state/$id.inbox'" \
    "agy launch did not make its steering inbox writable"
  assert_contains "$launch" "'--bind' '$HOME_DIR/data/$id' '$HOME_DIR/data/$id'" \
    "agy launch did not make its task data folder writable"
  assert_contains "$launch" "'--bind' '/tmp/fm-$id' '/tmp'" "agy launch did not give the sandbox a private /tmp"
  assert_contains "$launch" "'--chdir' '$CLONE_DIR' '--' '$FAKEBIN_DIR/agy'" "agy launch did not start in its private clone"
  assert_not_contains "$launch" "'--bind' '$PROJ_DIR'" "agy launch made the project checkout writable"
  assert_not_contains "$launch" "unshare-net" "agy launch cut the network agy needs to reach its model"
  assert_not_contains "$launch" "agy-caches" "agy launch made a package cache without config/agy-network"
  assert_not_contains "$launch" "BASH_ENV" "agy launch set a shell hook without config/agy-network"
  assert_not_contains "$launch" "--overlay" "agy launch layered a host package cache without config/agy-network"
  assert_grep "or download packages" "$HOME_DIR/data/$id/launch-brief.md" \
    "the agy brief did not say packages cannot be downloaded without config/agy-network"
  assert_contains "$launch" "$FAKEBIN_DIR/agy" "agy launch did not pin the resolved absolute binary"
  assert_contains "$launch" "--prompt-interactive" "agy launch did not carry the brief via --prompt-interactive"
  assert_contains "$launch" "--model 'gemini-3.8-flash-low'" "agy launch did not carry the requested model"
  assert_contains "$launch" "--effort 'low'" "agy launch did not carry the requested effort"
  settings="$HOME_DIR/state/$id.agy-settings.json"
  assert_contains "$launch" "--mode auto --settings '$settings'" "agy launch did not select sandboxed auto mode with its settings"
  assert_contains "$launch" "'--ro-bind' '$settings' '$settings'" "agy launch did not bind its settings file read-only into the sandbox"
  assert_not_contains "$launch" "--dangerously-skip-permissions" "agy launch bypassed its permission layer"
  assert_contains "$launch" "env -u CLAUDECODE" "agy launch did not clear the inherited launcher marker"
  assert_not_contains "$launch" "__AGY" "agy launch left an agy placeholder unsubstituted"
  assert_not_contains "$launch" "__MODELFLAG__" "agy launch left its model placeholder unsubstituted"
  assert_not_contains "$launch" "__BRIEF__" "agy launch left its brief placeholder unsubstituted"
  [ "$(node -e 'const s=require(process.argv[1]);process.stdout.write(String(s.allowNonWorkspaceAccess))' "$settings")" = true ] \
    || fail "agy settings did not let the kernel sandbox, not a prompt, refuse outside writes"
  node -e '
const s = require(process.argv[1]);
const [home, status, inbox, data] = process.argv.slice(2);
const need = (list, p) => { if (!list.includes("write_file(" + p + ")")) { console.error("missing " + p); process.exit(1); } };
need(s.permissions.allow, status); need(s.permissions.allow, inbox); need(s.permissions.allow, data);
for (const p of [".gemini", ".config/antigravity", ".cache/antigravity"]) need(s.permissions.deny, home + "/" + p);
if (s.permissions.allow.some((r) => r.startsWith("read_url(") || r.startsWith("read_file("))) { console.error("network or read grant without config/agy-network"); process.exit(1); }
' "$settings" "$HOME_DIR" "$HOME_DIR/state/$id.status" "$HOME_DIR/state/$id.inbox" "$HOME_DIR/data/$id" \
    || fail "agy settings did not carry exactly the task grants and the denies on agy's own folders"
  meta="$HOME_DIR/state/$id.meta"
  assert_grep 'harness=agy' "$meta" "agy meta did not record its harness"
  assert_grep 'workspace=agy-clone' "$meta" "agy meta did not record its private-clone workspace"
  assert_grep "worktree=$CLONE_DIR" "$meta" "agy meta did not record the clone as the task copy"
  assert_grep 'model=gemini-3.8-flash-low' "$meta" "agy meta did not record its model"
  assert_grep 'effort=low' "$meta" "agy meta did not record its effort"
  [ -d "$CLONE_DIR/.git" ] && [ ! -L "$CLONE_DIR/.git" ] || fail "the agy clone has no real .git directory of its own"
  [ "$(git -C "$CLONE_DIR" rev-parse HEAD)" = "$(git -C "$PROJ_DIR" rev-parse HEAD)" ] \
    || fail "the agy clone did not start at the task base"
  [ -z "$(git -C "$CLONE_DIR" remote)" ] || fail "the agy clone kept a remote it could push or fetch through"
  [ ! -e "$CLONE_DIR/.git/objects/info/alternates" ] || fail "the agy clone borrows objects from another repository"
  assert_not_contains "$(git -C "$PROJ_DIR" worktree list --porcelain)" "$CLONE_DIR" \
    "the agy clone is a linked worktree of the project"
  pass "fm-spawn: agy runs in sandboxed auto mode inside the outer sandbox, in a private clone"
}

test_agy_network_file_grants_its_hosts_tools_and_a_private_cache() {
  local id rec out rc launch settings state cache hook
  id="agy-net-z31-$$"
  rec=$(make_agy_spawn_case net "$id")
  read_agy_spawn_record "$rec"
  printf '%s\n' '# package hosts' 'host Registry.NPMjs.org' '' 'host files.pythonhosted.org  # wheels' \
    'read /opt/fm-tool/bin/' > "$HOME_DIR/config/agy-network"
  mkdir -p "$HOME_DIR/.bun/install/cache"
  out=$(run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id" \
    --model gemini-3.8-flash-low --effort low)
  rc=$?
  expect_code 0 "$rc" "agy spawn with config/agy-network should succeed: $out"
  launch=$(cat "$CASE_DIR/launch.log")
  settings="$HOME_DIR/state/$id.agy-settings.json"
  state=$(cd "$HOME_DIR/state" && pwd -P)
  cache="$state/agy-caches/$id"
  hook="$cache.bash-env"
  [ -d "$cache" ] && [ ! -L "$cache" ] || fail "the agy package cache was not created as a real folder"
  [ "$(stat -c %a "$cache")" = 700 ] || fail "the agy package cache is readable by other users"
  assert_contains "$launch" "'--bind' '$cache' '$cache'" "agy launch did not make its package cache writable"
  assert_contains "$launch" "'--setenv' 'UV_CACHE_DIR' '$cache/uv'" "agy launch did not point uv at the package cache"
  assert_contains "$launch" "'--setenv' 'BUN_INSTALL_CACHE_DIR' '$cache/bun'" "agy launch did not point bun at the package cache"
  assert_contains "$launch" "'--setenv' 'NUGET_PACKAGES' '$cache/nuget/packages'" "agy launch did not point NuGet at the package cache"
  assert_contains "$launch" "'--setenv' 'BASH_ENV' '$hook'" "agy launch did not name the cache's shell hook"
  assert_not_contains "$launch" "'--bind' '$hook'" "agy launch made the cache's shell hook writable"
  assert_contains "$launch" "'--overlay-src' '$HOME_DIR/.bun/install/cache' '--overlay' '$cache/bun' '$cache.work/bun' '$cache/bun'" \
    "agy launch did not layer the host bun cache read-only beneath the task's bun folder"
  assert_not_contains "$launch" "'--overlay' '$cache/uv'" "agy launch layered a uv cache the host does not have"
  assert_grep "installs with no download" "$HOME_DIR/data/$id/launch-brief.md" "the agy brief did not say host-cached packages install"
  assert_no_grep "or download packages" "$HOME_DIR/data/$id/launch-brief.md" "the agy brief still says packages cannot be downloaded"
  node -e '
const s = require(process.argv[1]);
const [cache, hook] = process.argv.slice(2);
const want = ["read_url(registry.npmjs.org)", "read_url(files.pythonhosted.org)", "read_file(/opt/fm-tool/bin)",
  "write_file(" + cache + ")", "read_file(" + hook + ")"];
for (const r of want) if (!s.permissions.allow.includes(r)) { console.error("missing " + r); process.exit(1); }
if (s.permissions.allow.some((r) => r.includes("*"))) { console.error("wildcard grant"); process.exit(1); }
' "$settings" "$cache" "$hook" || fail "agy settings did not carry the listed hosts, the read path, and the cache grants"
  [ -f "$hook" ] && [ ! -w "$hook" ] || fail "the cache's shell hook is missing or writable"
  [ "$(unset XDG_RUNTIME_DIR; BASH_ENV="$hook" bash -c 'printf %s "$XDG_RUNTIME_DIR"')" = "$cache/dotnet-runtime" ] \
    || fail "the shell hook did not name the private runtime folder when XDG_RUNTIME_DIR was unset"
  [ "$(XDG_RUNTIME_DIR=/kept BASH_ENV="$hook" bash -c 'printf %s "$XDG_RUNTIME_DIR"')" = /kept ] \
    || fail "the shell hook replaced an XDG_RUNTIME_DIR that was already set"
  [ -d "$cache/dotnet-runtime" ] && [ "$(stat -c %a "$cache/dotnet-runtime")" = 700 ] \
    || fail "the private runtime folder is missing or readable by other users"
  pass "fm-spawn: config/agy-network grants agy's shell sandbox its hosts and tools, with a private cache over the host caches and hook"
}

test_agy_launch_hides_the_home_and_the_user_sockets() {
  local id rec out rc launch xdg tools node after_seal
  id="agy-fence-z33-$$"
  rec=$(make_agy_spawn_case fence "$id")
  read_agy_spawn_record "$rec"
  xdg="$CASE_DIR/xdg-runtime"
  tools="$HOME_DIR/.local/bin"
  node="$HOME_DIR/.nvm/versions/node/v1"
  mkdir -p "$xdg" "$tools" "$node/bin" "$HOME_DIR/.gemini/config" "$HOME_DIR/.ssh"
  printf '[user]\n\tname = Fence Tester\n\temail = fence@example.invalid\n' > "$HOME_DIR/.gitconfig"
  printf '%s\n' "read $node" 'read /opt/fm-tool/bin' > "$HOME_DIR/config/agy-network"
  out=$(unset GIT_CONFIG_GLOBAL; XDG_RUNTIME_DIR="$xdg" DBUS_SESSION_BUS_ADDRESS="unix:path=$xdg/bus" SSH_AUTH_SOCK="$xdg/ssh" \
    BASE_PATH="$tools:$BASE_PATH" run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id" \
    --model gemini-3.8-flash-low)
  rc=$?
  expect_code 0 "$rc" "agy spawn inside the hidden-home fence should succeed: $out"
  launch=$(cat "$CASE_DIR/launch.log")
  assert_contains "$launch" "'--ro-bind' '/' '/' '--dev' '/dev' '--proc' '/proc' '--bind' '/tmp/fm-$id' '/tmp' '--setenv' 'TMPDIR' '/tmp' '--setenv' 'GOTMPDIR' '/tmp/gotmp' '--tmpfs' '$HOME_DIR'" \
    "agy launch did not hide the home behind an empty tmpfs after binding its private /tmp"
  assert_contains "$launch" "'--tmpfs' '$xdg'" "agy launch left the user runtime folder and its sockets visible"
  assert_contains "$launch" "'--unsetenv' 'DBUS_SESSION_BUS_ADDRESS' '--unsetenv' 'SSH_AUTH_SOCK'" \
    "agy launch passed the session bus or ssh agent address into the sandbox"
  assert_contains "$launch" "'--ro-bind' '$tools' '$tools'" "agy launch hid a PATH folder under the home"
  assert_contains "$launch" "'--ro-bind' '$node' '$node'" "agy launch hid a config/agy-network read path under the home"
  assert_not_contains "$launch" "'--ro-bind' '/opt/fm-tool/bin'" "agy launch re-bound a read path the read-only root already shows"
  assert_contains "$launch" "'--ro-bind' '$HOME_DIR/.gemini/config' '$HOME_DIR/.gemini/config'" \
    "agy launch did not show agy its read-only config folder"
  for own in .gemini/antigravity-cli .config/antigravity .cache/antigravity; do
    assert_contains "$launch" "'--bind' '$HOME_DIR/$own' '$HOME_DIR/$own'" "agy launch did not keep agy's own $own writable"
  done
  assert_not_contains "$launch" "'$HOME_DIR/.ssh'" "agy launch showed the ssh folder"
  assert_not_contains "$launch" "'$HOME_DIR/.gitconfig'" "agy launch showed the Git config"
  assert_not_contains "$launch" "'--bind' '$HOME_DIR' " "agy launch made the whole home writable"
  assert_contains "$launch" "'--setenv' 'GIT_AUTHOR_NAME' 'Fence Tester' '--setenv' 'GIT_COMMITTER_NAME' 'Fence Tester'" \
    "agy launch did not carry the Git author name past the hidden Git config"
  assert_contains "$launch" "'--setenv' 'GIT_AUTHOR_EMAIL' 'fence@example.invalid'" \
    "agy launch did not carry the Git author email past the hidden Git config"
  assert_contains "$launch" "'--remount-ro' '$HOME_DIR'" "agy launch left the hidden home writable"
  assert_contains "$launch" "'--remount-ro' '$xdg'" "agy launch left the hidden runtime folder writable"
  after_seal=${launch#*"'--remount-ro' '$HOME_DIR'"}
  assert_not_contains "$after_seal" "'--bind'" "agy launch bound a folder after sealing the hidden home"
  assert_contains "$after_seal" "'--chdir' '$CLONE_DIR' '--'" "agy launch did not seal the hidden home before it started agy"
  pass "fm-spawn: agy's sandbox hides the home and the user sockets, and shows back only the tools, read paths, and agy's own folders"
}

test_agy_spawn_without_a_usable_sign_in_refuses_before_anything_is_created() {
  local id rec out rc token case_name
  for case_name in missing empty linked open-file open-folder; do
    id="agy-signin-$case_name-z34-$$"
    rec=$(make_agy_spawn_case "signin-$case_name" "$id")
    read_agy_spawn_record "$rec"
    token="$HOME_DIR/.gemini/antigravity-cli/antigravity-oauth-token"
    case "$case_name" in
      missing) rm "$token" ;;
      empty) : > "$token" ;;
      linked) mv "$token" "$token.real" && ln -s "$token.real" "$token" ;;
      open-file) chmod 644 "$token" ;;
      open-folder) chmod 755 "${token%/*}" ;;
    esac
    rc=0
    out=$(run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id" \
      --model gemini-3.8-flash-low) || rc=$?
    [ "$rc" -ne 0 ] || fail "an agy sign-in token that is $case_name must refuse the spawn"
    assert_contains "$out" "refusing to launch agy for task $id" "the $case_name refusal did not name the task"
    case "$case_name" in
      open-*) assert_contains "$out" "is open to other users; run: chmod 700" "the $case_name refusal did not give the fix" ;;
      *) assert_contains "$out" "fm-agy-clone.sh signin" "the $case_name refusal did not give the sign-in command"
        assert_contains "$out" "FM_HOME=$HOME_DIR" "the $case_name refusal did not name this home" ;;
    esac
    [ -s "$CASE_DIR/launch.log" ] && fail "a $case_name sign-in token still produced a launch command" || true
    assert_not_contains "$(cat "$CASE_DIR/tmux-calls.log")" "new-window" "a $case_name sign-in token still created an endpoint"
    [ ! -e "$CLONE_DIR" ] || fail "a $case_name sign-in token still created the agy clone"
    [ ! -e "$HOME_DIR/state/$id.meta" ] || fail "a $case_name sign-in token still published a task record"
  done
  pass "fm-spawn: an agy launch without a usable sign-in token refuses with the fix before anything is created"
}

test_agy_invalid_network_file_refuses_before_pane_creation() {
  local id rec out rc bad
  id="agy-badnet-z32-$$"
  rec=$(make_agy_spawn_case badnet "$id")
  read_agy_spawn_record "$rec"
  for bad in 'host *' 'host 127.0.0.1' 'read relative/bin' 'read /' 'read /*' 'read /opt/../etc' 'allow-all'; do
    printf '%s\n' 'host pypi.org' "$bad" > "$HOME_DIR/config/agy-network"
    rc=0
    out=$(run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id" \
      --model gemini-3.8-flash-low) || rc=$?
    [ "$rc" -ne 0 ] || fail "config/agy-network line '$bad' must refuse the spawn"
    assert_contains "$out" "line 2" "the refusal of '$bad' did not name its line"
    assert_contains "$out" "refusing to launch agy for task $id with an invalid" "the refusal of '$bad' lacked its reason"
  done
  [ -s "$CASE_DIR/launch.log" ] && fail "an invalid config/agy-network still produced a launch command" || true
  assert_not_contains "$(cat "$CASE_DIR/tmux-calls.log")" "new-window" "an invalid config/agy-network still created an endpoint"
  [ ! -e "$CLONE_DIR" ] || fail "an invalid config/agy-network still created the agy clone"
  [ ! -e "$HOME_DIR/state/agy-caches" ] || fail "an invalid config/agy-network still created a package cache"
  [ ! -e "$HOME_DIR/state/$id.meta" ] || fail "an invalid config/agy-network still published a task record"
  pass "fm-spawn: an invalid config/agy-network refuses with its line named before anything is created"
}

test_agy_footer_or_banner_alone_proves_auto_mode() {
  local id rec out rc
  id="agy-banner-z15-$$"
  rec=$(make_agy_spawn_case banner "$id")
  read_agy_spawn_record "$rec"
  out=$(FM_FAKE_AGY_AUTO=banner run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id" \
    --model gemini-3.8-flash-low)
  rc=$?
  expect_code 0 "$rc" "the startup banner alone must prove sandboxed auto mode: $out"
  pass "fm-spawn: either auto-mode signal alone carries the readiness verdict"
}

test_agy_auto_mode_fallback_fails_the_spawn() {
  local id rec out rc
  id="agy-fallback-z16-$$"
  rec=$(make_agy_spawn_case fallback "$id")
  read_agy_spawn_record "$rec"
  rc=0
  out=$(FM_FAKE_AGY_AUTO=fallback run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id" \
    --model gemini-3.8-flash-low) || rc=$?
  [ "$rc" -ne 0 ] || fail "agy's auto-mode fallback warning must fail the spawn"
  assert_contains "$out" "sandboxed auto mode is not available on this host" "the fallback failure lacked its reason"
  assert_not_contains "$out" "spawned $id" "a fallback launch still reported a successful spawn"
  assert_contains "$(cat "$CASE_DIR/tmux-calls.log")" "kill-window" "a fallback launch left its endpoint running"
  pass "fm-spawn: agy's auto-mode fallback warning fails the spawn and closes the endpoint"
}

test_agy_unconfirmed_auto_mode_fails_the_spawn() {
  local id rec out rc
  id="agy-noauto-z17-$$"
  rec=$(make_agy_spawn_case noauto "$id")
  read_agy_spawn_record "$rec"
  rc=0
  out=$(FM_FAKE_AGY_AUTO=none run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id" \
    --model gemini-3.8-flash-low) || rc=$?
  [ "$rc" -ne 0 ] || fail "a busy turn with no auto-mode proof must not pass the gate"
  assert_contains "$out" "sandboxed auto mode was not confirmed" "the unconfirmed-mode failure lacked its reason"
  assert_contains "$(cat "$CASE_DIR/tmux-calls.log")" "kill-window" "an unconfirmed launch left its endpoint running"
  pass "fm-spawn: a busy agy turn without auto-mode proof fails the spawn"
}

test_agy_failing_sandbox_refuses_before_anything_is_created() {
  local id rec out rc
  id="agy-nobwrap-z18-$$"
  rec=$(make_agy_spawn_case nobwrap "$id")
  read_agy_spawn_record "$rec"
  rc=0
  out=$(FM_FAKE_BWRAP_RC=1 run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id" \
    --model gemini-3.8-flash-low) || rc=$?
  [ "$rc" -ne 0 ] || fail "a bwrap that fails its namespace probe must refuse the spawn"
  assert_contains "$out" "$CASE_DIR/fake/bwrap" "the refusal did not name the bwrap it tried"
  assert_contains "$out" "refusing to launch agy for task $id without its sandbox" "the refusal lacked its reason"
  [ -s "$CASE_DIR/launch.log" ] && fail "a failing sandbox still produced a launch command" || true
  assert_not_contains "$(cat "$CASE_DIR/tmux-calls.log")" "new-window" "a failing sandbox still created an endpoint"
  [ ! -e "$CLONE_DIR" ] || fail "a failing sandbox still created the agy clone"
  [ ! -e "$HOME_DIR/state/$id.meta" ] || fail "a failing sandbox still published a task record"
  printf 'bwrap\n' > "$HOME_DIR/config/agy-bwrap"
  rc=0
  out=$(run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id" \
    --model gemini-3.8-flash-low) || rc=$?
  [ "$rc" -ne 0 ] || fail "a relative configured bwrap must refuse the spawn"
  assert_contains "$out" "must name one absolute bwrap path" "the relative-path refusal lacked its reason"
  pass "fm-spawn: an agy launch with no working sandbox refuses with a named reason before anything is created"
}

test_agy_raw_launch_is_refused() {
  local id rec out rc
  id="agy-raw-z19-$$"
  rec=$(make_agy_spawn_case raw "$id")
  read_agy_spawn_record "$rec"
  rc=0
  out=$(run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id" \
    --harness 'agy --dangerously-skip-permissions') || rc=$?
  [ "$rc" -ne 0 ] || fail "a raw agy launch command must be refused"
  assert_contains "$out" "a raw agy launch command would run it outside its sandbox" "the raw-launch refusal lacked its reason"
  [ -s "$CASE_DIR/launch.log" ] && fail "a refused raw launch still produced a launch command" || true
  pass "fm-spawn: a raw agy launch command is refused"
}

test_agy_effort_xhigh_is_recorded_but_omitted() {
  local id rec out rc launch meta
  id="agy-xhigh-z2-$$"
  rec=$(make_agy_spawn_case xhigh "$id")
  read_agy_spawn_record "$rec"
  out=$(run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id" \
    --model gemini-3.8-flash-low --effort xhigh)
  rc=$?
  expect_code 0 "$rc" "agy spawn with an unsupported effort should still succeed"
  launch=$(cat "$CASE_DIR/launch.log")
  assert_not_contains "$launch" "--effort" "agy launch passed a known-bad effort value"
  meta="$HOME_DIR/state/$id.meta"
  assert_grep 'effort=xhigh' "$meta" "agy meta did not retain the unsupported effort axis"
  pass "fm-spawn: agy omits xhigh from the launch but records it in task metadata"
}

test_agy_unlisted_model_refuses_before_pane_creation() {
  local id rec out rc
  id="agy-badmodel-z3-$$"
  rec=$(make_agy_spawn_case badmodel "$id")
  read_agy_spawn_record "$rec"
  rc=0
  out=$(run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id" \
    --model gemini-3.8-flash) || rc=$?
  [ "$rc" -ne 0 ] || fail "an unlisted agy model should refuse the spawn"
  assert_contains "$out" "not listed by 'agy models'" "unlisted model refusal lacked its concrete reason"
  [ -s "$CASE_DIR/launch.log" ] && fail "an unlisted model created a launch command" || true
  pass "fm-spawn: an unlisted agy model refuses before pane creation"
}

test_agy_unreachable_listing_launches_unvalidated() {
  local id rec out rc
  id="agy-nolisting-z4-$$"
  rec=$(make_agy_spawn_case nolisting "$id")
  read_agy_spawn_record "$rec"
  rc=0
  out=$(FM_FAKE_AGY_MODELS_FAIL=1 run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" \
    "$FAKEBIN_DIR" "$id" --model gemini-3.8-flash-low) || rc=$?
  expect_code 0 "$rc" "an unreachable model listing must not block the spawn"
  [ -s "$CASE_DIR/launch.log" ] || fail "an unreachable listing produced no launch command"
  assert_contains "$out" "listing is unreachable" "an unreachable listing launched without its notice"
  pass "fm-spawn: an unreachable agy listing establishes nothing and launches"
}

test_agy_hung_listing_is_cut_off_and_launches() {
  local id rec out rc started elapsed
  id="agy-hanglisting-z8-$$"
  rec=$(make_agy_spawn_case hanglisting "$id")
  read_agy_spawn_record "$rec"
  rc=0
  started=$(date +%s)
  out=$(FM_FAKE_AGY_MODELS_HANG=1 run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" \
    "$FAKEBIN_DIR" "$id" --model gemini-3.8-flash-low) || rc=$?
  elapsed=$(( $(date +%s) - started ))
  expect_code 0 "$rc" "a hung model listing must not block the spawn"
  [ "$elapsed" -lt 20 ] || fail "the model probe was not cut off by its bound (took ${elapsed}s)"
  assert_contains "$out" "did not answer within 1s" "a hung listing launched without its timeout notice"
  [ -s "$CASE_DIR/launch.log" ] || fail "a hung listing produced no launch command"
  assert_contains "$(cat "$CASE_DIR/launch.log")" "--model 'gemini-3.8-flash-low'" \
    "a hung listing dropped the requested model instead of launching it unvalidated"
  pass "fm-spawn: a hung agy listing is cut off by the shared bound and launches unvalidated"
}

test_agy_zero_model_timeout_is_clamped_to_the_default_bound() {
  local id rec out rc started elapsed
  id="agy-zerobound-z14-$$"
  rec=$(make_agy_spawn_case zerobound "$id")
  read_agy_spawn_record "$rec"
  rc=0
  started=$(date +%s)
  out=$(FM_FAKE_AGY_MODELS_HANG=1 FM_AGY_MODELS_TIMEOUT=0 \
    run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" \
    "$FAKEBIN_DIR" "$id" --model gemini-3.8-flash-low) || rc=$?
  elapsed=$(( $(date +%s) - started ))
  expect_code 0 "$rc" "a hung listing with a zero bound must not block the spawn"
  [ "$elapsed" -lt 25 ] || fail "a zero model bound disabled the deadline (took ${elapsed}s)"
  assert_contains "$out" "did not answer within 15s" \
    "a zero model bound was not clamped to the documented default"
  [ -s "$CASE_DIR/launch.log" ] || fail "a zero model bound produced no launch command"
  pass "fm-spawn: a zero FM_AGY_MODELS_TIMEOUT is clamped to the default bound"
}

# Bare Enter key presses only: shell setup rides its Enter on the typed text
# (`send-keys -t <target> export X=Y Enter`), while the launch submit and the
# trust-dialog answer are lone key sends (`send-keys -t <target> Enter`).
count_enter_sends() {  # <tmux-call-log>
  grep -c '^send-keys -t [^ ]* Enter$' "$1" || true
}

test_agy_fresh_clone_is_pre_trusted_and_launches_without_a_dialog() {
  local id rec out rc enters store
  id="agy-trust-z9-$$"
  rec=$(make_agy_spawn_case trust "$id")
  read_agy_spawn_record "$rec"
  store="$HOME_DIR/.gemini/antigravity-cli/settings.json"
  out=$(run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id" \
    --model gemini-3.8-flash-low)
  rc=$?
  expect_code 0 "$rc" "an agy spawn into a fresh clone should succeed"
  assert_contains "$out" "spawned $id harness=agy" "agy spawn did not report success"
  assert_not_contains "$out" "could not pre-register" "a legitimate clone failed trust pre-registration"
  assert_agy_trusted "$store" "$CLONE_DIR" "the spawn did not pre-register the clone in agy's trust store"
  assert_agy_trusted "$store" "/home/someone/elsewhere" "the spawn dropped an existing trustedWorkspaces entry"
  [ "$(agy_store_value "$store" model)" = '"Gemini 3.8 Flash (High)"' ] \
    || fail "the spawn did not preserve an unrelated agy setting"
  [ "$(cat "$CASE_DIR/agy.state")" = busy ] \
    || fail "the spawn reported success before the pane reached a busy turn (state: $(cat "$CASE_DIR/agy.state"))"
  enters=$(count_enter_sends "$CASE_DIR/tmux-calls.log")
  [ "$enters" -eq 1 ] \
    || fail "a pre-trusted clone must receive only the launch Enter, got $enters Enter sends"
  assert_not_contains "$(cat "$CASE_DIR/tmux-calls.log")" "kill-window" \
    "a successful agy spawn must never tear down the endpoint it just launched"
  pass "fm-spawn: agy pre-registers the clone and launches straight into a busy turn"
}

test_agy_dialog_despite_registration_is_answered_once() {
  local id rec out rc enters
  id="agy-vendor-z10-$$"
  rec=$(make_agy_spawn_case vendor-dialog "$id")
  read_agy_spawn_record "$rec"
  out=$(FM_FAKE_AGY_IGNORE_TRUST=1 run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" \
    "$FAKEBIN_DIR" "$id" --model gemini-3.8-flash-low)
  rc=$?
  expect_code 0 "$rc" "an agy spawn whose dialog renders despite registration should succeed"
  [ "$(cat "$CASE_DIR/agy.state")" = busy ] \
    || fail "the spawn reported success before the pane reached a busy turn (state: $(cat "$CASE_DIR/agy.state"))"
  enters=$(count_enter_sends "$CASE_DIR/tmux-calls.log")
  [ "$enters" -eq 2 ] \
    || fail "expected exactly one launch Enter plus one trust-dialog Enter, got $enters Enter sends"
  pass "fm-spawn: agy answers a dialog that renders anyway exactly once, then confirms busy"
}

test_agy_unregistered_path_ignores_busy_until_the_dialog_is_answered() {
  local id rec out rc enters store before after
  id="agy-race-z11-$$"
  rec=$(make_agy_spawn_case race "$id")
  read_agy_spawn_record "$rec"
  store="$HOME_DIR/.gemini/antigravity-cli/settings.json"
  printf '%s\n' '{not json' > "$store"
  before=$(cat "$store")
  out=$(FM_FAKE_AGY_RACE=1 run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" \
    "$FAKEBIN_DIR" "$id" --model gemini-3.8-flash-low)
  rc=$?
  expect_code 0 "$rc" "an agy spawn that meets the dialog after a premature busy verdict should still succeed"
  assert_contains "$out" "could not pre-register agy workspace trust" \
    "a broken store did not surface the registration warning"
  after=$(cat "$store")
  [ "$before" = "$after" ] || fail "the spawn rewrote an unparseable agy store"
  [ "$(cat "$CASE_DIR/agy.state")" = busy ] \
    || fail "the spawn reported success before the answered dialog turned busy (state: $(cat "$CASE_DIR/agy.state"))"
  enters=$(count_enter_sends "$CASE_DIR/tmux-calls.log")
  [ "$enters" -eq 2 ] \
    || fail "a busy verdict before the dialog must not count as ready on an unregistered path; expected the dialog Enter, got $enters Enter sends"
  pass "fm-spawn: on an unregistered path a premature busy verdict waits for the dialog to be answered"
}

test_agy_unregistered_path_without_a_dialog_fails_the_spawn() {
  local id rec out rc store
  id="agy-nodialog-z12-$$"
  rec=$(make_agy_spawn_case nodialog "$id")
  read_agy_spawn_record "$rec"
  store="$HOME_DIR/.gemini/antigravity-cli/settings.json"
  printf '%s\n' '{not json' > "$store"
  rc=0
  out=$(FM_FAKE_AGY_ASSUME_TRUSTED=1 run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" \
    "$FAKEBIN_DIR" "$id" --model gemini-3.8-flash-low) || rc=$?
  [ "$rc" -ne 0 ] || fail "a busy verdict on an unregistered path with no dialog must not pass the gate"
  assert_contains "$out" "never showed its folder-trust dialog on an unregistered clone" \
    "the failure did not name the unconfirmed workspace"
  assert_not_contains "$out" "spawned $id" "an unconfirmed workspace still reported a successful spawn"
  [ "$(count_enter_sends "$CASE_DIR/tmux-calls.log")" -eq 1 ] \
    || fail "the gate must not send Enter into a pane that shows no dialog"
  assert_contains "$(cat "$CASE_DIR/tmux-calls.log")" "kill-window" \
    "a failed agy readiness gate left its launched endpoint running"
  assert_grep 'failed: agy never showed its folder-trust dialog' <(sed -E 's/ \[at=[0-9]+\]//' "$HOME_DIR/state/$id.status") \
    "a failed agy readiness gate did not record the failure in the task status"
  pass "fm-spawn: a busy verdict on an unregistered path without a dialog fails and closes the endpoint"
}

test_agy_pre_trusted_path_that_never_turns_busy_fails_the_spawn() {
  local id rec out rc
  id="agy-idle-z13-$$"
  rec=$(make_agy_spawn_case idle "$id")
  read_agy_spawn_record "$rec"
  rc=0
  out=$(FM_FAKE_AGY_IGNORE_TRUST=1 FM_FAKE_AGY_ANSWER=stuck run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" \
    "$FAKEBIN_DIR" "$id" --model gemini-3.8-flash-low) || rc=$?
  [ "$rc" -ne 0 ] || fail "a dialog that never turns into a busy turn must fail the spawn"
  assert_contains "$out" "did not start processing its brief after the folder-trust dialog was answered" \
    "a stuck trust dialog failed without its concrete reason"
  [ "$(count_enter_sends "$CASE_DIR/tmux-calls.log")" -eq 2 ] \
    || fail "the gate must answer the dialog exactly once and never hammer Enter"
  assert_contains "$(cat "$CASE_DIR/tmux-calls.log")" "kill-window" \
    "a failed agy readiness gate left its launched endpoint running"
  pass "fm-spawn: an agy dialog that never turns busy fails the spawn and closes the endpoint"
}

test_agy_missing_binary_refuses_before_pane_creation() {
  local id rec out rc
  id="agy-missing-z5-$$"
  rec=$(make_agy_spawn_case missing "$id")
  read_agy_spawn_record "$rec"
  rm "$FAKEBIN_DIR/agy"
  rc=0
  out=$(run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id") || rc=$?
  [ "$rc" -ne 0 ] || fail "a missing agy executable should refuse the spawn"
  assert_contains "$out" "agy executable not found on PATH" "missing agy diagnostic lacked its concrete reason"
  [ -s "$CASE_DIR/launch.log" ] && fail "a missing agy executable created a launch command" || true
  pass "fm-spawn: a missing agy executable refuses before pane creation"
}

test_agy_secondmate_launch_pre_trusts_home_and_records_meta() {
  local id rec sm_home out rc store meta
  id="agy-secondmate-z6-$$"
  rec=$(make_agy_spawn_case secondmate-launch "$id")
  read_agy_spawn_record "$rec"
  sm_home="$CASE_DIR/sm-home"
  mkdir -p "$sm_home/bin" "$sm_home/data" "$sm_home/state" "$sm_home/config" "$sm_home/projects"
  : > "$sm_home/AGENTS.md"
  printf '%s\n' "$id" > "$sm_home/.fm-secondmate-home"
  printf '# Charter\n\nSecondmate charter for %s.\n' "$id" > "$sm_home/data/charter.md"
  printf 'projects/\nstate/\ndata/\nconfig/\n.no-mistakes/\n' > "$sm_home/.gitignore"
  git -C "$sm_home" init -q -b main
  rc=0
  out=$(HOME="$HOME_DIR" FM_ROOT_OVERRIDE='' FM_HOME="$HOME_DIR" \
    FM_STATE_OVERRIDE="$HOME_DIR/state" FM_DATA_OVERRIDE="$HOME_DIR/data" \
    FM_PROJECTS_OVERRIDE="$HOME_DIR/projects" FM_CONFIG_OVERRIDE="$HOME_DIR/config" \
    FM_SPAWN_NO_GUARD=1 FM_FAKE_PANE_PATH="$sm_home" TMUX="fake,1,0" \
    FM_FAKE_LAUNCH_LOG="$CASE_DIR/launch.log" \
    FM_FAKE_TMUX_CALL_LOG="$CASE_DIR/tmux-calls.log" \
    FM_FAKE_AGY_STATE="$CASE_DIR/agy.state" \
    FM_FAKE_AGY_SETTINGS="$HOME_DIR/.gemini/antigravity-cli/settings.json" \
    FM_AGY_READY_POLLS=4 FM_AGY_POLL_INTERVAL=0 FM_AGY_MODELS_TIMEOUT=1 \
    PATH="$FAKEBIN_DIR:$BASE_PATH" \
    "$SPAWN" "$id" "$sm_home" --secondmate agy 2>&1) || rc=$?
  expect_code 0 "$rc" "agy secondmate spawn should succeed ($out)"
  store="$HOME_DIR/.gemini/antigravity-cli/settings.json"
  assert_agy_trusted "$store" "$sm_home" "agy secondmate home was not pre-trusted"
  meta="$HOME_DIR/state/$id.meta"
  [ -f "$meta" ] || fail "agy secondmate spawn wrote no state/$id.meta"
  grep -Fq 'kind=secondmate' "$meta" || fail "agy secondmate meta missing kind=secondmate"
  grep -Fq 'harness=agy' "$meta" || fail "agy secondmate meta missing harness=agy"
  pass "fm-spawn: agy secondmate pre-trusts the secondmate home and records kind=secondmate"
}

test_agy_spawn_arms_no_busy_wiring() {
  local id rec out rc statedir
  id="agy-nowiring-z7-$$"
  rec=$(make_agy_spawn_case nowiring "$id")
  read_agy_spawn_record "$rec"
  out=$(run_agy_spawn "$CASE_DIR" "$HOME_DIR" "$PROJ_DIR" "$CLONE_DIR" "$FAKEBIN_DIR" "$id" \
    --model gemini-3.8-flash-low)
  rc=$?
  expect_code 0 "$rc" "agy spawn should succeed"
  statedir="$HOME_DIR/state"
  [ -e "$statedir/$id.busy-gen" ] && fail "agy spawn armed a busy generation nothing could clear" || true
  for sidecar in "$statedir/$id.agy-"*; do
    [ -e "$sidecar" ] || continue
    [ "$sidecar" = "$statedir/$id.agy-settings.json" ] && continue
    fail "agy spawn left an adapter sidecar behind: $sidecar"
  done
  pass "fm-spawn: agy arms no busy wiring and writes no sidecar beyond its sandbox settings"
}

test_agy_ancestry_detects_the_native_command_name
test_agy_ancestry_detects_the_antigravity_command_name
test_agy_ancestry_rejects_unrelated_mentions
test_agy_claims_no_inherited_launcher_marker
test_agy_control_mechanics_are_the_verified_ones
test_agy_busy_tail_needs_the_pinned_status_row
test_agy_busy_signatures_are_harness_scoped
test_agy_classify_reports_unknown_when_the_marker_scrolls_out
test_agy_tmux_names_the_native_binary_an_agent
test_herdr_done_with_live_registry_stays_live
test_herdr_registered_status_over_a_shell_only_pane_is_stale_not_live
test_herdr_shell_first_with_live_registry_stays_live
test_herdr_lone_unregistered_pane_is_agent_free
test_herdr_malformed_and_failed_reads_stay_unknown
test_agy_launch_runs_sandboxed_auto_mode_in_a_private_clone
test_agy_network_file_grants_its_hosts_tools_and_a_private_cache
test_agy_launch_hides_the_home_and_the_user_sockets
test_agy_spawn_without_a_usable_sign_in_refuses_before_anything_is_created
test_agy_invalid_network_file_refuses_before_pane_creation
test_agy_footer_or_banner_alone_proves_auto_mode
test_agy_auto_mode_fallback_fails_the_spawn
test_agy_unconfirmed_auto_mode_fails_the_spawn
test_agy_failing_sandbox_refuses_before_anything_is_created
test_agy_raw_launch_is_refused
test_agy_effort_xhigh_is_recorded_but_omitted
test_agy_unlisted_model_refuses_before_pane_creation
test_agy_unreachable_listing_launches_unvalidated
test_agy_hung_listing_is_cut_off_and_launches
test_agy_zero_model_timeout_is_clamped_to_the_default_bound
test_agy_trust_registers_the_logical_and_resolved_clone_paths
test_agy_trust_creates_a_missing_store
test_agy_trust_refuses_out_of_scope_paths
test_agy_fresh_clone_is_pre_trusted_and_launches_without_a_dialog
test_agy_dialog_despite_registration_is_answered_once
test_agy_unregistered_path_ignores_busy_until_the_dialog_is_answered
test_agy_unregistered_path_without_a_dialog_fails_the_spawn
test_agy_pre_trusted_path_that_never_turns_busy_fails_the_spawn
test_agy_missing_binary_refuses_before_pane_creation
test_agy_secondmate_launch_pre_trusts_home_and_records_meta
test_agy_spawn_arms_no_busy_wiring
