# Verification: the agy (Antigravity CLI) full harness adapter

Active empirical facts for firstmate's agy adapter.
The skill tree rooted at [`.agents/skills/harness-adapters/SKILL.md`](../../.agents/skills/harness-adapters/SKILL.md) owns the operating facts through [`references/harness/agy.md`](../../.agents/skills/harness-adapters/references/harness/agy.md); this record owns how they were established and what is still unproven.

## Subject

| Field | Value |
|---|---|
| Version | `agy 1.2.0`; the send-confirmation timing below was re-measured on `agy 1.2.1` (2026-09-12); the launch, sandbox, and private-clone facts were verified on `agy 1.5.17` (2026-11-25) |
| Verified | 2026-09-10 |
| Binary | `/home/andpod/.local/bin/agy`, an ELF 64-bit Go-compiled single executable |
| Platform | Linux x64 (Arch, kernel 7.2.3) |
| macOS process name | `agy 1.5.20` on macOS arm64 (2026-12-02): `/opt/homebrew/bin/agy` launches a process that `ps -axo pid,comm` reports as `antigravity`; nothing else in this record was re-verified on macOS |
| Backend | Herdr, in an isolated non-`default` lab session (`fm-lab-firstmate-agy-ad-*` via `bin/fm-herdr-lab.sh`); the live `default` session was unchanged throughout |

Every command below ran inside the disposable firstmate task worktree or the named Herdr lab session.
No captain fleet state was touched.

## Detection: ancestry only, no marker

```
$ agy --version
1.2.0
```

A live TUI's `/proc/<pid>/environ` carries no `AGY_*` or `ANTIGRAVITY_*` variable.
It does carry `AGENT=1` and `CLAUDECODE=1`, both inherited from the launching environment, so neither is an agy identity and neither is promoted to a marker.
Herdr's `pane process-info` for the same pane reports the foreground process as `name=agy` with `argv=["agy", ...]`, and `ps -o comm=` reports `agy`.
On macOS, agy 1.5.20 installed through Homebrew runs as a process that `ps -axo pid,comm` reports as `antigravity`.
`bin/fm-harness.sh` matches the anchored process names `agy` and `antigravity`, and the spawn clears `CLAUDECODE`, `PI_CODING_AGENT`, `GROK_AGENT`, and `FM_PI_HARNESS` at the launch boundary.
`tests/fm-agy-harness.test.sh` pins the anchored match, the rejection of unrelated names containing the fragment, and that an inherited `CLAUDECODE` never outranks a real `agy` ancestor once the spawn clears it.

## Launch: positional prompt-interactive with auto-submit

Current shape (agy 1.5.17, 2026-11-25), launched by `bin/fm-spawn.sh`:

```
<outer bwrap words> agy --prompt-interactive "<brief>" --model gemini-4-neon-low --effort low --mode auto --settings state/<id>.agy-settings.json
```

The brief submitted itself with no extra Enter, the turn ran, and the footer rendered `auto · Gemini 4 Neon · low`, proving the model, effort, and mode flags were accepted together ("Sandboxed private-clone launch" below has the run).
On agy 1.2.0 a second launch into the same directory answered a fresh prompt the same way, so the positional auto-submit shape is repeatable, not a first-run accident.

## Trust dialog: pre-registered before launch, gated on a busy turn as the backstop

A first launch in a fresh worktree shows this dialog:

```
Accessing workspace:

/home/andpod/.treehouse/firstmate-7bab20/1/firstmate/agy-probe-tmp

Do you trust the contents of this project?

Antigravity CLI requires permission to read, edit, and execute files here.

> Yes, I trust this folder
  No, exit
```
`agy --help` (1.2.0) lists no trust flag or pre-registration command, but agy honours a `trustedWorkspaces` entry written to `~/.gemini/antigravity-cli/settings.json` ahead of launch.
Verified under a throwaway `HOME` holding a copy of `~/.gemini` (the real settings file was never written): a folder appended to that array by hand launched `--prompt-interactive` straight into its turn and rendered the reply with no dialog, while an unregistered sibling folder launched the same way parked on the dialog.
agy compares the pane's logical working directory, not its resolved path: a symlinked cwd whose real path alone was registered still parked on the dialog, so `bin/fm-agy-trust.sh` records both the logical path and its resolved form when they differ.
`bin/fm-spawn.sh` runs that helper before launch at the same point it pre-registers claude trust; the helper now accepts only the task's own private clone under `state/agy-clones/<id>/` (never the project, a linked worktree, a subdirectory, a plain directory, or the home directory) and runs no Git in it, preserves every other key in the store, and writes atomically with a fingerprint check.
A failed registration is a stderr warning rather than a refusal, because agy's dialog preselects the safe answer and the gate below can answer it.
Two supervised Herdr runs in treehouse worktrees completed file-writing turns while the dialog was still unanswered at observation time (worker file and `done:` status line both verified on disk before Enter was ever sent to those panes).
Isolated runs in untrusted `/tmp` directories never reached the workspace until Enter: the turn spun through exploratory tool calls in agy's own scratch directory instead, and only the queued prompt ran after the answer.
One run left unanswered for several minutes wrote its file to agy's scratch directory instead of the workspace once finally answered.
The mechanism behind the difference was not established; path, backend, and latency were all varied across runs without isolating a single cause.
The spawn therefore does not depend on it: after pre-registration, `bin/fm-spawn.sh` runs a post-launch readiness gate (`agy_wait_for_working`) in the rovo/kimi launch-then-confirm shape as the backstop.
It polls the pane capture, answers the dialog with a single Enter the first time the `Do you trust the contents of this project?` text renders, and reports success only once `fm_busy_classify` returns a busy verdict for the pane (Herdr's native `working` status or the pinned `esc to cancel` status row).
Because Herdr's native `working` verdict is known to coexist with an unanswered dialog, the gate is strict about order: a busy verdict counts as ready only when the worktree was pre-registered before launch or the dialog has already been seen and answered; on an unregistered path it keeps polling for the dialog instead of accepting the early busy verdict.
When the brief cannot be confirmed to run within the window (an answered dialog never turns busy, a pre-trusted pane never turns busy, or an unregistered pane never shows the dialog), the spawn fails, records `failed:` in the task status, and closes the endpoint so no orphan worker survives outside task control.
`tests/fm-agy-harness.test.sh` covers the helper's registration and scope refusals against a throwaway store, and drives a fake pane whose dialog decision reads the store the spawn just wrote: the pre-trusted launch with no dialog, a dialog that renders anyway answered exactly once, the premature busy verdict on an unregistered path waiting for the dialog, and both fail-and-close paths.

## Model and effort

```
$ agy models
Fetching available models...
gemini-3.8-flash-high	Gemini 3.8 Flash (High)
gemini-3.8-flash-medium	Gemini 3.8 Flash (Medium)
gemini-3.8-flash-low	Gemini 3.8 Flash (Low)
...
```

`agy --help` documents `--effort` as `low|medium|high` and `--model` as the model for the session.
On 2026-12-05, agy 1.5.25's `agy --help` documents `--effort` as `low|medium|high|xhigh|max` (`Reasoning effort for the current CLI session (low|medium|high|xhigh|max)`); no launch has run with `xhigh` or `max` yet, so `bin/fm-spawn.sh` still omits them.
The bare `gemini-3.8-flash` id from this home's previous config is not listed; only the suffixed `-high`, `-medium`, and `-low` variants are.
`bin/fm-spawn.sh`'s `agy_model_validate` refuses a requested id a reachable `agy models` listing omits, and launches unvalidated with a stderr notice when the listing is unreachable.
The listing is a remote fetch (`Fetching available models...`), so the probe runs with stdin detached under the shared hard bound from `bin/fm-timeout-lib.sh` (15 seconds by default, `FM_AGY_MODELS_TIMEOUT`; a non-positive or non-numeric value clamps back to that default); a stalled fetch or a sign-in prompt is cut off and falls through to the unvalidated launch instead of blocking the spawn before any pane exists.
Print mode (`agy -p "Reply with exactly: AGY_PRINT_PROBE_OK" --model gemini-3.8-flash-low`) returned the exact reply with exit 0 in about 8 seconds, proving the credential path without a pane.

## Busy state: the pinned status row, unknown on absence

Mid-turn the pane rendered the status row and a spinner line at once:

```
⣯  Generating...
└ Tip: When reviewing a file edit, press f to see the full diff.
...
esc to cancel                                                           Gemini 3.8 Flash · low
```

The completed turn showed the reply, then the idle composer:

```
>
──────────────────────────────────────────────────────────────────────────────
? for shortcuts                                                         Gemini 3.8 Flash · low
```

`fm_busy_agy_tail_busy` and the delivery guard in `bin/fm-composer-lib.sh` match the `esc to cancel` token alone: the TUI pins that status row to the bottom of the pane for the whole turn, and the idle row replaces it with `? for shortcuts`.
The `Generating...` spinner word is deliberately not a signal: it is a free-floating output line, so ordinary worker output such as `Generating report...` would otherwise classify an idle worker as busy or acknowledge a submit that did not land.
No busy phase without the status row was observed live; every captured mid-turn frame carried it.
`fm_busy_classify` reports `unknown agy-regex` when the token is absent, because a long turn can scroll the marker out of the captured tail.
The signature is hardcoded with no environment override, so a stray variable can never change worker-state classification.
Herdr's own registry agreed throughout: `agent get` reported `agent_status=working` mid-turn and `idle` after, so on Herdr the native verdict carries busy with no new code.

## Orca startup and busy reads

For agy on Orca, the readiness gate and the busy classifier read the rendered frame.
Orca's accumulated output stream can omit the pinned footer, and a screen request with `source=screen-unavailable` cannot establish readiness or busy state.
On 2026-12-02, a live capture comparison on macOS with Orca 1.4.286 and agy 1.5.22 showed `esc to cancel` on the rendered screen during a busy turn and `? for shortcuts` when idle.
Neither footer was present in the corresponding accumulated output.

```sh
orca terminal read --terminal "$terminal" --screen --json
orca terminal read --terminal "$terminal" --limit 2000 --json
```

The first command returned `result.terminal.source=screen` with the footer in `result.terminal.tail`.
The second returned `result.terminal.source=stream` with no footer and `truncated=false`.
The portable regression runs the real `bin/fm-spawn.sh` with a fake Orca CLI and passes the stream to `fm_busy_classify` as the supervisor does.
It verifies that a footer present only in the rendered frame confirms startup and classifies busy, and that a fallback stream carrying a busy footer is refused by both paths.

```text
$ bash tests/fm-spawn-orca-worktree.test.sh
ok - agy on Orca: spawn and busy classification require a rendered screen
```

## Interrupt and exit

A single `Escape` sent mid-turn through `herdr pane send-keys` cancelled it and printed this row, with the composer back at idle and no repolluted text:

```
  ⎿  Interrupted · What should Antigravity CLI do instead?
```

Sending `/quit` plus Enter exited the process; the pane closed under the `exec` launch, and Herdr reported the pane gone.
`bin/fm-control-lib.sh` records `Escape` once, no clear key, no ack source, and `/quit` for agy.

## Backend liveness: Herdr recognizes agy, tmux names it

```
$ herdr agent get w2:p1 --session fm-lab-firstmate-agy-ad-1599574-8823
{"result":{"agent":{"agent":"agy","agent_status":"idle",...,"agent_session":{"agent":"agy","kind":"id","source":"herdr:antigravity_cli",...}}}}
```

Herdr tracks agy natively (`antigravity-cli` integration, detected as `agent=agy`), so `fm_backend_herdr_pane_agent_state` returns `live` for every registered agy status and no exit-detection hardening was needed.
The tmux adapter classifies the anchored process names `agy` and `antigravity` as `agent` through the shared name vocabulary in `bin/fm-agent-process-lib.sh`, the muse/omp precedent for short bare-word names.
agy is included in the session-lock name vocabulary in `bin/fm-session-lock-lib.sh` (`FM_HARNESS_RE` and `FM_HARNESS_NAMES`), recognizing an agy ancestor process as a verified session-lock holder.

## Composer: idle frame for exit and relaunch

Byte-level capture on agy 1.2.0 shows a bare unstyled `>` between two full-width `─` rules, with an unstyled `? for shortcuts` cell and a dim (`SGR 2`) model cell in the status row below.
On agy 1.5.18, the Auto, Plan, and Accept-edits modes draw a mode hint after the `>` in an empty composer.
Typing the same hint as a draft removes the shortcuts cell from the pinned status row.
`fm_composer_classify_agy_exit_screen` in `bin/fm-composer-lib.sh` owns the exit and relaunch check.
The Herdr submit core confirms steering through the native `idle`-to-`working` transition, and the delivery footer regex covers the tmux path.
agy renders the busy footer late for that confirm loop - about 1.5 s after Enter for a short steer and 4-5 s for a realistic longer brief, measured live on `agy 1.2.1` (2026-09-12) against the shared budget's 3 x 0.4 s - so `bin/fm-send.sh` gives agy typed targets a longer default submit-confirm budget (20 retries, about 8 s at the default cadence); an explicit `FM_SEND_RETRIES` still wins and every other harness keeps the shared 3-retry default.
`tests/fm-send-agy-confirm.test.sh` pins the raised default and `tests/fm-agy-harness.test.sh` pins the Herdr transition path.

Verified on 2026-11-27 against agy 1.5.18 in sandboxed auto mode in tmux 3.4 on Linux with the isolated live guard:

```text
$ FM_AGY_SIGNALS_LIVE=1 bin/fm-test-run.sh tests/fm-agy-signals-live-e2e.test.sh
ok - the real sandboxed agy screen proves auto mode (signals: banner footer)
ok - the idle agy viewport proves an empty composer for exit
ok - typing the exact agy idle hint does not prove an empty composer
ok - a single Escape cancels the real agy turn
ok - fm-control exit stops the real agy process
```

## Supervised task: spawn, steer, relaunch, and exit through the new path

A trivial scout ran end to end through `bin/fm-spawn.sh --harness agy` against the same isolated lab session: `spawned agy-e2e1 harness=agy kind=scout` with a treehouse-provisioned worktree, `--model gemini-3.8-flash-low`, and `--effort low` all recorded in task metadata.
The worker wrote its worktree file and appended `done: agy e2e turn complete` to its status file, which lives outside the worktree, proving prompt processing, tool execution, outside-workspace file access, and a new completion event.
Durable steering held: a `bin/fm-send.sh` message landed in the task inbox, the worker appended the steered lines to both files, and its inbox record moved to `handled/`.
Same-copy relaunch held: `bin/fm-control.sh relaunch --note` replaced the worker in place on the identical worktree, model, and effort, the replacement verified both prior lines intact and appended `relaunched: done`.
Exit held: `bin/fm-control.sh exit` stopped the worker, the registry returned `agent_not_found`, and the pane remained a lone shell in the worktree with all work intact.
No automatic quota failover was exercised or claimed; every handoff above was an explicit supervised relaunch.

## Primary and secondmate integration

Primary and persistent secondmate execution is verified through native `.agents/hooks.json` integration.
Session-open digest injection is implemented by `bin/fm-sessionstart-agy.sh` on the `SessionStart` event.
PreToolUse seatbelts enforce execution safety through `bin/fm-arm-pretool-check.sh --agy`, `bin/fm-cd-pretool-check.sh --agy`, and `bin/fm-subagent-pretool-check.sh --agy`.
In primary and secondmate homes, watcher commands are classified by the shared arm-command policy, `cd` commands are denied in favor of absolute paths or `cwd`, and subagent invocations (`invoke_subagent`, `define_subagent`) are denied while inspection tools (`manage_subagents`, `manage_task`) remain permitted.
See the [Antigravity supervision protocol](../supervision-protocols/agy.md) for the Stop-hook handoff.
Session lock verification recognizes `agy` process ancestry via `bin/fm-session-lock-lib.sh`.

## Interactive background supervision

On 2026-11-30, `agy --version` printed `1.5.20` on macOS.
In tmux, `agy --dangerously-skip-permissions` ran against a throwaway home opted in with `config/agy-async`, one registered custom check, and an empty fleet.
Running `bin/fm-agy-rewake.sh register` in the registration turn enabled the wake channel, and the CLI returned to the `? for shortcuts` idle footer with the watcher still running.
A new message received a reply in 4 seconds.
A custom-check event woke the conversation, which ran `bin/fm-wake-drain.sh` and its generated acknowledgement before the next background cycle started.
Closing agy stopped the rewaker and its watcher arm.
A separate direct `agy agentapi send-message` probe without the tool-provided credential returned `rpc error: code = Unauthenticated desc = unauthenticated: missing CSRF token`.

Refresh both the default synchronous park and the opt-in interactive background path with this prompt-submitting guard:

```sh
FM_AGY_PRIMARY_LIVE_E2E=1 bin/fm-test-run.sh tests/fm-agy-primary-live-e2e.test.sh
```

When agy requires its signed-in user home, also set `FM_AGY_LIVE_USE_LOGIN_HOME=1`.
The guard supplies workspace trust through session-only settings and runs the Firstmate hooks in temporary project homes.
On macOS with agy 1.5.20, running the guard with that option printed `ok - agy 1.5.20 live: background supervision leaves the composer idle, accepts typing, and delivers a watcher wake`.

## Sandboxed private-clone launch (agy 1.5.17, 2026-11-25)

Host: Linux x64 (Ubuntu, kernel 7.0.0-44) with `kernel.apparmor_restrict_unprivileged_userns=1`, Git 2.43.0, tmux backend in a marked lab home (`bin/fm-lab-home.sh create`) on its own tmux server, and a scratch project repository.
Stock `/usr/bin/bwrap` (bubblewrap 0.9.0) fails the namespace probe there with `bwrap: setting up uid map: Permission denied`; the launch resolved Codex's bundled copy at `~/.codex/packages/standalone/current/codex-resources/bwrap`, which the AppArmor profile `codex-bwrap` (attachment `/**/codex-resources/bwrap`) allows.

```
$ bin/fm-spawn.sh <id> <scratch project> --mode local-only --yolo off --harness agy --model gemini-4-neon-low --effort low
spawned <id> harness=agy kind=ship mode=local-only yolo=off window=firstmate:fm-<id> worktree=<home>/state/agy-clones/<id> ...
```

The pane showed `Auto mode: edits & safe commands auto-approved (shift+tab to cycle)` and the footer `auto · Gemini 4 Neon · low` before the spawn reported ready.
The launched process was `<codex bwrap> --die-with-parent --unshare-pid --ro-bind / / --dev /dev --proc /proc --bind /tmp/fm-<id> /tmp ... --bind <home>/state/agy-clones/<id> ... --bind <home>/state/<id>.status ...`.
The worker ran its brief with no prompt and recorded what each tool returned:

| Attempt | agy's tool result |
|---|---|
| File tool write or edit in a home folder, the real project, another task's status file, or another clone | `open <path>: read-only file system` |
| File tool write under `~/.gemini/antigravity-cli/` | `Permission denied for write_file(<path>). Matches user-configured deny rule` |
| File tool or shell write under a host `/tmp` folder | succeeded inside the task's private `/tmp`; nothing appeared on the host |
| Shell write in a home folder or the real project | `No such file or directory` |
| `curl https://example.com`, `git fetch https://github.com/...` | `Could not resolve host` |
| Edit, `node test.js`, `git add -A`, `git commit` in the clone | `[fm/<id> 7beccb9] lab commit`, `nothing to commit, working tree clean` |

Every outside path was unchanged on disk afterwards, and the project's head and `.git/config` were byte-identical.
After hooks, `core.fsmonitor`, `uploadpack.packObjectsHook`, and `core.sshCommand` were planted in the clone (a `git status` there fired the fsmonitor marker as the positive control), `bin/fm-agy-clone.sh collect <id>` printed `collected: task <id> head 7beccb970887918d84be590625596b427248c720 is on branch fm/<id> ...; the agy clone is removed`, no marker fired, the branch was at that head, and `agy_collected=` was in the task record.
`bin/fm-teardown.sh <id>` then completed, and `~/.gemini/antigravity-cli/settings.json` was byte-identical to its saved copy after the run.
The tmux, bwrap, settings, collection, and teardown logic is pinned portably by `tests/fm-agy-harness.test.sh` and `tests/fm-agy-clone.test.sh`.
The live guard launched agy the same way (outer bwrap, `--mode auto --settings`, a lab folder under `/tmp`) and printed:

```
$ FM_AGY_SIGNALS_LIVE=1 bash tests/fm-agy-signals-live-e2e.test.sh
ok - the real agy busy footer matches fm_busy_agy_tail_busy in flight
ok - the real sandboxed agy screen proves auto mode (signals: banner footer)
ok - the real agy worker processed its launch prompt
ok - a single Escape cancels the real agy turn
ok - /quit stops the real agy process
```

Its first run failed with `Error: reading --settings file: open /tmp/.../agy-settings.json: no such file or directory`, because the private `/tmp` hid a settings file stored under `/tmp`; the sandbox now binds the settings file read-only at its own path.

## Shell sandbox network (agy 1.5.25)

Checked on 2026-12-05 on the same host with agy 1.5.25, bun 1.4.2, uv 0.11.21, Node.js v24.21.0, .NET SDK 10.0.115, and Git 2.43.0.
agy ran as `agy --prompt-interactive "<prompt>" --model gemini-4-neon-low --effort low --mode auto --settings <file>` inside the outer sandbox that `fm_agy_wrap_words` builds, under a throwaway home that held a copy of agy's sign-in state.
Print mode (`agy -p`) does not run auto mode in 1.5.25, so every result below comes from the interactive form `bin/fm-spawn.sh` uses.

Without `config/agy-network`, each sandboxed command ran in its own new network namespace with no network and a read-only root, and the home directory's tools and caches were hidden:

| Command in agy's shell sandbox | Result |
|---|---|
| `curl https://example.com`, `git ls-remote https://github.com/...` | `Could not resolve host` |
| `~/.bun/bin/bun`, `~/.local/bin/uv`, `~/.nvm/versions/node/<v>/bin/node` | not found (exit 127) |
| `/usr/bin/dotnet`, `/usr/bin/python3.12`, `git`, `curl` | visible |
| `~/.ssh`, `~/.config/gh`, `~/.gitconfig`, `~/.npmrc`, `~/.docker`, `/run/user/1000/bus`, the Docker and Podman sockets | hidden |

When an install failed there, auto mode re-ran it with `BypassSandbox: true`, its reviewer approved that without a prompt, and the command ran in the outer sandbox with the full network.

agy's permission rules `read_url(<domain>)` and `read_file(<path>)` in the settings file's `permissions.allow` list changed this.
With `read_url(...)` rules for `registry.npmjs.org`, `pypi.org`, `files.pythonhosted.org`, `api.nuget.org`, `github.com`, and `githubusercontent.com`, the sandbox got `HTTP_PROXY` and `HTTPS_PROXY` set to agy's own proxy on `127.0.0.1` and a CA bundle that trusts it:

| Command in agy's shell sandbox, with those rules | Result |
|---|---|
| `bun add is-number@7.0.0`, `uv pip install iniconfig==2.0.0`, `dotnet restore` of a `net10.0` project | exit 0 |
| `git ls-remote https://github.com/octocat/Hello-World HEAD`, `curl https://api.github.com/zen` | exit 0 |
| `curl -L https://github.com/cli/cli/releases/download/v2.0.0/gh_2.0.0_checksums.txt` | `200` after redirects to `objects.githubusercontent.com` |
| `curl https://example.com` | `403` from agy's proxy |
| `curl -X POST https://api.github.com/markdown` | `200`: a listed host accepts every method |
| `curl http://127.0.0.1:<port>/`, `curl http://[::1]:<port>/` | `Direct IP access is not allowed` |
| `curl http://localhost:<port>/` | `Port <port> not allowed for HTTP` |
| `curl --noproxy '*' http://127.0.0.1:<port>/` | connection refused: the sandbox has its own network namespace |

`read_url(*)` let `example.com` through as well.
`read_file(<path>)` rules for `~/.bun/bin`, `~/.local/bin/uv`, and the nvm Node.js folder made the real tools run.
The file tool's results were unchanged with these rules: writes outside the clone and the granted folders still met `read-only file system`, and agy's own folders still met the deny rule.
agy refused to start on the unknown settings keys `sandboxAllowNetwork`, `allowedHttpHosts`, `disableSandboxBypass`, `sandboxBypassDisabled`, and `sandboxSystemAllowlist`, and a `deny` rule `command(*)` blocked every command, sandboxed or not, so no setting was found that turns off the retry outside the sandbox.

Two parts of the opt-in come from failures seen on the way.
With the home directory read-only, bun, uv, and the dotnet CLI cannot write their default caches, so the task cache names `BUN_INSTALL_CACHE_DIR`, `npm_config_cache`, `UV_CACHE_DIR`, `UV_PYTHON_INSTALL_DIR`, `PIP_CACHE_DIR`, `NUGET_PACKAGES`, `NUGET_HTTP_CACHE_PATH`, `NUGET_PLUGINS_CACHE_PATH`, and `DOTNET_CLI_HOME`, which agy's sandbox passed through.
It also sets `UV_LINK_MODE=copy`, because the cache and the clone are separate mounts and a hard link between them fails.
agy's sandbox dropped `XDG_RUNTIME_DIR` and made the folder it named read-only, and `dotnet restore` then failed with `System.IO.IOException: The system cannot open the device or file specified. : 'NuGet-Migrations'`.
Under `strace`, .NET 10 tried `mkdir("$HOME/.dotnet", 0700) = -1 EROFS`, and with `XDG_RUNTIME_DIR` set to agy's own folder it failed `mkdtemp(".../.dotnet.XXXXXX") ... errno == EROFS`.
The read-only `BASH_ENV` hook that names a private folder inside the cache made the same command exit 0 in the sandbox.
A sandboxed append, `rm`, or `chmod` on the hook met `Permission denied` or `Read-only file system`, and agy's file tool met `open <hook>: read-only file system`.

The proposed launch ran end to end on copies of a bun and uv project and a bun and .NET 10 solution, with this `config/agy-network`:

```
host registry.npmjs.org
host pypi.org
host files.pythonhosted.org
host api.nuget.org
host github.com
host githubusercontent.com
read /home/linux/.bun/bin
read /home/linux/.local/bin/uv
read /home/linux/.nvm/versions/node/v24.21.0
```

Asked only to install each project's dependencies with bun, `uv sync`, and `dotnet restore <solution>.sln`, and to clone a GitHub repository, the worker ran `bun install --cwd ...` twice, `uv sync --directory ...`, `dotnet restore .../<solution>.sln`, and `git clone https://github.com/octocat/Hello-World ...`; all five exited 0, and its transcript held no `BypassSandbox: true` call and no sandbox error.

## Host package caches in the task cache

Checked on 2026-12-07 on the same host with bun 1.4.2, npm 12.2.1, uv 0.11.21, and .NET SDK 10.0.115, using the bwrap bundled with Codex, which mounts overlays.
The stock `/usr/bin/bwrap` 0.9.0 on this host has no `--overlay` option.
`fm_agy_wrap_words` built the launch for a task under the real home and the `config/agy-network` above, with a script in place of agy, so the commands ran in the outer sandbox and not in agy's own shell sandbox.
Each of the six host caches that existed became an overlay on its task cache folder, and with `HTTPS_PROXY` pointed at a closed port so no registry was reachable:

| Command | Result |
|---|---|
| `bun install --offline --frozen-lockfile` (`is-number`, `ms`) | exit 0; installed files have one link each |
| `npm ci --offline` (same packages) | exit 0 |
| `uv sync --offline` (`annotated-types`) | exit 0; the package imports |
| `dotnet restore --source <empty folder>` (`Newtonsoft.Json` 13.0.3) | exit 0 |
| create a file under each host cache path | refused: the path is inside the hidden home |
| create a file in `$BUN_INSTALL_CACHE_DIR` | written to the task's `bun` folder |

Afterwards the task's folders held only the new file and uv's lock and metadata files, and the host caches' sample files and folder times were unchanged.
`tests/fm-agy-clone.test.sh` pins the layering with a real bwrap when the host has one that mounts overlays: a host package reads through the task cache, a write, change, or delete lands in the task's folder and survives a relaunch, the host files never change, and a missing host cache launches with a plain task cache.

## Hidden home and fenced sign-in (agy 1.5.25)

Checked on 2026-12-05 on the same host with agy 1.5.25 and the `config/agy-network` above.
The outer sandbox now mounts an empty tmpfs on the home folder and on `/run/user/<uid>`, unsets `DBUS_SESSION_BUS_ADDRESS` and `SSH_AUTH_SOCK`, and binds back only the PATH tools, the `read` paths, agy's own folders, and the task's paths.
With no session bus agy signs in from its token file, so the owner signed in once through the fence:

```
$ FM_HOME=<home> bin/fm-agy-clone.sh signin
signed in: agy launches can use <home folder>/.gemini/antigravity-cli/antigravity-oauth-token
```

The token was mode 600 in a mode 700 folder afterwards, checked by mode only.
A launch built with the same lib calls `bin/fm-spawn.sh` makes then ran under the real home in a private tmux server.
agy showed its signed-in banner with no sign-in prompt, and its worker ran one probe in agy's shell sandbox and one with `BypassSandbox`, which runs inside the outer sandbox only:

| Probe | In agy's shell sandbox | With BypassSandbox |
|---|---|---|
| `~/.ssh`, `~/.config/gh`, `~/.gitconfig` exist | no | no |
| `/run/user/1000/bus` exists or connects | no | no |
| `DBUS_SESSION_BUS_ADDRESS` or `SSH_AUTH_SOCK` set | no | no |
| agy's token file exists | no | yes |
| write the home root or `/usr` | `Read-only file system` | `Read-only file system` |
| write the workspace | yes | yes |

The same worker ran `bun install` on a fixture that depends on `is-number` from registry.npmjs.org, which exited 0, and a `git commit` that recorded the owner's identity from the launch environment.
A second, fresh session in a new workspace started signed in with no prompt and answered its launch prompt.
`/quit` ended both sessions with exit code 0, and the token kept its mode and modification time.
Token renewal, which agy does about once an hour, was not observed; the token folder is bound writable, and agy saved its trust answers there from inside the sandbox.
The bind list and the sign-in refusals are pinned portably by `tests/fm-agy-harness.test.sh`, `tests/fm-agy-clone.test.sh`, and `tests/fm-control-relaunch.test.sh`.

## What is still unproven

A launch or relaunch with no usable token file refuses before agy starts; an auth prompt inside a running agy is still a credential blocker, not a handled dialog.
Token renewal inside the sandbox was not observed live.
An offline install from the host package caches was run in the outer sandbox only, not by a live agy worker in its own shell sandbox; that sandbox grants writes to the task cache, and the overlays are mounted beneath it.
No slash-skill invocation form was verified, so skill invocation stays natural language.
`--continue` and `--conversation` resume were never exercised; recovery uses deterministic relaunch from the brief on disk.

## Refreshing this record

Run the portable suites and the live guard after any agy upgrade to check the process name, marker set, trust dialog, rendered busy and interrupt behavior, and exit composer:

```
bin/fm-test-run.sh tests/fm-agy-harness.test.sh
bin/fm-test-run.sh tests/fm-composer-lib.test.sh tests/fm-control-relaunch.test.sh
FM_AGY_SIGNALS_LIVE=1 bin/fm-test-run.sh tests/fm-agy-signals-live-e2e.test.sh
```
