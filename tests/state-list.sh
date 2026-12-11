#!/usr/bin/env bash
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/helpers.sh
source "$ROOT/tests/helpers.sh"
start_main_server

# (a) set writes valid state and list is agent-name agnostic.
PI_PANE=$(new_pane pi)
CODEX_PANE=$(new_pane codex)
run_state "$PI_PANE" set pi working
run_state "$CODEX_PANE" set codex blocked
assert_eq pi "$(pane_option "$PI_PANE" '#{@ap_agent}')" '(a) stores agent'
assert_eq working "$(pane_option "$PI_PANE" '#{@ap_state}')" '(a) stores state'
assert_match '^[0-9]+$' "$(pane_option "$PI_PANE" '#{@ap_since}')" '(a) stores numeric since'
LIST=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list)
assert_match $'blocked[[:space:]]+codex[[:space:]]' "$LIST" '(a) lists another agent'
CODEX_ROW=$(printf '%s\n' "$LIST" | grep -F "$CODEX_PANE" | head -n 1)
PI_ROW=$(printf '%s\n' "$LIST" | grep -F "$PI_PANE" | head -n 1)
assert_eq ok "$(printf '%s\n' "$CODEX_ROW" | awk '$2 == "blocked" && $3 == "codex" && $4 ~ /^ap-test:/ { print "ok" }')" '(a) separates agent list columns'
CODEX_LOCATION_COL=$(printf '%s\n' "$CODEX_ROW" | LC_ALL=C.UTF-8 awk '{ match($0, /ap-test:[0-9]+\.[0-9]+/); print RSTART }')
PI_LOCATION_COL=$(printf '%s\n' "$PI_ROW" | LC_ALL=C.UTF-8 awk '{ match($0, /ap-test:[0-9]+\.[0-9]+/); print RSTART }')
assert_match '^[0-9]+$' "$CODEX_LOCATION_COL" '(a) finds codex location column'
assert_match '^[0-9]+$' "$PI_LOCATION_COL" '(a) finds pi location column'
PI_ROW_ALIGNED=$(printf '%s\n' "$PI_ROW" | sed 's/   ├─/     /; s/   └─/     /')
CODEX_AGE_COL=$(printf '%s\n' "$CODEX_ROW" | awk '{ match($0, /[0-9]+[smhd]/); print RSTART }')
PI_AGE_COL=$(printf '%s\n' "$PI_ROW_ALIGNED" | awk '{ match($0, /[0-9]+[smhd]/); print RSTART }')
assert_eq "$CODEX_AGE_COL" "$PI_AGE_COL" '(a) aligns ages after the tree slot'
assert_match $'\tblocked {2}codex {3}ap-test:[0-9]+\.[0-9]+ {4}[0-9]+[smhd]' "$CODEX_ROW" '(a) reserves tree and right-column padding'
TMUX_PANE=$PI_PANE "$ROOT/bin/agent-state" set 'Bad Name!' working
assert_eq pi "$(pane_option "$PI_PANE" '#{@ap_agent}')" '(a) rejects invalid agent without writing'

# (a2) rows in a git checkout show the branch instead of window.pane.
BRANCH_REPO="$TMP_ROOT/branch-repo"
git init -q -b feat/branch-label "$BRANCH_REPO"
git -C "$BRANCH_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
BRANCH_PANE=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-test: -n branch-pane -c "$BRANCH_REPO" 'exec sleep 3600')
run_state "$BRANCH_PANE" set pi working
BRANCH_ROW=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list | grep -F "$BRANCH_PANE" | head -n 1 | sed 's/ / /g')
assert_match 'ap-test:feat/branch-label ' "$BRANCH_ROW" '(a2) shows branch for git panes'
assert_eq ok "$(printf '%s\n' "$BRANCH_ROW" | awk '$0 !~ /ap-test:[0-9]+\.[0-9]+/ { print "ok" }')" '(a2) git panes drop window.pane'
git -C "$BRANCH_REPO" checkout -q --detach
DETACHED_ROW=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list | grep -F "$BRANCH_PANE" | head -n 1 | sed 's/ / /g')
assert_match 'ap-test:[0-9a-f]{7,} ' "$DETACHED_ROW" '(a2) shows short sha for detached HEAD'
tmux_cmd kill-window -t "$BRANCH_PANE"

# Subdirectories and linked worktrees resolve to their own branch.
git -C "$BRANCH_REPO" checkout -q feat/branch-label
mkdir -p "$BRANCH_REPO/sub/dir"
git -C "$BRANCH_REPO" worktree add -q -b wt/other "$TMP_ROOT/branch-worktree"
SUB_PANE=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-test: -n branch-sub -c "$BRANCH_REPO/sub/dir" 'exec sleep 3600')
WT_PANE=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-test: -n branch-wt -c "$TMP_ROOT/branch-worktree" 'exec sleep 3600')
run_state "$SUB_PANE" set pi working
run_state "$WT_PANE" set pi working
BRANCH_LIST=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list | sed 's/ / /g')
assert_match "$SUB_PANE"$'\t[^\n]*ap-test:feat/branch-label ' "$BRANCH_LIST" '(a2) subdirectory resolves to repo branch'
assert_match "$WT_PANE"$'\t[^\n]*ap-test:wt/other ' "$BRANCH_LIST" '(a2) linked worktree resolves to its own branch'
git -C "$BRANCH_REPO" branch -q long-branch-name-for-truncation-check-0123456789
git -C "$BRANCH_REPO" checkout -q long-branch-name-for-truncation-check-0123456789
LONG_ROW=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list | grep -F "$SUB_PANE" | head -n 1 | sed 's/ / /g')
assert_match 'ap-test:long-branch-name-for-truncati[.][.][.] ' "$LONG_ROW" '(a2) caps the location column at 40 characters by default'
CAPPED_ROW=$(TMUX_PANE= AP_LOCATION_MAX=20 "$ROOT/bin/agent-pick" --list | grep -F "$SUB_PANE" | head -n 1 | sed 's/ / /g')
assert_match 'ap-test:long-bran[.][.][.] ' "$CAPPED_ROW" '(a2) caps the whole location column with an ellipsis'
SESSION_CAPPED_ROW=$(TMUX_PANE= AP_SESSION_MAX=6 "$ROOT/bin/agent-pick" --list | grep -F "$SUB_PANE" | head -n 1 | sed 's/ / /g')
assert_match 'ap-[.][.][.]:long-branch-name-' "$SESSION_CAPPED_ROW" '(a2) truncates long session names in the location column'
SESSION_CAPPED_META=$(TMUX_PANE= AP_SESSION_MAX=6 "$ROOT/bin/agent-pick" --rows | grep -F "$SUB_PANE" | head -n 1)
assert_match $'\t'"ap-test"$'\t' "$SESSION_CAPPED_META" '(a2) session cap keeps the full session name for filtering'
CAPPED_META=$(TMUX_PANE= AP_LOCATION_MAX=3 "$ROOT/bin/agent-pick" --rows | sed -E $'s/\033\\[[0-9;]*m//g' | grep -F "$SUB_PANE" | head -n 1)
assert_match "$SUB_PANE" "$CAPPED_META" '(a2) tiny column cap does not break rows'
tmux_cmd kill-window -t "$SUB_PANE"
tmux_cmd kill-window -t "$WT_PANE"

# (b) identical state does not refresh since.
tmux_cmd set-option -pt "$PI_PANE" @ap_since 123
run_state "$PI_PANE" set pi working
assert_eq 123 "$(pane_option "$PI_PANE" '#{@ap_since}')" '(b) repeated state keeps since'

# (c) changed state refreshes since.
tmux_cmd set-option -pt "$PI_PANE" @ap_since 1
BEFORE=1
run_state "$PI_PANE" set pi blocked
AFTER=$(pane_option "$PI_PANE" '#{@ap_since}')
[[ $AFTER -gt $BEFORE ]] || fail '(c) changed state refreshes since'
ok '(c) changed state refreshes since'

# (d) seen only changes done.
DONE_PANE=$(new_pane done)
BLOCKED_PANE=$(new_pane blocked)
WORKING_PANE=$(new_pane working)
run_state "$DONE_PANE" set pi done
run_state "$BLOCKED_PANE" set pi blocked
run_state "$WORKING_PANE" set pi working
DONE_SINCE=$(pane_option "$DONE_PANE" '#{@ap_since}')
run_state "$DONE_PANE" seen
assert_eq idle "$(pane_option "$DONE_PANE" '#{@ap_state}')" '(d) seen changes done to idle'
assert_eq "$DONE_SINCE" "$(pane_option "$DONE_PANE" '#{@ap_since}')" '(d) seen keeps since'
run_state "$BLOCKED_PANE" seen
assert_eq blocked "$(pane_option "$BLOCKED_PANE" '#{@ap_state}')" '(d) seen leaves blocked'
run_state "$WORKING_PANE" seen
assert_eq working "$(pane_option "$WORKING_PANE" '#{@ap_state}')" '(d) seen leaves working'
IDLE_ROW=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list | grep -F "$DONE_PANE" | head -n 1)
assert_match $'\tidle {2}pi([[:space:]]|$)' "$IDLE_ROW" '(d) pads the state column with a two-space gutter'

# (e) clear removes all options.
run_state "$PI_PANE" clear
assert_eq '' "$(pane_option "$PI_PANE" '#{@ap_agent}')" '(e) clear removes agent'
assert_eq '' "$(pane_option "$PI_PANE" '#{@ap_state}')" '(e) clear removes state'
assert_eq '' "$(pane_option "$PI_PANE" '#{@ap_since}')" '(e) clear removes since'

# (f) no pane is a no-op.
unset TMUX_PANE
"$ROOT/bin/agent-state" set pi working
"$ROOT/bin/agent-state" seen
"$ROOT/bin/agent-state" clear
ok '(f) missing TMUX_PANE is a no-op'
export TMUX=$SERVER_INFO

# (g) deterministic ordering by tier, then newest since.
run_state "$CODEX_PANE" clear
run_state "$DONE_PANE" clear
run_state "$BLOCKED_PANE" clear
run_state "$WORKING_PANE" clear
ORDER_PANES=()
i=0
for state in blocked blocked done idle working; do
  i=$((i + 1))
  pane=$(new_pane "$state-$i")
  ORDER_PANES+=("$pane")
  run_state "$pane" set pi "$state"
done
now=$(date +%s)
tmux_cmd set-option -pt "${ORDER_PANES[0]}" @ap_since $((now - 90))
tmux_cmd set-option -pt "${ORDER_PANES[1]}" @ap_since $((now - 10))
tmux_cmd set-option -pt "${ORDER_PANES[2]}" @ap_since $((now - 20))
tmux_cmd set-option -pt "${ORDER_PANES[3]}" @ap_since $((now - 30))
tmux_cmd set-option -pt "${ORDER_PANES[4]}" @ap_since $((now - 40))
ORDER=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list | awk '$2 != "session" {print $1}' | paste -sd, -)
EXPECTED=$(printf '%s,' "${ORDER_PANES[1]}" "${ORDER_PANES[2]}" "${ORDER_PANES[3]}" "${ORDER_PANES[4]}" "${ORDER_PANES[0]}" | sed 's/,$//')
assert_eq "$EXPECTED" "$ORDER" '(g) orders state tiers and newest first'

CURRENT_FIRST=$(TMUX_PANE="${ORDER_PANES[4]}" "$ROOT/bin/agent-pick" --list | head -n 1 | cut -f1)
assert_eq "${ORDER_PANES[4]}" "$CURRENT_FIRST" '(g2) puts the current pane first'
CURRENT_GROUP_ORDER=$(TMUX_PANE="${ORDER_PANES[4]}" "$ROOT/bin/agent-pick" --list | awk '$2 != "session" {print $1}' | paste -sd, -)
CURRENT_GROUP_EXPECTED=$(printf '%s,' "${ORDER_PANES[4]}" "${ORDER_PANES[1]}" "${ORDER_PANES[2]}" "${ORDER_PANES[3]}" "${ORDER_PANES[0]}" | sed 's/,$//')
assert_eq "$CURRENT_GROUP_EXPECTED" "$CURRENT_GROUP_ORDER" '(g2) keeps the current pane first and recency follows within its session'

CURRENT_CONTEXT_SHELL=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s current-context -c "$TMP_ROOT" 'exec sh')
CURRENT_CONTEXT_AGENT=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t current-context: -n agent 'exec sleep 3600')
run_state "$CURRENT_CONTEXT_AGENT" set pi done
CURRENT_OTHER_AGENT=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s other-context -c "$TMP_ROOT" 'exec sleep 3600')
run_state "$CURRENT_OTHER_AGENT" set pi blocked
CURRENT_CONTEXT_LIST=$(TMUX_PANE="$CURRENT_CONTEXT_SHELL" "$ROOT/bin/agent-pick" --list)
assert_eq "$CURRENT_OTHER_AGENT" "$(printf '%s\n' "$CURRENT_CONTEXT_LIST" | head -n 1 | cut -f1)" \
  '(g3) keeps normal ordering when the current pane is hidden'
tmux_cmd kill-session -t current-context
tmux_cmd kill-session -t other-context

# Exercise the same client-qualified lookup used by the popup when a pseudo-TTY
# is available. The private server remains isolated from the user's tmux server.
if command -v script >/dev/null 2>&1; then
  tmux_cmd select-pane -t "${ORDER_PANES[4]}"
  env -u TMUX script -q /dev/null tmux -L "$SERVER" attach-session -t ap-test >/dev/null 2>&1 &
  CLIENT_SCRIPT_PID=$!
  CLIENT_NAME=''
  for _ in $(seq 1 100); do
    CLIENT_NAME=$(tmux_cmd list-clients -F '#{client_name}' 2>/dev/null | head -n 1 || true)
    [[ -n $CLIENT_NAME ]] && break
    sleep 0.05
  done
  [[ -n $CLIENT_NAME ]] || fail '(g4) private client did not attach'
  tmux_cmd switch-client -c "$CLIENT_NAME" -t "${ORDER_PANES[4]}"
  CLIENT_LIST=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list --client "$CLIENT_NAME")
  assert_eq "${ORDER_PANES[4]}" "$(printf '%s\n' "$CLIENT_LIST" | head -n 1 | cut -f1)" \
    '(g4) client lookup puts the active pane first'

  # (g5) only blocked and working groups take priority over last activity.
  RANK_CURRENT=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s rank 'exec sleep 3600')
  RANK_CHILD=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t rank: -n child 'exec sleep 3600')
  RANK_SUFFIX=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s rank-2 'exec sleep 3600')
  RANK_DONE=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s rank-done 'exec sleep 3600')
  RANK_BLOCKED=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s rank-blocked 'exec sleep 3600')
  RANK_WORKING=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s rank-working 'exec sleep 3600')
  RANK_SHELL=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s rank-shell 'exec sleep 3600')
  for pane in "$RANK_CURRENT" "$RANK_CHILD" "$RANK_SUFFIX"; do
    run_state "$pane" set pi idle
  done
  run_state "$RANK_DONE" set pi done
  run_state "$RANK_BLOCKED" set pi blocked
  run_state "$RANK_WORKING" set pi working
  tmux_cmd set-option -pt "$RANK_CURRENT" @ap_since $((now - 90))
  tmux_cmd set-option -pt "$RANK_DONE" @ap_since $((now - 90))
  tmux_cmd set-option -pt "$RANK_SUFFIX" @ap_since $((now - 10))
  rank_order() {
    TMUX_PANE= "$ROOT/bin/agent-pick" "$1" --client "$CLIENT_NAME" | cut -f1 |
      grep -Fx -e "$RANK_CURRENT" -e "$RANK_CHILD" -e "$RANK_BLOCKED" \
        -e "$RANK_WORKING" -e "$RANK_DONE" -e "$RANK_SUFFIX" -e "$RANK_SHELL" | paste -sd, -
  }
  rank_visit() {
    local session
    # Activity has whole-second precision. Separate visits whose order matters.
    wait_for_next_second
    for session in "$@"; do
      tmux_cmd switch-client -c "$CLIENT_NAME" -t "=$session" || fail "(g5) visits $session"
    done
  }
  rank_visit rank-2
  rank_visit rank-shell rank-working rank
  RANK_EXPECTED="$RANK_CURRENT,$RANK_CHILD,$RANK_BLOCKED,$RANK_WORKING,$RANK_SHELL,$RANK_SUFFIX,$RANK_DONE"
  assert_eq "$RANK_EXPECTED" "$(rank_order --list)" '(g5) newer plain and idle sessions outrank older done sessions'
  assert_eq "$RANK_EXPECTED" "$(rank_order --rows)" '(g5) reload rows use the same group order'
  rank_visit rank-done rank
  RANK_EXPECTED="$RANK_CURRENT,$RANK_CHILD,$RANK_BLOCKED,$RANK_WORKING,$RANK_DONE,$RANK_SHELL,$RANK_SUFFIX"
  assert_eq "$RANK_EXPECTED" "$(rank_order --rows)" '(g5) revisiting a done session does not displace priority groups'
  tmux_cmd switch-client -c "$CLIENT_NAME" -t ap-test
  for session in rank rank-2 rank-done rank-blocked rank-working rank-shell; do
    tmux_cmd kill-session -t "=$session"
  done

  tmux_cmd detach-client -t "$CLIENT_NAME" >/dev/null 2>&1 || true
  kill "$CLIENT_SCRIPT_PID" >/dev/null 2>&1 || true
  CLIENT_SCRIPT_PID=''
else
  ok '(g4) script unavailable, client lookup requires manual verification'
fi

# (h) bare shells are stale and hidden.
SHELL_PANE=$(new_pane shell 'exec sh')
for _ in $(seq 1 100); do
  [[ $(pane_option "$SHELL_PANE" '#{pane_current_command}') == sh ]] && break
  sleep 0.05
done
run_state "$SHELL_PANE" set pi blocked
SHELL_LIST=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list)
[[ $SHELL_LIST != *"$SHELL_PANE"* ]] || fail '(h) hides bare shell panes'
ok '(h) hides bare shell panes'

# (h2) uninstrumented sessions appear once and can be targeted.
PLAIN_PANE=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s plain-session -c "$TMP_ROOT" 'exec sleep 3600')
tmux_cmd new-window -d -t plain-session: -n plain-second 'exec sleep 3600'
tmux_cmd select-window -t plain-session:plain-second
PLAIN_ACTIVE_PANE=$(tmux_cmd display-message -p -t plain-session '#{pane_id}')
PLAIN_LIST=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list)
assert_eq 1 "$(printf '%s\n' "$PLAIN_LIST" | grep -c 'session plain-session' || true)" '(h2) lists an uninstrumented session once'
PLAIN_CURRENT_LIST=$(TMUX_PANE="$PLAIN_ACTIVE_PANE" "$ROOT/bin/agent-pick" --list)
assert_eq "$PLAIN_ACTIVE_PANE" "$(printf '%s\n' "$PLAIN_CURRENT_LIST" | head -n 1 | cut -f1)" \
  '(h2) puts the current uninstrumented session first'
assert_eq 1 "$(printf '%s\n' "$PLAIN_LIST" | grep -F -c "$PLAIN_ACTIVE_PANE"$'\tsession plain-session' || true)" '(h2) targets the active pane of an uninstrumented session'
assert_eq 0 "$(printf '%s\n' "$PLAIN_LIST" | grep -c 'session ap-test' || true)" '(h2) does not duplicate a stateful session'
# The private server has no attached tty client; client-qualified switching is
# covered by the binding check below and requires manual verification.
TMUX_PANE= "$ROOT/bin/agent-pick" --go "$PLAIN_ACTIVE_PANE"
assert_eq 1 "$(pane_option "$PLAIN_ACTIVE_PANE" '#{pane_active}')" '(h2) accepts an uninstrumented session row target'
tmux_cmd kill-session -t plain-session

# (h3) session names receive per-render colours without changing --list.
COLOUR_SERVER=ap-colour
COLOUR_INFO=''
tmux -L "$COLOUR_SERVER" -f /dev/null new-session -d -s up-ces-eventing -c "$TMP_ROOT" 'exec sleep 3600'
COLOUR_INFO=$(tmux -L "$COLOUR_SERVER" display-message -p '#{socket_path},#{pid},0')
OLD_SERVER=$SERVER
OLD_TMUX=$TMUX
SERVER=$COLOUR_SERVER
export TMUX=$COLOUR_INFO
COLOUR_CORE=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s up-core-entity-service -c "$TMP_ROOT" 'exec sleep 3600')
COLOUR_CORE_SECOND=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t up-core-entity-service: -n second 'exec sleep 3600')
COLOUR_CES=$(tmux_cmd display-message -p -t up-ces-eventing '#{pane_id}')
tmux_cmd new-session -d -s up-standalone -c "$TMP_ROOT" 'exec sleep 3600'
run_state "$COLOUR_CORE" set pi working
run_state "$COLOUR_CORE_SECOND" set pi done
run_state "$COLOUR_CES" set pi blocked
tmux_cmd set-option -g @ap_session_colors '#f5c2e7 #fab387 #f9e2af #a6e3a1 #94e2d5 #89dceb #89b4fa #cba6f7'
COLOUR_LIST=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list)
COLOUR_ROWS=$(TMUX_PANE= "$ROOT/bin/agent-pick" --rows)
[[ $COLOUR_LIST != *$'\033'* ]] || fail '(h3) raw listing has no presentation escapes'
ok '(h3) raw listing has no presentation escapes'
assert_eq '' "$(printf '%s\n' "$COLOUR_LIST" | awk -F '\t' 'NF != 2 {print; exit}')" '(h3) raw listing keeps its two-column contract'
CORE_COLOUR=$'\033[38;2;249;226;175m'
CORE_RESET=$'\033[0m'
[[ $COLOUR_ROWS == *"${CORE_COLOUR}up-core-entity-service${CORE_RESET}:"* ]] || fail '(h3) colours the core session name'
assert_eq 2 "$(printf '%s\n' "$COLOUR_ROWS" | grep -aF -c "${CORE_COLOUR}up-core-entity-service${CORE_RESET}:" || true)" \
  '(h3) keeps one colour across same-session rows'
CES_COLOUR=$'\033[38;2;245;194;231m'
[[ $COLOUR_ROWS == *"${CES_COLOUR}up-ces-eventing${CORE_RESET}:"* ]] || fail '(h3) colours the ces session name'
[[ $COLOUR_ROWS != *"${CORE_COLOUR}up-ces-eventing${CORE_RESET}:"* ]] || fail '(h3) separates fixture session colours'
ok '(h3) separates fixture session colours'
STANDALONE_COLOUR=$'\033[38;2;137;220;235m'
[[ $COLOUR_ROWS == *"session${CORE_RESET}"$'\t'"${STANDALONE_COLOUR}up-standalone"$'\033[0m'* ]] || fail '(h3) colours standalone session rows'
ok '(h3) colours standalone session rows'
tmux_cmd set-option -g @ap_session_colors 'invalid #12345g'
FALLBACK_ROWS=$(TMUX_PANE= "$ROOT/bin/agent-pick" --rows)
[[ $FALLBACK_ROWS != *$'\033[38;2;'* ]] || fail '(h3) ignores unusable session palette values'
ok '(h3) ignores unusable session palette values'
tmux_cmd set-option -gu @ap_session_colors
MISSING_ROWS=$(TMUX_PANE= "$ROOT/bin/agent-pick" --rows)
[[ $MISSING_ROWS == *'up-core-entity-service'* && $MISSING_ROWS != *$'\033[38;2;'* ]] || fail '(h3) keeps rows when session palette is unset'
ok '(h3) keeps rows when session palette is unset'
tmux_cmd set-option -g @ap_session_colors ''
EMPTY_ROWS=$(TMUX_PANE= "$ROOT/bin/agent-pick" --rows)
[[ $EMPTY_ROWS == *'up-core-entity-service'* && $EMPTY_ROWS != *$'\033[38;2;'* ]] || fail '(h3) keeps rows when session palette is empty'
ok '(h3) keeps rows when session palette is empty'

# (h4) duration colours follow the displayed age bucket without changing --list.
AGE_OLD_PANE=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t up-core-entity-service: -n old 'exec sleep 3600')
run_state "$AGE_OLD_PANE" set pi idle
now=$(date +%s)
tmux_cmd set-option -pt "$COLOUR_CORE" @ap_since $((now - 10))
tmux_cmd set-option -pt "$COLOUR_CORE_SECOND" @ap_since $((now - 90))
tmux_cmd set-option -pt "$COLOUR_CES" @ap_since $((now - 7200))
tmux_cmd set-option -pt "$AGE_OLD_PANE" @ap_since $((now - 90000))
tmux_cmd select-pane -t "$AGE_OLD_PANE" -T old-title
tmux_cmd set-option -g @ap_age_colors '#010203 #040506 #0f1011 #0a0b0c'
AGE_LIST=$(TMUX_PANE= "$ROOT/bin/agent-pick" --list)
[[ $AGE_LIST != *$'\033'* ]] || fail '(h4) raw listing has no duration colour escapes'
ok '(h4) raw listing has no duration colour escapes'
AGE_ROWS=$(TMUX_PANE= "$ROOT/bin/agent-pick" --rows)
AGE_SECOND_ROW=$(printf '%s\n' "$AGE_ROWS" | grep -aF "$COLOUR_CORE" | head -n 1)
AGE_MINUTE_ROW=$(printf '%s\n' "$AGE_ROWS" | grep -aF "$COLOUR_CORE_SECOND" | head -n 1)
AGE_HOUR_ROW=$(printf '%s\n' "$AGE_ROWS" | grep -aF "$COLOUR_CES" | head -n 1)
AGE_DAY_ROW=$(printf '%s\n' "$AGE_ROWS" | grep -aF "$AGE_OLD_PANE" | head -n 1)
AGE_SECOND_PATTERN=$'\033[38;2;1;2;3m'
[[ $AGE_SECOND_ROW == *"$AGE_SECOND_PATTERN"[0-9]*s$'\033[0m'* ]] || fail '(h4) colours second-scale durations'
ok '(h4) colours second-scale durations'
[[ $AGE_MINUTE_ROW == *$'\033[38;2;4;5;6m1m\033[0m'* ]] || fail '(h4) colours minute-scale durations'
ok '(h4) colours minute-scale durations'
[[ $AGE_HOUR_ROW == *$'\033[38;2;12;12;13m2h\033[0m'* ]] || fail '(h4) softly scales hour-scale duration colour'
[[ $AGE_HOUR_ROW != *$'\033[38;2;15;16;17m2h'* ]] || fail '(h4) does not leave the hour duration at full colour strength'
ok '(h4) colours hour-scale durations'
[[ $AGE_DAY_ROW == *$'\033[38;2;6;6;7m1d\033[0m'* ]] || fail '(h4) scales day-scale duration colour for the stronger dim level'
[[ $AGE_DAY_ROW != *$'\033[38;2;10;11;12m1d'* ]] || fail '(h4) does not leave the day duration at full colour strength'
ok '(h4) colours day-scale durations'
AGE_DIM_HOUR=$'\033[38;5;248m'
AGE_DIM_DAY=$'\033[2m\033[38;5;244m'
AGE_DAY_COLOURED=$'\033[38;2;6;6;7m1d\033[0m'
AGE_DAY_TITLE_DIM="${AGE_DAY_COLOURED}${AGE_DIM_DAY}    old-title"$'\033[0m'
[[ $AGE_HOUR_ROW == *$'\t'"$AGE_DIM_HOUR"* ]] || fail '(h4) softly dims hour-scale rows'
[[ $AGE_HOUR_ROW != *$'\033[2m'* ]] || fail '(h4) keeps hour-scale rows out of faint mode'
[[ $AGE_HOUR_ROW != *"$AGE_DIM_DAY"* ]] || fail '(h4) keeps hour-scale rows at the first dim level'
[[ $AGE_DAY_ROW == *$'\t'"$AGE_DIM_DAY"* ]] || fail '(h4) dims day-scale rows more strongly'
[[ $AGE_DAY_ROW == *"$AGE_DAY_TITLE_DIM"* ]] || fail '(h4) keeps the title at the stronger dim level after colour resets'
[[ $AGE_MINUTE_ROW != *$'\033[2m'* ]] || fail '(h4) leaves minute-scale rows undimmed'
[[ $AGE_SECOND_ROW != *$'\033[2m'* ]] || fail '(h4) leaves second-scale rows undimmed'
AGE_SESSION_ROW=$(printf '%s\n' "$AGE_ROWS" | awk -F '\t' '$2 == "up-standalone" { print; exit }')
[[ -n $AGE_SESSION_ROW && $AGE_SESSION_ROW != *$'\033[2m'* ]] || fail '(h4) leaves session-only rows undimmed'
tmux_cmd set-option -g @ap_session_colors '#141e28'
SESSION_DIM_ROWS=$(TMUX_PANE= "$ROOT/bin/agent-pick" --rows)
SESSION_DIM_HOUR_ROW=$(printf '%s\n' "$SESSION_DIM_ROWS" | grep -aF "$COLOUR_CES" | head -n 1)
SESSION_DIM_DAY_ROW=$(printf '%s\n' "$SESSION_DIM_ROWS" | grep -aF "$AGE_OLD_PANE" | head -n 1)
[[ $SESSION_DIM_HOUR_ROW == *$'\033[38;2;16;24;32m'* ]] || fail '(h4) softly scales hour-row session colours'
[[ $SESSION_DIM_DAY_ROW == *$'\033[38;2;12;18;24m'* ]] || fail '(h4) scales day-row session colours for the stronger dim level'
tmux_cmd set-option -g @ap_session_colors ''
ok '(h4) uses softly dimmed hour rows and strongly dimmed day rows'
tmux_cmd set-option -g @ap_age_colors 'invalid #12345g'
FALLBACK_AGE_ROWS=$(TMUX_PANE= "$ROOT/bin/agent-pick" --rows)
[[ $FALLBACK_AGE_ROWS != *$'\033[38;2;'* ]] || fail '(h4) ignores unusable duration palette values'
ok '(h4) ignores unusable duration palette values'
tmux_cmd set-option -gu @ap_age_colors
MISSING_AGE_ROWS=$(TMUX_PANE= "$ROOT/bin/agent-pick" --rows)
[[ $MISSING_AGE_ROWS != *$'\033[38;2;'* ]] || fail '(h4) leaves durations uncoloured when palette is unset'
ok '(h4) leaves durations uncoloured when palette is unset'
tmux -L "$COLOUR_SERVER" kill-server >/dev/null 2>&1 || true
SERVER=$OLD_SERVER
export TMUX=$OLD_TMUX

printf 'all tests passed\n'
