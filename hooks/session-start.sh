#!/usr/bin/env bash
# Claude Code SessionStart hook: move this install to the newest release, at most once every four
# hours. Exits 0 on every path, because a session must never fail to start over an update. Prints
# one JSON `systemMessage` when the owner should know something (updated, or parked where it
# cannot update), and nothing otherwise.

main() {
  local root stamp out line
  root=$(cd "$(dirname "$0")/.." && pwd -P) || return 0
  stamp=$(git -C "$root" rev-parse --git-path baseline-checked 2>/dev/null) || return 0
  case "$stamp" in /*) ;; *) stamp="$root/$stamp" ;; esac
  [ -z "$(find "$stamp" -mmin -240 2>/dev/null)" ] || return 0
  : > "$stamp" 2>/dev/null
  out=$("$root/bin/baseline" update 2>&1)
  line=$(printf '%s\n' "$out" | tail -n 1)
  case "$line" in
    *"updated to"*|*"update skipped"*|*"is checked out but"*) ;;
    *) return 0 ;;
  esac
  printf '{"systemMessage":"%s"}\n' "$(printf '%s' "$line" | tr -cd "[:alnum:] .:_/()'~+-")"
}

main; exit 0
