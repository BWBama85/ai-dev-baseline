#!/usr/bin/env bash
# Claude Code hook: append one line to ~/.local/state/ai-time/events.jsonl when a turn starts, a
# turn ends or a session ends, so that a time tracker can tell how long Claude worked on a project.
#
# install.sh wires it only on a machine where the owner ran
#   git config --global baseline.timeRecording true
# and it records only in a project that names both of these in its own git config, which every
# worktree of the project shares:
#   git config baseline.timeClient <name>
#   git config baseline.timeProject <name>
#   git config baseline.timeGapMinutes <n>    (optional, 10 unless set)
#
# It prints nothing and exits 0 on every path, so it cannot hold up or change a turn. Of the event
# it is handed it keeps the kind, the two ids and the transcript's path: never the prompt, the reply
# or an error's text. A failure is one line in errors.log beside the events, in this script's words,
# because another program's message can quote what it was given.

STATE="$HOME/.local/state/ai-time"

failed() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" >> "$STATE/errors.log"; }

main() {
  # The directory the session started in, so that both ends of a turn name the same project when
  # Claude changes directory between them.
  local dir=${CLAUDE_PROJECT_DIR:-$PWD} client project gap id line interactive=true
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
  line=$(jq -ce --arg id "$id" --arg client "$client" --arg project "$project" \
            --arg gap "$gap" --argjson interactive "$interactive" '
    {UserPromptSubmit: "turn_start", Stop: "turn_end", StopFailure: "turn_end",
     Interrupt: "turn_end", SessionEnd: "session_end"}[.hook_event_name] as $kind
    | if $kind == null then empty else
        {v: 1, id: $id, ts: (now * 1000 | floor), kind: $kind, agent: "claude",
         session: (.session_id // ""), turn: (.prompt_id // ""), interactive: $interactive,
         client: $client, project: $project, gap_minutes: ($gap | tonumber),
         transcript_path: (.transcript_path // "")}
      end') || { failed "an event was not recorded: its input was not one this hook knows"; return; }
  printf '%s\n' "$line" >> "$STATE/events.jsonl" || failed "an event was not recorded: events.jsonl could not be written"
}

main > /dev/null 2>&1; exit 0
