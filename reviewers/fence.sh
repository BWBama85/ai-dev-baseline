# shellcheck shell=bash
# The fence around a reviewer, for the adapters to source: what its program, and with it every tool
# it has, can read and write on this disk. It is a permission profile of Codex, which Codex applies to
# the commands of its own reviews and, through `codex sandbox`, to any other program. That takes the
# codex CLI, and no sign-in.

# End here unless there is a Codex that knows permission profiles. One that does not know a setting
# ignores it in silence, and 0.180.0 is the version the fence was proven on.
need_codex() {
  local major minor
  command -v codex >/dev/null 2>&1 || { echo "the codex CLI is not on PATH. Install it (npm install -g @openai/codex) and sign in (codex login)."; exit 127; }
  CODEX_VERSION=$(codex --version 2>&1 | head -n 1)
  IFS=. read -r major minor _ <<< "${CODEX_VERSION##* }"
  [ "$major" -gt 0 ] 2>/dev/null || [ "$minor" -ge 180 ] 2>/dev/null || {
    echo "the codex CLI has to be 0.180.0 or later, to keep a reviewer from reading outside the copy it is given. This one says: $CODEX_VERSION. Update it (npm install -g @openai/codex)."; exit 127; }
}

# The profile starts from ":minimal", Codex's name for the system's own programs and settings. On
# macOS that holds /tmp, which is closed, and lacks the libraries of the system's perl.
FENCE='":minimal"="read"'
[ "$(uname)" != Darwin ] || FENCE="$FENCE,\":slash_tmp\"=\"deny\",\"/System/Library/Perl\"=\"read\""

# allow <read|write> <path>...: open those of the paths that exist, each also where a link leads.
allow() {
  local how=$1 path at rule
  shift
  for path in "$@"; do
    [ -e "$path" ] || continue
    for at in "$path" "$(readlink -f "$path")"; do
      rule="$(jq -n --arg path "$at" '$path')=\"$how\""
      case ",$FENCE," in *",$rule,"*) ;; *) FENCE="$FENCE,$rule" ;; esac
    done
  done
}

# program <name>: open what the program of that name on PATH is made of, and put the path to start it
# by in PROGRAM. That is the file itself, never a link to it: a link is followed only where its folder
# can be read, and that folder can hold files of the owner's. A package of npm's needs the ones it
# came with, and a program of Homebrew's its libraries.
program() {
  local at
  at=$(command -v "$1") || return 0
  PROGRAM=$(readlink -f "$at")
  # Where a script names its interpreter (`env node`), that is looked for on PATH.
  PATH="$(dirname "$PROGRAM"):$PATH"
  allow read "$PROGRAM"
  case $PROGRAM in
    */node_modules/*) allow read "${PROGRAM%%/node_modules/*}/node_modules" ;;
    */Cellar/*) allow read "${PROGRAM%%/Cellar/*}/Cellar" "${PROGRAM%%/Cellar/*}/opt" ;;
  esac
}

# The same as options for Codex, in PROFILE. --sandbox must not stand beside them: with it, Codex
# ignores a permission profile.
profile() { PROFILE=(-c 'default_permissions="baseline"' -c "permissions.baseline.filesystem={$FENCE}"); }

# fenced <view-dir> <command> [<argument>...]: run it inside, in the copy, with the network.
# `codex sandbox` cannot be told to ignore the owner's config, so it is given a home without one.
fenced() (
  view=$1; shift; profile
  CODEX_HOME=$(mktemp -d "${TMPDIR:-/tmp}/baseline-fence.XXXXXX") || exit 1; export CODEX_HOME
  trap 'find "$CODEX_HOME" -depth -delete' EXIT
  codex sandbox "${PROFILE[@]}" -c permissions.baseline.network.enabled=true --permission-profile baseline --cd "$view" "$@"
)
