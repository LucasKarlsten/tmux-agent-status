#!/usr/bin/env bash
# Install only our own Copilot personal hook file; never change other files.
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
action="${1:-install}"
[[ $# -le 1 && ( "$action" == install || "$action" == uninstall || "$action" == --check ) ]] || {
  echo 'Usage: install-hooks.sh [install|uninstall|--check]' >&2; exit 2;
}
target="${COPILOT_HOME:-$HOME/.copilot}/hooks/tmux-agent-status.json"
umask 077
tmp="$(mktemp)"
trap 'rm -f -- "$tmp"' EXIT
# Bash-quote the absolute script path, then JSON-escape the quoted word.
printf -v script '%q' "$root/scripts/agent-status.sh"
script="${script//\\/\\\\}"
script="${script//\"/\\\"}"
template="$(cat "$root/adapters/copilot/hooks.json")"
printf '%s\n' "${template//__AGENT_STATUS_SCRIPT__/"$script"}" > "$tmp"
owned() { [[ -f "$target" && ! -L "$target" ]] && cmp -s -- "$tmp" "$target"; }
case "$action" in
  install)
    if owned; then
      printf 'Copilot hook already installed: %s\n' "$target"
    elif [[ -e "$target" || -L "$target" ]]; then
      printf 'Conflict: %s (left untouched)\n' "$target" >&2
      exit 1
    else
      mkdir -p -- "$(dirname -- "$target")"
      # Atomic no-overwrite creation, even if another install races.
      (set -o noclobber; cat "$tmp" > "$target")
      printf 'Installed %s; restart Copilot CLI to load it.\n' "$target"
    fi
    ;;
  uninstall)
    if owned; then
      rm -- "$target"
      printf 'Removed %s; restart Copilot CLI.\n' "$target"
    elif [[ -e "$target" || -L "$target" ]]; then
      printf 'Not an unchanged hook from this checkout: %s (left untouched)\n' "$target" >&2
      exit 1
    fi
    ;;
  --check)
    owned
    ;;
esac
