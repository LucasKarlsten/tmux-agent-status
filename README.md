# tmux-agent-status

See which AI coding agents are working, finished, or waiting for you without
leaving your current tmux window.

```text
  ! 1:Copilot     2:editor     ● 3:agent     ✓ 4:review
```

- `!` waiting for permission or an answer
- `●` working
- `✓` finished; cleared when you revisit that window

When multiple panes share a window, waiting takes priority over working, then
done. Press your tmux prefix followed by `a` to cycle through waiting panes
in the current session. No polling, daemon, transcript access, or automatic
approval. Copilot CLI is the only supported agent adapter in V1.1.

## Requirements

Linux/WSL, tmux 3.4+ (including 3.6), Bash 4+, Git for installation, and
GitHub Copilot CLI 1.0.18+ for permission notifications. Other platforms have
not been validated.

## Install

### TPM (recommended)

[TPM (Tmux Plugin Manager)](https://github.com/tmux-plugins/tpm) is not
included with tmux. It is required for this installation method, but not
for the manual method below.

**1. Install TPM if you do not already have it.**

```bash
git clone https://github.com/tmux-plugins/tpm ~/.tmux/plugins/tpm
```

**2. Configure tmux.**

Open your existing `~/.tmux.conf` or `${XDG_CONFIG_HOME:-$HOME/.config}/tmux/tmux.conf`.
For a new TPM setup using the path above, add this block at the end:

```tmux
set-environment -g TMUX_PLUGIN_MANAGER_PATH "$HOME/.tmux/plugins/"
set -g @plugin 'tmux-plugins/tpm'
set -g @plugin 'LucasKarlsten/tmux-agent-status'
set -g @agent-status-copilot on

# Keep TPM initialization last.
run '~/.tmux/plugins/tpm/tpm'
```

If you already use TPM, keep your existing plugin-manager path, TPM entry
and initialization line. Add only the agent-status plugin and Copilot opt-in
before that line; do not initialize TPM twice.

**3. Reload and install.**

Inside tmux, reload the configuration (run only the command for the path you edited):

```bash
tmux source-file ~/.tmux.conf
# Or, for an XDG configuration:
tmux source-file "${XDG_CONFIG_HOME:-$HOME/.config}/tmux/tmux.conf"
```

Press your tmux prefix followed by uppercase `I` (Shift+i).
The default prefix is Ctrl+b; use your own prefix if you changed it.
Reloading alone does not download the plugin.

**4. Restart Copilot CLI** to load the newly installed personal hooks.
The `@agent-status-copilot on` setting explicitly opts in to hook registration.
If you prefer manual hook registration, omit it and run
`bash scripts/install-hooks.sh install` from the plugin checkout once instead.

**5. Verify the installation.** Inside tmux:

```bash
tmux show-options -gv @agent-status-script
```

This should show a path to the plugin's `scripts/agent-status.sh`.
If the Copilot hook installer reports a conflict, inspect the existing
`tmux-agent-status.json` hook; the installer does not overwrite existing
files or symlinks.

### Manual

```bash
git clone https://github.com/LucasKarlsten/tmux-agent-status.git ~/.tmux/plugins/tmux-agent-status
```

Add this to your tmux config (adjust the path if you chose another location):

```tmux
set -g @agent-status-copilot on
run-shell 'bash "$HOME/.tmux/plugins/tmux-agent-status/agent-status.tmux" #{q:socket_path}'
```

Reload your configuration and restart Copilot CLI. The plugin works with
whatever prefix you already use; it does not change it.

## Configuration

All settings are optional and should go before loading the plugin.

| Option | Default | Description |
| --- | --- | --- |
| `@agent-status-copilot` | `off` | Opt into installing the personal Copilot hook |
| `@agent-status-waiting-icon` | `!` | Waiting marker |
| `@agent-status-working-icon` | `●` | Working marker |
| `@agent-status-done-icon` | `✓` | Completed marker |
| `@agent-status-jump-key` | `a` | Prefix key for next waiting pane; `off` disables it |
| `@agent-status-auto-clear` | `on` | Clear done markers when entering another window |
| `@agent-status-auto-format` | `on` | Prepend the status to existing global window formats |

An existing conflicting key binding is retained. The plugin uses its own
indexed tmux hook and won't replace a foreign hook in that slot.

### Custom themes

Default icons inherit your existing theme. By default the plugin prepends
`#{E:@agent-status-prefix}` to the global window formats; it does not change
their existing text or colors. If a theme overwrites them later, uses local
window overrides, or implements its own status-format loop, disable automatic
formatting and insert the marker yourself.

```tmux
set -g @agent-status-auto-format off
setw -g window-status-format ' #{E:@agent-status-prefix}#I:#W '
setw -g window-status-current-format '#[bold] #{E:@agent-status-prefix}#I:#W '
```

Use `#{E:@agent-status-state}` for custom styles: it expands to `waiting`,
`working`, `done`, or an empty string. This is evaluated in the window's
context and aggregates all its panes.

## Copilot hooks and privacy

The installer places a single file at
`${COPILOT_HOME:-$HOME/.copilot}/hooks/tmux-agent-status.json`.
It never replaces a conflicting file or symlink, modifies other hooks,
credentials or Copilot permissions, or logs hook payloads. Actions use only
the originating tmux socket and pane. The hook consumes its input and returns
no decision or context to Copilot.

The marker is best-effort: asynchronous events, concurrent tool calls, or
forced termination can leave stale status. Run the following in the affected
pane to manually clear it (adjust the path to your checkout):

```bash
bash ~/.tmux/plugins/tmux-agent-status/scripts/agent-status.sh idle
```

## Uninstall

1. Set `@agent-status-copilot off`, `@agent-status-jump-key off`,
   `@agent-status-auto-clear off`, and `@agent-status-auto-format off` in your
   tmux config. Reload once while the plugin is still installed to remove its
   injected prefix, own binding and acknowledgement hook.
2. Run `bash scripts/install-hooks.sh uninstall` from the plugin checkout,
   using the same COPILOT_HOME used during installation. It only removes an
   unchanged hook matching this checkout; inspect any reported conflict.
3. Remove the plugin configuration and any manually inserted format references.
   Remove the checkout (or use TPM's plugin cleanup) and reload tmux.
   Restart Copilot CLI. For a permanent uninstall, do this before deleting the
   plugin directory so that its hook won't point to a missing executable.

## Tests

```bash
bash tests/agent-status-smoke.sh
bash tests/agent-status-tmux.sh
```

The latter launches an isolated tmux server. Neither suite invokes Copilot,
uses credentials, or touches a live tmux session.

MIT licensed. See [Copilot CLI hooks](https://docs.github.com/en/copilot/reference/hooks-reference)
and [TPM](https://github.com/tmux-plugins/tpm).
