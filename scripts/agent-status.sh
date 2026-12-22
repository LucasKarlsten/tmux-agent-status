#!/usr/bin/env bash
# Agent-neutral, pane-local status API. Hooks must never affect agent decisions.
# Usage: agent-status.sh [--hook] idle|working|waiting|done
set -u

# UI actions use the invoking client's explicit targets, rather than a
# hook's inherited TMUX_PANE (which may belong to another window).
case "${1:-}" in
  --next)
    [[ $# == 4 && -n "$2" && "$3" =~ ^\$[0-9]+$ && "$4" =~ ^%[0-9]+$ ]] || exit 2
    socket="$2" session="$3" current="$4"
    mux() { tmux -S "$socket" "$@"; }

    # list-panes -s enumerates panes in the current session's window order.
    # Rotate the list after the current pane, wrapping once.
    mapfile -t rows < <(mux list-panes -s -t "$session" -F '#{window_index} #{pane_id} #{@agent_status}')
    start=-1
    for i in "${!rows[@]}"; do
      read -r index pane status <<< "${rows[i]}"
      if [[ "$pane" == "$current" ]]; then start="$i"; break; fi
    done
    [[ "$start" != -1 ]] || exit 0

    for (( offset=1; offset<=${#rows[@]}; offset++ )); do
      i=$(( (start + offset) % ${#rows[@]} ))
      read -r index pane status <<< "${rows[i]}"
      [[ "$status" == waiting && "$index" =~ ^[0-9]+$ && "$pane" =~ ^%[0-9]+$ ]] || continue
      if [[ "$pane" == "$current" ]]; then
        mux display-message -t "$current" 'Already at the waiting agent'
      else
        # Select the actual pane, even when it is not the active pane in
        # that window. Never change its agent state or send input.
        mux select-window -t "$session:$index" \; select-pane -t "$pane"
      fi
      exit
    done
    mux display-message -t "$current" 'No waiting agents in this session'
    exit
    ;;
  --ack-window)
    [[ $# == 3 && -n "$2" && "$3" =~ ^@[0-9]+$ ]] || exit 0
    socket="$2" window="$3"
    mux() { tmux -S "$socket" "$@"; }
    # Re-check the state in the server just before clearing it. A pane that
    # started working again or needs permission must never be acknowledged.
    while IFS= read -r pane; do
      [[ "$pane" =~ ^%[0-9]+$ ]] || continue
      mux if-shell -F -t "$pane" '#{==:#{@agent_status},done}' \
        "set-option -pu -t $pane @agent_status" >/dev/null 2>&1 || :
    done < <(mux list-panes -t "$window" -F '#{pane_id}' 2>/dev/null)
    exit 0
    ;;
esac

if [[ ${1:-} == --hook ]]; then
  shift
  # Consume the hook payload without inspecting, storing or returning it.
  cat >/dev/null
fi

[[ $# == 1 ]] || exit 2
case "$1" in
  idle|working|waiting|done) state="$1" ;;
  *) exit 2 ;;
esac

# A hook outside tmux or with a stale pane is a harmless no-op.
[[ -n ${TMUX:-} && ${TMUX_PANE:-} =~ ^%[0-9]+$ ]] || exit 0
socket="${TMUX%%,*}"
[[ -n "$socket" ]] || exit 0
command -v tmux >/dev/null 2>&1 || exit 0

# Address the originating pane, NOT the currently focused pane. Explicit
# socket also keeps independent tmux servers isolated.
if [[ "$state" == idle ]]; then
  tmux -S "$socket" set-option -pu -t "$TMUX_PANE" @agent_status >/dev/null 2>&1 || :
else
  tmux -S "$socket" set-option -p -t "$TMUX_PANE" @agent_status "$state" >/dev/null 2>&1 || :
fi
