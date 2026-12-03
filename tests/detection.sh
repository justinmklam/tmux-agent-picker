#!/usr/bin/env bash
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/helpers.sh
source "$ROOT/tests/helpers.sh"
start_main_server

# (v) agents without lifecycle hooks are detected from their process.
CLAUDE_LINK=$(agent_link claude)
CODEX_RUN="$TMP_ROOT/@openai/codex/bin/run.js"
mkdir -p "$(dirname "$CODEX_RUN")"
printf 'setTimeout(function () {}, 60000)\n' > "$CODEX_RUN"

# A native binary reports its own name, so a named executable copy is enough to
# prove it.
CLAUDE_PANE=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s detect-claude -c "$TMP_ROOT" "exec $CLAUDE_LINK 100")
wait_for_command "$CLAUDE_PANE" claude || fail '(v) claude fixture did not start'
DETECTED=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list)
assert_eq 'idle claude -' \
  "$(printf '%s\n' "$DETECTED" | awk -v p="$CLAUDE_PANE" '$1 == p { print $2, $3, $5 }')" \
  '(v) detects a native agent binary'
assert_eq 0 "$(printf '%s\n' "$DETECTED" | grep -c 'session detect-claude' || true)" \
  '(v) detected agent suppresses the session row'
# Root rows reserve the three-space tree slot after the padded agent column.
assert_match $'\tidle {2}claude {3}detect-claude:[0-9]+\.[0-9]+ +-' \
  "$(printf '%s\n' "$DETECTED" | grep -F "$CLAUDE_PANE" | head -n 1)" \
  '(v) detected rows use the agent display format'

# Node-based agents are pnpm shims: the name only appears in the command line.
CODEX_PANE=$(new_pane codex-detect "exec node \"$CODEX_RUN\"")
wait_for_command "$CODEX_PANE" node || fail '(v) codex fixture did not start'
DETECTED=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list)
assert_eq 'idle codex -' \
  "$(printf '%s\n' "$DETECTED" | awk -v p="$CODEX_PANE" '$1 == p { print $2, $3, $5 }')" \
  '(v) detects an agent named in the command line'

# A wrapper shell hides the agent in a child process.
CODEX_CHILD_PANE=$(new_pane codex-child "exec sh -c 'node \"$CODEX_RUN\" & wait'")
wait_for_child "$CODEX_CHILD_PANE" || fail '(v) codex child process did not start'
CODEX_WRAPPER="$TMP_ROOT/run-agent"
printf '#!/bin/sh\nnode "%s" & wait\n' "$CODEX_RUN" > "$CODEX_WRAPPER"
chmod +x "$CODEX_WRAPPER"
CODEX_DEPTH_PANE=$(new_pane codex-depth "exec $CODEX_WRAPPER")
# The wrapper is a shell script, and platforms report different interpreter
# names. Wait for the child agent process instead.
wait_for_child "$CODEX_DEPTH_PANE" || fail '(v) codex depth child process did not start'
DETECTED=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list)
assert_eq 'idle codex -' \
  "$(printf '%s\n' "$DETECTED" | awk -v p="$CODEX_CHILD_PANE" '$1 == p { print $2, $3, $5 }')" \
  '(v) detects an agent inside a shell wrapper'
assert_eq 'idle codex -' \
  "$(printf '%s\n' "$DETECTED" | awk -v p="$CODEX_DEPTH_PANE" '$1 == p { print $2, $3, $5 }')" \
  '(v) detects an agent in a child process'

# Detection looks two levels below the pane, so a grandchild agent is reported.
DEPTH2_OUTER="$TMP_ROOT/depth2-outer"
DEPTH2_INNER="$TMP_ROOT/depth2-inner"
DEPTH2_RUN="$TMP_ROOT/@openai/codex/bin/depth2.js"
printf 'setTimeout(function () {}, 60000)\n' > "$DEPTH2_RUN"
printf '#!/bin/sh\nnode "%s" & wait\n' "$DEPTH2_RUN" > "$DEPTH2_INNER"
printf '#!/bin/sh\nsh "%s" & wait\n' "$DEPTH2_INNER" > "$DEPTH2_OUTER"
chmod +x "$DEPTH2_OUTER" "$DEPTH2_INNER"
DEPTH2_PANE=$(new_pane codex-depth2 "exec $DEPTH2_OUTER")
# Wait for the process chain itself: this platform reports the resolved binary
# name, so the pane command is not a reliable fixture signal.
DEPTH2_STARTED=''
for _ in $(seq 1 100); do
  if pgrep -f "$DEPTH2_RUN" >/dev/null 2>&1; then
    DEPTH2_STARTED=1
    break
  fi
  sleep 0.05
done
[[ -n $DEPTH2_STARTED ]] || fail '(v9) grandchild fixture never reached its agent'
DETECTED=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list)
assert_eq 'idle codex -' \
  "$(printf '%s\n' "$DETECTED" | awk -v p="$DEPTH2_PANE" '$1 == p { print $2, $3, $5 }')" \
  '(v9) detects an agent two levels below the pane'
tmux_cmd kill-pane -t "$DEPTH2_PANE" >/dev/null 2>&1 || true

# A third level is out of scope, so the agent stays hidden behind its shell.
DEPTH3_OUTER="$TMP_ROOT/depth3-outer"
DEPTH3_MIDDLE="$TMP_ROOT/depth3-middle"
DEPTH3_INNER="$TMP_ROOT/depth3-inner"
DEPTH3_RUN="$TMP_ROOT/@openai/codex/bin/depth3.js"
printf 'setTimeout(function () {}, 60000)\n' > "$DEPTH3_RUN"
printf '#!/bin/sh\nnode "%s" & wait\n' "$DEPTH3_RUN" > "$DEPTH3_INNER"
printf '#!/bin/sh\nsh "%s" & wait\n' "$DEPTH3_INNER" > "$DEPTH3_MIDDLE"
printf '#!/bin/sh\nsh "%s" & wait\n' "$DEPTH3_MIDDLE" > "$DEPTH3_OUTER"
chmod +x "$DEPTH3_OUTER" "$DEPTH3_MIDDLE" "$DEPTH3_INNER"
DEPTH3_PANE=$(new_pane codex-depth3 "exec $DEPTH3_OUTER")
DEPTH3_STARTED=''
for _ in $(seq 1 100); do
  if pgrep -f "$DEPTH3_RUN" >/dev/null 2>&1; then
    DEPTH3_STARTED=1
    break
  fi
  sleep 0.05
done
[[ -n $DEPTH3_STARTED ]] || fail '(v10) deep fixture never reached its agent'
DETECTED=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list)
# Guard against a vacuous pass from an empty or failing listing.
assert_eq 'idle codex -' \
  "$(printf '%s\n' "$DETECTED" | awk -v p="$CODEX_PANE" '$1 == p { print $2, $3, $5 }')" \
  '(v10) still lists the known agent while the deep pane stays hidden'
assert_eq '' "$(printf '%s\n' "$DETECTED" | awk -v p="$DEPTH3_PANE" '$1 == p')" \
  '(v10) ignores an agent three levels below the pane'
tmux_cmd kill-pane -t "$DEPTH3_PANE" >/dev/null 2>&1 || true

NODE_PANE=$(new_pane node-plain "exec node -e 'setTimeout(function () {}, 60000)'")
wait_for_command "$NODE_PANE" node || fail '(v) plain node fixture did not start'
DETECTED=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list)
assert_eq '' "$(printf '%s\n' "$DETECTED" | awk -v p="$NODE_PANE" '$1 == p')" \
  '(v) ignores a plain node pane'

# Explicit state always wins, including a stale value nobody cleared.
run_state "$CLAUDE_PANE" set pi working
DETECTED=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list)
assert_eq 1 "$(printf '%s\n' "$DETECTED" | grep -c -F "$CLAUDE_PANE" || true)" \
  '(v) lists a pane with explicit state once'
assert_eq 'working pi' \
  "$(printf '%s\n' "$DETECTED" | awk -v p="$CLAUDE_PANE" '$1 == p { print $2, $3 }')" \
  '(v) explicit state wins over detection'

TMUX_PANE= "$ROOT/bin/agent-pick" --go "$CODEX_PANE"
assert_eq 1 "$(pane_option "$CODEX_PANE" '#{pane_active}')" '(v) --go targets a detected pane'
run_state "$CLAUDE_PANE" clear

# (v5) @ap_detect_agents replaces the default name list.
MYTOOL_LINK=$(agent_link mytool)
tmux_cmd set-option -g @ap_detect_agents 'mytool'
MYTOOL_PANE=$(new_pane mytool "exec $MYTOOL_LINK 100")
wait_for_command "$MYTOOL_PANE" mytool || fail '(v5) mytool fixture did not start'
OVERRIDE=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list)
assert_eq 'idle mytool -' \
  "$(printf '%s\n' "$OVERRIDE" | awk -v p="$MYTOOL_PANE" '$1 == p { print $2, $3, $5 }')" \
  '(v5) honours @ap_detect_agents'
assert_eq '' "$(printf '%s\n' "$OVERRIDE" | awk -v p="$CLAUDE_PANE" '$1 == p && $2 != "session" { print $2 }')" \
  '(v5) override replaces the default name list'
assert_eq 1 "$(printf '%s\n' "$OVERRIDE" | grep -c 'session detect-claude' || true)" \
  '(v5) an undetected agent pane falls back to its session row'
tmux_cmd set-option -gu @ap_detect_agents

# (v6) @ap_detect_agents 'off' disables detection and process inspection.
PS_SHIM_DIR="$TMP_ROOT/ps-shim"
PS_LOG="$TMP_ROOT/ps-calls.log"
REAL_PS=$(command -v ps)
mkdir -p "$PS_SHIM_DIR"
printf '#!/bin/sh\nprintf x >> "%s"\nexec "%s" "$@"\n' "$PS_LOG" "$REAL_PS" > "$PS_SHIM_DIR/ps"
chmod +x "$PS_SHIM_DIR/ps"
: > "$PS_LOG"
PATH="$PS_SHIM_DIR:$PATH" TMUX_PANE= "$ROOT/bin/agent-pick" --list >/dev/null
assert_eq x "$(head -c 1 "$PS_LOG")" '(v6) inspects processes when detection is enabled'
tmux_cmd set-option -g @ap_detect_agents 'off'
: > "$PS_LOG"
OFF_LIST=$(PATH="$PS_SHIM_DIR:$PATH" TMUX_PANE= "$ROOT/bin/agent-pick" --list)
assert_eq '' "$(head -c 1 "$PS_LOG")" '(v6) off skips process inspection'
assert_eq '' "$(printf '%s\n' "$OFF_LIST" | awk -v p="$CLAUDE_PANE" '$1 == p && $2 != "session" { print $2 }')" \
  '(v6) off disables detection'
assert_eq 1 "$(printf '%s\n' "$OFF_LIST" | grep -c 'session detect-claude' || true)" \
  '(v6) off falls back to the session row'
tmux_cmd set-option -gu @ap_detect_agents
assert_eq 'idle claude -' \
  "$(TMUX_PANE= "$ROOT/bin/agent-pick" --list | awk -v p="$CLAUDE_PANE" '$1 == p { print $2, $3, $5 }')" \
  '(v6) detection returns after unsetting the option'

# Several panes need process inspection here, so a listing that read the table
# once per pane would call ps more than once.
: > "$PS_LOG"
PS_LIST=$(PATH="$PS_SHIM_DIR:$PATH" TMUX_PANE= "$ROOT/bin/agent-pick" --list)
assert_eq 1 "$(wc -c < "$PS_LOG" | tr -d ' ')" '(v11) reads the process table once per listing'
assert_eq 'idle codex -' \
  "$(printf '%s\n' "$PS_LIST" | awk -v p="$CODEX_PANE" '$1 == p { print $2, $3, $5 }')" \
  '(v11) resolves detected rows from that single snapshot'

# (v12) a foreground command name is matched with no process inspection at all.
# Configuring a name that is the real foreground command keeps this case
# independent of native fixture process naming.
tmux_cmd set-option -g @ap_detect_agents 'sleep'
NAMED_PANE=$(new_pane native-name 'exec sleep 3600')
wait_for_command "$NAMED_PANE" sleep || fail '(v12) named fixture did not start'
NO_PS_DIR="$TMP_ROOT/no-ps"
mkdir -p "$NO_PS_DIR"
printf '#!/bin/sh\nexit 1\n' > "$NO_PS_DIR/ps"
chmod +x "$NO_PS_DIR/ps"
NAMED_LIST=$(PATH="$NO_PS_DIR:$PATH" TMUX_PANE= "$ROOT/bin/agent-pick" --list)
assert_eq 'idle sleep -' \
  "$(printf '%s\n' "$NAMED_LIST" | awk -v p="$NAMED_PANE" '$1 == p { print $2, $3, $5 }')" \
  '(v12) detects a pane from its command name without ps'
tmux_cmd set-option -gu @ap_detect_agents
tmux_cmd kill-pane -t "$NAMED_PANE" >/dev/null 2>&1 || true

# (v7) 'on' restores the default name list without unsetting the option.
tmux_cmd set-option -g @ap_detect_agents 'on'
: > "$PS_LOG"
ON_LIST=$(PATH="$PS_SHIM_DIR:$PATH" TMUX_PANE= "$ROOT/bin/agent-pick" --list)
assert_eq x "$(head -c 1 "$PS_LOG")" '(v7) on resumes process inspection'
assert_eq 'idle claude -' \
  "$(printf '%s\n' "$ON_LIST" | awk -v p="$CLAUDE_PANE" '$1 == p { print $2, $3, $5 }')" \
  '(v7) on restores the default name list'
tmux_cmd set-option -gu @ap_detect_agents

# (v8) a leading '+' appends to the built-in name list instead of replacing it.
tmux_cmd set-option -g @ap_detect_agents '+mytool'
ADDED_LIST=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list)
assert_eq 'idle mytool -' \
  "$(printf '%s\n' "$ADDED_LIST" | awk -v p="$MYTOOL_PANE" '$1 == p { print $2, $3, $5 }')" \
  '(v8) additive list detects the added name'
assert_eq 'idle claude -' \
  "$(printf '%s\n' "$ADDED_LIST" | awk -v p="$CLAUDE_PANE" '$1 == p { print $2, $3, $5 }')" \
  '(v8) additive list keeps the default names'
tmux_cmd set-option -gu @ap_detect_agents

for pane in "$CLAUDE_PANE" "$CODEX_PANE" "$CODEX_CHILD_PANE" "$CODEX_DEPTH_PANE" "$NODE_PANE" "$MYTOOL_PANE"; do
  tmux_cmd kill-pane -t "$pane" 2>/dev/null || true
done

printf 'all tests passed\n'
