#!/usr/bin/env bash
# Real integration test, using a private tmux server and no personal configs.
set -euo pipefail
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
tmp="$(mktemp -d)"
socket="$tmp/tmux.sock"
unset TMUX TMUX_PANE
mux() { tmux -S "$socket" "$@"; }
trap 'mux kill-server >/dev/null 2>&1 || :; rm -rf -- "$tmp"' EXIT
export HOME="$tmp/home"
mkdir -p "$HOME"
printf 'set -g base-index 1\n' > "$tmp/tmux.conf"
mux -f "$tmp/tmux.conf" new-session -d -s status-test -n atlas 'sleep 120'
mux set -gw window-status-format '#I:#W'
mux set -gw window-status-current-format '#[bg=blue]#I:#W'
# Preserve a pre-existing key and unrelated hook.
mux bind-key -T prefix a display-message 'existing binding'
mux set-hook -g 'session-window-changed[12]' 'display-message "existing hook"'
bash "$repo/agent-status.tmux" "$socket"
mux list-keys -T prefix a | grep -q 'existing binding'
mux show-hooks -g session-window-changed | grep -q 'existing hook'
mux set -g @agent-status-jump-key F12
bash "$repo/agent-status.tmux" "$socket"
mux list-keys -T prefix F12 | grep -q -- '--next'
[[ ! -e "$HOME/.copilot" ]]
atlas="$(mux display-message -p -t status-test:1 '#{window_id}')"
first="$(mux display-message -p -t "$atlas" '#{pane_id}')"
second="$(mux split-window -d -t "$first" -P -F '#{pane_id}' 'sleep 120')"
other="$(mux new-window -t status-test: -n other -P -F '#{pane_id}' 'sleep 120')"

set_state() {
  TMUX="$socket,1,0" TMUX_PANE="$1" bash "$repo/scripts/agent-status.sh" "$2"
}
format() { mux display-message -p -t "$atlas" "#{E:$1}"; }
assert_icon() {
  local expected="$1" option line plain
  for option in window-status-format window-status-current-format; do
    line="$(format "$option")"
    # Strip style directives to check the icon is before the index/title.
    plain="$(sed 's/#\[[^]]*\]//g' <<< "$line")"
    [[ "$plain" == *"$expected 1:atlas"* ]] || { printf 'Missing %s in %s: %s\n' "$expected" "$option" "$line" >&2; exit 1; }
  done
}
assert_idle() {
  local line
  line="$(format window-status-format)"
  [[ "$line" != *'!'* && "$line" != *'●'* && "$line" != *'✓'* ]] || { echo "$line"; exit 1; }
}

# Status updates must target the specified pane even if another window is active.
assert_idle
set_state "$first" working
assert_icon '●'
set_state "$second" waiting
assert_icon '!'
[[ "$(format window-status-current-format)" == *'#[bg=blue]'* ]]
[[ "$(format window-status-format)" != *'●'* ]]
set_state "$first" done
assert_icon '!'
set_state "$second" idle
assert_icon '✓'
set_state "$first" idle
assert_idle
set_state "$other" waiting
assert_idle
set_state "$second" waiting
mux kill-pane -t "$second"
assert_idle
# Navigation must wrap, select the actual waiting pane, stay in the
# calling session, and never approve anything.
second="$(mux split-window -d -t "$first" -P -F '#{pane_id}' 'sleep 120')"
session="$(mux display-message -p -t status-test: '#{session_id}')"
foreign="$(mux new-session -d -s unrelated -P -F '#{pane_id}' 'sleep 120')"
set_state "$foreign" waiting
set_state "$second" waiting
set_state "$other" waiting
next_agent() {
  bash "$repo/scripts/agent-status.sh" --next "$socket" "$session" "$1"
}
active_pane() { mux display-message -p -t status-test: '#{pane_id}'; }
state() { mux display-message -p -t "$1" '#{@agent_status}'; }

mux select-window -t status-test:2
next_agent "$other"
[[ "$(active_pane)" == "$second" && "$(state "$second")" == waiting ]]
next_agent "$second"
[[ "$(active_pane)" == "$other" && "$(state "$other")" == waiting ]]
set_state "$second" idle
next_agent "$other"
[[ "$(active_pane)" == "$other" ]]
set_state "$other" idle
next_agent "$other"
[[ "$(active_pane)" == "$other" && "$(state "$foreign")" == waiting ]]

# A window visit acknowledges only done markers, including on split panes.
# Use the actual tmux hook rather than calling acknowledgement directly.
set_state "$first" done
set_state "$second" waiting
mux select-window -t status-test:1
for (( i=0; i<50; i++ )); do
  [[ -z "$(state "$first")" ]] && break
  sleep .02
done
[[ -z "$(state "$first")" && "$(state "$second")" == waiting ]]
# Finishing while already visible remains marked until the next visit.
set_state "$first" done
[[ "$(state "$first")" == done ]]
mux select-window -t status-test:2
set_state "$second" done
mux select-window -t status-test:1
for (( i=0; i<50; i++ )); do
  [[ -z "$(state "$first")" && -z "$(state "$second")" ]] && break
  sleep .02
done
[[ -z "$(state "$first")" && -z "$(state "$second")" ]]

# Repeat configuration load: the indexed hook must not accumulate.
bash "$repo/agent-status.tmux" "$socket"
[[ "$(mux show-hooks -g session-window-changed | grep -c 'session-window-changed\[19731\]')" == 1 ]]
mux list-keys -T prefix F12 | grep -q -- '--next'
[[ "$(mux show-options -gwv window-status-format)" == '#{E:@agent-status-prefix}#I:#W' ]]
# Theme opt-out and runtime configuration toggles.
mux set -g @agent-status-auto-format off
mux set -g @agent-status-auto-clear off
mux set -g @agent-status-jump-key off
bash "$repo/agent-status.tmux" "$socket"
[[ "$(mux show-options -gwv window-status-format)" == '#I:#W' ]]
[[ "$(mux show-options -gwv window-status-current-format)" == '#[bg=blue]#I:#W' ]]
if mux list-keys -T prefix F12 2>/dev/null | grep -q -- '--next'; then echo 'Plugin key was not removed' >&2; exit 1; fi
mux list-keys -T prefix a | grep -q 'existing binding'
if mux show-hooks -g session-window-changed | grep -q 'session-window-changed\[19731\]'; then echo 'Plugin hook was not removed' >&2; exit 1; fi
mux show-hooks -g session-window-changed | grep -q 'existing hook'
# Direct use by a custom theme: state has no color or padding.
mux set -gw window-status-format '#{E:@agent-status-state}:#I:#W'
set_state "$first" waiting
[[ "$(format window-status-format)" == 'waiting:1:atlas' ]]
echo 'Real tmux agent status integration passed.' 
