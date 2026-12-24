#!/usr/bin/env bash
# Claude Code PreToolUse hook for shell commands, on macOS: tells a session what the memory guard
# (`baseline guard`) stopped, before it runs another command.
#
# The guard cannot see which agent of a session started a command, so this notes it, in a file for each
# agent, <state>.d/<pid of claude>.<session>.<agent>.ran: for each command a number worked out from the
# text, never the text. When the guard stops a command it leaves a note beside the file of the agent
# that ran it, .told.<time> in place of .ran, and this answers that agent's next command with it, once.
# That command is not run. Where two were stopped, the one after it gets the other note.
#
# It exits 0 on every path, and install.sh wires it so that a broken copy cannot stop a command either.

main() {
  local root dir pid=${CLAUDE_PID:-} said session agent number note mine
  umask 077
  case "$pid" in ''|*[!0-9]*) return ;; esac
  root=$(cd "$(dirname "$0")/.." && pwd -P) || return
  dir=$root/.git
  [ -d "$dir" ] || dir=$(git -C "$root" rev-parse --absolute-git-dir) || return
  dir=$dir/baseline-memory.d
  # Made before any guard runs: one started later can stop a command noted now.
  [ -d "$dir" ] || mkdir "$dir" || return
  # The number is the one numbered() in bin/memory works out.
  said=$(jq -r '"\(.session_id) \(.agent_id // "main") \(.tool_input.command | sub("\\s+$"; "") | reduce explode[] as $c (0; (. * 31 + $c) % 4294967291))"') || return
  read -r session agent number <<< "$said"
  case "$session$agent" in ''|*[!A-Za-z0-9_-]*) return ;; esac
  agent=$dir/$pid.$session.$agent
  # Moved first, so that of two commands at once only one is answered with it.
  mine=$agent.$$
  for note in "$agent".told.*; do
    if [ -e "$note" ] && mv "$note" "$mine"; then
      cat "$mine"
      rm -f "$mine"
      return
    fi
  done
  printf '%s\n' "$number" >> "$agent.ran"
}

main 2> /dev/null; exit 0
