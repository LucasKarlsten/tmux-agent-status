#!/usr/bin/env bash
set -euo pipefail
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
engine="$repo/scripts/agent-status.sh"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT

# Install into an isolated personal hook directory, including spaces.
export HOME="$tmp/home"
export COPILOT_HOME="$HOME/custom copilot"
mkdir -p "$COPILOT_HOME/hooks"
printf 'unrelated hook\n' > "$COPILOT_HOME/hooks/unrelated.json"
printf 'private config\n' > "$COPILOT_HOME/config.json"
bash "$repo/scripts/install-hooks.sh" install
bash "$repo/scripts/install-hooks.sh" install
bash "$repo/scripts/install-hooks.sh" --check
hook_file="$COPILOT_HOME/hooks/tmux-agent-status.json"
[[ "$(cat "$COPILOT_HOME/hooks/unrelated.json")" == 'unrelated hook' ]]
[[ "$(cat "$COPILOT_HOME/config.json")" == 'private config' ]]
# Check that a conflicting symlink/file is not automatically replaced.
mv "$hook_file" "$tmp/owned.json"
printf 'foreign hook\n' > "$hook_file"
if bash "$repo/scripts/install-hooks.sh" install; then exit 1; fi
if bash "$repo/scripts/install-hooks.sh" uninstall; then exit 1; fi
[[ "$(cat "$hook_file")" == 'foreign hook' ]]
rm "$hook_file"
ln -s "$tmp/owned.json" "$hook_file"
if bash "$repo/scripts/install-hooks.sh" install; then exit 1; fi
[[ -L "$hook_file" ]]
rm "$hook_file"
mv "$tmp/owned.json" "$hook_file"

python3 - "$hook_file" "$engine" <<'PY2'
import json
import shlex
import sys
from pathlib import Path

config = json.loads(Path(sys.argv[1]).read_text())
assert config["version"] == 1
states = {
    "sessionStart": "idle", "userPromptSubmitted": "working",
    "notification": "waiting", "postToolUse": "working",
    "postToolUseFailure": "working", "agentStop": "done",
    "sessionEnd": "idle",
}
assert config["hooks"].keys() == states.keys()
for event, state in states.items():
    hook, = config["hooks"][event]
    assert hook["type"] == "command"
    assert shlex.split(hook["bash"]) == ["bash", sys.argv[2], "--hook", state]
assert config["hooks"]["notification"][0]["matcher"] == "permission_prompt|elicitation_dialog"
PY2

mkdir "$tmp/bin"
export MOCK_LOG="$tmp/calls"
cat > "$tmp/bin/tmux" <<'MOCK'
#!/bin/bash
printf '%s\n' "$@" >> "$MOCK_LOG"
exit "${MOCK_EXIT:-0}"
MOCK
chmod +x "$tmp/bin/tmux"
export PATH="$tmp/bin:$PATH"

# No tmux context / bad pane means no writes.
env -u TMUX -u TMUX_PANE bash "$engine" waiting
TMUX=/example/socket,1,0 TMUX_PANE=bad bash "$engine" waiting
[[ ! -e "$MOCK_LOG" ]]
if bash "$engine" invalid; then exit 1; fi

export TMUX=/example/socket,1,0 TMUX_PANE=%42
# Execute every configured hook with a synthetic payload.
python3 - "$hook_file" <<'PY'
import json
import os
import subprocess
import sys

hooks = json.load(open(sys.argv[1]))["hooks"]
states = ["idle", "working", "waiting", "working", "working", "done", "idle"]
for entries, state in zip(hooks.values(), states):
    with open(os.environ["MOCK_LOG"], "w"):
        pass
    result = subprocess.run(["bash", "-c", entries[0]["bash"]],
                            input='{"prompt":"private mock content"}', text=True,
                            capture_output=True, check=True)
    assert not result.stdout and not result.stderr
    expected = ["-S", "/example/socket", "set-option",
                "-pu" if state == "idle" else "-p", "-t", "%42", "@agent_status"]
    if state != "idle":
        expected.append(state)
    with open(os.environ["MOCK_LOG"]) as log:
        assert log.read().splitlines() == expected
PY

# A pane disappearing between notification and write must be harmless.
MOCK_EXIT=1 bash "$engine" waiting
echo 'Agent hook smoke test passed.'

# Check UI actions using a fake server with one idle and two waiting panes.
cat > "$tmp/bin/tmux" <<'MOCK'
#!/bin/bash
[[ "$1" == -S && "$2" == /example/socket ]] || exit 2
shift 2
case "$1" in
  list-panes)
    if [[ "$2" == -s && "$4" == '$7' ]]; then
      printf '%s\n' '1 %10 waiting' '1 %11 ' '2 %12 waiting'
    elif [[ "$2" == -t && "$3" == @8 ]]; then
      printf '%s\n' '%10' '%11'
    else
      exit 2
    fi
    ;;
  select-window|display-message|if-shell)
    printf '%s\n' "$@" >> "$MOCK_LOG"
    ;;
  *) exit 2 ;;
esac
MOCK
: > "$MOCK_LOG"
bash "$engine" --next /example/socket '$7' %10
[[ "$(cat "$MOCK_LOG")" == $'select-window\n-t\n$7:2\n;\nselect-pane\n-t\n%12' ]]
: > "$MOCK_LOG"
bash "$engine" --next /example/socket '$7' %12
[[ "$(cat "$MOCK_LOG")" == $'select-window\n-t\n$7:1\n;\nselect-pane\n-t\n%10' ]]
: > "$MOCK_LOG"
bash "$engine" --ack-window /example/socket @8
[[ "$(cat "$MOCK_LOG")" == $'if-shell\n-F\n-t\n%10\n#{==:#{@agent_status},done}\nset-option -pu -t %10 @agent_status\nif-shell\n-F\n-t\n%11\n#{==:#{@agent_status},done}\nset-option -pu -t %11 @agent_status' ]]
echo 'Agent navigation smoke test passed.' 

bash "$repo/scripts/install-hooks.sh" uninstall
[[ ! -e "$hook_file" ]]
[[ -f "$COPILOT_HOME/hooks/unrelated.json" && -f "$COPILOT_HOME/config.json" ]]
echo 'Personal hook install/uninstall tests passed.'
