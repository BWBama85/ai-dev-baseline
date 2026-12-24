#!/usr/bin/env bash
# Claude Code PreToolUse hook for shell commands, on macOS: tells a session what the memory guard
# (`baseline guard`) stopped, before it runs another command.
#
# The guard cannot see which agent of a session started a command, so this notes it: for each command
# a line in <state>.d/<pid of claude>.<session>.ran with the agent, a number worked out from the text,
# never the text, and the time. When the guard stops a command it leaves a note for that agent,
# <pid>.<session>.<agent>.told, and this answers the agent's next command with it, once. That command is not run, and the one after it is.
#
# With nothing to hand over it prints nothing, and it exits 0 on every path: a command must never
# fail over this. install.sh wires it so that a broken copy of this file cannot stop one either.

main() {
  local root dir pid=${CLAUDE_PID:-} said session agent ran note mine
  case "$pid" in ''|*[!0-9]*) return ;; esac
  root=$(cd "$(dirname "$0")/.." && pwd -P) || return
  dir=$root/.git
  [ -d "$dir" ] || dir=$(git -C "$root" rev-parse --absolute-git-dir) || return
  dir=$dir/baseline-memory.d
  # The guard makes this folder. Without it none has run here, and there is nothing to note.
  [ -d "$dir" ] || return
  # The number is the one numbered() in bin/memory works out.
  said=$(jq -r '"\(.session_id) \(.agent_id // "main") \(.tool_input.command | sub("\\s+$"; "") | reduce explode[] as $c (0; (. * 31 + $c) % 4294967291)) \(now | floor)"') || return
  read -r session agent ran <<< "$said"
  case "$session$agent" in ''|*[!A-Za-z0-9_-]*) return ;; esac
  for note in "$dir/$pid.$session.$agent.told" "$dir/$pid.$session.any.told"; do
    [ -e "$note" ] || continue
    # Moved first, so that of two commands at once only one is answered with it.
    mine=$note.$$
    mv "$note" "$mine" || continue
    cat "$mine"
    rm -f "$mine"
    return
  done
  printf '%s %s\n' "$agent" "$ran" >> "$dir/$pid.$session.ran"
}

main 2> /dev/null; exit 0
