#!/usr/bin/env bash
# check-gate.sh — a deterministic gate that decides whether an AI agent
# (LLM) should be woken up at all.
#
# Idea: cron / schedulers / watchers call this script FIRST. It fingerprints
# the watched state (URL bodies, file contents, command output) and compares
# it with the last seen fingerprint. The agent is invoked ONLY when the
# fingerprint changed. An idle tick costs zero model tokens.
#
# Exit codes
#   0   state CHANGED (or first run / --force) -> safe to call the LLM
#   1   state UNCHANGED                        -> skip, do not wake the LLM
#   2   configuration or runtime error         -> do not wake the LLM, inspect logs
#  64   usage error
#
# Usage
#   check-gate.sh --name NAME [options]
#
# Options
#   --name NAME        Required. Unique gate id (used for the state file).
#   --url URL          Watch the response body of a URL. Repeatable.
#   --file PATH        Watch a file's content hash. Repeatable.
#   --cmd 'COMMAND'    Watch the combined stdout+stderr and exit code of a
#                      shell command. Repeatable.
#   --state-dir DIR    Where fingerprints are stored.
#                      Default: ${XDG_STATE_HOME:-$HOME/.local/state}/check-gate
#   --force            Treat as changed and overwrite the stored fingerprint.
#   --quiet            Print nothing on success/skip (errors still go to stderr).
#   -h, --help         Show this help.
#
# Examples
#   # Wake the agent only when the deploy status JSON or the git HEAD changes:
#   check-gate.sh --name deploy --url "$STATUS_URL" --cmd 'git -C /srv/app rev-parse HEAD'
#
#   # In a crontab line (model runs only on exit 0):
#   */5 * * * * /opt/agent/check-gate.sh --name feed --url "$FEED" --quiet && \
#               /opt/agent/run-agent.sh "summarize new feed items"
#
# Notes
#   * A URL that cannot be fetched is a runtime error (exit 2), not a change,
#     so a flaky endpoint does not wake the model on every tick.
#   * Fingerprints are SHA-256 of the watched value; only the hash is stored.

set -uo pipefail

NAME=""
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/check-gate"
FORCE=0
QUIET=0
URLS=()
FILES=()
CMDS=()

usage() {
  sed -n '2,45p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

die_usage() {
  echo "check-gate: $*" >&2
  echo "Try: check-gate.sh --help" >&2
  exit 64
}

# --- argument parsing ---------------------------------------------------------
while [ $# -gt 0 ]; do
  case "$1" in
    --name)      [ $# -ge 2 ] || die_usage "--name needs a value"; NAME="$2"; shift 2 ;;
    --url)       [ $# -ge 2 ] || die_usage "--url needs a value";  URLS+=("$2"); shift 2 ;;
    --file)      [ $# -ge 2 ] || die_usage "--file needs a value"; FILES+=("$2"); shift 2 ;;
    --cmd)       [ $# -ge 2 ] || die_usage "--cmd needs a value";  CMDS+=("$2"); shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die_usage "--state-dir needs a value"; STATE_DIR="$2"; shift 2 ;;
    --force)     FORCE=1; shift ;;
    --quiet)     QUIET=1; shift ;;
    -h|--help)   usage 0 ;;
    *)           die_usage "unknown argument: $1" ;;
  esac
done

[ -n "$NAME" ] || die_usage "--name is required"
[ ${#URLS[@]} -gt 0 ] || [ ${#FILES[@]} -gt 0 ] || [ ${#CMDS[@]} -gt 0 ] \
  || die_usage "nothing to watch: pass at least one of --url, --file, --cmd"

case "$NAME" in
  *[!A-Za-z0-9._-]*) die_usage "--name may only contain letters, digits, '.', '_' and '-'" ;;
esac

# --- helpers ------------------------------------------------------------------
hash_stdin() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 | awk '{print $1}'
  elif command -v openssl >/dev/null 2>&1; then
    openssl dgst -sha256 -r | awk '{print $1}'
  else
    echo "check-gate: no SHA-256 tool found (need sha256sum, shasum or openssl)" >&2
    return 2
  fi
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || { echo "check-gate: required command not found: $1" >&2; exit 2; }
}

# --- build the fingerprint ----------------------------------------------------
parts=""
add_part() { parts+="$1"$'\n'"$2"$'\n'; }

if [ ${#URLS[@]} -gt 0 ]; then
  need_cmd curl
fi

for url in ${URLS[@]+"${URLS[@]}"}; do
  body_file="$(mktemp)" || exit 2
  if ! curl -fsSL --max-time 20 --retry 1 --retry-delay 2 \
        -A "check-gate/1.0" -o "$body_file" "$url"; then
    rm -f "$body_file"
    echo "check-gate[$NAME]: failed to fetch URL: $url" >&2
    exit 2
  fi
  h="$(hash_stdin < "$body_file")" || { rm -f "$body_file"; exit 2; }
  rm -f "$body_file"
  add_part "url:$url" "$h"
done

for f in ${FILES[@]+"${FILES[@]}"}; do
  if [ -f "$f" ]; then
    h="$(hash_stdin < "$f")" || exit 2
  elif [ -e "$f" ]; then
    echo "check-gate[$NAME]: not a regular file: $f" >&2
    exit 2
  else
    h="MISSING"
  fi
  add_part "file:$f" "$h"
done

for c in ${CMDS[@]+"${CMDS[@]}"}; do
  out="$(bash -c "$c" 2>&1)"
  rc=$?
  h="$(printf 'exit=%s\n%s\n' "$rc" "$out" | hash_stdin)" || exit 2
  add_part "cmd:$c" "$h"
done

fingerprint="$(printf '%s' "$parts" | hash_stdin)" || exit 2
short_new="${fingerprint:0:12}"

# --- compare with stored state ------------------------------------------------
mkdir -p "$STATE_DIR" || { echo "check-gate[$NAME]: cannot create $STATE_DIR" >&2; exit 2; }
state_file="$STATE_DIR/$NAME.sha256"

# Single-run lock: two overlapping ticks should not race on the state file.
lock_dir="$STATE_DIR/$NAME.lock"
if ! mkdir "$lock_dir" 2>/dev/null; then
  echo "check-gate[$NAME]: another run is in progress ($lock_dir)" >&2
  exit 2
fi
cleanup() { rmdir "$lock_dir" 2>/dev/null || true; }
trap cleanup EXIT

old=""
if [ -f "$state_file" ]; then
  old="$(head -n 1 "$state_file" | tr -d '[:space:]')"
fi
short_old=""
[ -n "$old" ] && short_old="${old:0:12}"

if [ "$FORCE" -eq 1 ]; then
  reason="forced"
elif [ -z "$old" ]; then
  reason="first-run"
elif [ "$old" = "$fingerprint" ]; then
  [ "$QUIET" -eq 1 ] || echo "check-gate[$NAME]: UNCHANGED $short_new"
  exit 1
else
  reason="changed"
fi

tmp="$state_file.tmp.$$"
if ! { printf '%s\n' "$fingerprint" > "$tmp" && mv -f "$tmp" "$state_file"; }; then
  rm -f "$tmp"
  echo "check-gate[$NAME]: cannot write state file $state_file" >&2
  exit 2
fi

if [ "$QUIET" -eq 0 ]; then
  if [ -n "$short_old" ] && [ "$short_old" != "$short_new" ]; then
    echo "check-gate[$NAME]: CHANGED ($reason) $short_old -> $short_new"
  else
    echo "check-gate[$NAME]: CHANGED ($reason) $short_new"
  fi
fi
exit 0
