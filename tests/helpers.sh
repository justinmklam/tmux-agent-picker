#!/usr/bin/env bash
# Shared setup for the end-to-end test groups. Each group runs in its own
# process with private tmux and zoxide directories.
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SERVER=ap-test
WRAP_SERVER=ap-wrap
COLOUR_SERVER=ap-colour
CLIENT_SCRIPT_PID=''
TMP_ROOT=$(mktemp -d)
TMP_ROOT=$(cd "$TMP_ROOT" && pwd)
export TMUX_TMPDIR
TMUX_TMPDIR=$(mktemp -d)
export _ZO_DATA_DIR
_ZO_DATA_DIR=$(mktemp -d)
export PATH="$ROOT/bin:$PATH"

# Never let a test command fall back to the user's tmux server.
unset TMUX

cleanup() {
  [[ -n $CLIENT_SCRIPT_PID ]] && kill "$CLIENT_SCRIPT_PID" >/dev/null 2>&1 || true
  tmux -L ap-test kill-server >/dev/null 2>&1 || true
  tmux -L "$WRAP_SERVER" kill-server >/dev/null 2>&1 || true
  tmux -L ap-colour kill-server >/dev/null 2>&1 || true
  rm -rf "$TMP_ROOT" "$TMUX_TMPDIR" "$_ZO_DATA_DIR"
}
trap cleanup EXIT

fail() {
  printf 'not ok - %s\n' "$1" >&2
  exit 1
}

ok() {
  printf 'ok - %s\n' "$1"
}

assert_eq() {
  local expected=$1 actual=$2 label=$3
  [[ $actual == "$expected" ]] || {
    printf 'expected: %q\nactual:   %q\n' "$expected" "$actual" >&2
    fail "$label"
  }
  ok "$label"
}

assert_match() {
  local pattern=$1 actual=$2 label=$3
  [[ $actual =~ $pattern ]] || {
    printf 'pattern: %q\nactual:  %q\n' "$pattern" "$actual" >&2
    fail "$label"
  }
  ok "$label"
}

# Run from a non-git directory: new windows inherit the invoking cwd, and git
# checkouts label picker rows with the branch.
tmux_cmd() { (cd "$TMP_ROOT" && tmux -L "$SERVER" "$@"); }

start_main_server() {
  # A dedicated server started from an explicit command gives every test pane a
  # stable shell context.
  tmux -L "$SERVER" -f /dev/null new-session -d -s ap-test -c "$TMP_ROOT" 'exec sleep 3600'
  SERVER_INFO=$(tmux_cmd display-message -p '#{socket_path},#{pid},0')
  export TMUX=$SERVER_INFO
}

new_pane() {
  local name=$1 command=${2:-'exec sleep 3600'}
  tmux_cmd new-window -d -t ap-test: -n "$name" "$command"
  tmux_cmd display-message -p -t "ap-test:$name" '#{pane_id}'
}

pane_option() {
  tmux_cmd display-message -p -t "$1" "$2"
}

run_state() {
  TMUX_PANE=$1 "$ROOT/bin/agent-state" "${@:2}"
}

json_valid() {
  if command -v jq >/dev/null 2>&1; then
    jq -e . "$1" >/dev/null 2>&1
  elif command -v python3 >/dev/null 2>&1; then
    python3 -m json.tool "$1" >/dev/null 2>&1
  else
    return 0
  fi
}

# Create an executable copy of sleep with a chosen process name so tests can
# stand in for a native agent binary without installing one. macOS kills copied
# system binaries unless they are signed, so ad-hoc sign the temporary copy.
agent_link() {
  local name=$1 target
  target="$TMP_ROOT/$name"
  cp "$(command -v sleep)" "$target"
  chmod +x "$target"
  if [[ $(uname -s) == Darwin ]] && command -v codesign >/dev/null 2>&1; then
    codesign --force --sign - "$target" >/dev/null 2>&1 || true
  fi
  printf '%s' "$target"
}

wait_for() {
  local pane=$1 text=$2 i screen
  for i in $(seq 1 100); do
    screen=$(tmux_cmd capture-pane -p -t "$pane" 2>/dev/null || true)
    if [[ $screen == *"$text"* ]]; then
      return 0
    fi
    sleep 0.05
  done
  printf 'timed out waiting for %q in pane %s\n' "$text" "$pane" >&2
  tmux_cmd capture-pane -p -t "$pane" >&2 || true
  return 1
}

wait_for_normal() {
  local pane=$1 i screen
  for i in $(seq 1 100); do
    screen=$(tmux_cmd capture-pane -p -t "$pane" 2>/dev/null || true)
    [[ $screen == *'x kill'* && $screen != *'type to filter'* ]] && return 0
    sleep 0.05
  done
  return 1
}

run_bounded() {
  local pid i
  "$@" >/dev/null 2>&1 &
  pid=$!
  for i in $(seq 1 100); do
    if ! kill -0 "$pid" 2>/dev/null; then
      wait "$pid"
      return $?
    fi
    sleep 0.05
  done
  kill "$pid" >/dev/null 2>&1 || true
  wait "$pid" >/dev/null 2>&1 || true
  return 124
}

wait_for_command() {
  local pane=$1 want=$2 i
  for i in $(seq 1 100); do
    [[ $(pane_option "$pane" '#{pane_current_command}') == "$want" ]] && return 0
    sleep 0.05
  done
  printf 'timed out waiting for command %q in pane %s, got %q\n' \
    "$want" "$pane" "$(pane_option "$pane" '#{pane_current_command}')" >&2
  return 1
}

wait_for_child() {
  local pane=$1 i pid
  for i in $(seq 1 100); do
    pid=$(pane_option "$pane" '#{pane_pid}')
    [[ -n $(pgrep -P "$pid" 2>/dev/null || true) ]] && return 0
    sleep 0.05
  done
  printf 'timed out waiting for a child process in pane %s\n' "$pane" >&2
  return 1
}

# tmux session_activity has whole-second precision. Wait for a fresh timestamp
# when a test needs visits to have distinct activity values.
wait_for_next_second() {
  local start
  start=$(date +%s)
  while [[ $(date +%s) == "$start" ]]; do
    sleep 0.02
  done
}

# fzf draws the focused list line with a bold pointer and the `bg+` colour, so an
# attribute-preserving capture can report the row under the cursor.
picker_rows() {
  local pane=$1
  tmux_cmd capture-pane -e -p -t "$pane" 2>/dev/null |
    sed -E $'s/\033\\[[0-9;]*m//g' |
    sed -E 's/^(▌| )+//; s/[│╭╮╰╯].*$//; s/[[:space:]]+$//' |
    grep -E '^(blocked|done|idle|working|session)([[:space:]]|$)' || true
}

picker_agent_count() {
  "$ROOT/bin/agent-pick" --list | awk -F '\t' '
    {
      state = $2
      sub(/^[[:space:]]+/, "", state)
      sub(/[[:space:]].*$/, "", state)
      if (state == "blocked" || state == "working" || state == "done" || state == "idle") count++
    }
    END { print count + 0 }
  '
}

picker_focused_row() {
  local pane=$1
  tmux_cmd capture-pane -e -p -t "$pane" 2>/dev/null |
    grep -aF $'\033[1m' |
    grep -aF '▌' |
    head -n 1 |
    sed -E $'s/\033\\[[0-9;]*m//g' |
    sed -E 's/^(▌| )+//; s/[│╭╮╰╯].*$//; s/[[:space:]]+$//' || true
}

wait_for_focused_row() {
  local pane=$1 expected=$2 i actual
  [[ -n $expected ]] || return 2
  for i in $(seq 1 100); do
    actual=$(picker_focused_row "$pane")
    [[ $actual == "$expected" ]] && return 0
    sleep 0.05
  done
  printf 'timed out waiting for focused row %q in pane %s, got %q\n' \
    "$expected" "$pane" "$actual" >&2
  return 1
}

wait_for_focus_first_row() {
  local pane=$1 i first actual
  for i in $(seq 1 100); do
    first=$(picker_rows "$pane" | head -n 1)
    actual=$(picker_focused_row "$pane")
    [[ -n $first && $actual == "$first" ]] && return 0
    sleep 0.05
  done
  printf 'timed out waiting for focus on the first row in pane %s\n' "$pane" >&2
  return 1
}

wait_for_first_row_match() {
  local pane=$1 pattern=$2 i first
  for i in $(seq 1 100); do
    first=$(picker_rows "$pane" | head -n 1)
    [[ $first =~ $pattern ]] && return 0
    sleep 0.05
  done
  printf 'timed out waiting for first row matching %q in pane %s, got %q\n' \
    "$pattern" "$pane" "$first" >&2
  return 1
}