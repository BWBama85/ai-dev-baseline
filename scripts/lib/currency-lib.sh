#!/usr/bin/env bash
# ai-dev-baseline — install-currency TRIGGER POLICY (issues #36 + #139).
#
# `bin/baseline update` already does the work, safely, and owns the unsafe-state ladder (dirty /
# in-progress / non-default / unpushed work are refused; an install ahead of the newest release is
# held; a moved release tag is refused) plus its own flock. What
# this library owns is the layer above it: WHEN running it is safe and free of surprises, and what
# a given outcome should be reported as. That policy used to live inside the Claude `SessionStart`
# hook, which made it unreachable from anywhere else — and #139 is what that cost: currency had
# exactly ONE trigger, bound to `source: startup`, so the baseline's own loop
# (`/implement-issue -> merge -> /cleanup -> /clear -> /roadmap`) never re-checked. Staleness
# begins when a release is published (or, on channel = "main", at the merge), and nothing in the
# loop noticed.
#
# TWO CALLERS, ONE POLICY:
#   - agents/claude/scripts/session-currency.sh   (trigger `startup`, unattended)
#   - base/workflows/cleanup.md                   (trigger `cleanup`, deliberate, all three agents)
# The workflow path is why this is a `scripts/lib` module rather than more hook code: install.sh
# symlinks this whole directory into ~/.claude, ~/.codex and ~/.gemini, so Codex and Gemini get
# currency from the same source. A Claude-only hook could never give them that.
#
# NOT A PREDICATE LIBRARY, DELIBERATELY. Its sibling scripts/lib/cleanup-lib.sh opens with a
# network-purity contract ("No subcommand here ever calls `gh` … the workflow owns every live
# read") because its answers gate `rm` and ref deletes and must be hermetically testable. This
# library is the opposite kind of thing: an EXECUTOR. `check` fetches, pulls and re-runs the
# installer. Keep them separate rather than blurring one contract into the other — and keep the
# pure decisions here (`mode`, `same-clone`, `stamp-fresh`) individually callable so they can be
# tested without the network.
#
# OUTCOME PROTOCOL — one machine record, presentation left to the caller. `check` prints exactly
# one line:
#
#     <outcome><TAB><message>
#
# outcome is one of:
#   silent    nothing happened worth reporting (already current)      message empty
#   updated   the clone advanced; installed payload changed
#   repaired  same HEAD, but a broken installed link was restored
#             (a run whose heal left the sandbox settings or the command allowlist REFUSED
#              reports `refused` instead — nothing of that surface was applied)
#   behind    notify mode: the clone IS behind and was left alone
#   refused   `baseline` refused for safety; message names the clone state. Also: a release that
#             failed an integrity check (exit 40, both triggers, both modes), and — `/cleanup` only —
#             an install HELD ahead of the newest release (exit 21; silent at session start)
#   offline   the remote, or the newest release, was unreachable / unresolvable
#   busy      a peer `baseline update` holds the lock
#   failed    `baseline update` failed; message says how
#   skipped   policy declined to run at all (mode=off, self-clone, rate-limited, no install)
#
# WHY a record instead of a ready-made line: the two triggers legitimately disagree about what
# deserves the operator's attention. The startup hook deliberately says NOTHING for `busy` and
# `offline` — it must never nag at every session start about a missing network — while #139
# requires `/cleanup` to print one line when an update was unreachable or refused, because there
# the operator just asked for it. Baking one rc->line mapping into this library would force one of
# those two behaviors to be wrong. Classification is shared; presentation is the caller's.
#
# EVERY PATH IS BOUNDED. `check` runs `baseline update` under adb_run_bounded (common.sh), because
# `/cleanup` has no harness timeout at all — the Claude hook's 60 s settings timeout does not exist
# for Codex, Gemini, or a workflow step. git's own network bounds are set too (no credential
# prompt, no stalled transfer), but those cannot bound a local wedge, and an unbounded currency
# check inside a sweep would hang the sweep.
#
# THE CHANNEL (#534, D143) changes the wording, never the decision: `bin/baseline` decides what the
# release or main channel does. On `release` an update reads `updated v3.1.0 → v3.1.1.` and notify
# names the newer release; on `main` the commit-count lines are unchanged.
#
# Usage:
#   currency-lib.sh mode                                  # auto|notify|off
#   currency-lib.sh same-clone   <dir-a> <dir-b>           # exit 0 = the same repository
#   currency-lib.sh stamp-fresh  <stamp-path> <interval>   # exit 0 = suppressed by the rate limit
#   currency-lib.sh check --trigger startup|cleanup [--cwd <dir>]
#   currency-lib.sh -h | --help
#
# `check` reads the record's two fields with `read -r outcome message`, not by slicing on the TAB,
# so callers never depend on an invisible character surviving an editor. The rate-limit interval is
# a per-trigger constant, not an argument: `startup` 600 s (overridable with
# ADB_SESSION_UPDATE_INTERVAL_SECS), `cleanup` 0 — never suppressed.
#
# Requires: git. `bin/baseline` is resolved from the install-source clone.

set -u

# --- required shared library (fail loud on a broken install, per design-principles §5) ----------
# common.sh lives beside this file (install.sh symlinks the whole scripts/lib dir into
# ~/.<agent>/scripts/lib), resolved the same one-line way every sibling module does.
_adb_cu_common="$(dirname "${BASH_SOURCE[0]:-$0}")/common.sh"
if [ ! -f "$_adb_cu_common" ]; then
  printf 'currency-lib: FATAL — required library not found: %s (broken/incomplete install)\n' "$_adb_cu_common" >&2
  exit 2
fi
# shellcheck source=/dev/null
. "$_adb_cu_common"
# bash 5.3 runtime floor (#256) — only when EXECUTED. Sourced, `$0` names the CALLER, and the
# caller is the entry point that owns the gate; re-exec'ing someone else's script from inside a
# library is not this file's decision to make. An `if`, never `[ … ] && …`: the compound form
# returns non-zero on the sourced path and would trip a caller's `set -e`.
if [ "${BASH_SOURCE[0]:-$0}" = "$0" ]; then adb_require_bash "$@"; fi

usage() { adb_usage "$0"; }
die() { printf 'currency-lib: %s\n' "$*" >&2; exit 2; }

TAB=$'\t'   # a bash literal, not a fork: this file is sourced on every session start

# The wall-clock bound on one `baseline update`. This is a fetch + a fast-forward pull + an
# idempotent symlink pass — seconds of work — so the bound is a backstop for a wedge, not a work
# budget, and it is deliberately nothing like role-dispatch's 45-minute agent bound.
_ADB_CU_TIMEOUT_SECS="${ADB_CURRENCY_TIMEOUT_SECS:-120}"
# Arithmetic, not a literal `0)` arm — a zero-padded "00" would otherwise pass through as a bound
# of zero, which fires the backstop instantly on one path and disables it on the other.
case "$_ADB_CU_TIMEOUT_SECS" in ''|*[!0-9]*) _ADB_CU_TIMEOUT_SECS=120 ;; *) [ "$_ADB_CU_TIMEOUT_SECS" -eq 0 ] && _ADB_CU_TIMEOUT_SECS=120 ;; esac
_ADB_CU_KILL_GRACE_SECS="${ADB_CURRENCY_KILL_GRACE_SECS:-5}"

# The default rate-limit interval, and the stamp both triggers share. See `check` for why the
# `cleanup` trigger reads it differently from the way it writes it.
_ADB_CU_INTERVAL_DEFAULT=600
# Plain assignments, not printf functions read through `$( )`: these derive from environment that
# is fixed for the life of the process, so deriving them per call spent three forks on a constant.
_ADB_CU_STAMP_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/ai-dev-baseline"
_ADB_CU_STAMP="$_ADB_CU_STAMP_DIR/session-currency.stamp"

# --- mode ---------------------------------------------------------------------------------------
# Print auto|notify|off, exit 0 always. An unset / misspelled / unreadable value degrades to the
# documented default (auto) rather than failing — currency is a convenience and must never be the
# reason something looks broken.
#
# Read from the GLOBAL manifest ONLY. A project's agents.toml is deliberately not consulted: an
# arbitrary repo you happen to open must not control whether your global tooling updates. That
# matters more now than it did for #36, because `/cleanup` runs this from inside whatever repo the
# operator is standing in.
#
# The key is still spelled `session_start` even though it now governs two triggers. Honoring the
# EXISTING key is what keeps every already-configured machine working — an `off` that silently
# stopped applying would re-enable an updater its owner had switched off, which is the worst
# possible direction for this class of change. The neutral rename is tracked in #140.
cmd_mode() {
  [ "$#" -eq 0 ] || die "mode: takes no arguments"
  local m="${ADB_SESSION_UPDATE:-}"
  if [ -z "$m" ]; then
    local raw rc
    raw="$(adb_toml_get "$(adb_global_manifest)" updates session_start 2>/dev/null)"; rc=$?
    # A GLOBAL MANIFEST THAT CANNOT BE READ IS NOT "UNSET". 2 and 3 used to fall to the built-in
    # `auto`, which is the worst direction this key has: an operator's `off` silently becoming an
    # updater that runs. `notify` is the fail-closed answer — it never mutates a clone — and the
    # line below says why it applies. Reported by the declared reviewer on PR #429.
    if [ "$rc" -ge 2 ]; then
      adb_toml_read_error "$(adb_global_manifest)" "$rc"
      printf 'currency: treating the session updater as notify until that manifest is readable\n' >&2
      printf 'notify\n'; return 0
    fi
    [ "$rc" -eq 0 ] && m="$(adb_toml_unquote "$raw")"
  fi
  case "$m" in
    off|notify|auto) printf '%s\n' "$m" ;;
    *)               printf 'auto\n' ;;
  esac
}

# --- same-clone ---------------------------------------------------------------------------------
# Exit 0 iff both paths are the same REPOSITORY. Compares the COMMON git dir, not the work-tree
# root: a linked worktree of the install-source is a different toplevel but the same repository,
# and fast-forwarding the main clone under it is the same surprise. `-ef` is device+inode, so two
# spellings of one path match, and comparing roots (not raw paths) means a session started in a
# SUBDIRECTORY still matches.
#
# Both sides must resolve the common dir the same way. Falling back to --absolute-git-dir on one
# side would compare a worktree's own .git/worktrees/<name> against the main clone's .git —
# unequal, so the guard would silently miss exactly the case it exists for.
_adb_cu_common_git_dir() {
  local d="$1" out
  out="$(git -C "$d" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" \
    && [ -n "$out" ] && { printf '%s' "$out"; return 0; }
  # Older git: --git-common-dir may print a path relative to <d>, so resolve it from there.
  out="$(git -C "$d" rev-parse --git-common-dir 2>/dev/null)" || return 1
  [ -n "$out" ] || return 1
  ( cd "$d" 2>/dev/null && cd "$out" 2>/dev/null && pwd -P )
}

cmd_same_clone() {
  [ "$#" -eq 2 ] || die "same-clone: needs exactly 2 args: <dir-a> <dir-b>"
  local a b
  a="$(_adb_cu_common_git_dir "$1" || true)"
  b="$(_adb_cu_common_git_dir "$2" || true)"
  [ -n "$a" ] && [ -n "$b" ] && [ "$a" -ef "$b" ]
}

# --- stamp-fresh --------------------------------------------------------------------------------
# Exit 0 iff the rate limit SUPPRESSES a check right now (the stamp exists and is younger than
# <interval>). Interval 0 disables the limit, so this always exits 1 there.
#
# An unreadable age is treated as "not suppressed": the safe direction is a redundant fetch, never
# an indefinitely suppressed one. adb_age_secs already refuses to return a negative age (a clock
# skew or a restored cache would otherwise read as "checked very recently" forever).
cmd_stamp_fresh() {
  [ "$#" -eq 2 ] || die "stamp-fresh: needs exactly 2 args: <stamp-path> <interval-secs>"
  local stamp="$1" interval="$2" age
  case "$interval" in ''|*[!0-9]*) die "stamp-fresh: <interval-secs> must be a non-negative integer (got '$interval')" ;; esac
  [ "$interval" -gt 0 ] || return 1
  age="$(adb_age_secs "$stamp")"
  [ -n "$age" ] && [ "$age" -lt "$interval" ]
}

# --- check --------------------------------------------------------------------------------------
# The whole policy, for one trigger. Prints ONE outcome record and exits 0 — always. A currency
# check is housekeeping: it must never be the reason a session start looks broken or a `/cleanup`
# sweep aborts, so even an internal failure resolves to a record rather than a status.
cmd_check() {
  local trigger="" cwd="" interval=""   # interval is per-trigger (below), never a caller's argument
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --trigger) [ "$#" -ge 2 ] || die "check: --trigger needs a value"; trigger="$2"; shift 2 ;;
      --cwd)     [ "$#" -ge 2 ] || die "check: --cwd needs a value";     cwd="$2";     shift 2 ;;
      *) die "check: unknown argument: $1" ;;
    esac
  done
  case "$trigger" in
    startup|cleanup) ;;
    *) die "check: --trigger must be startup or cleanup (got '${trigger:-}')" ;;
  esac
  [ -n "$cwd" ] || cwd="$PWD"

  # 1. mode. `off` disables BOTH triggers — the operator switched the updater off, and honoring
  #    that only for the hook would quietly reintroduce an updater they had disabled.
  local mode; mode="$(cmd_mode)"
  [ "$mode" = off ] && { _adb_cu_emit skipped ""; return 0; }

  # 2. the install-source. Nothing installed by symlink -> nothing to keep current. This is the
  #    ordinary state of a machine that never ran install.sh, so it is silent, not a failure.
  local src; src="$(adb_install_source)" || { _adb_cu_emit skipped ""; return 0; }
  # 3. the rate limit — and the ONE place the two triggers deliberately differ.
  #
  #    ORDER MATTERS, and it is why this sits above the self-clone guard: this is ONE `stat` while
  #    the guard below is two `git rev-parse` forks, and on the overwhelmingly common session-start
  #    path (checked within the interval) the guard's answer is discarded anyway. Measured, the
  #    reverse order cost the SessionStart hot path ~25 ms per session for nothing. It stays BELOW
  #    the mode and broken-install checks, though: hoisting it above those would suppress the loud
  #    `failed` report for a broken install for up to a full interval.
  #
  #    The stamp records the last ATTEMPT and cannot distinguish "startup just checked and nothing
  #    changed" from "startup checked, and then a baseline merge landed". For an unattended check
  #    at every session start that is the right trade: several sessions an hour must not each cost
  #    a network round trip.
  #
  #    For `/cleanup` it is the WRONG trade, and suppressing there would defeat the whole point of
  #    #139: `/cleanup` runs immediately after a merge, which is precisely the moment the stamp is
  #    freshest and the clone is most likely stale. So the `cleanup` trigger BYPASSES the read
  #    while still WRITING the stamp below — the deliberate, operator-initiated check always
  #    happens, and the next session start is still suppressed by it. Two back-to-back sweeps
  #    therefore each fetch, which is the correct cost for an explicitly requested action.
  local stamp="$_ADB_CU_STAMP"
  if [ -z "$interval" ]; then
    case "$trigger" in
      startup) interval="${ADB_SESSION_UPDATE_INTERVAL_SECS:-$_ADB_CU_INTERVAL_DEFAULT}" ;;
      cleanup) interval=0 ;;
    esac
  fi
  case "$interval" in ''|*[!0-9]*) interval="$_ADB_CU_INTERVAL_DEFAULT" ;; esac
  if cmd_stamp_fresh "$stamp" "$interval"; then _adb_cu_emit skipped ""; return 0; fi

  # 4. never update the clone the caller is working IN. Updating the clone you are editing is
  #    exactly the "pulled out from under active work" case. For `/cleanup` this is also what
  #    keeps a baseline developer's own `-dev` sweep from fast-forwarding the clone under them.
  #    Deliberately AFTER the rate limit (see above) — its two git forks are the most expensive of
  #    the local guards, and it is outcome-identical either way: both emit `skipped`, and neither
  #    reaches the stamp write below.
  if cmd_same_clone "$cwd" "$src"; then _adb_cu_emit skipped ""; return 0; fi

  # 4b. A resolved install-source whose `baseline` is missing or non-executable is NOT "nothing
  #     installed" — it is a BROKEN install, and staying silent would be the exact silent-staleness
  #     this feature exists to catch. (The pre-#139 hook ran it anyway and surfaced the 126/127 as
  #     `failed`; keep that loudness rather than inheriting a quieter behavior from the refactor.)
  #
  #     Deliberately BELOW the rate limit and the self-clone guard. Above them it reported on every
  #     single session start, unthrottled, about a clone the policy explicitly refuses to touch — so
  #     a baseline developer who had merely `chmod -x`'d their own `bin/baseline` mid-edit would be
  #     nagged forever. It is a real condition, but it is not more urgent than the two guards whose
  #     entire job is to decide whether this clone is ours to talk about.
  if [ ! -x "$src/bin/baseline" ]; then
    _adb_cu_emit failed "install-source found at $src but bin/baseline is missing or not executable — reinstall."
    return 0
  fi

  # 5. bound git's network and interaction BEFORE any of it runs. Without these an HTTPS remote
  #    with no cached credential blocks on a terminal read forever — the one failure mode a
  #    timeout cannot make graceful. Each is set only when the caller has not, so a deliberate
  #    local git configuration always wins.
  [ -n "${GIT_TERMINAL_PROMPT:-}" ] || export GIT_TERMINAL_PROMPT=0
  [ -n "${GIT_ASKPASS:-}" ]         || export GIT_ASKPASS=true
  [ -n "${SSH_ASKPASS:-}" ]         || export SSH_ASKPASS=true
  # GIT_SSH_COMMAND outranks the repository's own core.sshCommand, so setting it unconditionally
  # would replace a configured identity file / proxy / custom ssh binary with plain `ssh` — the
  # fetch then fails for a clone that works perfectly from the command line. Only install the
  # default when the clone does not configure its own.
  if [ -z "${GIT_SSH_COMMAND:-}" ] && [ -z "$(git -C "$src" config --get core.sshCommand 2>/dev/null)" ]; then
    export GIT_SSH_COMMAND='ssh -o BatchMode=yes -o ConnectTimeout=10'
  fi
  # Abort an HTTP transfer that has effectively STALLED, so git fails cleanly with a real error
  # instead of being killed mid-pull. This is not redundant with adb_run_bounded below: on the
  # `startup` trigger the harness's own 60 s hook timeout fires long before our 120 s backstop
  # could, so without these a stalled HTTPS fetch is killed from outside — and a kill mid-pull is
  # what leaves an index.lock behind, where a clean git failure is just `offline`.
  [ -n "${GIT_HTTP_LOW_SPEED_LIMIT:-}" ] || export GIT_HTTP_LOW_SPEED_LIMIT=1000
  [ -n "${GIT_HTTP_LOW_SPEED_TIME:-}" ]  || export GIT_HTTP_LOW_SPEED_TIME=15

  # 6. record the attempt BEFORE running it. A crash or a harness kill mid-update must not make
  #    the next trigger retry immediately and hit the same wall.
  mkdir -p "$_ADB_CU_STAMP_DIR" 2>/dev/null && : > "$stamp" 2>/dev/null

  # 7. notify: report, change nothing. Precisely: it does not change the working tree or the
  #    installed payload — `--check` still fetches remote-tracking refs, which is what makes the
  #    answer true rather than remembered.
  #
  #    A clone deliberately parked on a branch, or left dirty, stays SILENT: it would otherwise
  #    produce an attention line at every trigger past the rate limit, forever, for a state its
  #    owner created on purpose — in the very mode chosen to be quiet. `baseline update` says so
  #    plainly when they run it.
  #
  #    But "quiet about deliberate states" is NOT "quiet about a failure to verify". A fetch that
  #    could not run leaves currency UNKNOWN, and reporting that as silence is indistinguishable
  #    from "you are current" — the one direction this library must never be wrong in. So it
  #    resolves to `offline`, and the two callers then differ exactly as they do everywhere else:
  #    the unattended hook suppresses `offline` (never nag about a missing network at every session
  #    start), `/cleanup` prints it (the operator just asked).
  local status rc channel newest digest
  # The channel decides the WORDING only — `baseline` decides what to do. On the release channel a
  # message names versions (validated tag names, never commit counts); on `main` it is unchanged.
  channel="$(adb_update_channel 2>/dev/null)"
  if [ "$mode" = notify ]; then
    # CAPTURE, then slice. Piping straight into `head` would report only HEAD's status, so a
    # backstop firing (124) or a crashed `baseline` would arrive as an empty answer and be
    # classified `silent` — a failure reported as "you are current".
    digest="$( { adb_run_bounded "$_ADB_CU_TIMEOUT_SECS" "$_ADB_CU_KILL_GRACE_SECS" \
                   "$src/bin/baseline" update --check 2>&1; printf '\n%s%s\n' "$_ADB_CU_RC" "$?"; } | _adb_cu_digest)"
    { read -r rc; read -r status; read -r newest; } <<CU_DIGEST
$digest
CU_DIGEST
    case "$rc" in ''|*[!0-9]*) rc=1 ;; esac
    adb_is_release_tag "$newest" || newest=""
    # Branch on the EXIT CODE, which is `--check`'s documented contract — 0 current · 10 behind ·
    # 20 needs attention (a deliberate clone state) · 30 error (fetch-failed / no-remote /
    # not-a-repo) — rather than on the prose word. The auto path below already reads rc for the
    # same reason: prose is free to change, the contract is not. Matching on `$status` is what let
    # `fetch-failed` fall through a catch-all into `silent`.
    case "$rc" in
      124) _adb_cu_emit failed "'baseline update --check' exceeded ${_ADB_CU_TIMEOUT_SECS}s and was stopped." ;;
      10)  if [ "$channel" = release ] && [ -n "$newest" ]; then
             _adb_cu_emit behind "a newer release $newest is available (installed $(adb_release_label "$src" HEAD 2>/dev/null)) — run 'baseline update'."
           else
             _adb_cu_emit behind "install-source is behind origin — run 'baseline update'."
           fi ;;
      30)  if [ "$channel" = release ]; then
             # 30 on the release channel also covers a reachable repository with no release, or one
             # whose release could not be resolved — so the word, not "unreachable".
             _adb_cu_emit offline "install-source currency not verified (${status:-unknown}) — run 'baseline update' to see why."
           else
             _adb_cu_emit offline "install-source remote unreachable (${status:-unknown}) — currency not verified."
           fi ;;
      40)  _adb_cu_emit refused "$(_adb_cu_integrity_msg)" ;;
      0|20) _adb_cu_emit silent "" ;;   # current, or a clone state notify stays quiet about (held included)
      *)   _adb_cu_emit failed "'baseline update --check' failed (exit $rc) — run it manually to see why." ;;
    esac
    return 0
  fi

  # 8. auto: update. The outcome is read from the EXIT CODE and the before/after HEAD, never by
  #    parsing `baseline`'s human-facing prose — prose is free to change, the contract is not.
  local before after n
  local before_label=""
  before="$(git -C "$src" rev-parse --short HEAD 2>/dev/null || true)"
  [ "$channel" = release ] && before_label="$(adb_release_label "$src" HEAD 2>/dev/null)"
  digest="$( { adb_run_bounded "$_ADB_CU_TIMEOUT_SECS" "$_ADB_CU_KILL_GRACE_SECS" \
                 "$src/bin/baseline" update 2>&1 >/dev/null; printf '\n%s%s\n' "$_ADB_CU_RC" "$?"; } | _adb_cu_digest)"
  { read -r rc; read -r status; read -r newest; } <<CU_DIGEST
$digest
CU_DIGEST
  case "$rc" in ''|*[!0-9]*) rc=1 ;; esac
  adb_is_release_tag "$newest" || newest=""
  after="$(git -C "$src" rev-parse --short HEAD 2>/dev/null || true)"

  case "$rc" in
    0)
      # Unchanged HEAD means it was already current — nothing worth reporting.
      if [ -n "$before" ] && [ -n "$after" ] && [ "$before" != "$after" ] && [ "$channel" = release ]; then
        # The destination is the release baseline VERIFIED (its versions line), not a local tag that
        # happens to name the same commit — an unpublished one can.
        _adb_cu_emit updated "updated ${before_label:-$before} → ${newest:-$(adb_release_label "$src" HEAD 2>/dev/null || printf '%s' "$after")}."
      elif [ -n "$before" ] && [ -n "$after" ] && [ "$before" != "$after" ]; then
        n="$(git -C "$src" rev-list --count "$before..$after" 2>/dev/null)"
        case "$n" in ''|*[!0-9]*) n="" ;; esac
        if [ "$n" = "1" ]; then
          _adb_cu_emit updated "updated $before → $after (1 commit)."
        elif [ -n "$n" ]; then
          _adb_cu_emit updated "updated $before → $after ($n commits)."
        else
          _adb_cu_emit updated "updated $before → $after."
        fi
      else
        _adb_cu_emit silent ""
      fi
      ;;
    6)
      # A same-HEAD repair: already current, but a broken installed link was restored. HEAD did
      # not move, so a caller inferring "something changed" from the delta would miss it entirely.
      _adb_cu_emit repaired "repaired the installed links (clone already current)."
      ;;
    7)
      # The SANDBOX SETTINGS were pending and the installer refused them, because the operator
      # already owns one of the shipped keys. Nothing of the policy was applied, so this is neither
      # `repaired` nor `silent`; reporting either would hide a security-relevant refusal behind a
      # success line, which is the whole reason this arm exists rather than letting 7 fall through
      # to `failed` and be described as a failure it is not.
      #
      # It is emitted whatever ELSE the run did. A repair or a pull in the same run may well have
      # succeeded — the message says so — because gating the refusal on "nothing else happened"
      # is what made it vanish exactly when something else had gone wrong too.
      _adb_cu_emit refused \
        "the least-privilege sandbox settings were refused — you already own one of the keys they ship. If an earlier install had applied them and you had changed none of their values (adding to excludedCommands does not count), they may have been REMOVED, leaving the protections off. Run './install.sh' in the install-source to see what is in the way. Any clone update or link repair in the same run DID complete."
      ;;
    8)
      # The settings were pending because ownership rows had DIVERGED under a skip or an opt-out,
      # and the visit relinquished them without applying any policy key. Something changed — the
      # ownership record — so this is not `silent`; no link and no setting was repaired, so it is
      # not the plain `repaired` line either, and saying so is the whole point of the distinct code.
      _adb_cu_emit repaired "relinquished stale sandbox ownership rows; no link or setting was changed."
      ;;
    9)
      # The CLI stopped clearing the version floor, or stopped being probeable, while the keys it
      # applied are still owned and still in the file. Nothing was relinquished and nothing was
      # repaired — what changed is that the protections are no longer being applied, which is the
      # security-relevant half and the one the installer's own warning would have carried if this
      # flow did not suppress it.
      # THE PROMISE MUST HOLD IN BOTH CASES, because this wrapper cannot tell them apart. When a
      # downgrade coincides with an edited or deleted owned leaf the self-heal ALSO drops every
      # ownership row, so the keys still in the file are no longer ours: upgrading does not
      # re-apply them and an all-or-nothing install refuses while they are there. An unconditional
      # "upgrade and they come back" is therefore false in that case.
      #
      # It is not detectable from here, and deliberately so: step 8 runs `baseline update` with its
      # output discarded and reads the outcome from the EXIT CODE, never by parsing prose — "prose
      # is free to change, the contract is not". Distinguishing the two would need its own exit
      # code, which is a contract change every consumer inherits. The message covers both instead:
      # upgrade, and if the keys survive that, they are unowned and must be removed by hand.
      # (PR review)
      _adb_cu_emit refused \
        "the sandbox protections are NOT being applied — the 'claude' CLI no longer clears the version floor or could not be probed. Upgrade it; if the sandbox keys are still in settings.json afterwards they are no longer owned, so remove them by hand and re-run './install.sh'."
      ;;
    11)
      # The COMMAND ALLOWLIST was refused by the heal (#288): the installer would not merge into the
      # `permissions` already in settings.json, so no allow entry was written. The same kind of
      # fact as 7, about the other settings surface — neither `repaired` nor `silent`.
      _adb_cu_emit refused \
        "the command allowlist was refused — ~/.claude/settings.json holds a 'permissions' block the installer will not merge into, so no allow entry was written. Run ./install.sh in $src to see what is in the way."
      ;;
    12)
      _adb_cu_emit repaired \
        "the sandbox settings an earlier install wrote to ~/.claude/settings.json are no longer shipped and were withdrawn. A 'sandbox' key still there is one you added or edited: keep it or remove it. Any clone update or link repair in the same run DID complete."
      ;;
    13)
      # `repaired`, like 12: the same run may have moved the clone, and only that reloads the skills.
      _adb_cu_emit repaired \
        "the sandbox settings an earlier install wrote to ~/.claude/settings.json are no longer shipped and were withdrawn (a 'sandbox' key still there is one you added or edited). The command allowlist stands refused — ~/.claude/settings.json holds a 'permissions' block the installer will not merge into. Run ./install.sh in $src to see what is in the way."
      ;;
    5)  _adb_cu_emit busy "another 'baseline update' is already running for the install-source." ;;
    20) _adb_cu_emit refused \
          "install-source not updated ($(adb_clone_status "$src" "$(adb_default_branch "$src")" 2>/dev/null)) — reconcile $src, then 'baseline update'." ;;
    21)
      # HELD: ahead of the newest release, and never downgraded. Not a clone that needs attention,
      # so the unattended trigger says nothing; `/cleanup` was asked, so it says where the install
      # is and the two ways out.
      if [ "$trigger" = cleanup ]; then
        _adb_cu_emit refused "install-source held at $(adb_release_label "$src" HEAD 2>/dev/null), ahead of the newest release${newest:+ $newest} — it moves at the next release, or set [updates] channel = \"main\" to follow main."
      else
        _adb_cu_emit silent ""
      fi ;;
    30) if [ "$channel" = release ]; then
          _adb_cu_emit offline "install-source currency not verified (the remote, or its newest release, could not be resolved) — run 'baseline update' to see why."
        else
          _adb_cu_emit offline "install-source remote unreachable — currency not verified."
        fi ;;
    40) _adb_cu_emit refused "$(_adb_cu_integrity_msg)" ;;
    124)
      # Our own bound fired. Distinct from `offline`: the remote may be fine and something is
      # wedged, so it must not be reported as a missing network.
      _adb_cu_emit failed "'baseline update' exceeded ${_ADB_CU_TIMEOUT_SECS}s and was stopped — run it manually to see why."
      ;;
    *)
      # Includes exit 1: git advanced but the install did not fully heal. That one MUST be loud —
      # a half-repaired global install is the silent-staleness failure this exists to prevent.
      if [ -n "$before" ] && [ -n "$after" ] && [ "$before" != "$after" ]; then
        if [ "$channel" = release ]; then
          before="${before_label:-$before}"; after="${newest:-$(adb_release_label "$src" HEAD 2>/dev/null || printf '%s' "$after")}"
        fi
        _adb_cu_emit failed "clone updated $before → $after but the global install needs repair — run 'baseline update'."
      else
        _adb_cu_emit failed "'baseline update' failed (exit $rc) — run it manually to see why."
      fi
      ;;
  esac
  return 0
}

# _adb_cu_digest — reduce bin/baseline's merged output stream to three lines, holding one line at a
# time (so memory is bounded by the longest line, not by the stream):
# its exit code (the `$_ADB_CU_RC` line this library appends), its `--check` status word (the one
# line that is a single lowercase word), and the tag from its LAST versions line
# (`baseline: installed … (channel release), newest vX.Y.Z`), which the caller validates. Nothing
# is staged on disk, so a cancelled run leaves nothing behind, and the installer's output, however
# long, is read and dropped line by line.
_ADB_CU_RC="adb-currency-rc:"
_adb_cu_digest() {
  awk -v mark="$_ADB_CU_RC" '
    index($0, mark) == 1 { rc = substr($0, length(mark) + 1); next }
    word == "" && $0 ~ /^[a-z][a-z-]*$/ { word = $0; next }
    /^baseline: installed .* \(channel release\), newest / { n = $0; sub(/^.*, newest /, "", n); newest = n }
    END { print rc; print word; print newest }'
}

# An integrity refusal (bin/baseline exit 40) is reported by BOTH triggers in BOTH modes: a release
# tag that moved, or a release off the default branch, is never `offline` and never silence.
_adb_cu_integrity_msg() {
  printf '%s' "install-source NOT moved: the newest release failed an integrity check (its tag does not match origin's, or its commit is not on the default branch) — run 'baseline update' to see which."
}

# Emit the one outcome record. A literal TAB separates the fields, and the message is single-line
# by construction (every caller above passes one); newlines are stripped anyway so a message that
# ever grew one cannot break the record into two.
_adb_cu_emit() {
  # Strip with parameter expansion rather than `| tr`: a subshell + pipe + exec on every outcome,
  # including the empty-message ones that are the common case, bought nothing.
  local _m="${2//$'\n'/}"
  _adb_cu_emit_msg="${_m//$'\r'/}"
  printf '%s%s%s\n' "$1" "$TAB" "$_adb_cu_emit_msg"
}

# --- dispatch -----------------------------------------------------------------------------------
main() {
  [ "$#" -ge 1 ] || { usage >&2; exit 2; }
  local sub="$1"; shift
  case "$sub" in
    -h|--help|help) usage; exit 0 ;;
    mode)         cmd_mode "$@" ;;
    same-clone)   cmd_same_clone "$@" ;;
    stamp-fresh)  cmd_stamp_fresh "$@" ;;
    check)        cmd_check "$@" ;;
    *) printf 'currency-lib: unknown subcommand: %s\n' "$sub" >&2; usage >&2; exit 2 ;;
  esac
}

main "$@"
