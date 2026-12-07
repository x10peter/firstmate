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
# inside an outer bubblewrap namespace (fm_agy_fence_words, fm_agy_wrap_words):
#   - / read-only, a fresh /dev and /proc, and its own PID namespace, so no
#     process it starts outlives the launch;
#   - the home hidden by default: an empty tmpfs, with only the PATH folders
#     under it, the config/agy-network read paths, agy's executable, agy's own
#     folders, and the task's paths bound back, so the home's credentials and
#     secrets (ssh keys, Git and gh config, tokens) are not there to read;
#   - the user's runtime folder an empty tmpfs and the session-bus and ssh
#     agent variables unset, so the session bus, the keyring, and the other
#     user sockets are not reachable by path;
#   - the per-task temp root bound on /tmp;
#   - read-write only for the clone, the task's status file, steering inbox,
#     and data folder, and agy's own three folders (its sign-in token, trust
#     store, and cache), which the settings file's deny rules keep the model
#     from writing;
#   - the firstmate-owned instruction files inside the data folder and the
#     settings file read-only, each bound at its own path;
#   - the network left shared, because agy reaches its model through it.
# The fence applies to every command agy runs, including one agy's auto mode
# re-runs outside its own shell sandbox. With no session bus, agy keeps its
# sign-in in a token file (fm_agy_token_path), not the desktop keyring; a launch
# refuses until that file exists (fm_agy_signin_check), and
# `fm-agy-clone.sh signin` writes it from the same fence. Inside the fence the
# token is as readable as agy's own folders, so a command agy runs can read
# agy's sign-in, but no other secret of the home.
# The settings file (fm_agy_settings_write) grants the file tool the four task
# paths, denies agy's own folders, and sets allowNonWorkspaceAccess so an
# outside write meets the kernel's read-only mount instead of parking the
# worker on a prompt.
#
# THE SHELL SANDBOX NETWORK (fm_agy_network_rules). agy's own auto-mode shell
# sandbox (1.5.25) runs each command in a fresh network namespace with no
# network, and hides the home directory, so a package install there fails and
# auto mode retries it outside that sandbox, in this outer namespace, with the
# full network. config/agy-network is the opt-in that lets those installs run
# inside agy's sandbox instead: each `host <domain>` line becomes a
# read_url(<domain>) rule, which routes the sandbox through agy's own proxy for
# that domain and its subdomains only, and each `read <path>` line becomes a
# read_file(<path>) rule, which shows a tool installed under the home directory
# inside the sandbox. With the file present, the task also gets a disk-backed
# package cache (fm_agy_cache_path), bound read-write here, granted to the file
# tool, and named by the cache variables fm_agy_wrap_words sets, so a tool's
# default cache under the hidden home is never needed. agy's sandbox drops
# XDG_RUNTIME_DIR and makes the folder it named read-only, and .NET 10 then
# wants a writable $HOME/.dotnet for its named locks, so the cache also gets a
# shell hook (fm_agy_cache_env_path, named by BASH_ENV) that points
# XDG_RUNTIME_DIR at a private folder inside the cache when it is unset. The
# hook sits beside the cache, never inside it, so it stays read-only to every
# command agy runs. docs/configuration.md owns the file format;
# docs/verification/agy.md owns the evidence.
#
# HOST PACKAGE CACHES (fm_agy_cache_layer_words). Each tool folder of the task
# cache is an overlay whose read-only lower layer is the host user's own cache
# for that tool (fm_agy_host_caches) and whose upper layer is the task's
# folder, so a package already on the host installs with no download, a
# missing one still comes from the config/agy-network hosts, and every write,
# delete, or replace lands in the task's folder: overlayfs never writes a lower
# layer, and the host cache path itself stays behind the hidden home. A bind
# alone would leave bun, npm, and uv without the writable cache they need, and
# a copy would cost the whole cache's size per task. The overlay work folders
# sit beside the cache, outside the sandbox. A host cache that is absent, a task
# folder that is not a real folder, or a bwrap that cannot mount an overlay
# (fm_agy_overlay_probe) leaves that folder a plain task cache, as before.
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
#   agy-caches/<id>/          the task's package cache, created only when
#                             config/agy-network exists, kept across relaunches,
#                             removed with the clone
#   agy-caches/<id>.bash-env  the cache's read-only shell hook, rewritten on
#                             every launch and relaunch, removed with the clone
#   agy-caches/<id>.work/     the cache overlays' work folders, outside the
#                             sandbox, removed with the clone
# Meta keys (state/<id>.meta, last value wins):
#   workspace=agy-clone       the task's worktree= is a private agy clone
#   agy_collected=<sha>       collection copied this head into the project

_FM_AGY_CLONE_LIB_DIR=$(d=${BASH_SOURCE[0]%/*}; [ "$d" != "${BASH_SOURCE[0]}" ] || d=.; cd "${d:-/}" && pwd)
# shellcheck source=bin/fm-timeout-lib.sh
. "$_FM_AGY_CLONE_LIB_DIR/fm-timeout-lib.sh"

FM_AGY_WORKSPACE='agy-clone'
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

fm_agy_cache_path() {  # <state> <id>
  printf '%s/agy-caches/%s' "$1" "$2"
}

fm_agy_cache_env_path() {  # <cache-dir>
  printf '%s.bash-env' "$1"
}

fm_agy_cache_work_path() {  # <cache-dir>
  printf '%s.work' "$1"
}

# Prints one "<task-cache-folder><TAB><host-cache>" pair per line: each folder
# a cache variable in fm_agy_wrap_words names (relative to the task cache), and
# the matching tool's default cache under <home>.
fm_agy_host_caches() {  # <home>
  local home=${1%/}
  printf '%s\t%s\n' \
    bun "$home/.bun/install/cache" \
    npm/_cacache "$home/.npm/_cacache" \
    uv "$home/.cache/uv" \
    uv-python "$home/.local/share/uv/python" \
    pip "$home/.cache/pip" \
    nuget/packages "$home/.nuget/packages"
}

# 0 when <bwrap> can mount the overlay fm_agy_cache_layer_words uses, tried in
# a scratch folder under <dir>, on the same filesystem as the task layers.
fm_agy_overlay_probe() {  # <bwrap> <dir>
  local scratch rc=1
  scratch=$(mktemp -d "$2/.probe.XXXXXX") || return 1
  if mkdir "$scratch/lower" "$scratch/upper" "$scratch/work" "$scratch/mnt"; then
    fm_run_timed "$FM_AGY_BWRAP_PROBE_SECS" "$1" --die-with-parent --unshare-pid \
      --ro-bind / / --dev /dev --proc /proc \
      --overlay-src "$scratch/lower" --overlay "$scratch/upper" "$scratch/work" "$scratch/mnt" -- /bin/true \
      </dev/null >/dev/null 2>&1 && rc=0
  fi
  chmod -R u+rwx -- "$scratch" 2>/dev/null || true
  rm -rf -- "$scratch"
  return "$rc"
}

# Fills the array FM_AGY_CACHE_LAYERS with the bwrap words that layer each
# existing host cache (fm_agy_host_caches) under <home> read-only beneath its
# folder of the prepared task cache <cache-dir> (the header's HOST PACKAGE
# CACHES). A caller adds them after the cache's own bind. Never fails: what
# cannot be layered stays a plain task cache, with a warning on stderr when the
# reason is not simply an absent host cache. A task folder is created only
# under real folders, so a symlink the worker planted in its cache never
# redirects the upper layer outside it.
fm_agy_cache_layer_words() {  # <bwrap> <home> <cache-dir>
  local bwrap=$1 home=$2 cache=$3 work sub src top upper layer
  local -a present=()
  FM_AGY_CACHE_LAYERS=()
  while IFS=$'\t' read -r sub src; do
    [ -d "$src" ] && present+=("$sub" "$src")
  done < <(fm_agy_host_caches "$home")
  [ "${#present[@]}" -gt 0 ] || return 0
  work=$(fm_agy_cache_work_path "$cache")
  if [ -L "$work" ] || ! mkdir -p "$work" || ! chmod 700 "$work"; then
    echo "warning: agy cache work folder '$work' is not usable; agy installs download packages as before" >&2
    return 0
  fi
  if ! fm_agy_overlay_probe "$bwrap" "$work"; then
    echo "warning: $bwrap cannot mount an overlay, so agy installs cannot reuse the host's package caches and download them as before" >&2
    return 0
  fi
  set -- "${present[@]}"
  while [ "$#" -ge 2 ]; do
    sub=$1 src=$2
    shift 2
    top=$cache/${sub%%/*}
    upper=$cache/$sub
    layer=$work/${sub//\//-}
    # overlayfs takes its layers as one comma- and colon-separated option.
    case "$src$upper$layer" in
      *[,:\\]*) echo "warning: agy cannot layer '$src' (a comma, colon, or backslash in a path); that cache downloads as before" >&2; continue ;;
    esac
    if [ -L "$top" ] || [ -L "$upper" ] || ! mkdir -p "$upper" "$layer" || [ -L "$top" ] || [ -L "$upper" ] || [ ! -d "$upper" ]; then
      echo "warning: agy cache folder '$upper' is not a real folder; it is not layered over '$src'" >&2
      continue
    fi
    FM_AGY_CACHE_LAYERS+=(--overlay-src "$src" --overlay "$upper" "$layer" "$upper")
  done
}

# Creates <cache-dir> (mode 700) with its two private runtime folders and
# rewrites the shell hook beside it. Refuses a cache path or hook path that is
# a symlink, so a planted link never redirects either write.
fm_agy_cache_prepare() {  # <cache-dir>
  local cache=$1 hook
  hook=$(fm_agy_cache_env_path "$cache")
  if [ -L "$cache" ] || [ -L "$hook" ]; then
    echo "error: agy cache path '$cache' or its hook is a symlink; refusing to use it" >&2
    return 1
  fi
  mkdir -p "$cache/xdg-runtime" "$cache/dotnet-runtime" &&
    chmod 700 "$cache" "$cache/xdg-runtime" "$cache/dotnet-runtime" || return 1
  rm -f -- "$hook" || return 1
  # shellcheck disable=SC2016  # The hook text is shell code that expands when bash sources it.
  {
    echo '# Written by firstmate for this agy task (bin/fm-agy-clone-lib.sh).'
    echo '# agy'"'"'s shell sandbox drops XDG_RUNTIME_DIR; .NET 10 then needs a'
    echo '# writable $HOME/.dotnet, so name a private folder instead.'
    printf 'if [ -z "${XDG_RUNTIME_DIR:-}" ]; then export XDG_RUNTIME_DIR=%q; fi\n' "$cache/dotnet-runtime"
  } > "$hook" && chmod 444 "$hook"
}

# Prints one agy permission rule per line from <config-dir>/agy-network:
# read_url(<domain>) for each `host <domain>` line and read_file(<path>) for
# each `read <absolute-path>` line. Comment and blank lines are ignored. An
# absent file prints nothing and succeeds. Any other line, a wildcard or
# rule-syntax character, an IP literal, a relative path, `/`, or a path with a
# `.` or `..` part refuses with the line named, so a typo never launches a
# worker with a wider grant.
fm_agy_network_rules() {  # <config-dir>
  local file=$1/agy-network line kind value rest n=0
  [ -e "$file" ] || [ -L "$file" ] || return 0
  [ -f "$file" ] && [ -r "$file" ] || {
    echo "error: $file is not a readable file; refusing to launch agy" >&2
    return 1
  }
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line=${line%%#*}
    read -r kind value rest <<<"$line" || true
    [ -n "$kind" ] || continue
    case "$kind:${rest:-}" in
      host:)
        value=$(printf '%s' "$value" | tr '[:upper:]' '[:lower:]')
        if [[ "$value" =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z][a-z0-9-]*[a-z0-9]$ ]]; then
          printf 'read_url(%s)\n' "$value"
          continue
        fi
        ;;
      read:)
        # agy's rules take wildcards (read_url(*) grants every host), so a
        # wildcard or rule-syntax character is refused like `/` itself.
        if [ "${value#/}" != "$value" ] && [ -n "${value//\//}" ] \
          && [[ "$value/" != */../* && "$value/" != */./* ]] \
          && [[ "$value" != *[][*?\(\),{}\\]* && "$value" != *[[:cntrl:]]* ]]; then
          printf 'read_file(%s)\n' "${value%/}"
          continue
        fi
        ;;
    esac
    echo "error: $file line $n is not 'host <domain>' or 'read <absolute-path>' (got '$line'); refusing to launch agy" >&2
    return 1
  done <"$file"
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
    --ro-bind / / --dev /dev --proc /proc --tmpfs /tmp --unsetenv FM_AGY_BWRAP_PROBE -- /bin/true \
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
# read-only mount instead of a prompt. Each --rule adds one more allow rule
# verbatim, as fm_agy_network_rules prints them. The file is replaced
# atomically.
fm_agy_settings_write() {  # <file> <home> [--rule <rule>]... <allow-path>...
  local file=$1 home=$2 tmp rules=''
  shift 2
  while [ "${1:-}" = --rule ]; do
    [ "$#" -ge 2 ] || { echo "error: fm_agy_settings_write: --rule needs a value" >&2; return 1; }
    rules+=$2$'\n'
    shift 2
  done
  command -v node >/dev/null 2>&1 || {
    echo "error: node is required to write agy's sandbox settings and was not found on PATH" >&2
    return 1
  }
  tmp=$(mktemp "${file%/*}/.${file##*/}.XXXXXX") || return 1
  if ! node -e '
const fs = require("node:fs");
const [file, home, rules, ...allow] = process.argv.slice(1);
const settings = {
  permissions: {
    allow: [...new Set([
      ...allow.map((p) => "write_file(" + p + ")"),
      ...rules.split("\n").filter(Boolean),
    ])],
    ask: [],
    deny: [".gemini", ".config/antigravity", ".cache/antigravity"].map((p) => "write_file(" + home + "/" + p + ")"),
  },
  allowNonWorkspaceAccess: true,
};
fs.writeFileSync(file, JSON.stringify(settings, null, 2) + "\n");
' "$tmp" "$home" "$rules" "$@"; then
    rm -f "$tmp"
    echo "error: could not write agy's sandbox settings to $file" >&2
    return 1
  fi
  mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
}

_fm_agy_quote() {
  printf "'%s'" "${1//\'/\'\\\'\'}"
}

_fm_agy_mode() {  # <path>
  stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1" 2>/dev/null
}

fm_agy_token_path() {  # <home>
  printf '%s/.gemini/antigravity-cli/antigravity-oauth-token' "${1%/}"
}

# Succeeds silently when agy's file token (fm_agy_token_path) is a non-empty
# regular file that only its owner can open, in a folder only its owner can
# open. Otherwise prints the one-line reason, with the command that fixes it,
# and returns 1. The outer sandbox hides the session bus, so agy has no
# keyring there and signs in only from this file, which
# `fm-agy-clone.sh signin` writes.
fm_agy_signin_check() {  # <home> <fm-home>
  local token dir tmode dmode signin
  token=$(fm_agy_token_path "$1")
  dir=${token%/*}
  signin="FM_HOME=$(printf '%q' "$2") $(printf '%q' "$_FM_AGY_CLONE_LIB_DIR/fm-agy-clone.sh") signin"
  if [ -L "$token" ] || [ ! -f "$token" ] || [ ! -s "$token" ]; then
    printf 'agy has no sign-in its sandbox can use (%s is missing); sign in once, in a terminal, with: %s\n' "$token" "$signin"
    return 1
  fi
  tmode=$(_fm_agy_mode "$token") && dmode=$(_fm_agy_mode "$dir") && [ -n "$tmode" ] && [ -n "$dmode" ] || {
    printf 'could not read the permissions of agy'"'"'s sign-in token %s\n' "$token"
    return 1
  }
  if [ -L "$dir" ] || (( 8#$tmode & 8#077 )) || (( 8#$dmode & 8#077 )); then
    printf 'agy'"'"'s sign-in token %s (mode %s) or its folder (mode %s) is open to other users; run: chmod 700 %q && chmod 600 %q\n' \
      "$token" "$tmode" "$dmode" "$dir" "$token"
    return 1
  fi
}

# Fills the array FM_AGY_FENCE with the bwrap words every agy launch shares,
# the fenced sign-in included. Deny by default: the home is an empty tmpfs and
# only these come back, each at its own path:
#   - read-only: every directory on PATH under the home (so bun, uv, Node.js,
#     and the other tools a worker runs stay on PATH), each existing
#     <read-path> under the home (the config/agy-network read paths, so what
#     agy's shell sandbox is shown is there to show), agy's executable when it
#     lives under the home, and agy's read-only config folder;
#   - read-write: agy's three own folders (its sign-in token, trust store, and
#     cache).
# The user's runtime folder (/run/user/<uid>, and XDG_RUNTIME_DIR when it
# names another folder) becomes an empty tmpfs, and DBUS_SESSION_BUS_ADDRESS
# and SSH_AUTH_SOCK are unset, so no session bus, keyring, ssh or gpg agent,
# or other user socket is reachable by path. <task-tmp> is bound on /tmp
# first, so a home under /tmp (a lab) is hidden inside it, not unmasked by it.
# FM_AGY_FENCE_SEAL holds the words that remount those tmpfs folders
# read-only; a caller appends them after its last bind, so the hidden home
# stays as unwritable as it was under the read-only root and a write there
# fails instead of vanishing at exit.
fm_agy_fence_words() {  # <bwrap> <home> <task-tmp> <agy-bin> [<read-path>]...
  local bwrap=$1 home=${2%/} tmp=$3 agy=$4 path run
  local -a parts tools=()
  shift 4
  FM_AGY_FENCE=()
  FM_AGY_FENCE_SEAL=()
  case "$home" in
    /*) ;;
    *) echo "error: agy sandbox home '$2' is not an absolute path; refusing to launch" >&2; return 1 ;;
  esac
  [ -n "$home" ] && [ -d "$home" ] && [[ "$home/" != */../* && "$home/" != */./* ]] || {
    echo "error: agy sandbox home '$2' is not a real directory other than /; refusing to launch" >&2
    return 1
  }
  [ -d "$tmp" ] && [ ! -L "$tmp" ] || {
    echo "error: agy sandbox bind '$tmp' is not a real directory; refusing to launch" >&2
    return 1
  }
  mkdir -p "$tmp/gotmp" "$home/.gemini/antigravity-cli" "$home/.config/antigravity" "$home/.cache/antigravity" || return 1
  FM_AGY_FENCE=("$bwrap" --die-with-parent --unshare-pid
    --ro-bind / / --dev /dev --proc /proc
    --bind "$tmp" /tmp --setenv TMPDIR /tmp --setenv GOTMPDIR /tmp/gotmp
    --tmpfs "$home")
  FM_AGY_FENCE_SEAL=(--remount-ro "$home")
  run=/run/user/$(id -u)
  if [ -d "$run" ]; then
    FM_AGY_FENCE+=(--tmpfs "$run")
    FM_AGY_FENCE_SEAL+=(--remount-ro "$run")
  fi
  path=${XDG_RUNTIME_DIR:-}
  path=${path%/}
  case "$path" in
    /?*)
      if [ "$path" != "$run" ] && [ -d "$path" ]; then
        FM_AGY_FENCE+=(--tmpfs "$path")
        FM_AGY_FENCE_SEAL+=(--remount-ro "$path")
      fi
      ;;
  esac
  FM_AGY_FENCE+=(--unsetenv DBUS_SESSION_BUS_ADDRESS --unsetenv SSH_AUTH_SOCK)
  IFS=: read -r -a parts <<<"${PATH:-}"
  for path in "${parts[@]}"; do
    path=${path%/}
    case "$path" in
      "$home"/?*) ;;
      *) continue ;;
    esac
    [[ "$path/" != */../* && "$path/" != */./* ]] && [ -d "$path" ] && tools+=("$path")
  done
  for path in "$@"; do
    path=${path%/}
    case "$path" in
      "$home"/?*) ;;
      *) continue ;;
    esac
    [[ "$path/" != */../* && "$path/" != */./* ]] && [ -e "$path" ] && tools+=("$path")
  done
  if [ "${#tools[@]}" -gt 0 ]; then
    while IFS= read -r path; do
      FM_AGY_FENCE+=(--ro-bind "$path" "$path")
    done < <(printf '%s\n' "${tools[@]}" | sort -u)
  fi
  case "$agy" in
    "$home"/?*) [ -f "$agy" ] && FM_AGY_FENCE+=(--ro-bind "$agy" "$agy") ;;
  esac
  [ -d "$home/.gemini/config" ] && FM_AGY_FENCE+=(--ro-bind "$home/.gemini/config" "$home/.gemini/config")
  for path in "$home/.gemini/antigravity-cli" "$home/.config/antigravity" "$home/.cache/antigravity"; do
    FM_AGY_FENCE+=(--bind "$path" "$path")
  done
}

# Prints the shell-quoted bwrap words that prefix the agy command, ending in
# "-- ": the shared fence (fm_agy_fence_words) plus the task's own paths. Every
# bind source must already exist. The data folder's firstmate-owned
# instruction files that exist are bound read-only over the writable data
# folder, so the worker can neither edit nor replace what a relaunch
# re-renders its brief from. The settings file is bound read-only at its own
# path, so agy can read it even when it lives under /tmp, which the private
# task /tmp replaces. Each --rule is one fm_agy_network_rules line, the same
# list fm_agy_settings_write takes; each read_file(<path>) rule's path is
# shown read-only. A non-empty <cache-dir> (prepared by fm_agy_cache_prepare)
# is bound read-write with each existing host cache layered read-only beneath
# its tool folder (fm_agy_cache_layer_words), its hook read-only, and the
# cache is named by every package tool's cache variable, a private runtime
# folder, and BASH_ENV for its hook, so installs never need the hidden home.
# The home's Git identity, when it has one, is passed as the GIT_AUTHOR_* and
# GIT_COMMITTER_* variables, because the hidden home hides the Git config that
# names it.
fm_agy_wrap_words() {  # [--rule <rule>]... <bwrap> <agy-bin> <clone> <status> <inbox> <data-dir> <task-tmp> <home> <settings> [<cache-dir>]
  local -a reads=() words
  local bwrap agy clone status inbox data tmp home settings cache path f name email
  while [ "${1:-}" = --rule ]; do
    [ "$#" -ge 2 ] || { echo "error: fm_agy_wrap_words: --rule needs a value" >&2; return 1; }
    case "$2" in
      'read_file('*')') path=${2#read_file(}; reads+=("${path%)}") ;;
    esac
    shift 2
  done
  bwrap=$1 agy=$2 clone=$3 status=$4 inbox=$5 data=$6 tmp=$7 home=$8 settings=$9 cache=${10:-}
  for path in "$clone" "$inbox" "$data" "$tmp" ${cache:+"$cache"}; do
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
  if [ -n "$cache" ]; then
    path=$(fm_agy_cache_env_path "$cache")
    [ -d "$cache/xdg-runtime" ] && [ ! -L "$cache/xdg-runtime" ] && [ -f "$path" ] && [ ! -L "$path" ] || {
      echo "error: agy package cache '$cache' is not prepared; refusing to launch" >&2
      return 1
    }
  fi
  fm_agy_fence_words "$bwrap" "$home" "$tmp" "$agy" ${reads[@]+"${reads[@]}"} || return 1
  words=("${FM_AGY_FENCE[@]}"
    --bind "$clone" "$clone"
    --bind "$status" "$status"
    --bind "$inbox" "$inbox"
    --bind "$data" "$data"
    --ro-bind "$settings" "$settings")
  for f in brief.md launch-brief.md ship-instructions.md; do
    [ -f "$data/$f" ] && [ ! -L "$data/$f" ] && words+=(--ro-bind "$data/$f" "$data/$f")
  done
  if [ -n "$cache" ]; then
    path=$(fm_agy_cache_env_path "$cache")
    fm_agy_cache_layer_words "$bwrap" "$home" "$cache"
    words+=(--bind "$cache" "$cache"
      ${FM_AGY_CACHE_LAYERS[@]+"${FM_AGY_CACHE_LAYERS[@]}"}
      --ro-bind "$path" "$path"
      --setenv BASH_ENV "$path"
      --setenv BUN_INSTALL_CACHE_DIR "$cache/bun"
      --setenv npm_config_cache "$cache/npm"
      --setenv UV_CACHE_DIR "$cache/uv"
      --setenv UV_PYTHON_INSTALL_DIR "$cache/uv-python"
      --setenv UV_LINK_MODE copy
      --setenv PIP_CACHE_DIR "$cache/pip"
      --setenv NUGET_PACKAGES "$cache/nuget/packages"
      --setenv NUGET_HTTP_CACHE_PATH "$cache/nuget/http"
      --setenv NUGET_PLUGINS_CACHE_PATH "$cache/nuget/plugins"
      --setenv DOTNET_CLI_HOME "$cache/dotnet"
      --setenv DOTNET_NOLOGO 1
      --setenv DOTNET_CLI_TELEMETRY_OPTOUT 1
      --setenv XDG_RUNTIME_DIR "$cache/xdg-runtime")
  fi
  name=$(cd / && HOME=$home git config --global --get user.name 2>/dev/null) || name=
  email=$(cd / && HOME=$home git config --global --get user.email 2>/dev/null) || email=
  [ -n "$name" ] && words+=(--setenv GIT_AUTHOR_NAME "$name" --setenv GIT_COMMITTER_NAME "$name")
  [ -n "$email" ] && words+=(--setenv GIT_AUTHOR_EMAIL "$email" --setenv GIT_COMMITTER_EMAIL "$email")
  words+=("${FM_AGY_FENCE_SEAL[@]}" --chdir "$clone" --)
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

# Removes a task's clone directory, package cache with its overlay work
# folders, and settings file. The caller owns the landed-work decision; this
# only refuses a path that is not the task's clone or cache.
fm_agy_clone_remove() {  # <state> <id>
  local state=$1 id=$2 clone cache dir
  clone=$(fm_agy_clone_path "$state" "$id")
  cache=$(fm_agy_cache_path "$state" "$id")
  rm -f -- "$(fm_agy_settings_path "$state" "$id")" "$(fm_agy_cache_env_path "$cache")"
  # An overlay leaves its work folder mode 000, so the walk restores u+rwx.
  for dir in "$cache" "$(fm_agy_cache_work_path "$cache")"; do
    [ -e "$dir" ] || [ -L "$dir" ] || continue
    [ -d "$dir" ] && [ ! -L "$dir" ] || {
      echo "error: agy cache path '$dir' is not a real directory; refusing to remove it" >&2
      return 1
    }
    chmod -R u+rwx -- "$dir" 2>/dev/null || true
    rm -rf -- "$dir"
  done
  [ -e "$clone" ] || [ -L "$clone" ] || return 0
  [ -d "$clone" ] && [ ! -L "$clone" ] || {
    echo "error: agy clone path '$clone' is not a real directory; refusing to remove it" >&2
    return 1
  }
  chmod -R u+w -- "$clone" 2>/dev/null || true
  rm -rf -- "$clone"
}
