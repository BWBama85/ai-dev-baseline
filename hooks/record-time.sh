#!/usr/bin/env bash
# Claude Code hook: append one line to ~/.local/state/ai-time/events.jsonl when a turn starts, a
# turn ends or a session ends, and around each tool call, permission prompt and question of an MCP
# server, so that a time tracker can tell how long Claude worked on a project, and how long it waited
# for the owner.
#
# install.sh wires it only on a machine where the owner ran
#   git config --global baseline.timeRecording true
# and it records only in a project that names both of these in its own git config, which every
# worktree of the project shares:
#   git config baseline.timeClient <name>
#   git config baseline.timeProject <name>
#   git config baseline.timeGapMinutes <n>    (optional, 10 unless set)
# After a turn's or a session's line is written it starts the owner's tracker, where one is set for
# the machine:
#   git config --global baseline.timeSink <command>
#
# It prints nothing and exits 0 on every path, so it cannot hold up or change a turn, answer a
# prompt or block a tool. Of the event it is handed it keeps the kind, the ids, a tool's duration and
# the transcript's path: never the prompt, the reply, an error's text, or a tool's name, input or
# output. A failure is one line in errors.log beside the events, in this script's words,
# because another program's message can quote what it was given.

STATE="$HOME/.local/state/ai-time"

failed() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" >> "$STATE/errors.log"; }

# Start the owner's command in the background, where 15 minutes have passed since the last start or
# a session ended. Two hooks in the same instant can both start it.
# Claude Code waits for a hook's output to close, so it is closed below with exec: redirecting
# main alone would leave a copy of it open in the background. The command runs from the home
# directory: from a project's, a relative path would name one of its files.
start_sink() { # start_sink <kind>
  local sink now last
  sink=$(git config --global --get baseline.timeSink) && [ -n "$sink" ] || return 0
  now=$(date +%s)
  last=$(cat "$STATE/sink-started")
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  [ "$1" = session_end ] || [ $((now - last)) -ge 900 ] || return 0
  echo "$now" > "$STATE/sink-started"
  ( cd "$HOME" && sh -c "$sink" < /dev/null > /dev/null 2>> "$STATE/errors.log" ||
      failed "the baseline.timeSink command failed (exit $?)" ) &
}

main() {
  # The directory the session started in, so that both ends of a turn name the same project when
  # Claude changes directory between them.
  local dir=${CLAUDE_PROJECT_DIR:-$PWD} client project gap id out interactive=true
  if [ "$(git config --global --type=bool --get baseline.timeRecording)" != true ] ||
     ! client=$(git -C "$dir" config --local --get baseline.timeClient) || [ -z "$client" ] ||
     ! project=$(git -C "$dir" config --local --get baseline.timeProject) || [ -z "$project" ]; then
    cat > /dev/null
    return
  fi
  umask 077   # client names and paths are for the owner's account alone
  mkdir -p "$STATE"
  gap=$(git -C "$dir" config --local --get baseline.timeGapMinutes) || gap=10
  case "$gap" in
    ''|*[!0-9]*) failed "baseline.timeGapMinutes is not a whole number, so 10 was recorded"; gap=10 ;;
  esac
  # Claude Code's own name for how it was started: sdk-cli is `claude -p`. A terminal session is
  # cli, and an app built on the Agent SDK has a name of its own.
  [ "${CLAUDE_CODE_ENTRYPOINT:-}" != sdk-cli ] || interactive=false
  id=$(uuidgen || cat /proc/sys/kernel/random/uuid)
  out=$(jq -rce --arg id "$id" --arg client "$client" --arg project "$project" \
            --arg gap "$gap" --argjson interactive "$interactive" '
    {UserPromptSubmit: "turn_start", Stop: "turn_end", StopFailure: "turn_end",
     Interrupt: "turn_end", SessionEnd: "session_end",
     PreToolUse: "tool_start", PostToolUse: "tool_end", PostToolUseFailure: "tool_end",
     PermissionRequest: "permission_request",
     Elicitation: "elicitation_start", ElicitationResult: "elicitation_end"}[.hook_event_name] as $kind
    | if $kind == null then empty else
        $kind, {v: 1, id: $id, ts: (now * 1000 | floor), kind: $kind, agent: "claude",
         session: (.session_id // ""), turn: (.prompt_id // ""), interactive: $interactive,
         client: $client, project: $project, gap_minutes: ($gap | tonumber),
         transcript_path: (.transcript_path // "")}
        # The name of an MCP tool can name a client, so it is read for asks_user and never written.
        + ({tool_start: {tool: .tool_use_id,
                         asks_user: (if .tool_name | IN("AskUserQuestion", "ExitPlanMode") then true else null end)},
            tool_end: {tool: .tool_use_id, duration_ms},
            elicitation_start: {elicitation: .elicitation_id},
            elicitation_end: {elicitation: .elicitation_id}}[$kind] // {}
           | with_entries(select(.value != null)))
      end') || { failed "an event was not recorded: its input was not one this hook knows"; return; }
  # The kind is on the first line and the event on the second.
  printf '%s\n' "${out#*$'\n'}" >> "$STATE/events.jsonl" ||
    { failed "an event was not recorded: events.jsonl could not be written"; return; }
  case "$out" in turn_*|session_end*) start_sink "${out%%$'\n'*}" ;; esac
}

exec > /dev/null 2>&1; main; exit 0
