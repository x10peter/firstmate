#!/usr/bin/env bash
# Behavior tests for an agy worker's private clone after the worker wrote it:
# collection (bin/fm-agy-clone.sh collect), the landed-work test teardown
# applies to it, and the done-line verdict.
#
# The facts pinned here are the ones a regression would turn into lost work or
# into firstmate running a program the agy worker planted:
#   1. Collection copies exactly the head the last done line names into the
#      project, creates or fast-forwards the task branch to it, records
#      agy_collected=<sha>, and removes the clone and its settings file. A
#      re-run converges.
#   2. A head the done line does not name, a non-fast-forward of the branch,
#      or a branch checked out in a project worktree is refused, and nothing is
#      recorded or removed.
#   3. Programs planted in the clone's Git config and hooks never run during
#      collection; a positive control proves the plant itself is live.
#   4. Teardown refuses an agy ship clone that collection did not record,
#      never runs Git in it, and removes it once collected.
#   5. An agy ship's done line is never accepted as delivery: its reason names
#      collection first, then the relaunch onto a trusted runtime.
#   6. The sign-in (bin/fm-agy-clone.sh signin) runs only in a terminal, runs
#      agy inside the same hidden-home sandbox a launch uses, leaves the token
#      owner-only, and fails with the sign-in command when no token was saved.
#   7. The task's package cache layers each host package cache read-only
#      beneath its tool folder: inside the sandbox a host package reads through
#      the cache, every write, change, and delete lands in the task's folder,
#      the host cache path itself is not writable, and the host files never
#      change. A missing host cache, or a bwrap that cannot mount an overlay,
#      still builds the launch with a plain task cache. Removal also clears the
#      overlay work folders, whose inner folder overlayfs leaves mode 000.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
fm_git_identity fmtest fmtest@example.invalid

COLLECT="$ROOT/bin/fm-agy-clone.sh"
TEARDOWN="$ROOT/bin/fm-teardown.sh"
TMP_ROOT=$(fm_test_tmproot fm-agy-clone)
ID='agy-c1'

# make_case <name>: a firstmate home whose task $ID is an agy ship with one
# commit in its private clone and a done line naming that head. Sets CASE,
# HOME_DIR, STATE_REAL, PROJ, CLONE, HEAD_SHA.
make_case() {
  CASE="$TMP_ROOT/$1"
  HOME_DIR="$CASE/home"
  PROJ="$CASE/project"
  mkdir -p "$HOME_DIR/state/agy-clones" "$HOME_DIR/data/$ID" "$HOME_DIR/config" "$CASE/fakebin"
  STATE_REAL=$(cd "$HOME_DIR/state" && pwd -P)
  CLONE="$STATE_REAL/agy-clones/$ID"
  git init -q -b main "$PROJ"
  git -C "$PROJ" commit -q --allow-empty -m base
  git init -q "$CLONE"
  git -C "$CLONE" fetch -q "$PROJ" main:refs/fm-agy-base
  git -C "$CLONE" checkout -q -b "fm/$ID" refs/fm-agy-base
  git -C "$CLONE" update-ref -d refs/fm-agy-base
  printf 'agy work\n' > "$CLONE/work.txt"
  git -C "$CLONE" add work.txt
  git -C "$CLONE" commit -q -m "agy work"
  HEAD_SHA=$(git -C "$CLONE" rev-parse HEAD)
  printf '{}\n' > "$STATE_REAL/$ID.agy-settings.json"
  fm_write_meta "$STATE_REAL/$ID.meta" \
    "window=firstmate:fm-$ID" \
    "endpoint_task_id=$ID" \
    "worktree=$CLONE" \
    "workspace=agy-clone" \
    "project=$PROJ" \
    "branch=fm/$ID" \
    "harness=agy" \
    "kind=ship" \
    "mode=no-mistakes" \
    "yolo=off" \
    "spawn_gen=agy-clone-test"
  printf 'done [at=1]: ready on fm/%s head=%s\n' "$ID" "$HEAD_SHA" > "$STATE_REAL/$ID.status"
  touch "$STATE_REAL/.last-watcher-beat"
}

# make_cache: the task's package cache, as config/agy-network leaves it, with
# a read-only folder like the ones package tools write, its hook beside it, and
# its overlay work folders with the mode-000 folder overlayfs leaves there.
# Sets CACHE, CACHE_HOOK, and CACHE_WORK.
make_cache() {
  CACHE="$STATE_REAL/agy-caches/$ID"
  CACHE_HOOK="$CACHE.bash-env"
  CACHE_WORK="$CACHE.work"
  mkdir -p "$CACHE/uv/archive" "$CACHE_WORK/uv/work"
  printf 'pkg\n' > "$CACHE/uv/archive/file"
  chmod 555 "$CACHE/uv/archive"
  chmod 000 "$CACHE_WORK/uv/work"
  printf 'hook\n' > "$CACHE_HOOK"
  chmod 444 "$CACHE_HOOK"
}

run_collect() {  # [<sha>]
  FM_HOME="$HOME_DIR" "$COLLECT" collect "$ID" "$@" 2>&1
}

project_branch() {
  git -C "$PROJ" rev-parse --verify --quiet "refs/heads/fm/$ID" 2>/dev/null || true
}

assert_nothing_collected() {  # <context>
  [ -z "$(project_branch)" ] || fail "$1: the task branch was written in the project"
  assert_no_grep 'agy_collected=' "$STATE_REAL/$ID.meta" "$1: a collected head was recorded"
  [ -d "$CLONE/.git" ] || fail "$1: the clone was removed"
  [ -z "$(git -C "$PROJ" for-each-ref refs/fm-agy-collect)" ] || fail "$1: the temporary collection ref was left behind"
}

test_collect_copies_the_named_head_records_it_and_removes_the_clone() {
  local out rc
  make_case happy
  make_cache
  out=$(run_collect "$HEAD_SHA"); rc=$?
  expect_code 0 "$rc" "collecting the named head should succeed: $out"
  [ "$(project_branch)" = "$HEAD_SHA" ] || fail "the task branch in the project is not the collected head"
  [ "$(git -C "$PROJ" show "fm/$ID:work.txt")" = "agy work" ] || fail "the collected commit lost its content"
  assert_grep "agy_collected=$HEAD_SHA" "$STATE_REAL/$ID.meta" "collection did not record the collected head"
  [ ! -e "$CLONE" ] || fail "collection left the agy clone behind"
  [ ! -e "$STATE_REAL/$ID.agy-settings.json" ] || fail "collection left the agy settings file behind"
  [ ! -e "$CACHE" ] || fail "collection left the agy package cache behind"
  [ ! -e "$CACHE_HOOK" ] || fail "collection left the agy package cache hook behind"
  [ ! -e "$CACHE_WORK" ] || fail "collection left the agy package cache's overlay work folders behind"
  [ -z "$(git -C "$PROJ" for-each-ref refs/fm-agy-collect)" ] || fail "collection left its temporary ref behind"
  assert_contains "$out" "fm-control.sh $ID relaunch --harness" "collection did not name the relaunch that continues the task"
  out=$(run_collect); rc=$?
  expect_code 0 "$rc" "a repeat collection should converge: $out"
  pass "fm-agy-clone collect: copies the named head, records it, removes the clone and cache, and converges on a re-run"
}

test_collect_fast_forwards_an_existing_branch() {
  local out rc
  make_case fastforward
  git -C "$PROJ" branch "fm/$ID" main
  out=$(run_collect); rc=$?
  expect_code 0 "$rc" "collecting a fast-forward of the existing branch should succeed: $out"
  [ "$(project_branch)" = "$HEAD_SHA" ] || fail "the existing branch was not fast-forwarded to the collected head"
  pass "fm-agy-clone collect: fast-forwards an existing task branch"
}

test_collect_refuses_a_head_the_done_line_does_not_name() {
  local out rc other
  make_case mismatch
  other=$(git -C "$PROJ" rev-parse main)
  rc=0; out=$(run_collect "$other") || rc=$?
  [ "$rc" -ne 0 ] || fail "a head the done line does not name must be refused"
  assert_contains "$out" "refusing to collect a head the worker did not report" "the mismatch refusal lacked its reason"
  assert_nothing_collected "a mismatched head"
  printf 'done [at=2]: ready, no head named\n' >> "$STATE_REAL/$ID.status"
  rc=0; out=$(run_collect) || rc=$?
  [ "$rc" -ne 0 ] || fail "a last done line that names no head must be refused"
  assert_contains "$out" "names no head=<full sha>" "the no-head refusal lacked its reason"
  assert_nothing_collected "a done line with no head"
  pass "fm-agy-clone collect: refuses any head but the one the last done line names"
}

test_collect_refuses_a_head_missing_from_the_clone() {
  local out rc
  make_case missinghead
  printf 'done [at=2]: ready head=%s\n' "$(printf '%040d' 7)" >> "$STATE_REAL/$ID.status"
  rc=0; out=$(run_collect) || rc=$?
  [ "$rc" -ne 0 ] || fail "a named head the clone does not hold must be refused"
  assert_contains "$out" "could not fetch head" "the missing-head refusal lacked its reason"
  assert_nothing_collected "a head missing from the clone"
  pass "fm-agy-clone collect: refuses a named head the clone does not hold"
}

test_collect_refuses_a_non_fast_forward() {
  local out rc diverged
  make_case nonff
  git -C "$PROJ" checkout -q -b "fm/$ID"
  git -C "$PROJ" commit -q --allow-empty -m "diverged"
  diverged=$(git -C "$PROJ" rev-parse HEAD)
  git -C "$PROJ" checkout -q main
  rc=0; out=$(run_collect) || rc=$?
  [ "$rc" -ne 0 ] || fail "a head that does not fast-forward the branch must be refused"
  assert_contains "$out" "does not fast-forward" "the non-fast-forward refusal lacked its reason"
  [ "$(project_branch)" = "$diverged" ] || fail "a refused collection rewrote the task branch"
  assert_no_grep 'agy_collected=' "$STATE_REAL/$ID.meta" "a refused collection recorded a head"
  [ -d "$CLONE/.git" ] || fail "a refused collection removed the clone"
  pass "fm-agy-clone collect: never rewrites a task branch it cannot fast-forward"
}

test_collect_refuses_a_checked_out_branch() {
  local out rc
  make_case checkedout
  git -C "$PROJ" worktree add -q -b "fm/$ID" "$CASE/wt" main
  rc=0; out=$(run_collect) || rc=$?
  [ "$rc" -ne 0 ] || fail "a branch checked out in a project worktree must not be moved"
  assert_contains "$out" "is checked out in a worktree" "the checked-out refusal lacked its reason"
  [ "$(project_branch)" = "$(git -C "$PROJ" rev-parse main)" ] || fail "a refused collection moved a checked-out branch"
  [ -d "$CLONE/.git" ] || fail "a refused collection removed the clone"
  pass "fm-agy-clone collect: never moves a branch a worktree has checked out"
}

test_collect_runs_nothing_planted_in_the_clone() {
  local out rc marker hook
  make_case planted
  marker="$CASE/planted-ran"
  for hook in pre-upload-pack post-checkout reference-transaction fsmonitor-watchman; do
    printf '#!/bin/sh\necho %s >> %s\n' "$hook" "$marker" > "$CLONE/.git/hooks/$hook"
    chmod +x "$CLONE/.git/hooks/$hook"
  done
  git -C "$CLONE" config core.fsmonitor "echo fsmonitor >> $marker; true"
  git -C "$CLONE" config uploadpack.packObjectsHook "sh -c 'echo packhook >> $marker; exec \"\$@\"' --"
  git -C "$CLONE" config core.sshCommand "sh -c 'echo ssh >> $marker'"
  git -C "$CLONE" config protocol.allow always
  # Positive control: ordinary Git inside the clone runs the planted program.
  git -C "$CLONE" status --short >/dev/null 2>&1 || true
  [ -s "$marker" ] || fail "positive control: the planted fsmonitor did not run, so the plant proves nothing"
  rm -f "$marker"
  out=$(run_collect); rc=$?
  expect_code 0 "$rc" "collection from a clone with planted programs should still succeed: $out"
  [ ! -e "$marker" ] || fail "collection ran a program planted in the clone: $(cat "$marker")"
  [ "$(project_branch)" = "$HEAD_SHA" ] || fail "collection from a planted clone did not land the head"
  pass "fm-agy-clone collect: runs no program planted in the clone's config or hooks"
}

test_collect_refuses_a_task_that_is_not_an_agy_clone() {
  local out rc
  make_case notclone
  sed -i '/^workspace=/d' "$STATE_REAL/$ID.meta"
  rc=0; out=$(run_collect) || rc=$?
  [ "$rc" -ne 0 ] || fail "a task whose work is not in an agy clone must be refused"
  assert_contains "$out" "does not live in a private agy clone" "the not-a-clone refusal lacked its reason"
  make_case symclone
  mv "$CLONE" "$CASE/elsewhere"
  ln -s "$CASE/elsewhere" "$CLONE"
  rc=0; out=$(run_collect) || rc=$?
  [ "$rc" -ne 0 ] || fail "a symlinked clone slot must be refused"
  assert_contains "$out" "missing or not a real repository directory" "the symlinked-clone refusal lacked its reason"
  [ -z "$(project_branch)" ] || fail "a symlinked clone was collected"
  pass "fm-agy-clone collect: refuses tasks and clone paths that are not this task's real clone"
}

# Teardown -------------------------------------------------------------------

make_teardown_fakes() {
  local fb="$CASE/fakebin" tool
  for tool in treehouse tmux gh-axi gh no-mistakes; do
    printf '#!/usr/bin/env bash\nexit 0\n' > "$fb/$tool"
    chmod +x "$fb/$tool"
  done
  # Teardown must never run Git inside the clone; this wrapper records any
  # attempt before handing the call to the real git.
  cat > "$fb/git" <<SH
#!/usr/bin/env bash
case " \$* " in *" $CLONE "*|*" $CLONE/"*) printf '%s\n' "\$*" >> "$CASE/git-in-clone" ;; esac
exec "$(command -v git)" "\$@"
SH
  chmod +x "$fb/git"
}

run_teardown() {
  FM_ROOT_OVERRIDE="$ROOT" FM_HOME="$HOME_DIR" \
    FM_STATE_OVERRIDE="$HOME_DIR/state" FM_DATA_OVERRIDE="$HOME_DIR/data" \
    FM_CONFIG_OVERRIDE="$HOME_DIR/config" \
    PATH="$CASE/fakebin:$PATH" \
    "$TEARDOWN" "$ID" "$@" 2>&1
}

test_teardown_refuses_an_uncollected_clone() {
  local out rc
  make_case td-refuse
  make_teardown_fakes
  rc=0; out=$(run_teardown) || rc=$?
  [ "$rc" -ne 0 ] || fail "teardown must refuse an agy clone whose head was not collected"
  assert_contains "$out" "have not been collected" "the uncollected-clone refusal lacked its reason"
  assert_contains "$out" "fm-agy-clone.sh collect $ID" "the refusal did not name collection"
  [ -d "$CLONE/.git" ] || fail "a refused teardown removed the clone"
  [ ! -e "$CASE/git-in-clone" ] || fail "teardown ran Git inside the agy clone: $(cat "$CASE/git-in-clone")"
  pass "fm-teardown: refuses an agy clone that collection did not record, without running Git in it"
}

test_teardown_removes_a_collected_clone() {
  local out rc
  make_case td-collected
  make_cache
  make_teardown_fakes
  printf 'agy_collected=%s\n' "$HEAD_SHA" >> "$STATE_REAL/$ID.meta"
  out=$(run_teardown); rc=$?
  expect_code 0 "$rc" "teardown of a collected agy clone should succeed: $out"
  [ ! -e "$CLONE" ] || fail "teardown left a collected agy clone behind"
  [ ! -e "$STATE_REAL/$ID.agy-settings.json" ] || fail "teardown left the agy settings file behind"
  [ ! -e "$CACHE" ] || fail "teardown left the agy package cache behind"
  [ ! -e "$CACHE_HOOK" ] || fail "teardown left the agy package cache hook behind"
  [ ! -e "$CACHE_WORK" ] || fail "teardown left the agy package cache's overlay work folders behind"
  [ ! -e "$CASE/git-in-clone" ] || fail "teardown ran Git inside the agy clone: $(cat "$CASE/git-in-clone")"
  pass "fm-teardown: removes an agy clone and its package cache once collection recorded its head"
}

test_teardown_refuses_a_record_naming_another_path() {
  local out rc
  make_case td-wrongpath
  make_teardown_fakes
  sed -i "s|^worktree=.*|worktree=$PROJ|" "$STATE_REAL/$ID.meta"
  rc=0; out=$(run_teardown --force) || rc=$?
  [ "$rc" -ne 0 ] || fail "teardown must refuse an agy record that names another path, even with --force"
  assert_contains "$out" "not its own clone path" "the wrong-path refusal lacked its reason"
  [ -d "$PROJ/.git" ] || fail "a refused teardown removed the path the record named"
  pass "fm-teardown: never removes a path an agy record names unless it is the task's own clone"
}

# Done-line verdict -----------------------------------------------------------

test_agy_done_line_is_never_delivery() {
  local reason rc line
  make_case dod
  line=$(tail -1 "$STATE_REAL/$ID.status")
  rc=0
  reason=$(bash -c '. "$1/bin/fm-dod-lib.sh"; fm_dod_accept_ship_done ship no-mistakes "$2" "$3" "$4" "$5" "$6" "$7"' _ \
    "$ROOT" "$CLONE" "$PROJ" "$line" "$STATE_REAL" "$ID" "$STATE_REAL/$ID.meta") || rc=$?
  [ "$rc" -ne 0 ] || fail "an agy done line must never be accepted as delivery"
  assert_contains "$reason" "collect it with bin/fm-agy-clone.sh collect $ID" "the uncollected verdict did not name collection"
  printf 'agy_collected=%s\n' "$HEAD_SHA" >> "$STATE_REAL/$ID.meta"
  rc=0
  reason=$(bash -c '. "$1/bin/fm-dod-lib.sh"; fm_dod_accept_ship_done ship no-mistakes "$2" "$3" "$4" "$5" "$6" "$7"' _ \
    "$ROOT" "$CLONE" "$PROJ" "$line" "$STATE_REAL" "$ID" "$STATE_REAL/$ID.meta") || rc=$?
  [ "$rc" -ne 0 ] || fail "a collected agy done line is still not delivery"
  assert_contains "$reason" "relaunch the task on a trusted runtime" "the collected verdict did not name the relaunch"
  pass "fm-dod-lib: an agy done line names collection, then the trusted relaunch, and is never delivery"
}

# Sign-in --------------------------------------------------------------------

# make_signin_case <name>: a home whose config/agy-bwrap names a fake bwrap that
# passes its probe, records every other call's words in $CASE/bwrap.args, and,
# when FM_FAKE_SIGNIN_WRITE=1, saves a token open to other users the way a
# careless umask would. Sets CASE, HOME_DIR, USER_HOME, TOKEN.
make_signin_case() {
  CASE="$TMP_ROOT/$1"
  HOME_DIR="$CASE/home"
  USER_HOME="$CASE/user"
  TOKEN="$USER_HOME/.gemini/antigravity-cli/antigravity-oauth-token"
  mkdir -p "$HOME_DIR/config" "$HOME_DIR/state" "$USER_HOME" "$CASE/fakebin"
  cat > "$CASE/bwrap" <<'SH'
#!/usr/bin/env bash
case " $* " in *" /bin/true "*) exit 0 ;; esac
printf '%s\n' "$@" > "$FM_FAKE_BWRAP_ARGS"
if [ "${FM_FAKE_SIGNIN_WRITE:-0}" = 1 ]; then
  printf 'fake-token\n' > "$HOME/.gemini/antigravity-cli/antigravity-oauth-token"
  chmod 644 "$HOME/.gemini/antigravity-cli/antigravity-oauth-token"
fi
exit 130
SH
  chmod +x "$CASE/bwrap"
  printf '%s\n' "$CASE/bwrap" > "$HOME_DIR/config/agy-bwrap"
  printf '#!/bin/sh\nexit 0\n' > "$CASE/fakebin/agy"
  chmod +x "$CASE/fakebin/agy"
}

# run_signin_in_terminal <write-token: 0|1>: runs the sign-in in a pane of a
# private tmux server, so it has the terminal it requires. Sets SIGNIN_RC and
# SIGNIN_OUT.
run_signin_in_terminal() {
  local sock="fm-agy-signin-$$" i
  rm -f "$CASE/rc"
  tmux -L "$sock" -f /dev/null new-session -d -x 250 -y 50 \
    "env HOME='$USER_HOME' FM_HOME='$HOME_DIR' PATH='$CASE/fakebin:$PATH' FM_FAKE_BWRAP_ARGS='$CASE/bwrap.args' \
      FM_FAKE_SIGNIN_WRITE=$1 '$COLLECT' signin; echo \$? > '$CASE/rc.tmp'; mv '$CASE/rc.tmp' '$CASE/rc'; sleep 30"
  for i in $(seq 1 200); do
    [ -f "$CASE/rc" ] && break
    sleep 0.05
  done
  SIGNIN_OUT=$(tmux -L "$sock" capture-pane -p -J 2>/dev/null)
  tmux -L "$sock" kill-server 2>/dev/null || true
  [ -f "$CASE/rc" ] || fail "the sign-in did not finish in its terminal"
  SIGNIN_RC=$(cat "$CASE/rc")
}

test_signin_refuses_without_a_terminal() {
  local out rc
  make_signin_case signin-noterm
  rc=0
  out=$(HOME="$USER_HOME" FM_HOME="$HOME_DIR" PATH="$CASE/fakebin:$PATH" FM_FAKE_BWRAP_ARGS="$CASE/bwrap.args" \
    "$COLLECT" signin </dev/null 2>&1) || rc=$?
  [ "$rc" -ne 0 ] || fail "a sign-in without a terminal must be refused"
  assert_contains "$out" "is interactive; run it in a terminal" "the refusal did not say the sign-in needs a terminal"
  [ ! -e "$CASE/bwrap.args" ] || fail "a refused sign-in still started agy"
  [ ! -e "$USER_HOME/.gemini" ] || fail "a refused sign-in still created agy's folders"
  rc=0; out=$(FM_HOME="$HOME_DIR" "$COLLECT" signin extra 2>&1) || rc=$?
  [ "$rc" -eq 2 ] || fail "a sign-in with arguments should be a usage error, got $rc"
  pass "fm-agy-clone.sh signin: refuses without a terminal and takes no arguments"
}

test_signin_runs_agy_in_the_sandbox_and_leaves_the_token_owner_only() {
  local args
  make_signin_case signin-ok
  run_signin_in_terminal 1
  [ "$SIGNIN_RC" = 0 ] || fail "a sign-in that saved a token should succeed: $SIGNIN_OUT"
  assert_contains "$SIGNIN_OUT" "signed in: agy launches can use $TOKEN" "the sign-in did not report the saved token"
  [ "$(stat -c %a "$TOKEN" 2>/dev/null || stat -f %Lp "$TOKEN")" = 600 ] || fail "the sign-in left the token open to other users"
  [ "$(stat -c %a "${TOKEN%/*}" 2>/dev/null || stat -f %Lp "${TOKEN%/*}")" = 700 ] || fail "the sign-in left the token folder open to other users"
  args=$(tr '\n' ' ' < "$CASE/bwrap.args")
  assert_contains "$args" "--ro-bind / / --dev /dev --proc /proc --bind " "the sign-in did not start from a read-only root"
  assert_contains "$args" " /tmp --setenv TMPDIR /tmp --setenv GOTMPDIR /tmp/gotmp --tmpfs $USER_HOME " "the sign-in did not hide the home"
  assert_contains "$args" "--unsetenv DBUS_SESSION_BUS_ADDRESS --unsetenv SSH_AUTH_SOCK" "the sign-in passed the session bus or ssh agent in"
  assert_contains "$args" "--bind ${TOKEN%/*} ${TOKEN%/*} " "the sign-in did not let agy save its token"
  assert_contains "$args" "--remount-ro $USER_HOME " "the sign-in left the hidden home writable"
  assert_contains "$args" "--chdir /tmp/work -- $CASE/fakebin/agy" "the sign-in did not start agy in its private /tmp"
  pass "fm-agy-clone.sh signin: runs agy in the hidden-home sandbox and leaves its token owner-only"
}

test_signin_without_a_saved_token_fails_with_the_command() {
  make_signin_case signin-none
  run_signin_in_terminal 0
  [ "$SIGNIN_RC" != 0 ] || fail "a sign-in that saved no token must fail"
  assert_contains "$SIGNIN_OUT" "agy has no sign-in its sandbox can use" "the failure did not say no token was saved"
  assert_contains "$SIGNIN_OUT" "fm-agy-clone.sh signin" "the failure did not give the sign-in command"
  pass "fm-agy-clone.sh signin: a session that saved no token fails and gives the sign-in command again"
}

# Review and promotion -------------------------------------------------------

test_review_diff_and_promote_never_read_an_agy_clone() {
  local out rc
  make_case review
  rc=0; out=$(FM_HOME="$HOME_DIR" "$ROOT/bin/fm-review-diff.sh" "$ID" 2>&1) || rc=$?
  [ "$rc" -ne 0 ] || fail "a review diff of an agy clone must be refused"
  assert_contains "$out" "never inspected with Git" "the review refusal lacked its reason"
  assert_contains "$out" "review branch fm/$ID in the project" "the review refusal did not name the collected branch"
  sed -i 's/^kind=ship$/kind=scout/' "$STATE_REAL/$ID.meta"
  rc=0; out=$(FM_HOME="$HOME_DIR" "$ROOT/bin/fm-promote.sh" "$ID" --mode direct-PR --yolo off 2>&1) || rc=$?
  [ "$rc" -ne 0 ] || fail "promoting an agy scout in place must be refused"
  assert_contains "$out" "cannot become a ship in place" "the promote refusal lacked its reason"
  [ -d "$CLONE/.git" ] || fail "a refused promotion removed the clone"
  grep -qx 'kind=scout' "$STATE_REAL/$ID.meta" || fail "a refused promotion changed the task record"
  pass "fm-review-diff and fm-promote: refuse to read or convert an agy clone in place"
}

# Host package caches ---------------------------------------------------------

# layer_case <name>: make_case plus a prepared package cache for the task and a
# separate user home whose package caches the sandbox may layer. Sets
# USER_HOME, CACHE, and CACHE_WORK.
layer_case() {
  make_case "$1"
  USER_HOME="$CASE/user"
  CACHE="$STATE_REAL/agy-caches/$ID"
  CACHE_WORK="$CACHE.work"
  mkdir -p "$USER_HOME" "$CASE/inbox" "$CASE/tmp"
  printf '{}\n' > "$CASE/settings.json"
}

# add_host_caches: bun and uv caches in the user home, with one package each;
# the other tools have none.
add_host_caches() {
  mkdir -p "$USER_HOME/.bun/install/cache/is-number@7.0.0" "$USER_HOME/.cache/uv/archive-v0"
  printf 'host bun\n' > "$USER_HOME/.bun/install/cache/is-number@7.0.0/index.js"
  printf 'host uv\n' > "$USER_HOME/.cache/uv/archive-v0/wheel"
}

# build_words <bwrap>: prepares the task's package cache and writes the sandbox
# words fm_agy_wrap_words builds for it to $CASE/words, its stderr to
# $CASE/words.err. Returns the build's exit code.
build_words() {
  (
    # shellcheck source=bin/fm-agy-clone-lib.sh
    . "$ROOT/bin/fm-agy-clone-lib.sh"
    fm_agy_cache_prepare "$CACHE" || exit 97
    fm_agy_wrap_words "$1" "$CASE/fakebin/agy" "$CLONE" "$STATE_REAL/$ID.status" "$CASE/inbox" \
      "$HOME_DIR/data/$ID" "$CASE/tmp" "$USER_HOME" "$CASE/settings.json" "$CACHE"
  ) >"$CASE/words" 2>"$CASE/words.err"
}

# in_sandbox <script>: runs <script>, a file in the clone, with bash in agy's
# place inside the sandbox the last build_words built.
in_sandbox() {
  local words
  words=$(cat "$CASE/words")
  eval "$words /bin/bash $(printf %q "$1")" 2>&1
}

# overlay_bwrap: prints a bwrap on this host that builds agy's sandbox and
# mounts an overlay, or nothing.
overlay_bwrap() {
  (
    # shellcheck source=bin/fm-agy-clone-lib.sh
    . "$ROOT/bin/fm-agy-clone-lib.sh"
    bwrap=$(fm_agy_bwrap_resolve "$TMP_ROOT/no-config" 2>/dev/null) &&
      fm_agy_overlay_probe "$bwrap" "$TMP_ROOT" && printf '%s\n' "$bwrap"
  )
}

remove_clone() {
  (
    # shellcheck source=bin/fm-agy-clone-lib.sh
    . "$ROOT/bin/fm-agy-clone-lib.sh"
    fm_agy_clone_remove "$STATE_REAL" "$ID"
  )
}

test_cache_layers_host_caches_read_only_beneath_the_task_cache() {
  local bwrap out rc host words
  bwrap=$(overlay_bwrap)
  [ -n "$bwrap" ] || { echo "skip: no bwrap on this host builds agy's sandbox with an overlay"; return 0; }
  layer_case layers
  add_host_caches
  host="$USER_HOME/.bun/install/cache"
  build_words "$bwrap"; rc=$?
  expect_code 0 "$rc" "building the sandbox with host caches should succeed: $(cat "$CASE/words.err")"
  words=$(cat "$CASE/words")
  assert_contains "$words" "'--overlay-src' '$host' '--overlay' '$CACHE/bun' '$CACHE_WORK/bun' '$CACHE/bun'" \
    "the sandbox did not layer the host bun cache beneath the task's bun folder"
  assert_contains "$words" "'--overlay-src' '$USER_HOME/.cache/uv' '--overlay' '$CACHE/uv'" \
    "the sandbox did not layer the host uv cache beneath the task's uv folder"
  assert_not_contains "$words" "'$CACHE/npm/_cacache'" "the sandbox layered an npm cache the host does not have"
  {
    printf 'host=%q\n' "$host"
    cat <<'PROBE'
b=$BUN_INSTALL_CACHE_DIR
cat "$b/is-number@7.0.0/index.js"
echo task > "$b/new-package" && echo wrote-new
echo changed >> "$b/is-number@7.0.0/index.js" && echo changed-host-package
rm "$UV_CACHE_DIR/archive-v0/wheel" && echo deleted-host-package
if { echo poison > "$host/is-number@7.0.0/index.js"; } 2>/dev/null; then echo host-write-ok; else echo host-write-refused; fi
if { mkdir -p "$host" && echo poison > "$host/planted"; } 2>/dev/null; then echo host-create-ok; else echo host-create-refused; fi
PROBE
  } > "$CLONE/probe.sh"
  out=$(in_sandbox "$CLONE/probe.sh"); rc=$?
  expect_code 0 "$rc" "the sandboxed probe should run: $out"
  assert_contains "$out" "host bun" "a host package did not read through the task's cache"
  assert_contains "$out" "wrote-new" "a new package could not be written to the task's cache"
  assert_contains "$out" "changed-host-package" "a host package could not be changed through the task's cache"
  assert_contains "$out" "deleted-host-package" "a host package could not be deleted through the task's cache"
  assert_contains "$out" "host-write-refused" "the sandbox could write the host cache path"
  assert_contains "$out" "host-create-refused" "the sandbox could create the host cache path"
  [ "$(cat "$host/is-number@7.0.0/index.js")" = "host bun" ] || fail "a host package changed"
  [ "$(cat "$USER_HOME/.cache/uv/archive-v0/wheel")" = "host uv" ] || fail "a host package was deleted"
  [ ! -e "$host/new-package" ] && [ ! -e "$host/planted" ] || fail "a file was added to the host cache"
  [ "$(cat "$CACHE/bun/new-package")" = task ] || fail "the new package did not land in the task's cache"
  [ "$(cat "$CACHE/bun/is-number@7.0.0/index.js")" = "host bun"$'\n'changed ] \
    || fail "the changed package did not land in the task's cache"
  cat > "$CLONE/again.sh" <<'PROBE'
cat "$BUN_INSTALL_CACHE_DIR/new-package"
cat "$UV_CACHE_DIR/archive-v0/wheel" || echo still-deleted
PROBE
  build_words "$bwrap" || fail "rebuilding the sandbox for a relaunch failed: $(cat "$CASE/words.err")"
  out=$(in_sandbox "$CLONE/again.sh"); rc=$?
  expect_code 0 "$rc" "the relaunched probe should run: $out"
  assert_contains "$out" "task" "a relaunch lost the task's own package"
  assert_contains "$out" "still-deleted" "a relaunch brought back a package the task deleted"
  remove_clone || fail "removing the task's clone and cache failed"
  [ ! -e "$CACHE" ] && [ ! -e "$CACHE_WORK" ] || fail "removal left the task's cache or its overlay work folders"
  [ "$(cat "$host/is-number@7.0.0/index.js")" = "host bun" ] || fail "removal changed the host cache"
  pass "agy sandbox: host package caches read through a writable task cache and never change"
}

test_cache_without_host_caches_launches_with_a_plain_task_cache() {
  local bwrap out rc
  bwrap=$(overlay_bwrap)
  [ -n "$bwrap" ] || { echo "skip: no bwrap on this host builds agy's sandbox with an overlay"; return 0; }
  layer_case nohost
  build_words "$bwrap"; rc=$?
  expect_code 0 "$rc" "building the sandbox without host caches should succeed: $(cat "$CASE/words.err")"
  assert_not_contains "$(cat "$CASE/words")" "--overlay" "the sandbox layered a host cache that does not exist"
  [ ! -s "$CASE/words.err" ] || fail "missing host caches printed a warning: $(cat "$CASE/words.err")"
  [ ! -e "$CACHE_WORK" ] || fail "missing host caches still created overlay work folders"
  cat > "$CLONE/probe.sh" <<'PROBE'
mkdir -p "$BUN_INSTALL_CACHE_DIR" && echo task > "$BUN_INSTALL_CACHE_DIR/pkg" && echo wrote
PROBE
  out=$(in_sandbox "$CLONE/probe.sh"); rc=$?
  expect_code 0 "$rc" "the sandbox should launch without host caches: $out"
  assert_contains "$out" "wrote" "the task's cache was not writable without host caches"
  [ "$(cat "$CACHE/bun/pkg")" = task ] || fail "the write did not land in the task's cache"
  remove_clone || fail "removing the task's clone and cache failed"
  pass "agy sandbox: a missing host cache launches with a plain writable task cache"
}

test_cache_layers_fall_back_to_a_plain_task_cache() {
  local rc words
  layer_case fallback
  add_host_caches
  cat > "$CASE/fakebin/bwrap" <<'BWRAP'
#!/bin/bash
if [ "${FM_TEST_NO_OVERLAY:-0}" = 1 ]; then
  for arg; do [ "$arg" = --overlay ] && exit 1; done
fi
exit 0
BWRAP
  chmod +x "$CASE/fakebin/bwrap"
  FM_TEST_NO_OVERLAY=1 build_words "$CASE/fakebin/bwrap"; rc=$?
  expect_code 0 "$rc" "a bwrap without overlays should still build the sandbox: $(cat "$CASE/words.err")"
  words=$(cat "$CASE/words")
  assert_not_contains "$words" "--overlay" "the sandbox layered a host cache with a bwrap that cannot mount an overlay"
  assert_contains "$words" "'--bind' '$CACHE' '$CACHE'" "the sandbox lost its writable task cache"
  assert_contains "$(cat "$CASE/words.err")" "cannot mount an overlay" "the fallback did not say why host caches are not used"
  mkdir -p "$CASE/elsewhere"
  ln -s "$CASE/elsewhere" "$CACHE/uv"
  build_words "$CASE/fakebin/bwrap"; rc=$?
  expect_code 0 "$rc" "a planted cache symlink should still build the sandbox: $(cat "$CASE/words.err")"
  words=$(cat "$CASE/words")
  assert_contains "$words" "'--overlay' '$CACHE/bun'" "the bun folder lost its layer next to a planted symlink"
  assert_not_contains "$words" "'--overlay' '$CACHE/uv'" "the sandbox layered a host cache onto a planted symlink"
  [ -z "$(ls -A "$CASE/elsewhere")" ] || fail "layering wrote through a planted symlink"
  assert_contains "$(cat "$CASE/words.err")" "is not a real folder" "the skipped symlinked folder was not reported"
  pass "agy sandbox: a bwrap without overlays or a symlinked tool folder falls back to a plain task cache"
}

test_collect_copies_the_named_head_records_it_and_removes_the_clone
test_collect_fast_forwards_an_existing_branch
test_collect_refuses_a_head_the_done_line_does_not_name
test_collect_refuses_a_head_missing_from_the_clone
test_collect_refuses_a_non_fast_forward
test_collect_refuses_a_checked_out_branch
test_collect_runs_nothing_planted_in_the_clone
test_collect_refuses_a_task_that_is_not_an_agy_clone
test_teardown_refuses_an_uncollected_clone
test_teardown_removes_a_collected_clone
test_teardown_refuses_a_record_naming_another_path
test_agy_done_line_is_never_delivery
test_review_diff_and_promote_never_read_an_agy_clone
test_signin_refuses_without_a_terminal
test_signin_runs_agy_in_the_sandbox_and_leaves_the_token_owner_only
test_signin_without_a_saved_token_fails_with_the_command
test_cache_layers_host_caches_read_only_beneath_the_task_cache
test_cache_without_host_caches_launches_with_a_plain_task_cache
test_cache_layers_fall_back_to_a_plain_task_cache
