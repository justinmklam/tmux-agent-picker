#!/usr/bin/env bash
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=tests/helpers.sh
source "$ROOT/tests/helpers.sh"
start_main_server

# (i)-(n) session opener behavior.
mkdir -p "$TMP_ROOT/proj" "$TMP_ROOT/other/proj" "$TMP_ROOT/my.app" "$TMP_ROOT/x/proj"
OPENED=$("$ROOT/bin/agent-new" --open "$TMP_ROOT/proj") || fail '(i) opens a new directory session'
assert_eq proj "$OPENED" '(i) prints new session name'
assert_eq "$TMP_ROOT/proj" "$(tmux_cmd display-message -p -t proj '#{session_path}')" '(i) stores session path'
ZOX=$(zoxide query -l 2>/dev/null || true)
[[ $ZOX == *"$TMP_ROOT/proj"* ]] || fail '(i) adds directory to zoxide'
ok '(i) adds directory to zoxide'

SESSION_COUNT=$(tmux_cmd list-sessions | wc -l | tr -d ' ')
OPENED=$("$ROOT/bin/agent-new" --open "$TMP_ROOT/proj") || fail '(j) reopens existing directory'
assert_eq proj "$OPENED" '(j) prints existing session name'
assert_eq "$SESSION_COUNT" "$(tmux_cmd list-sessions | wc -l | tr -d ' ')" '(j) does not duplicate existing session'

OPENED=$("$ROOT/bin/agent-new" --open "$TMP_ROOT/other/proj") || fail '(k) opens colliding basename'
assert_eq proj-2 "$OPENED" '(k) appends numeric suffix'
OPENED=$("$ROOT/bin/agent-new" --open "$TMP_ROOT/my.app") || fail '(l) opens dotted basename'
assert_eq my_app "$OPENED" '(l) replaces dots'

ERR_FILE="$TMP_ROOT/agent-new.err"
BEFORE_M=$(tmux_cmd list-sessions | wc -l | tr -d ' ')
if "$ROOT/bin/agent-new" --open "$TMP_ROOT/no-such" >/dev/null 2>"$ERR_FILE"; then
  fail '(m) rejects missing directory'
fi
assert_eq "agent-new: no such directory: $TMP_ROOT/no-such" "$(<"$ERR_FILE")" '(m) reports missing directory'
assert_eq "$BEFORE_M" "$(tmux_cmd list-sessions | wc -l | tr -d ' ')" '(m) creates no session'

# (n) exact session-name matching must not treat projector as proj.
tmux_cmd kill-session -t proj
mkdir -p "$TMP_ROOT/x/proj"
tmux_cmd new-session -d -s projector -c "$TMP_ROOT"
OPENED=$("$ROOT/bin/agent-new" --open "$TMP_ROOT/x/proj") || fail '(n) opens exact basename beside prefix match'
assert_eq proj "$OPENED" '(n) uses exact session-name check'

# (o)-(s) modal picker behavior.
tmux_cmd set-option -g remain-on-exit on
# The picker group owns its ordering fixtures instead of inheriting them from
# the state/list group.
ORDER_PANES=()
for i in 1 2 3 4 5; do
  ORDER_PANES+=("$(new_pane "picker-order-$i")")
done
states=(blocked blocked done idle working)
now=$(date +%s)
for i in "${!ORDER_PANES[@]}"; do
  run_state "${ORDER_PANES[$i]}" set pi "${states[$i]}"
done
tmux_cmd set-option -pt "${ORDER_PANES[0]}" @ap_since $((now - 90))
tmux_cmd set-option -pt "${ORDER_PANES[1]}" @ap_since $((now - 10))
tmux_cmd set-option -pt "${ORDER_PANES[2]}" @ap_since $((now - 20))
tmux_cmd set-option -pt "${ORDER_PANES[3]}" @ap_since $((now - 30))
tmux_cmd set-option -pt "${ORDER_PANES[4]}" @ap_since $((now - 40))

# (o-args) a missing option value is ignored instead of hanging the picker.
TMUX_PANE= run_bounded "$ROOT/bin/agent-pick" --list --client
assert_eq 0 "$?" '(o-args) missing client value does not hang'

INSTALL_ROOT="$TMP_ROOT/tmux agent-picker-install"
ln -s "$ROOT" "$INSTALL_ROOT"
"$INSTALL_ROOT/tmux-agent-picker.tmux"
# This harness has no attached tty client, so A7 uses its documented fallback:
# verify the client-qualified binding here and rely on human verification for
# pressing prefix+a and confirming only that client switches.
KEY=$(tmux_cmd list-keys -T prefix a)
[[ $KEY == *"'$INSTALL_ROOT/bin/agent-pick'"* && $KEY == *"--client"* ]] || fail '(q) binding uses configured picker root'
ok '(q) binding uses configured picker root'
[[ -n $(tmux_cmd show-options -gv @ap_fzf_colors) ]] || fail '(q) loads theme from configured picker root'
ok '(q) loads theme from configured picker root'
[[ -n $(tmux_cmd show-options -gv @ap_session_colors) ]] || fail '(q) loads session palette from configured picker root'
ok '(q) loads session palette from configured picker root'
[[ -n $(tmux_cmd show-options -gv @ap_age_colors) ]] || fail '(q) loads age palette from configured picker root'
ok '(q) loads age palette from configured picker root'
tmux_cmd source-file "$ROOT/tmux/tmux-agent-picker.tmux.conf"
for hook in pane-focus-in after-select-pane after-select-window client-session-changed; do
  count=$(tmux_cmd show-hooks -g "$hook" 2>/dev/null | grep -c 'bin/agent-state' || true)
  assert_eq 1 "$count" "(q) $hook hook is not duplicated"
  hook_text=$(tmux_cmd show-hooks -g "$hook")
  [[ $hook_text == *"$INSTALL_ROOT/bin/agent-state"* ]] || fail "(q) $hook hook uses configured picker root"
  ok "(q) $hook hook uses configured picker root"
done

# The private test server has no attached client, so select-pane does not
# fire focus hooks. Re-run the stored hook directly to verify the configured
# command handles the spaced install root and performs the state update.
run_state "${ORDER_PANES[2]}" set pi done
tmux_cmd set-hook -R -t "${ORDER_PANES[2]}" after-select-pane
for i in $(seq 1 100); do
  [[ $(pane_option "${ORDER_PANES[2]}" '#{@ap_state}') == idle ]] && break
  sleep 0.05
done
assert_eq idle "$(pane_option "${ORDER_PANES[2]}" '#{@ap_state}')" '(q) stored focus hook changes done to idle'

# The hook test consumed the done row; restore it so (o) can assert the tier order.
run_state "${ORDER_PANES[2]}" set pi done
tmux_cmd set-option -pt "${ORDER_PANES[2]}" @ap_since $((now - 20))

PICKER=$(tmux_cmd new-window -d -t ap-test: -n ap-picker "exec \"$INSTALL_ROOT/bin/agent-pick\"")
PICKER=$(tmux_cmd display-message -p -t ap-test:ap-picker '#{pane_id}')
wait_for "$PICKER" 'x kill' || fail '(o) picker did not start'
EXPECTED_SESSIONS=$(tmux_cmd list-sessions -F '#{session_id}' | wc -l | tr -d ' ')
EXPECTED_AGENTS=$(picker_agent_count)
SCREEN=$(tmux_cmd capture-pane -p -t "$PICKER")
[[ $SCREEN == *'n  x kill'* ]] || fail '(o) shows the default footer'
[[ $SCREEN == *"$EXPECTED_SESSIONS sessions, $EXPECTED_AGENTS agents  ·  Enter"* ]] || fail '(o) footer shows the session and agent counts'
[[ $SCREEN != *'Tab '* ]] || fail '(o) footer does not advertise the removed Tab toggle'
[[ $SCREEN =~ blocked[[:space:]]+pi && $SCREEN =~ done[[:space:]]+pi && $SCREEN =~ idle[[:space:]]+pi && $SCREEN =~ working[[:space:]]+pi ]] || {
  printf '%s\n' "$SCREEN" >&2
  fail '(o) shows ordered agent rows'
}
[[ $SCREEN =~ (blocked|done|idle|working)[[:space:]]+pi[[:space:]]+ap-test: ]] || fail '(o) keeps agent locations visible'
[[ $SCREEN =~ [0-9]+[smhd] ]] || fail '(o) keeps agent ages visible'
ORDER=$(printf '%s\n' "$SCREEN" | grep -E 'blocked[[:space:]]+pi|done[[:space:]]+pi|idle[[:space:]]+pi|working[[:space:]]+pi' | sed -E 's/.*(blocked|done|idle|working)[[:space:]]+pi.*/\1/' | paste -sd, -)
assert_eq 'blocked,done,idle,working,blocked' "$ORDER" '(o) preserves grouped recency order'
ok '(o) shows ordered agent rows'
[[ $SCREEN != *'type to filter'* ]] || fail '(o) hides input in normal mode'
ok '(o) hides input in normal mode'
[[ $SCREEN == *'x kill'* ]] || fail '(o) footer advertises the kill key'
ok '(o) footer advertises the kill key'

# (o-group-ui) the single view keeps sessions contiguous and columns aligned, and
# Tab no longer changes anything now that ordering is not toggleable.
BRANCH_REPO="$TMP_ROOT/picker-branch-repo"
git init -q -b feat/picker-fixture "$BRANCH_REPO"
git -C "$BRANCH_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
ORDER_ALPHA_OLD=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s order-alpha -c "$TMP_ROOT" 'exec sleep 3600')
ORDER_ALPHA_NEW=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t order-alpha: -n newer -c "$BRANCH_REPO" 'exec sleep 3600')
tmux_cmd select-pane -t "$ORDER_ALPHA_NEW" -T col-A
tmux_cmd select-pane -t "$ORDER_ALPHA_OLD" -T col-B
ORDER_BETA=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s order-beta -c "$TMP_ROOT" 'exec sleep 3600')
ORDER_ZULU_NEW=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s order-zulu -c "$TMP_ROOT" 'exec sleep 3600')
ORDER_ZULU_OLD=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t order-zulu: -n older 'exec sleep 3600')
run_state "$ORDER_ALPHA_OLD" set pi blocked
run_state "$ORDER_ALPHA_NEW" set pi idle
run_state "$ORDER_ZULU_NEW" set pi working
run_state "$ORDER_ZULU_OLD" set pi done
tmux_cmd set-option -pt "$ORDER_ALPHA_OLD" @ap_since $((now - 50))
tmux_cmd set-option -pt "$ORDER_ALPHA_NEW" @ap_since $((now - 10))
tmux_cmd set-option -pt "$ORDER_ZULU_NEW" @ap_since $((now - 20))
tmux_cmd set-option -pt "$ORDER_ZULU_OLD" @ap_since $((now - 40))
order_fixture_rows() {
  picker_rows "$1" | awk '
    /order-alpha/ { print $1 ":order-alpha" }
    /order-beta/ { print "session:order-beta" }
    /order-zulu/ { print $1 ":order-zulu" }
  '
}
assert_picker_column_alignment() {
  local pane=$1 label=$2 screen positions first
  screen=$(tmux_cmd capture-pane -p -t "$pane")
  # Convert known single-cell glyphs to ASCII before measuring screen columns.
  positions=$(LC_ALL=C awk '
    /col-[AB]/ {
      gsub(/├─|└─/, "  ")
      gsub(/▌/, " ")
      if (match($0, /[0-9]+[smhd] +col-[AB]/))
        print RSTART ":" index($0, "col-")
    }' <<< "$screen")
  first=${positions%%$'\n'*}
  [[ $positions == "$first"$'\n'"$first" ]] || printf '%s\n' "$screen" >&2
  assert_eq "$first"$'\n'"$first" "$positions" "$label"
}
ORDER_PICKER=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-test: -n ap-order-picker "exec \"$INSTALL_ROOT/bin/agent-pick\"")
wait_for_normal "$ORDER_PICKER" || fail '(o-group-ui) picker did not start'
assert_eq "$(printf '%s\n' \
  'idle:order-alpha' 'blocked:order-alpha' 'working:order-zulu')" \
  "$(order_fixture_rows "$ORDER_PICKER")" '(o-group-ui) keeps session groups contiguous'
assert_picker_column_alignment "$ORDER_PICKER" '(o-group-ui) aligns age and title across parent and child'
SCREEN=$(tmux_cmd capture-pane -p -t "$ORDER_PICKER")
[[ $SCREEN == *'n  x kill'* && $SCREEN != *'Tab '* ]] || fail '(o-group-ui) shows the default footer'
ok '(o-group-ui) shows the default footer'
tmux_cmd send-keys -t "$ORDER_PICKER" Tab
sleep 0.2
SCREEN=$(tmux_cmd capture-pane -p -t "$ORDER_PICKER")
[[ $SCREEN != *'Tab '* ]] || fail '(o-group-ui) Tab no longer toggles ordering'
ok '(o-group-ui) Tab no longer toggles ordering'
tmux_cmd send-keys -t "$ORDER_PICKER" /
wait_for "$ORDER_PICKER" 'type to filter' || fail '(o-group-ui) filter opens'
EXPECTED_SESSIONS=$(tmux_cmd list-sessions -F '#{session_id}' | wc -l | tr -d ' ')
EXPECTED_AGENTS=$(picker_agent_count)
SCREEN=$(tmux_cmd capture-pane -p -t "$ORDER_PICKER")
[[ $SCREEN == *'type to filter'* && $SCREEN != *'Tab '* ]] || fail '(o-group-ui) filter footer has no Tab hint'
[[ $SCREEN == *"$EXPECTED_SESSIONS sessions, $EXPECTED_AGENTS agents  ·  type to filter"* ]] || fail '(o-group-ui) filter footer keeps the session and agent counts'
ok '(o-group-ui) filter footer has no Tab hint'
tmux_cmd send-keys -t "$ORDER_PICKER" Escape
wait_for_normal "$ORDER_PICKER" || fail '(o-group-ui) Esc leaves filter mode'
tmux_cmd send-keys -t "$ORDER_PICKER" q
for session in order-alpha order-beta order-zulu; do
  tmux_cmd kill-session -t "$session"
done

# (o2) x kills the window under the cursor only after y/N confirmation.
DOOMED_PANE=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s doomed -n doomed-window -c "$TMP_ROOT" 'exec sleep 3600')
run_state "$DOOMED_PANE" set pi blocked
tmux_cmd set-option -pt "$DOOMED_PANE" @ap_since "$(( $(date +%s) - 90 ))"
CURSOR_TARGET_PANE=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s cursor-target -n cursor-window -c "$TMP_ROOT" 'exec sleep 3600')
CURSOR_TARGET_SIBLING=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t cursor-target: -n sibling-window 'exec sleep 3600')
run_state "$CURSOR_TARGET_PANE" set pi blocked
run_state "$CURSOR_TARGET_SIBLING" set pi idle
now=$(date +%s)
tmux_cmd set-option -pt "$CURSOR_TARGET_PANE" @ap_since "$now"
tmux_cmd set-option -pt "$CURSOR_TARGET_SIBLING" @ap_since $((now - 10))
env -u TMUX script -q /dev/null tmux -L "$SERVER" attach-session -t doomed >/dev/null 2>&1 &
CLIENT_SCRIPT_PID=$!
DOOMED_CLIENT=''
for _ in $(seq 1 100); do
  DOOMED_CLIENT=$(tmux_cmd list-clients -F '#{client_name}' 2>/dev/null | head -n 1 || true)
  [[ -n $DOOMED_CLIENT ]] && break
  sleep 0.05
done
[[ -n $DOOMED_CLIENT ]] || fail '(o2) doomed client did not attach'
# The cursor target must lead the other non-current blocked groups by activity.
wait_for_next_second
tmux_cmd switch-client -c "$DOOMED_CLIENT" -t cursor-target || fail '(o2) visits the cursor target'
tmux_cmd switch-client -c "$DOOMED_CLIENT" -t doomed || fail '(o2) returns to the current group'
KILLER=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-test: -n ap-killer "exec \"$INSTALL_ROOT/bin/agent-pick\" --client \"$DOOMED_CLIENT\"")
wait_for "$KILLER" 'x kill' || fail '(o2) killer picker did not start'
FIRST_ROW=$(tmux_cmd capture-pane -p -t "$KILLER" | grep -E 'blocked[[:space:]]+pi|session[[:space:]]' | head -n 1)
[[ $FIRST_ROW == *doomed* ]] || {
  printf '%s\n' "$FIRST_ROW" >&2
  fail '(o2) current pane sorts first'
}
tmux_cmd send-keys -t "$KILLER" j
SECOND_ROW=$(picker_rows "$KILLER" | sed -n 2p)
wait_for_focused_row "$KILLER" "$SECOND_ROW" || fail '(o2) moves to the second row before deleting'
assert_match 'cursor-target' "$(picker_focused_row "$KILLER")" '(o2) moves to the second row before deleting'
CURSOR_TARGET_LOCATION=$(tmux_cmd display-message -p -t "$CURSOR_TARGET_PANE" '#{session_name}:#{window_index}.#{pane_index}')
[[ $(picker_rows "$KILLER") == *"$CURSOR_TARGET_LOCATION"* ]] || fail '(o2) target row is visible before delete'
tmux_cmd send-keys -t "$KILLER" x
wait_for "$KILLER" 'kill window cursor-window? [y/N]' || fail '(o2) prompts for the second-row window'
tmux_cmd send-keys -t "$KILLER" y
for i in $(seq 1 100); do
  [[ -z $(tmux_cmd list-windows -t cursor-target -F '#{window_name}' | grep -x -- cursor-window || true) ]] && break
  sleep 0.05
done
assert_eq '' "$(tmux_cmd list-windows -t cursor-target -F '#{window_name}' | grep -x -- cursor-window || true)" '(o2) second-row confirmation kills the window'
assert_eq 1 "$(tmux_cmd list-windows -t cursor-target -F '#{window_name}' | grep -x -- sibling-window | wc -l | tr -d ' ')" '(o2) keeps the sibling window'
assert_eq 1 "$(tmux_cmd list-sessions -F '#{session_name}' | grep -x -- cursor-target | wc -l | tr -d ' ')" '(o2) keeps the owning session'
wait_for_normal "$KILLER" || fail '(o2) picker stays open after second-row delete'
ROWS_AFTER_DELETE=''
for i in $(seq 1 100); do
  ROWS_AFTER_DELETE=$(picker_rows "$KILLER")
  [[ -n $ROWS_AFTER_DELETE && $ROWS_AFTER_DELETE != *"$CURSOR_TARGET_LOCATION"* ]] && break
  sleep 0.05
done
[[ -n $ROWS_AFTER_DELETE && $ROWS_AFTER_DELETE != *"$CURSOR_TARGET_LOCATION"* ]] || fail '(o2) reload drops the deleted window row'
FOCUSED_AFTER_DELETE=$(picker_focused_row "$KILLER")
assert_eq "$(printf '%s\n' "$ROWS_AFTER_DELETE" | sed -n 2p)" "$FOCUSED_AFTER_DELETE" '(o2) second-row delete preserves cursor position'
FIRST_PICKER_ROW=$(picker_rows "$KILLER" | head -n 1)
tmux_cmd send-keys -t "$KILLER" k
wait_for_focused_row "$KILLER" "$FIRST_PICKER_ROW" || fail '(o2) returns to the first row for the next delete'
assert_eq "$(picker_rows "$KILLER" | head -n 1)" "$(picker_focused_row "$KILLER")" '(o2) returns to the first row for the next delete'
tmux_cmd send-keys -t "$KILLER" x
wait_for "$KILLER" 'kill window doomed-window? [y/N]' || fail '(o2) x prompts before killing'
ok '(o2) x prompts before killing'
tmux_cmd send-keys -t "$KILLER" n
wait_for_normal "$KILLER" || fail '(o2) declining returns to the picker'
[[ -n $(tmux_cmd list-sessions -F '#{session_name}' | grep -x -- doomed || true) ]] || fail '(o2) declining keeps the session'
ok '(o2) declining keeps the session'

tmux_cmd send-keys -t "$KILLER" x
wait_for "$KILLER" 'kill window doomed-window? [y/N]' || fail '(o2) x prompts again after declining'
tmux_cmd send-keys -t "$KILLER" y
for i in $(seq 1 100); do
  [[ -z $(tmux_cmd list-windows -t doomed -F '#{window_name}' 2>/dev/null | grep -x -- doomed-window || true) ]] && break
  sleep 0.05
done
assert_eq '' "$(tmux_cmd list-windows -t doomed -F '#{window_name}' 2>/dev/null | grep -x -- doomed-window || true)" '(o2) confirmation kills the window'
assert_eq '' "$(tmux_cmd list-sessions -F '#{session_name}' | grep -x -- doomed || true)" '(o2) removes a session when its last window is killed'
CLIENT_SCRIPT_PID=''
wait_for_normal "$KILLER" || fail '(o2) picker stays open after killing'
for i in $(seq 1 100); do
  SCREEN=$(tmux_cmd capture-pane -p -t "$KILLER")
  [[ $SCREEN != *doomed* ]] && break
  sleep 0.05
done
[[ $SCREEN != *doomed* ]] || {
  printf '%s\n' "$SCREEN" >&2
  fail '(o2) reload drops the killed window row'
}
EXPECTED_SESSIONS=$(tmux_cmd list-sessions -F '#{session_id}' | wc -l | tr -d ' ')
EXPECTED_AGENTS=$(picker_agent_count)
[[ $SCREEN == *"$EXPECTED_SESSIONS sessions, $EXPECTED_AGENTS agents  ·  "* ]] || fail '(o2) reload updates the session and agent counts'
ok '(o2) reload drops the killed window row'

# (o3) x moves the current client to the next session before killing its last window.
CLOSE_CURRENT_PANE=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s close-current -n close-current-window -c "$TMP_ROOT" 'exec sleep 3600')
CLOSE_NEXT_PANE=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s close-next -c "$TMP_ROOT" 'exec sleep 3600')
run_state "$CLOSE_CURRENT_PANE" set pi blocked
run_state "$CLOSE_NEXT_PANE" set pi idle
env -u TMUX script -q /dev/null tmux -L "$SERVER" attach-session -t close-current >/dev/null 2>&1 &
CLIENT_SCRIPT_PID=$!
CLOSE_CLIENT=''
for _ in $(seq 1 100); do
  CLOSE_CLIENT=$(tmux_cmd list-clients -F '#{client_name} #{session_name}' 2>/dev/null | \
    awk '$2 == "close-current" { print $1; exit }' || true)
  [[ -n $CLOSE_CLIENT ]] && break
  sleep 0.05
done
[[ -n $CLOSE_CLIENT ]] || fail '(o3) close-current client did not attach'
CURRENT_KILLER=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-test: -n ap-current-killer "exec \"$INSTALL_ROOT/bin/agent-pick\" --client \"$CLOSE_CLIENT\"")
wait_for "$CURRENT_KILLER" 'x kill' || fail '(o3) current-session picker did not start'
tmux_cmd send-keys -t "$CURRENT_KILLER" x
wait_for "$CURRENT_KILLER" 'kill window close-current-window? [y/N]' || fail '(o3) prompts before killing the current window'
tmux_cmd send-keys -t "$CURRENT_KILLER" n
wait_for_normal "$CURRENT_KILLER" || fail '(o3) declining window deletion returns to the picker'
assert_eq close-current "$(tmux_cmd display-message -p -t "$CLOSE_CLIENT" '#{session_name}')" \
  '(o3) declining keeps the current client session'
ok '(o3) declining keeps the current client session'
tmux_cmd send-keys -t "$CURRENT_KILLER" x
wait_for "$CURRENT_KILLER" 'kill window close-current-window? [y/N]' || fail '(o3) prompts again for the current window'
tmux_cmd send-keys -t "$CURRENT_KILLER" y
for i in $(seq 1 100); do
  [[ -z $(tmux_cmd list-sessions -F '#{session_name}' | grep -x -- close-current || true) ]] && break
  sleep 0.05
done
assert_eq '' "$(tmux_cmd list-sessions -F '#{session_name}' | grep -x -- close-current || true)" \
  '(o3) confirmation kills the current session last window'
assert_eq close-next "$(tmux_cmd display-message -p -t "$CLOSE_CLIENT" '#{session_name}')" \
  '(o3) moves the client to the next session'
wait_for_normal "$CURRENT_KILLER" || fail '(o3) picker stays open after current-window deletion'
ok '(o3) current-window deletion moves the client to the next session'
tmux_cmd send-keys -t "$CURRENT_KILLER" q
tmux_cmd kill-session -t close-next
CLIENT_SCRIPT_PID=''

tmux_cmd send-keys -t "$PICKER" /
wait_for "$PICKER" 'type to filter' || fail '(p) filter mode did not open'
tmux_cmd send-keys -t "$PICKER" n X x J K
wait_for "$PICKER" 'nXxJK' || fail '(p) query was not accepted'
ok '(p) lets n, x, X, J, and K type while filtering'
tmux_cmd send-keys -t "$PICKER" Escape
wait_for_normal "$PICKER" || fail '(p) Esc did not leave filter mode'
SCREEN=$(tmux_cmd capture-pane -p -t "$PICKER")
if [[ $SCREEN == *'nX'* ]]; then
  printf '%s\n' "$SCREEN" >&2
  fail '(p) Esc clears filter query'
fi
ok '(p) Esc clears filter query'
ok '(p) Esc leaves filter mode'
tmux_cmd send-keys -t "$PICKER" Escape
for i in $(seq 1 100); do
  [[ $(tmux_cmd display-message -p -t "$PICKER" '#{pane_dead}') == 1 ]] && break
  sleep 0.05
done
assert_eq 1 "$(tmux_cmd display-message -p -t "$PICKER" '#{pane_dead}')" '(p) second Esc closes picker'

# Filter mode ranks by match quality, so an exact hit in the lowest tier
# outranks fuzzy hits above it. Normal mode keeps the computed order.
tmux_cmd new-session -d -s tira -c "$TMP_ROOT" 'exec sleep 3600'
PICKER=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-test: -n ap-picker-rank "exec \"$INSTALL_ROOT/bin/agent-pick\"")
wait_for_normal "$PICKER" || fail '(r) picker did not start'
tmux_cmd send-keys -t "$PICKER" /
wait_for "$PICKER" 'type to filter' || fail '(r) filter mode did not open'
tmux_cmd send-keys -t "$PICKER" t i r a
wait_for "$PICKER" 'filter> tira' || fail '(r) filter query was not accepted'
wait_for_first_row_match "$PICKER" 'session[[:space:]]+tira' || fail '(r) filter ranks the exact match first'
FIRST_ROW=$(tmux_cmd capture-pane -p -t "$PICKER" | grep -E '^ *(>|▌)? *(blocked|done|idle|working|session)[[:space:]]' | head -n 1)
[[ $FIRST_ROW =~ session[[:space:]]+tira ]] || { printf '%s\n' "$FIRST_ROW" >&2; fail '(r) filter ranks the exact match first'; }
ok '(r) filter ranks the exact match first'
tmux_cmd send-keys -t "$PICKER" Escape
wait_for_normal "$PICKER" || fail '(r) Esc did not leave filter mode'
tmux_cmd send-keys -t "$PICKER" Escape
tmux_cmd kill-session -t tira

# Typing a query restarts the cursor at the top of the list instead of keeping
# the row that happened to be focused before filtering.
PICKER=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-test: -n ap-picker-cursor "exec \"$INSTALL_ROOT/bin/agent-pick\"")
wait_for_normal "$PICKER" || fail '(u) cursor picker did not start'
THIRD_ROW=$(picker_rows "$PICKER" | sed -n 3p)
tmux_cmd send-keys -t "$PICKER" j
tmux_cmd send-keys -t "$PICKER" j
wait_for_focused_row "$PICKER" "$THIRD_ROW" || fail '(u) j moves the cursor down the list'
assert_eq "$(picker_rows "$PICKER" | sed -n 3p)" "$(picker_focused_row "$PICKER")" '(u) j moves the cursor down the list'
tmux_cmd send-keys -t "$PICKER" /
wait_for "$PICKER" 'type to filter' || fail '(u) filter mode did not open'
tmux_cmd send-keys -t "$PICKER" p
wait_for_focus_first_row "$PICKER" || fail '(u) typing resets the cursor to the first row'
assert_eq "$(picker_rows "$PICKER" | head -n 1)" "$(picker_focused_row "$PICKER")" '(u) typing resets the cursor to the first row'
tmux_cmd send-keys -t "$PICKER" Escape
tmux_cmd send-keys -t "$PICKER" Escape

# Verify boundary wrapping with a small isolated list so viewport scrolling does
# not confuse the visual first and last rows.
tmux -L "$WRAP_SERVER" -f /dev/null new-session -d -s ap-wrap -c "$TMP_ROOT" 'exec sleep 3600'
WRAP_INFO=$(tmux -L "$WRAP_SERVER" display-message -p '#{socket_path},#{pid},0')
OLD_SERVER=$SERVER
OLD_TMUX=$TMUX
SERVER=$WRAP_SERVER
export TMUX=$WRAP_INFO
WRAP_A=$(tmux_cmd display-message -p -t ap-wrap '#{pane_id}')
WRAP_B=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-wrap: -n wrap-b 'exec sleep 3600')
WRAP_C=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-wrap: -n wrap-c 'exec sleep 3600')
run_state "$WRAP_A" set pi blocked
run_state "$WRAP_B" set pi working
run_state "$WRAP_C" set pi done
WRAP_PICKER=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-wrap: -n wrap-picker "exec \"$ROOT/bin/agent-pick\"")
wait_for_normal "$WRAP_PICKER" || fail '(u2) wrap picker did not start'
EXPECTED_AGENTS=$(picker_agent_count)
WRAP_SCREEN=$(tmux_cmd capture-pane -p -t "$WRAP_PICKER")
[[ $WRAP_SCREEN == *"1 session, $EXPECTED_AGENTS agents  ·  Enter"* && $WRAP_SCREEN != *'1 sessions'* ]] || fail '(u2) footer uses the singular session count'
WRAP_FIRST=$(picker_rows "$WRAP_PICKER" | head -n 1)
WRAP_LAST=$(picker_rows "$WRAP_PICKER" | tail -n 1)
assert_eq "$WRAP_FIRST" "$(picker_focused_row "$WRAP_PICKER")" '(u2) starts at the first row'
WRAP_SECOND=$(picker_rows "$WRAP_PICKER" | sed -n 2p)
tmux_cmd send-keys -t "$WRAP_PICKER" j
wait_for_focused_row "$WRAP_PICKER" "$WRAP_SECOND" || fail '(u2) j moves to the second row'
tmux_cmd send-keys -t "$WRAP_PICKER" j
wait_for_focused_row "$WRAP_PICKER" "$WRAP_LAST" || fail '(u2) j moves to the last row'
tmux_cmd send-keys -t "$WRAP_PICKER" j
wait_for_focused_row "$WRAP_PICKER" "$WRAP_FIRST" || fail '(u2) j wraps from the bottom'
assert_eq "$WRAP_FIRST" "$(picker_focused_row "$WRAP_PICKER")" '(u2) j wraps from the bottom'
tmux_cmd send-keys -t "$WRAP_PICKER" k
wait_for_focused_row "$WRAP_PICKER" "$WRAP_LAST" || fail '(u2) k wraps from the top'
assert_eq "$WRAP_LAST" "$(picker_focused_row "$WRAP_PICKER")" '(u2) k wraps from the top'
tmux_cmd send-keys -t "$WRAP_PICKER" Down
wait_for_focused_row "$WRAP_PICKER" "$WRAP_FIRST" || fail '(u2) Down wraps from the bottom'
assert_eq "$WRAP_FIRST" "$(picker_focused_row "$WRAP_PICKER")" '(u2) Down wraps from the bottom'
tmux_cmd send-keys -t "$WRAP_PICKER" Up
wait_for_focused_row "$WRAP_PICKER" "$WRAP_LAST" || fail '(u2) Up wraps from the top'
assert_eq "$WRAP_LAST" "$(picker_focused_row "$WRAP_PICKER")" '(u2) Up wraps from the top'
tmux_cmd send-keys -t "$WRAP_PICKER" q

# The agent count uses the singular only for one agent row.
run_state "$WRAP_B" clear
run_state "$WRAP_C" clear
WRAP_SINGLE_PICKER=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-wrap: -n wrap-single-picker "exec \"$ROOT/bin/agent-pick\"")
wait_for_normal "$WRAP_SINGLE_PICKER" || fail '(u2) singular picker did not start'
WRAP_SINGLE_SCREEN=$(tmux_cmd capture-pane -p -t "$WRAP_SINGLE_PICKER")
[[ $WRAP_SINGLE_SCREEN == *'1 session, 1 agent  ·  Enter'* && $WRAP_SINGLE_SCREEN != *'1 agents'* ]] || fail '(u2) footer uses the singular agent count'
tmux_cmd send-keys -t "$WRAP_SINGLE_PICKER" q

# (u4) J/K move between whole session groups instead of individual rows. Each
# fixture group has two agent rows so the test also covers jumping from the
# middle of a group.
for session in ap-wrap group-alpha group-beta group-gamma; do
  tmux_cmd kill-session -t "$session" 2>/dev/null || true
done
GROUP_ALPHA=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s group-alpha -c "$TMP_ROOT" 'exec sleep 3600')
GROUP_ALPHA_SECOND=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t group-alpha: -n second 'exec sleep 3600')
GROUP_BETA=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s group-beta -c "$TMP_ROOT" 'exec sleep 3600')
GROUP_BETA_SECOND=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t group-beta: -n second 'exec sleep 3600')
GROUP_GAMMA=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s group-gamma -c "$TMP_ROOT" 'exec sleep 3600')
GROUP_GAMMA_SECOND=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t group-gamma: -n second 'exec sleep 3600')
now=$(date +%s)
for pane in "$GROUP_ALPHA" "$GROUP_ALPHA_SECOND" "$GROUP_BETA" "$GROUP_BETA_SECOND" "$GROUP_GAMMA" "$GROUP_GAMMA_SECOND"; do
  run_state "$pane" set pi working
  tmux_cmd set-option -pt "$pane" @ap_since "$now"
done
GROUP_TMUX_COUNT="$TMP_ROOT/group-tmux-calls"
REAL_TMUX=$(command -v tmux)
cat >"$TMP_ROOT/tmux-count" <<EOF
#!/bin/sh
printf 'call\\n' >> '$GROUP_TMUX_COUNT'
exec '$REAL_TMUX' "\$@"
EOF
chmod +x "$TMP_ROOT/tmux-count"
GROUP_PICKER=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t group-alpha: -n picker "TMUX_BIN='$TMP_ROOT/tmux-count' exec \"$ROOT/bin/agent-pick\"")
wait_for_normal "$GROUP_PICKER" || fail '(u4) group picker did not start'
GROUP_TMUX_CALLS_BEFORE=$(wc -l <"$GROUP_TMUX_COUNT" | tr -d ' ')
(( GROUP_TMUX_CALLS_BEFORE > 0 )) || fail '(u4) counting tmux wrapper is active'
GROUP_ROWS=$(picker_rows "$GROUP_PICKER")
GROUP_METADATA=$(TMUX_PANE="$GROUP_PICKER" "$ROOT/bin/agent-pick" --rows)
mapfile -t GROUP_STARTS < <(printf '%s\n' "$GROUP_METADATA" | awk -F '\t' '$2 != previous { print NR; previous = $2 }')
(( ${#GROUP_STARTS[@]} == 3 )) || fail '(u4) fixture has three session groups'
group_row_at() {
  printf '%s\n' "$GROUP_ROWS" | sed -n "${1}p"
}
assert_eq "$(group_row_at "${GROUP_STARTS[0]}")" "$(picker_focused_row "$GROUP_PICKER")" '(u4) starts at the first group'
tmux_cmd send-keys -t "$GROUP_PICKER" J
wait_for_focused_row "$GROUP_PICKER" "$(group_row_at "${GROUP_STARTS[1]}")" || fail '(u4) J moves to the next group'
tmux_cmd send-keys -t "$GROUP_PICKER" J
wait_for_focused_row "$GROUP_PICKER" "$(group_row_at "${GROUP_STARTS[2]}")" || fail '(u4) J moves through groups'
tmux_cmd send-keys -t "$GROUP_PICKER" J
wait_for_focused_row "$GROUP_PICKER" "$(group_row_at "${GROUP_STARTS[0]}")" || fail '(u4) J wraps to the first group'
tmux_cmd send-keys -t "$GROUP_PICKER" K
wait_for_focused_row "$GROUP_PICKER" "$(group_row_at "${GROUP_STARTS[2]}")" || fail '(u4) K wraps to the last group'
tmux_cmd send-keys -t "$GROUP_PICKER" K
wait_for_focused_row "$GROUP_PICKER" "$(group_row_at "${GROUP_STARTS[1]}")" || fail '(u4) K moves to the previous group'
# From the second row of a group, J and K still move by whole groups rather
# than stopping at the current group's first row.
tmux_cmd send-keys -t "$GROUP_PICKER" j
wait_for_focused_row "$GROUP_PICKER" "$(group_row_at "$((GROUP_STARTS[1] + 1))")" || fail '(u4) j enters the second group rows'
tmux_cmd send-keys -t "$GROUP_PICKER" J
wait_for_focused_row "$GROUP_PICKER" "$(group_row_at "${GROUP_STARTS[2]}")" || fail '(u4) J from mid-group reaches the next group'
tmux_cmd send-keys -t "$GROUP_PICKER" j
wait_for_focused_row "$GROUP_PICKER" "$(group_row_at "$((GROUP_STARTS[2] + 1))")" || fail '(u4) j enters the last group rows'
tmux_cmd send-keys -t "$GROUP_PICKER" K
wait_for_focused_row "$GROUP_PICKER" "$(group_row_at "${GROUP_STARTS[1]}")" || fail '(u4) K from mid-group reaches the previous group'
GROUP_TMUX_CALLS_AFTER=$(wc -l <"$GROUP_TMUX_COUNT" | tr -d ' ')
assert_eq "$GROUP_TMUX_CALLS_BEFORE" "$GROUP_TMUX_CALLS_AFTER" '(u4) group jumps do not rescan tmux'
tmux_cmd send-keys -t "$GROUP_PICKER" q
for session in group-alpha group-beta group-gamma; do
  tmux_cmd kill-session -t "$session" 2>/dev/null || true
done
tmux_cmd new-session -d -s ap-wrap -c "$TMP_ROOT" 'exec sleep 3600'

# ctrl-d and ctrl-u use fzf's half-page actions. The session list is longer than
# the viewport, so the focused row should move within the visible page rather
# than jumping a full page or wrapping at an edge.
for i in $(seq 1 18); do
  SCROLL_PANE=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s "scroll-$i" -c "$TMP_ROOT" 'exec sleep 3600')
  run_state "$SCROLL_PANE" set pi working
done
SCROLL_PICKER=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-wrap: -n scroll-picker "exec \"$ROOT/bin/agent-pick\"")
wait_for_normal "$SCROLL_PICKER" || fail '(u3) scroll picker did not start'
SCROLL_BEFORE=$(picker_rows "$SCROLL_PICKER")
SCROLL_FIRST=$(printf '%s\n' "$SCROLL_BEFORE" | head -n 1)
SCROLL_VISIBLE=$(printf '%s\n' "$SCROLL_BEFORE" | wc -l | tr -d ' ')
(( SCROLL_VISIBLE >= 5 )) || fail '(u3) test list does not fill the picker viewport'
assert_eq "$SCROLL_FIRST" "$(picker_focused_row "$SCROLL_PICKER")" '(u3) starts at the first row'
SCROLL_EXPECTED=$((SCROLL_VISIBLE / 2 + 1))
SCROLL_EXPECTED_ROW=$(printf '%s\n' "$SCROLL_BEFORE" | sed -n "${SCROLL_EXPECTED}p")
tmux_cmd send-keys -t "$SCROLL_PICKER" C-d
wait_for_focused_row "$SCROLL_PICKER" "$SCROLL_EXPECTED_ROW" || fail '(u3) ctrl-d moves down by half a page'
SCROLL_FOCUSED=$(picker_focused_row "$SCROLL_PICKER")
[[ -n $SCROLL_FOCUSED && $SCROLL_FOCUSED != "$SCROLL_FIRST" ]] || fail '(u3) ctrl-d moves down the session list'
SCROLL_INDEX=$(printf '%s\n' "$SCROLL_BEFORE" | grep -nFx -- "$SCROLL_FOCUSED" | cut -d: -f1)
[[ $SCROLL_INDEX =~ ^[0-9]+$ ]] || fail '(u3) ctrl-d keeps the cursor within the visible page'
assert_eq "$SCROLL_EXPECTED" "$SCROLL_INDEX" '(u3) ctrl-d moves down by half a page'
tmux_cmd send-keys -t "$SCROLL_PICKER" C-u
wait_for_focused_row "$SCROLL_PICKER" "$SCROLL_FIRST" || fail '(u3) ctrl-u moves up by half a page'
assert_eq "$SCROLL_FIRST" "$(picker_focused_row "$SCROLL_PICKER")" '(u3) ctrl-u moves up by half a page'
tmux_cmd send-keys -t "$SCROLL_PICKER" q
SERVER=$OLD_SERVER
export TMUX=$OLD_TMUX

# The preview follows the bottom of the pane, so the newest output is visible
# without scrolling to it first. The agent pane is taller than the preview
# window so the top and bottom markers cannot both fit.
PREVIEW_LOG="$TMP_ROOT/preview-lines"
{
  printf 'preview-top\n'
  for i in $(seq 1 76); do printf 'preview-filler-%02d\n' "$i"; done
  printf 'preview-bottom\n'
} >"$PREVIEW_LOG"
PREVIEW_PANE=$(tmux_cmd new-session -d -P -F '#{pane_id}' -x 100 -y 80 -s ap-preview-scroll -c "$TMP_ROOT" "cat '$PREVIEW_LOG'; exec sleep 3600")
run_state "$PREVIEW_PANE" set pi blocked
PICKER=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-test: -n ap-picker-preview "TMUX_PANE=$PREVIEW_PANE exec \"$INSTALL_ROOT/bin/agent-pick\"")
wait_for_normal "$PICKER" || fail '(u2) preview picker did not start'
wait_for "$PICKER" 'preview-bottom' || fail '(u2) preview shows the bottom of the pane'
PREVIEW_SCREEN=$(tmux_cmd capture-pane -p -t "$PICKER")
[[ $PREVIEW_SCREEN == *preview-bottom* ]] || {
  printf '%s\n' "$PREVIEW_SCREEN" >&2
  fail '(u2) preview shows the bottom of the pane'
}
ok '(u2) preview shows the bottom of the pane'
[[ $PREVIEW_SCREEN != *preview-top* ]] || fail '(u2) preview scrolled past the top of the pane'
PICKER_HEIGHT=$(tmux_cmd display-message -p -t "$PICKER" '#{pane_height}')
PREVIEW_BOTTOM_LINE=$(printf '%s\n' "$PREVIEW_SCREEN" | awk '/preview-bottom/ { print NR; exit }')
FIRST_ROW_LINE=$(printf '%s\n' "$PREVIEW_SCREEN" | awk '/(blocked|working|done|idle|session)[[:space:]]/ { print NR; exit }')
[[ -n $FIRST_ROW_LINE && $PREVIEW_BOTTOM_LINE -lt $FIRST_ROW_LINE ]] || fail '(u2) preview sits above the list'
(( FIRST_ROW_LINE > PREVIEW_BOTTOM_LINE + 1 )) || fail '(u2) preview has spacing before the list'
(( FIRST_ROW_LINE > PICKER_HEIGHT / 2 )) || fail '(u2) preview uses more than half the picker height'
(( $(picker_rows "$PICKER" | wc -l) >= 2 )) || fail '(u2) multiple rows remain visible below the preview'
[[ $PREVIEW_SCREEN == *'x kill'* ]] || fail '(u2) footer remains visible below the preview'
ok '(u2) larger stacked preview retains rows and footer'
tmux_cmd send-keys -t "$PICKER" Escape
run_state "$PREVIEW_PANE" clear

PICKER=$(tmux_cmd new-window -d -t ap-test: -n ap-picker-q "exec \"$INSTALL_ROOT/bin/agent-pick\"")
PICKER=$(tmux_cmd display-message -p -t ap-test:ap-picker-q '#{pane_id}')
wait_for "$PICKER" 'x kill' || fail '(p) q picker did not start'
tmux_cmd send-keys -t "$PICKER" q
for i in $(seq 1 100); do
  [[ $(tmux_cmd display-message -p -t "$PICKER" '#{pane_dead}') == 1 ]] && break
  sleep 0.05
done
assert_eq 1 "$(tmux_cmd display-message -p -t "$PICKER" '#{pane_dead}')" '(p) q closes picker'

PICKER=$(tmux_cmd new-window -d -t ap-test: -n ap-picker2 "exec \"$INSTALL_ROOT/bin/agent-pick\"")
PICKER=$(tmux_cmd display-message -p -t ap-test:ap-picker2 '#{pane_id}')
wait_for "$PICKER" 'x kill' || fail '(r) picker did not start'
tmux_cmd send-keys -t "$PICKER" n
wait_for "$PICKER" 'Enter new session' || fail '(r) directory picker did not open'
ok '(r) n opens directory picker'
tmux_cmd send-keys -t "$PICKER" Escape
wait_for "$PICKER" 'x kill' || fail '(r) Esc did not return to agents'
ok '(r) Esc returns to agent picker'
tmux_cmd send-keys -t "$PICKER" n
wait_for "$PICKER" 'Enter new session' || fail '(s) directory picker did not reopen'
tmux_cmd send-keys -t "$PICKER" -l -- '/no/such/dir'
tmux_cmd send-keys -t "$PICKER" Enter
wait_for "$PICKER" 'no such directory' || fail '(s) invalid directory was not reported'
assert_eq 0 "$(tmux_cmd display-message -p -t "$PICKER" '#{pane_dead}')" '(s) invalid directory keeps picker alive'
ok '(s) invalid directory keeps picker alive'

# Selecting an existing directory from the new-session picker creates a second session.
PICKER_EXISTING_DIR="$TMP_ROOT/picker-existing"
mkdir -p "$PICKER_EXISTING_DIR"
OPENED=$("$ROOT/bin/agent-new" --open "$PICKER_EXISTING_DIR") || fail '(t) seeds an existing picker directory session'
assert_eq picker-existing "$OPENED" '(t) seeds the existing picker session'
PICKER=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-test: -n ap-picker-existing "exec \"$INSTALL_ROOT/bin/agent-pick\"")
wait_for_normal "$PICKER" || fail '(t) existing-directory picker did not start'
tmux_cmd send-keys -t "$PICKER" n
wait_for "$PICKER" 'Enter new session' || fail '(t) existing-directory picker did not open'
tmux_cmd send-keys -t "$PICKER" -l -- picker-existing
tmux_cmd send-keys -t "$PICKER" Enter
for i in $(seq 1 100); do
  [[ $(tmux_cmd display-message -p -t "$PICKER" '#{pane_dead}' 2>/dev/null || true) == 1 ]] && break
  sleep 0.05
done
assert_eq 1 "$(tmux_cmd display-message -p -t "$PICKER" '#{pane_dead}' 2>/dev/null || true)" '(t) opening an existing directory closes the picker'
assert_eq "$PICKER_EXISTING_DIR" "$(tmux_cmd display-message -p -t picker-existing-2 '#{session_path}')" '(t) creates a new session for an existing directory'

# Successful Enter must resolve the query and create the selected session.
ENTER_DIR="$TMP_ROOT/enter-dir"
mkdir -p "$ENTER_DIR"
PICKER=$(tmux_cmd new-window -d -t ap-test: -n ap-picker3 "exec \"$INSTALL_ROOT/bin/agent-pick\"")
PICKER=$(tmux_cmd display-message -p -t ap-test:ap-picker3 '#{pane_id}')
wait_for "$PICKER" 'x kill' || fail '(r) success picker did not start'
tmux_cmd send-keys -t "$PICKER" n
wait_for "$PICKER" 'Enter new session' || fail '(r) success directory picker did not open'
tmux_cmd send-keys -t "$PICKER" -l -- "$ENTER_DIR"
tmux_cmd send-keys -t "$PICKER" Enter
for i in $(seq 1 100); do
  [[ $(tmux_cmd display-message -p -t "$PICKER" '#{pane_dead}') == 1 ]] && break
  sleep 0.05
done
assert_eq 1 "$(tmux_cmd display-message -p -t "$PICKER" '#{pane_dead}')" '(r) Enter closes after opening a directory'
assert_eq "$ENTER_DIR" "$(tmux_cmd display-message -p -t enter-dir '#{session_path}')" '(r) Enter creates the selected session'

# Home-relative fixtures cover explicit typed paths and dotfile fuzzy queries.
HOME_RELATIVE_HOME="$TMP_ROOT/home-relative"
HOME_RELATIVE_DIR="$HOME_RELATIVE_HOME/.pi/agent"
HOME_RELATIVE_ZO="$TMP_ROOT/home-relative-zo"
mkdir -p "$HOME_RELATIVE_DIR" "$HOME_RELATIVE_ZO"
HOME="$HOME_RELATIVE_HOME" _ZO_DATA_DIR="$HOME_RELATIVE_ZO" zoxide add "$HOME_RELATIVE_DIR"
HOME_RELATIVE_TYPED="$HOME_RELATIVE_HOME/typed-only"
mkdir -p "$HOME_RELATIVE_TYPED"
PICKER=$(tmux_cmd new-window -d -t ap-test: -n ap-picker-home-typed "HOME='$HOME_RELATIVE_HOME' _ZO_DATA_DIR='$HOME_RELATIVE_ZO' exec \"$INSTALL_ROOT/bin/agent-new\"")
PICKER=$(tmux_cmd display-message -p -t ap-test:ap-picker-home-typed '#{pane_id}')
wait_for "$PICKER" 'Enter new session' || fail '(r-home) typed-home picker did not start'
tmux_cmd send-keys -t "$PICKER" -l -- '~/typed-only'
tmux_cmd send-keys -t "$PICKER" Enter
for i in $(seq 1 100); do
  [[ $(tmux_cmd display-message -p -t "$PICKER" '#{pane_dead}') == 1 ]] && break
  sleep 0.05
done
assert_eq 1 "$(tmux_cmd display-message -p -t "$PICKER" '#{pane_dead}')" '(r-home) Enter closes after a typed home path'
assert_eq "$HOME_RELATIVE_TYPED" "$(tmux_cmd display-message -p -t typed-only '#{session_path}')" '(r-home) typed home path overrides selection'

# A dotfile-looking query should still use the selected home-relative row.
PICKER=$(tmux_cmd new-window -d -t ap-test: -n ap-picker-home "HOME='$HOME_RELATIVE_HOME' _ZO_DATA_DIR='$HOME_RELATIVE_ZO' exec \"$INSTALL_ROOT/bin/agent-new\"")
PICKER=$(tmux_cmd display-message -p -t ap-test:ap-picker-home '#{pane_id}')
wait_for "$PICKER" 'Enter new session' || fail '(r-home) home-relative picker did not start'
tmux_cmd send-keys -t "$PICKER" -l -- '.pi/agent'
tmux_cmd send-keys -t "$PICKER" Enter
for i in $(seq 1 100); do
  [[ $(tmux_cmd display-message -p -t "$PICKER" '#{pane_dead}') == 1 ]] && break
  sleep 0.05
done
assert_eq 1 "$(tmux_cmd display-message -p -t "$PICKER" '#{pane_dead}')" '(r-home) Enter closes after a dotfile query'
assert_eq "$HOME_RELATIVE_DIR" "$(tmux_cmd display-message -p -t agent '#{session_path}')" '(r-home) dotfile query opens the selected home-relative directory'
# The empty list keeps the new-session key reachable. Clear every pane so a
# state left by an earlier fixture cannot keep the list non-empty.
while IFS= read -r pane; do
  [[ -n $pane ]] && run_state "$pane" clear
done < <(tmux_cmd list-panes -a -F '#{pane_id}')
PICKER=$(tmux_cmd new-window -d -t ap-test: -n ap-empty "exec \"$INSTALL_ROOT/bin/agent-pick\"")
PICKER=$(tmux_cmd display-message -p -t ap-test:ap-empty '#{pane_id}')
wait_for "$PICKER" 'no agents' || fail '(o) empty list shows its footer'
ok '(o) empty list shows its footer'
EMPTY_AGENT=$(new_pane empty-agent)
run_state "$EMPTY_AGENT" set pi working
# Escape re-renders the footer from a fresh listing without leaving the picker.
tmux_cmd send-keys -t "$PICKER" /
wait_for "$PICKER" 'type to filter' || fail '(o) empty picker enters filter mode'
tmux_cmd send-keys -t "$PICKER" Escape
wait_for "$PICKER" 'x kill' || fail '(o) empty picker updates its footer after an agent appears'
SCREEN=$(tmux_cmd capture-pane -p -t "$PICKER")
[[ $SCREEN != *'no agents'* ]] || fail '(o) empty picker drops the stale empty footer'
ok '(o) empty picker drops the stale empty footer'
run_state "$EMPTY_AGENT" clear
tmux_cmd kill-pane -t "$EMPTY_AGENT"
tmux_cmd send-keys -t "$PICKER" /
wait_for "$PICKER" 'type to filter' || fail '(o) empty picker re-enters filter mode'
tmux_cmd send-keys -t "$PICKER" Escape
wait_for "$PICKER" 'no agents' || fail '(o) picker restores empty footer after the agent disappears'
ok '(o) picker restores empty footer after the agent disappears'
tmux_cmd send-keys -t "$PICKER" Escape
for i in $(seq 1 100); do
  [[ $(tmux_cmd display-message -p -t "$PICKER" '#{pane_dead}') == 1 ]] && break
  sleep 0.05
done
assert_eq 1 "$(tmux_cmd display-message -p -t "$PICKER" '#{pane_dead}')" '(o) empty picker closes normally'


# (o4) X purges day-old agent windows after one confirmation. A window is old
# only when every agent row in it is day-old; current, attached, and
# blocked/working windows are protected.
now=$(date +%s)
OLD_ALPHA=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s old-alpha -n old-alpha-window -c "$TMP_ROOT" 'exec sleep 3600')
run_state "$OLD_ALPHA" set pi done
tmux_cmd set-option -pt "$OLD_ALPHA" @ap_since $((now - 90000))
OLD_BETA=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s old-beta -n old-beta-window -c "$TMP_ROOT" 'exec sleep 3600')
OLD_BETA_WINDOW=$(tmux_cmd display-message -p -t "$OLD_BETA" '#{window_id}')
OLD_BETA_SECOND=$(tmux_cmd split-window -d -P -F '#{pane_id}' -t "$OLD_BETA_WINDOW" -c "$TMP_ROOT" 'exec sleep 3600')
run_state "$OLD_BETA" set pi done
run_state "$OLD_BETA_SECOND" set pi done
tmux_cmd set-option -pt "$OLD_BETA" @ap_since $((now - 90000))
tmux_cmd set-option -pt "$OLD_BETA_SECOND" @ap_since $((now - 90000))
OLD_MIXED=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s old-mixed -n old-mixed-window -c "$TMP_ROOT" 'exec sleep 3600')
OLD_MIXED_WINDOW=$(tmux_cmd display-message -p -t "$OLD_MIXED" '#{window_id}')
OLD_MIXED_FRESH=$(tmux_cmd split-window -d -P -F '#{pane_id}' -t "$OLD_MIXED_WINDOW" -c "$TMP_ROOT" 'exec sleep 3600')
run_state "$OLD_MIXED" set pi done
run_state "$OLD_MIXED_FRESH" set pi idle
tmux_cmd set-option -pt "$OLD_MIXED" @ap_since $((now - 90000))
tmux_cmd set-option -pt "$OLD_MIXED_FRESH" @ap_since $((now - 10))
OLD_BLOCKED=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s old-blocked -n old-blocked-window -c "$TMP_ROOT" 'exec sleep 3600')
run_state "$OLD_BLOCKED" set pi blocked
tmux_cmd set-option -pt "$OLD_BLOCKED" @ap_since $((now - 180000))
OLD_RECENT=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s old-recent -n old-recent-window -c "$TMP_ROOT" 'exec sleep 3600')
run_state "$OLD_RECENT" set pi done
tmux_cmd set-option -pt "$OLD_RECENT" @ap_since $((now - 90))
OLD_ATTACHED=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s old-attached -n old-attached-window -c "$TMP_ROOT" 'exec sleep 3600')
OLD_ATTACHED_WINDOW=$(tmux_cmd display-message -p -t "$OLD_ATTACHED" '#{window_id}')
OLD_ATTACHED_BACKGROUND=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t old-attached: -n old-attached-bg -c "$TMP_ROOT" 'exec sleep 3600')
run_state "$OLD_ATTACHED" set pi done
run_state "$OLD_ATTACHED_BACKGROUND" set pi done
tmux_cmd set-option -pt "$OLD_ATTACHED" @ap_since $((now - 90000))
tmux_cmd set-option -pt "$OLD_ATTACHED_BACKGROUND" @ap_since $((now - 90000))
env -u TMUX script -q /dev/null tmux -L "$SERVER" attach-session -t old-attached >/dev/null 2>&1 &
CLIENT_SCRIPT_PID=$!
OLD_ATTACHED_CLIENT=''
for _ in $(seq 1 100); do
  OLD_ATTACHED_CLIENT=$(tmux_cmd list-clients -F '#{client_name} #{session_name}' 2>/dev/null |
    awk '$2 == "old-attached" { print $1; exit }' || true)
  [[ -n $OLD_ATTACHED_CLIENT ]] && break
  sleep 0.05
done
[[ -n $OLD_ATTACHED_CLIENT ]] || fail '(o4) old attached client did not attach'
OLD_LINKED=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s old-linked-source -n old-linked-window -c "$TMP_ROOT" 'exec sleep 3600')
run_state "$OLD_LINKED" set pi done
tmux_cmd set-option -pt "$OLD_LINKED" @ap_since $((now - 90000))
OLD_LINKED_WINDOW=$(tmux_cmd display-message -p -t "$OLD_LINKED" '#{window_id}')
tmux_cmd link-window -s "$OLD_LINKED_WINDOW" -t old-attached: || fail '(o4) links an old window into the attached session'
tmux_cmd select-window -t "$OLD_ATTACHED_WINDOW"
OLD_ATTACHED_SESSION_BEFORE=$(tmux_cmd display-message -p -t "$OLD_ATTACHED_CLIENT" '#{session_name}')
OLD_ATTACHED_WINDOW_BEFORE=$(tmux_cmd display-message -p -t "$OLD_ATTACHED_CLIENT" '#{window_id}')
assert_eq old-attached "$OLD_ATTACHED_SESSION_BEFORE" '(o4) records the popup client session'
assert_eq "$OLD_ATTACHED_WINDOW" "$OLD_ATTACHED_WINDOW_BEFORE" '(o4) records the popup client active window'
OLD_DETACHED_CURRENT=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s old-detached-current -n old-detached-active -c "$TMP_ROOT" 'exec sleep 3600')
OLD_DETACHED_CURRENT_WINDOW=$(tmux_cmd display-message -p -t "$OLD_DETACHED_CURRENT" '#{window_id}')
OLD_DETACHED_BACKGROUND=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t old-detached-current: -n old-detached-bg -c "$TMP_ROOT" 'exec sleep 3600')
run_state "$OLD_DETACHED_CURRENT" set pi done
run_state "$OLD_DETACHED_BACKGROUND" set pi done
tmux_cmd set-option -pt "$OLD_DETACHED_CURRENT" @ap_since $((now - 90000))
tmux_cmd set-option -pt "$OLD_DETACHED_BACKGROUND" @ap_since $((now - 90000))
tmux_cmd select-window -t "$OLD_DETACHED_CURRENT_WINDOW"
OLD_DETACHED_WINDOWS=$(TMUX_PANE="$OLD_DETACHED_CURRENT" "$ROOT/bin/agent-pick" --old-windows 2>/dev/null || true)
assert_eq "$(printf 'old-alpha-window\nold-beta-window')" \
  "$(printf '%s\n' "$OLD_DETACHED_WINDOWS" | awk -F '\t' 'NF >= 2 { print $2 }' | LC_ALL=C sort)" \
  '(o4) current session windows are protected without attachment metadata'
OLD_WINDOWS=$(TMUX_PANE="$OLD_ALPHA" "$ROOT/bin/agent-pick" --old-windows 2>/dev/null || true)
assert_eq "$(printf 'old-beta-window\nold-detached-active\nold-detached-bg')" \
  "$(printf '%s\n' "$OLD_WINDOWS" | awk -F '\t' 'NF >= 2 { print $2 }' | LC_ALL=C sort)" \
  '(o4) only fully day-old windows are purge candidates'
OLD_WINDOWS_FOR_CLIENT=$("$ROOT/bin/agent-pick" --old-windows --client "$OLD_ATTACHED_CLIENT" 2>/dev/null || true)
assert_eq "$(printf 'old-alpha-window\nold-beta-window\nold-detached-active\nold-detached-bg')" "$(printf '%s\n' "$OLD_WINDOWS_FOR_CLIENT" | awk -F '\t' 'NF >= 2 { print $2 }' | LC_ALL=C sort)" \
  '(o4) client-qualified listing protects the attached session'
tmux_cmd kill-session -t old-detached-current 2>/dev/null || true
PICKER_OLD_CURRENT=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-test: -n ap-picker-old-current -c "$TMP_ROOT" 'exec sleep 3600')
PICKER_OLD_CURRENT_WINDOW=$(tmux_cmd display-message -p -t "$PICKER_OLD_CURRENT" '#{window_id}')
run_state "$PICKER_OLD_CURRENT" set pi done
tmux_cmd set-option -pt "$PICKER_OLD_CURRENT" @ap_since $((now - 90000))
OLD_PICKER=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-test: -n ap-old-picker "exec \"$INSTALL_ROOT/bin/agent-pick\"")
PICKER_WINDOW=$(tmux_cmd display-message -p -t "$OLD_PICKER" '#{window_id}')
tmux_cmd select-window -t "$OLD_PICKER"
wait_for_normal "$OLD_PICKER" || fail '(o4) old-window picker did not start'
tmux_cmd send-keys -t "$OLD_PICKER" -l -- X
wait_for "$OLD_PICKER" 'kill 2 old windows? [y/N]' || fail '(o4) X prompts once with the old window count'
tmux_cmd send-keys -t "$OLD_PICKER" n
wait_for_normal "$OLD_PICKER" || fail '(o4) declining old-window purge returns to the picker'
assert_eq 1 "$(tmux_cmd list-sessions -F '#{session_name}' | grep -c -x -- old-alpha)" '(o4) declining keeps the first old window'
assert_eq 1 "$(tmux_cmd list-sessions -F '#{session_name}' | grep -c -x -- old-beta)" '(o4) declining keeps the second old window'
assert_eq "$OLD_ATTACHED_SESSION_BEFORE" "$(tmux_cmd display-message -p -t "$OLD_ATTACHED_CLIENT" '#{session_name}')" \
  '(o4) declining leaves the popup client session unchanged'
assert_eq "$OLD_ATTACHED_WINDOW_BEFORE" "$(tmux_cmd display-message -p -t "$OLD_ATTACHED_CLIENT" '#{window_id}')" \
  '(o4) declining leaves the popup client window unchanged'
assert_eq "$PICKER_OLD_CURRENT_WINDOW" "$(tmux_cmd display-message -p -t "$PICKER_OLD_CURRENT_WINDOW" '#{window_id}')" \
  '(o4) declining keeps an old background window in the picker session'
tmux_cmd send-keys -t "$OLD_PICKER" -l -- X
wait_for "$OLD_PICKER" 'kill 2 old windows? [y/N]' || fail '(o4) X prompts again after declining'
tmux_cmd send-keys -t "$OLD_PICKER" y
for i in $(seq 1 100); do
  [[ -z $(tmux_cmd list-sessions -F '#{session_name}' | grep -x -e old-alpha -e old-beta || true) ]] && break
  sleep 0.05
done
assert_eq '' "$(tmux_cmd list-sessions -F '#{session_name}' | grep -x -e old-alpha -e old-beta || true)" \
  '(o4) confirming kills every unprotected day-old window'
assert_eq "$OLD_ATTACHED_SESSION_BEFORE" "$(tmux_cmd display-message -p -t "$OLD_ATTACHED_CLIENT" '#{session_name}')" \
  '(o4) confirming leaves the popup client session unchanged'
assert_eq "$OLD_ATTACHED_WINDOW_BEFORE" "$(tmux_cmd display-message -p -t "$OLD_ATTACHED_CLIENT" '#{window_id}')" \
  '(o4) confirming leaves the popup client window unchanged'
assert_eq "$PICKER_OLD_CURRENT_WINDOW" "$(tmux_cmd display-message -p -t "$PICKER_OLD_CURRENT_WINDOW" '#{window_id}')" \
  '(o4) confirming keeps an old background window in the picker session'
assert_eq ap-test "$(tmux_cmd display-message -p -t "$OLD_PICKER" '#{session_name}')" \
  '(o4) the picker remains in its original session'
assert_eq "$PICKER_WINDOW" "$(tmux_cmd display-message -p -t "$OLD_PICKER" '#{window_id}')" \
  '(o4) the picker remains in its original window'
assert_eq 3 "$(tmux_cmd list-windows -t old-attached -F '#{window_id}' | wc -l | tr -d ' ')" \
  '(o4) keeps every window in the popup client session'
for session in old-mixed old-blocked old-recent old-attached; do
  assert_eq 1 "$(tmux_cmd list-sessions -F '#{session_name}' | grep -c -x -- "$session")" "(o4) keeps $session"
done
wait_for_normal "$OLD_PICKER" || fail '(o4) picker stays open after old-window purge'
for i in $(seq 1 100); do
  OLD_SCREEN=$(tmux_cmd capture-pane -p -t "$OLD_PICKER")
  [[ $OLD_SCREEN != *old-alpha* && $OLD_SCREEN != *old-beta* ]] && break
  sleep 0.05
done
[[ $OLD_SCREEN != *old-alpha* && $OLD_SCREEN != *old-beta* ]] || fail '(o4) reload removes purged rows'
ok '(o4) reload removes purged rows'
tmux_cmd send-keys -t "$OLD_PICKER" q
tmux_cmd kill-window -t "$PICKER_OLD_CURRENT_WINDOW" 2>/dev/null || true
for session in old-mixed old-blocked old-recent old-attached old-linked-source; do
  tmux_cmd kill-session -t "$session" 2>/dev/null || true
done
kill "$CLIENT_SCRIPT_PID" >/dev/null 2>&1 || true
CLIENT_SCRIPT_PID=''

# The confirmed set is revalidated after the prompt: a row that becomes
# blocked while the user is deciding must not be killed.
OLD_RACE_A=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s old-race-a -n old-race-a-window -c "$TMP_ROOT" 'exec sleep 3600')
OLD_RACE_B=$(tmux_cmd new-session -d -P -F '#{pane_id}' -s old-race-b -n old-race-b-window -c "$TMP_ROOT" 'exec sleep 3600')
run_state "$OLD_RACE_A" set pi done
run_state "$OLD_RACE_B" set pi done
tmux_cmd set-option -pt "$OLD_RACE_A" @ap_since $((now - 90000))
tmux_cmd set-option -pt "$OLD_RACE_B" @ap_since $((now - 90000))
OLD_RACE_PICKER=$(tmux_cmd new-window -d -P -F '#{pane_id}' -t ap-test: -n ap-old-race-picker "exec \"$INSTALL_ROOT/bin/agent-pick\"")
wait_for_normal "$OLD_RACE_PICKER" || fail '(o4) race picker did not start'
tmux_cmd send-keys -t "$OLD_RACE_PICKER" -l -- X
wait_for "$OLD_RACE_PICKER" 'kill 2 old windows? [y/N]' || fail '(o4) race prompt shows both original targets'
run_state "$OLD_RACE_A" set pi blocked
tmux_cmd set-option -pt "$OLD_RACE_A" @ap_since $((now - 90000))
tmux_cmd send-keys -t "$OLD_RACE_PICKER" y
for i in $(seq 1 100); do
  [[ -z $(tmux_cmd list-sessions -F '#{session_name}' | grep -x -- old-race-b || true) ]] && break
  sleep 0.05
done
assert_eq '' "$(tmux_cmd list-sessions -F '#{session_name}' | grep -x -- old-race-b || true)" \
  '(o4) revalidation still kills the unchanged old window'
assert_eq 1 "$(tmux_cmd list-sessions -F '#{session_name}' | grep -c -x -- old-race-a)" \
  '(o4) revalidation spares a window that became blocked'
wait_for_normal "$OLD_RACE_PICKER" || fail '(o4) race picker stays open'
tmux_cmd send-keys -t "$OLD_RACE_PICKER" q
tmux_cmd kill-session -t old-race-a 2>/dev/null || true

printf 'all tests passed\n'
