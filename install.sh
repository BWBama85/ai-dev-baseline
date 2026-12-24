#!/usr/bin/env bash
# Install, check or remove the baseline for Claude Code, and for Pi where Pi is installed.
#
#   ./install.sh              Link this clone into ~/.claude and write its settings entries. Idempotent.
#   ./install.sh --check      Report what is linked and written. Exit 1 if anything is missing.
#   ./install.sh --uninstall  Remove what an install added.
#   --quiet                   Print problems only.
#
# It owns three things and nothing else:
#   - the symlinks into this clone it makes under ~/.claude and Pi's agent directory, each known by
#     its name and exact target, and those baseline v3 made there and under ~/.codex and ~/.gemini;
#   - hook entries in ~/.claude/settings.json that run a script it installed: the update hook, the
#     hook that hides keys unless `git config --global baseline.hideKeys` is false, the memory hook on
#     macOS, and those that record Claude's time where `git config --global baseline.timeRecording` is true;
#   - the entries in that file that let `baseline ready|review|research|approved|pr|answer|next|usage|load|doctor` run outside the Bash sandbox
#     without a permission prompt (the reviewers' CLIs cannot start inside the sandbox).
# Anything else at a path it wants is reported and left alone, a link of the owner's into this clone
# included.
#
# Runs on bash 3.2 and later.

set -u

ROOT=$(cd "$(dirname "$0")" && pwd -P) || exit 1
CLAUDE="$HOME/.claude"
SETTINGS="$CLAUDE/settings.json"
# Claude Code hands a hook command to a shell. Stored literally, with $HOME left for that shell
# to expand, it survives any character a home directory can hold.
HOOK_CMD='"$HOME/.claude/baseline/hooks/session-start.sh"'
# The hook that records Claude's time, and the events it is wired to, each with what its entry holds
# besides: none unless the owner turned recording on for this machine. A turn's events are waited
# for, because Claude Code kills a background hook when a `claude -p` run ends. The others come with
# every tool call, so they run in the background, where they cannot hold one up.
TIME_CMD='"$HOME/.claude/baseline/hooks/record-time.sh"'
TIME_EVENTS='{}'
if [ "$(git config --global --type=bool --get baseline.timeRecording 2>/dev/null)" = true ]; then
  TIME_EVENTS='{"UserPromptSubmit": {}, "Stop": {}, "StopFailure": {}, "Interrupt": {}, "SessionEnd": {},
    "PreToolUse": {"async": true}, "PostToolUse": {"async": true}, "PostToolUseFailure": {"async": true},
    "PermissionRequest": {"async": true}, "Elicitation": {"async": true}, "ElicitationResult": {"async": true}}'
fi
# The hook of the memory guard, on macOS. A hook that exits 2 blocks the command, which is what bash
# does with a broken script, so what this one exits with never counts.
MEMORY_CMD='"$HOME/.claude/baseline/hooks/memory.sh" 2> /dev/null || true'
MEMORY=$([ "$(uname -s)" != Darwin ] && echo 0 || echo 1)
# The hook that hides keys, on what shows a session a command's output or a file. It never comes
# between a session and a result, broken or not.
HIDE_CMD='"$HOME/.claude/baseline/hooks/hide-keys.pl" 2> /dev/null || true'
HIDE=$([ "$(git config --global --type=bool --get baseline.hideKeys 2>/dev/null)" = false ] && echo 0 || echo 1)
# Pi's agent directory, found the way Pi finds it. Pi gets the same rules and skills where it is
# installed, which is where that directory exists.
PI=${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}
case "$PI" in \~|\~/*) PI="$HOME${PI#\~}" ;; esac
PI=${PI%"${PI##*[!/]}"}   # without trailing slashes, so the names below are the ones find prints
MODE=install
QUIET=0
PROBLEMS=0

while [ $# -gt 0 ]; do
  case "$1" in
    --check) MODE=check ;;
    --uninstall) MODE=uninstall ;;
    --quiet) QUIET=1 ;;
    -h|--help) sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    # v3's `baseline update` re-runs this file with v3's options; that run is the upgrade.
    --agent|--skip-hook) [ $# -lt 2 ] || shift ;;
    --no-hooks|--no-sandbox|--no-permissions|--optout-if-recorded) ;;
    *) echo "install.sh: unknown option '$1'" >&2; exit 2 ;;
  esac
  shift
done

say()     { [ "$QUIET" -eq 1 ] || printf '%s\n' "$*"; }
short()   { case "$1" in "$HOME"/*) printf '~%s' "${1#"$HOME"}" ;; *) printf '%s' "$1" ;; esac; }
problem() { PROBLEMS=$((PROBLEMS + 1)); printf 'PROBLEM  %s\n' "$*" >&2; }

# The links an install makes, one "target<TAB>link" per line.
wanted() {
  local d
  printf '%s\t%s\n' "$ROOT" "$CLAUDE/baseline"
  printf '%s\t%s\n' "$ROOT/rules/baseline.md" "$CLAUDE/rules/baseline.md"
  printf '%s\t%s\n' "$ROOT/rules/lessons.md" "$CLAUDE/rules/baseline-lessons.md"
  # Pi reads one instructions file and one addition to its system prompt from that directory.
  if [ -d "$PI" ]; then
    printf '%s\t%s\n' "$ROOT/rules/baseline.md" "$PI/AGENTS.md"
    printf '%s\t%s\n' "$ROOT/rules/lessons.md" "$PI/APPEND_SYSTEM.md"
  fi
  for d in "$ROOT"/skills/*/; do
    [ -f "${d}SKILL.md" ] || continue
    d=${d%/}
    printf '%s\t%s\n' "$d" "$CLAUDE/skills/${d##*/}"
    [ ! -d "$PI" ] || printf '%s\t%s\n' "$d" "$PI/skills/${d##*/}"
  done
}

# True when the symlink $1 points into this clone, whether or not its target still exists.
ours() {
  local t
  [ -L "$1" ] || return 1
  t=$(readlink "$1") || return 1
  case "$t" in /*) ;; *) t="$(dirname "$1")/$t" ;; esac
  while [ ! -d "$t" ] && [ "$t" != "/" ]; do t=$(dirname "$t"); done
  t=$(cd "$t" 2>/dev/null && pwd -P) || return 1
  case "$t/" in "$ROOT"/*) return 0 ;; esac
  return 1
}

# True when the link $1 is one an install writes, by this release or an earlier one: at one of its
# names, holding exactly the target it writes there. A skill's link keeps that shape after the
# skill is retired. Any other link is the owner's, whatever it points to.
made() {
  local t
  case "$1" in
    "$CLAUDE/baseline") t=$ROOT ;;
    "$CLAUDE/rules/baseline.md"|"$PI/AGENTS.md") t=$ROOT/rules/baseline.md ;;
    "$CLAUDE/rules/baseline-lessons.md"|"$PI/APPEND_SYSTEM.md") t=$ROOT/rules/lessons.md ;;
    "$CLAUDE/skills/"*/*|"$PI/skills/"*/*) return 1 ;;
    "$CLAUDE/skills/"*|"$PI/skills/"*) t=$ROOT/skills/${1##*/} ;;
    *) return 1 ;;
  esac
  [ -L "$1" ] && [ "$(readlink "$1")" = "$t" ]
}

# True when the link $1 is one baseline v3 made. v3 kept its files in agents/<agent>/ and scripts/,
# which v4 does not have, and linked each one into that agent's directory at the same relative path,
# or below ai-dev-baseline/ there for Claude and Codex and below config/ for Gemini.
v3_link() {
  local a sub rel t rest=""
  case "$1" in
    "$CLAUDE"/*) a=claude sub=ai-dev-baseline rel=${1#"$CLAUDE"/} ;;
    "$HOME/.codex"/*) a=codex sub=ai-dev-baseline rel=${1#"$HOME/.codex"/} ;;
    "$HOME/.gemini"/*) a=gemini sub=config rel=${1#"$HOME/.gemini"/} ;;
    *) return 1 ;;
  esac
  [ -L "$1" ] || return 1
  t=$(readlink "$1") || return 1
  case "$t" in /*) ;; *) t="$(dirname "$1")/$t" ;; esac
  while [ ! -d "$t" ] && [ "$t" != "/" ]; do rest="/${t##*/}$rest"; t=$(dirname "$t"); done
  t=$(cd "$t" 2>/dev/null && pwd -P)$rest || return 1
  case "$t" in
    "$ROOT/agents/$a/"*) t=${t#"$ROOT/agents/$a/"} ;;
    "$ROOT/scripts/"*) t=${t#"$ROOT/"} ;;
    *) return 1 ;;
  esac
  [ "$rel" = "$t" ] || [ "$rel" = "$sub/$t" ]
}

# Pi reads one instructions file from its directory: the first of these names it finds. Prints
# that file when it is not the baseline's rules, which Pi then does not read.
pi_other_instructions() {
  local f
  for f in AGENTS.override.md AGENTS.md AGENTS.MD CLAUDE.md CLAUDE.MD; do
    [ -f "$PI/$f" ] || continue
    # On a case-insensitive disk AGENTS.MD is the AGENTS.md the install made.
    if made "$PI/AGENTS.md" && [ "$PI/$f" -ef "$PI/AGENTS.md" ]; then return 1; fi
    printf '%s\n' "$PI/$f"; return 0
  done
  return 1
}

# Remove the links that are this install's and not wanted: v3's, a retired skill's, and with $1 = 0
# (uninstall) every one. Ownership is decided by the link alone, so it does not matter which of
# these directories are links to one another.
prune() {
  local keep=$1 link dir
  # Each directory a link is made in is searched in its own right, since any of them may itself be
  # a symlink (a dotfiles setup), which find follows only where it starts.
  while IFS= read -r link; do
    v3_link "$link" || made "$link" || continue
    if [ "$keep" -eq 1 ] && wanted | cut -f2 | grep -qxF "$link"; then continue; fi
    if rm -f "$link" 2>/dev/null; then say "removed  $(short "$link")"
    else problem "could not remove $(short "$link")"; fi
  done < <(for dir in "$CLAUDE" "$CLAUDE/skills" "$CLAUDE/rules" "$HOME/.codex" "$HOME/.codex/skills" "$HOME/.gemini" "$PI" "$PI/skills"; do
             [ -d "$dir" ] || continue
             find -H "$dir" -maxdepth 3 -type l 2>/dev/null
           done | sort -u)
  # Directories v3 created to hold only its own links.
  for dir in "$CLAUDE/scripts" "$CLAUDE/ai-dev-baseline" "$HOME/.codex/scripts" "$HOME/.codex/ai-dev-baseline"; do
    rmdir "$dir" 2>/dev/null
  done
  return 0
}

link_all() {
  local target link other
  wanted | while IFS="$(printf '\t')" read -r target link; do
    if [ "$link" = "$PI/AGENTS.md" ] && other=$(pi_other_instructions); then
      echo "PROBLEM  Pi reads its instructions from one file, and $(short "$other") is not this install's, so Pi was not given the baseline's rules. Left alone; move it aside and re-run." >&2
      continue
    elif made "$link"; then
      continue
    elif v3_link "$link"; then
      rm -f "$link"
    elif [ -e "$link" ] || [ -L "$link" ]; then
      echo "PROBLEM  $(short "$link") exists and is not this install's. Left alone; move it aside and re-run." >&2
      continue
    fi
    mkdir -p "$(dirname "$link")" && ln -s "$target" "$link" && say "linked   $(short "$link")"
  done
}

# The settings change, as a jq program. `wire` is 1 to add the hook and 0 to only take hooks out.
# $legacy holds the commands v3 wired that are this install's to remove. Only an exact match is taken out.
JQ_HOOKS='
def ours: ((.command? // "") | tostring) as $c | ($c == $cmd) or ($c == $timecmd) or ($c == $memorycmd) or ($c == $hidecmd) or any($legacy[]; . == $c);
def strip:
  if (.hooks | type) == "object" then
    .hooks |= with_entries(
      if (.value | type) == "array" then
        .value |= (map(if type == "object" and (.hooks | type) == "array"
                       then (.hooks |= map(select(ours | not))) | select(.hooks | length > 0)
                       else . end))
      else . end
      | select((.value | type) != "array" or (.value | length) > 0))
  else . end;
# Put the entries of this install last in the list at path p, or take them out and drop what that empties.
def entries(p; $mine):
  if $wire == 1 then setpath(p; ((getpath(p) // []) - $mine) + $mine)
  elif (getpath(p) | type) != "array" then .
  else setpath(p; getpath(p) - $mine)
    | if (getpath(p) | length) == 0 then delpaths([p]) else . end
    | if getpath(p[0:1]) == {} then delpaths([p[0:1]]) else . end
  end;
strip
| if $wire == 1 then
    .hooks = ((.hooks // {}) | .SessionStart = ((.SessionStart // []) + [
      {matcher: "startup", hooks: [
        {type: "command", command: $cmd, timeout: 60, statusMessage: "baseline: checking for a new release"}]}]))
    | if $memory == 1 then .hooks.PreToolUse = ((.hooks.PreToolUse // []) + [
        {matcher: "Bash|Monitor", hooks: [{type: "command", command: $memorycmd, timeout: 5}]}]) else . end
    | if $hide == 1 then reduce ("PostToolUse", "PostToolUseFailure") as $e (.;
        .hooks[$e] = ((.hooks[$e] // []) + [
          {matcher: "Bash|Read|Grep", hooks: [{type: "command", command: $hidecmd, timeout: 5}]}])) else . end
    | reduce ($timeevents | to_entries[]) as $e (.;
        .hooks[$e.key] = ((.hooks[$e.key] // []) + [{hooks: [{type: "command", command: $timecmd, timeout: 5} + $e.value]}]))
  elif .hooks == {} then del(.hooks)
  else . end
| entries(["sandbox", "excludedCommands"]; $exclude)
| entries(["permissions", "allow"]; $allow)
'

# The call texts that must run outside the sandbox with no prompt, one per line. Claude Code
# matches these against the text of the call, so both spellings of the path are listed.
unsandboxed() {
  local p s
  # shellcheck disable=SC2088  # the literal tilde is one of the two texts to match
  for p in '~/.claude/baseline/bin/baseline' "$CLAUDE/baseline/bin/baseline"; do
    for s in ready review research approved pr answer next usage load doctor; do printf '%s %s *\n' "$p" "$s"; done
  done
}
EXCLUDE=$(unsandboxed | jq -R . 2>/dev/null | jq -s . 2>/dev/null)
ALLOW=$(unsandboxed | jq -R '"Bash(" + . + ")"' 2>/dev/null | jq -s . 2>/dev/null)

# Add (1) or remove (0) this install's entries. The file is rewritten only when its content would change.
settings() {
  local wire=$1 tmp legacy name
  [ -f "$SETTINGS" ] || { [ "$wire" -eq 1 ] || return 0; mkdir -p "$CLAUDE" && printf '{}\n' > "$SETTINGS"; }
  if ! command -v jq >/dev/null 2>&1; then
    problem "jq is not installed, so $(short "$SETTINGS") was not touched. Install jq and re-run, or run 'baseline update' by hand."
    return 0
  fi
  tmp=$(mktemp "${TMPDIR:-/tmp}/baseline-settings.XXXXXX") || { problem "could not create a temporary file"; return 0; }
  # A v3 hook entry is taken out when its script is gone or is still a link into this clone. A
  # file of the owner's under one of those names keeps its hook.
  legacy=$(for name in precommit-gate implement-issue-gate state-claim-gate session-currency session-context; do
             name="$CLAUDE/scripts/$name.sh"
             if ours "$name" || { [ ! -e "$name" ] && [ ! -L "$name" ]; }; then printf '%s\n' "$name"; fi
           done | jq -R . | jq -s .)
  if ! jq --arg cmd "$HOOK_CMD" --argjson wire "$wire" --argjson legacy "$legacy" \
          --arg timecmd "$TIME_CMD" --argjson timeevents "$TIME_EVENTS" \
          --arg memorycmd "$MEMORY_CMD" --argjson memory "$MEMORY" \
          --arg hidecmd "$HIDE_CMD" --argjson hide "$HIDE" \
          --argjson exclude "$EXCLUDE" --argjson allow "$ALLOW" "$JQ_HOOKS" "$SETTINGS" > "$tmp" 2>/dev/null; then
    rm -f "$tmp"
    problem "$(short "$SETTINGS") is not JSON this installer can read. It was not touched."
    return 0
  fi
  if ! jq -e -n --slurpfile a "$SETTINGS" --slurpfile b "$tmp" '$a == $b' >/dev/null 2>&1; then
    if ! cp -p "$SETTINGS" "$SETTINGS.baseline-backup"; then
      rm -f "$tmp"
      problem "could not back up $(short "$SETTINGS"), so it was not touched"
      return 0
    fi
    # Written in place, not renamed over, so a settings file that is a symlink stays one.
    if cat "$tmp" > "$SETTINGS"; then say "updated  $(short "$SETTINGS") (previous copy: settings.json.baseline-backup)"
    else problem "could not write $(short "$SETTINGS")"; fi
  fi
  rm -f "$tmp"
}

check() {
  local target link other perl bad=0
  while IFS="$(printf '\t')" read -r target link; do
    if made "$link" && [ -e "$link" ]; then echo "ok       $(short "$link")"
    else echo "MISSING  $(short "$link")"; bad=1; fi
  done <<EOF
$(wanted)
EOF
  if [ -d "$PI" ] && other=$(pi_other_instructions); then
    echo "MISSING  the baseline's rules in Pi: Pi reads $(short "$other") as its instructions instead"; bad=1
  fi
  if command -v jq >/dev/null 2>&1 && [ -f "$SETTINGS" ] &&
     jq -e --arg cmd "$HOOK_CMD" '[.hooks.SessionStart[]?.hooks[]?.command] | index($cmd) != null' "$SETTINGS" >/dev/null 2>&1; then
    echo "ok       update hook in $(short "$SETTINGS")"
  else
    echo "MISSING  update hook in $(short "$SETTINGS") (updates then need 'baseline update' by hand)"; bad=1
  fi
  if [ "$MEMORY" -eq 1 ]; then
    if command -v jq >/dev/null 2>&1 && [ -f "$SETTINGS" ] &&
       jq -e --arg cmd "$MEMORY_CMD" '[.hooks.PreToolUse[]?.hooks[]?.command] | index($cmd) != null' "$SETTINGS" >/dev/null 2>&1; then
      echo "ok       memory hook in $(short "$SETTINGS")"
    else
      echo "MISSING  memory hook in $(short "$SETTINGS") (the memory guard is then not started)"; bad=1
    fi
  fi
  if [ "$HIDE" -eq 1 ]; then
    if command -v jq >/dev/null 2>&1 && [ -f "$SETTINGS" ] &&
       jq -e --arg cmd "$HIDE_CMD" '. as $s | all("PostToolUse", "PostToolUseFailure"; [$s.hooks[.][]?.hooks[]?.command] | index($cmd) != null)' "$SETTINGS" >/dev/null 2>&1; then
      echo "ok       key-hiding hooks in $(short "$SETTINGS")"
    else
      echo "MISSING  key-hiding hooks in $(short "$SETTINGS") (a key that a command prints or a file shows then reaches the session)"; bad=1
    fi
    # Claude Code says nothing of a hook that cannot start.
    perl=$(sed -n '1s/^#!//p' "$ROOT/hooks/hide-keys.pl")
    [ -x "$perl" ] || { echo "MISSING  $perl, which the key-hiding hooks run on (no key is hidden without it)"; bad=1; }
  fi
  if [ "$TIME_EVENTS" != '{}' ]; then
    if command -v jq >/dev/null 2>&1 && [ -f "$SETTINGS" ] &&
       jq -e --arg cmd "$TIME_CMD" --argjson events "$TIME_EVENTS" \
         '. as $s | all($events | keys[]; [$s.hooks[.][]?.hooks[]?.command] | index($cmd) != null)' "$SETTINGS" >/dev/null 2>&1; then
      echo "ok       time-recording hooks in $(short "$SETTINGS")"
    else
      echo "MISSING  time-recording hooks in $(short "$SETTINGS") (baseline.timeRecording is on, and Claude's time is not recorded)"; bad=1
    fi
  fi
  if command -v jq >/dev/null 2>&1 && [ -f "$SETTINGS" ] &&
     jq -e --argjson exclude "$EXCLUDE" --argjson allow "$ALLOW" \
       '(($exclude - (.sandbox.excludedCommands // [])) + ($allow - (.permissions.allow // []))) | length == 0' \
       "$SETTINGS" >/dev/null 2>&1; then
    echo "ok       no-prompt entries in $(short "$SETTINGS")"
  else
    echo "MISSING  no-prompt entries in $(short "$SETTINGS") (a review would then stop for a permission prompt)"; bad=1
  fi
  return "$bad"
}

case "$MODE" in
  check) check; exit $? ;;
  uninstall)
    # Two clones share one hook entry. It is taken out only when the install in place is this
    # clone's: its own link, or v3's hook scripts linked from here.
    if [ "$CLAUDE/baseline" -ef "$ROOT" ] || ours "$CLAUDE/scripts/session-currency.sh"; then
      # Settings first: the links are what tell a second attempt that this install is this clone's.
      settings 0
      if [ "$PROBLEMS" -eq 0 ]; then
        prune 0
        # No hook starts the memory guard any more, and the one that runs is ended.
        ! guard=$(git -C "$ROOT" rev-parse --absolute-git-dir 2>/dev/null) || "$ROOT/bin/memory" end "$guard/baseline-memory" 2>/dev/null
        [ "$PROBLEMS" -ne 0 ] || say "baseline removed. This clone is untouched: $ROOT"
      fi
    else
      prune 0
      say "nothing in $(short "$SETTINGS") was changed: the baseline installed here is not this clone's"
    fi
    ;;
  install)
    prune 1
    link_all
    # The hook and the no-prompt entries run whatever is at ~/.claude/baseline, so they are written
    # only when that is this clone.
    if [ "$CLAUDE/baseline" -ef "$ROOT" ]; then settings 1
    else problem "the settings were not written, because $(short "$CLAUDE/baseline") is not this clone"; fi
    if check > /dev/null; then say "baseline $(cat "$ROOT/VERSION" 2>/dev/null) installed from $ROOT"
    else problem "the install is incomplete:"; check | grep '^MISSING' >&2; fi
    ;;
esac
[ "$PROBLEMS" -eq 0 ] || exit 1
exit 0
