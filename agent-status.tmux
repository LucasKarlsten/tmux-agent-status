#!/usr/bin/env bash
# TPM entrypoint; may also be invoked with a tmux socket path.
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
socket="${1:-${TMUX:-}}"
socket="${socket%%,*}"
mux() {
  if [[ -n "$socket" ]]; then tmux -S "$socket" "$@"; else tmux "$@"; fi
}
default_option() {
  mux show-options -g "$1" >/dev/null 2>&1 || mux set-option -g "$1" "$2"
}
option() { mux show-options -gqv "$1"; }
warn() { printf 'tmux-agent-status: %s\n' "$*" >&2; }

# Theme-neutral format API. A theme can use the state or the prefix itself.
mux set-option -g @agent-status-script "$root/scripts/agent-status.sh"
mux set-option -g @agent-status-state '#{?#{P:#{?#{==:#{@agent_status},waiting},1,}},waiting,#{?#{P:#{?#{==:#{@agent_status},working},1,}},working,#{?#{P:#{?#{==:#{@agent_status},done},1,}},done,}}}'
default_option @agent-status-waiting-icon '!'
default_option @agent-status-working-icon '●'
default_option @agent-status-done-icon '✓'
default_option @agent-status-prefix '#{?#{==:#{E:@agent-status-state},waiting},#{@agent-status-waiting-icon} ,#{?#{==:#{E:@agent-status-state},working},#{@agent-status-working-icon} ,#{?#{==:#{E:@agent-status-state},done},#{@agent-status-done-icon} ,}}}'
default_option @agent-status-auto-format on
default_option @agent-status-jump-key a
default_option @agent-status-auto-clear on
default_option @agent-status-copilot off

# Prefix only the existing global window formats; never replace the user's
# text or style. Themes using their own status-format may opt out and compose.
marker='#{E:@agent-status-prefix}'
for name in window-status-format window-status-current-format; do
  format="$(mux show-options -gwv "$name")"
  if [[ "$(option @agent-status-auto-format)" == on ]]; then
    if [[ "$format" != *'@agent-status-prefix'* && "$format" != *'@agent-status-state'* ]]; then
      mux set-option -gw "$name" "$marker$format"
    fi
  elif [[ "$format" == "$marker"* ]]; then
    # Undo the plugin's leading auto-prefix, not custom theme references.
    mux set-option -gw "$name" "${format#"$marker"}"
  fi
done

# Preserve foreign bindings, and remove only a binding owned by this plugin
# if the configured key changes or is disabled.
jump='bash #{q:@agent-status-script} --next #{q:socket_path} #{q:session_id} #{q:pane_id}'
old_key="$(option @agent-status-bound-key)"
key="$(option @agent-status-jump-key)"
if [[ -n "$old_key" && "$old_key" != "$key" ]]; then
  old_binding="$(mux list-keys -T prefix "$old_key" 2>/dev/null || true)"
  if [[ "$old_binding" == *"$jump"* ]]; then
    mux unbind-key -T prefix "$old_key"
  fi
  mux set-option -gu @agent-status-bound-key
fi
if [[ -n "$key" && "$key" != off ]]; then
  existing="$(mux list-keys -T prefix "$key" 2>/dev/null || true)"
  if [[ -z "$existing" || "$existing" == *"$jump"* ]]; then
    mux bind-key -T prefix "$key" run-shell "$jump"
    mux set-option -g @agent-status-bound-key "$key"
  else
    warn "prefix + $key is already bound; set @agent-status-jump-key to another key."
  fi
fi

# Use a dedicated slot and avoid replacing any other hook in that slot.
hook_name='session-window-changed[19731]'
ack='bash #{q:@agent-status-script} --ack-window #{q:socket_path} #{q:window_id}'
existing_hook="$(mux show-hooks -g session-window-changed | grep -F "$hook_name " || true)"
if [[ "$(option @agent-status-auto-clear)" == on ]]; then
  if [[ -z "$existing_hook" || "$existing_hook" == *"$ack"* ]]; then
    mux set-hook -g "$hook_name" "run-shell '$ack'"
  else
    warn "$hook_name is occupied; automatic acknowledgement not installed."
  fi
elif [[ "$existing_hook" == *"$ack"* ]]; then
  mux set-hook -gu "$hook_name"
fi

# Explicit opt-in; installation is idempotent and never replaces an existing
# hook or changes credentials, approvals or Copilot config.json.
if [[ "$(option @agent-status-copilot)" == on ]]; then
  bash "$root/scripts/install-hooks.sh" install || warn 'Copilot hook installation failed; see install-hooks.sh.'
fi
