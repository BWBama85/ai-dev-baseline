#!/usr/bin/env bash
# ai-dev-baseline — global installer.
#
# Symlinks this repo's agent payloads into each selected agent's user-level config
# so your baseline practices, skills, and gates apply in EVERY project. Symlinks
# mean whatever this clone has checked out — the newest stable release, kept there by
# `baseline update` (#534) — is what every project runs. Existing files are
# backed up first; re-running is idempotent; `uninstall.sh` reverses it.
#
# There is a SECOND install model, and this script is the entry point for both. `--pinned`
# vendors ONE released version into ONE project tree instead of symlinking this clone into
# ~/.<agent>; see docs/installation.md and scripts/lib/pinned-install.sh (#285). Everything
# below the `--pinned` dispatch is the global model, unchanged.
#
# Usage:
#   ./install.sh                       # installs the 'claude' agent + wires gates
#   ./install.sh --agent claude --agent codex
#   ./install.sh --agent claude --no-hooks
#   ./install.sh --agent claude --skip-hook precommit-gate.sh
#   ./install.sh --agent claude --no-permissions
#   --optout-if-recorded  honour recorded opt-outs — --no-permissions, and every hook
#                         entry removed by hand — read under the settings lock; used by bin/baseline
#   ./install.sh --pinned --project DIR --version X.Y.Z [--agent claude|codex]...
#   ./install.sh --pinned --project DIR --artifact FILE --sums FILE
#
# Options:
#   --agent <claude|codex|gemini>   repeatable; default: claude
#   --no-hooks                      don't wire the global Stop-hook gates
#   --skip-hook <name>              repeatable; wire every shipped hook except <name> (exact script
#                                   name, e.g. precommit-gate.sh) and remove its entry if wired.
#                                   --no-hooks wins over it.
#   --no-sandbox                   accepted and does nothing: no sandbox settings are shipped (D163)
#   --no-permissions               don't add the command allowlist to permissions.allow (#288)
#   --pinned                        release-pinned per-project install; every remaining argument
#                                   is passed to scripts/lib/pinned-install.sh install
#   -h, --help

set -uo pipefail

_adb_boot_src="${BASH_SOURCE[0]}"; _adb_boot_rel="."
# ADB-BOOTSTRAP-BEGIN (#343) — BYTE-IDENTICAL IN EVERY ENTRY POINT; pinned by scripts/check-bootstrap.sh,
# which carries why each line is shaped this way. Lossless because `$(…)` strips every trailing newline:
# `${src%/*}` cannot strip, and the `X` sentinel bounds what the `pwd` capture can. Logical `pwd` (not
# `-P`) preserves how install.sh records its symlink targets. bash 3.2-safe: this runs before the gate.
_adb_boot_dir="${_adb_boot_src%/*}"
if [ "$_adb_boot_dir" = "$_adb_boot_src" ]; then _adb_boot_dir="."; elif [ -z "$_adb_boot_dir" ]; then _adb_boot_dir="/"; fi
_adb_boot_abs="$(cd -- "$_adb_boot_dir/$_adb_boot_rel" && pwd && printf 'X')"
_adb_boot_abs="${_adb_boot_abs%X}"; _adb_boot_abs="${_adb_boot_abs%$'\n'}"
[ -n "$_adb_boot_abs" ] || { printf '%s: FATAL - cannot resolve this clone location.\n' "${0##*/}" >&2; exit 1; }
# ADB-BOOTSTRAP-END
REPO="$_adb_boot_abs"

# CRLF BOOTSTRAP CHECK — before the source, because the source is what it protects (#2).
#
# The full scanner lives in common.sh (adb_crlf_scan) and runs below. It cannot cover THIS step:
# a CRLF-corrupted `common.sh` breaks the `.` on the next line, so the diagnostic would arrive as
# a pile of `$'\r': command not found` from inside a library the user has never heard of. Review
# reproduced exactly that — a checkout with only `common.sh` converted returned shell noise, and a
# direct scan afterwards reported clean because the shebang-only filter skipped the file.
#
# Deliberately NOT `adb_link`-style shared code: it must run before any shared code exists. Nine
# lines with a stated reason, checking one file, is the smallest thing that can close a bootstrap
# gap — and the full scanner still checks this file among all the others a moment later.
if [ -r "$REPO/scripts/lib/common.sh" ] && LC_ALL=C grep -q "$(printf '\r')\$" "$REPO/scripts/lib/common.sh" 2>/dev/null; then
  echo "install.sh: FATAL — scripts/lib/common.sh has CRLF line endings, so nothing here can load." >&2
  echo "  Under WSL this surfaces as: bash: \$'\\r': command not found" >&2
  echo "  Re-clone INSIDE the WSL filesystem (not under /mnt/c):" >&2
  echo "      git clone <url> ~/Code/ai-dev-baseline" >&2
  exit 1
fi

# Shared shell primitives (adb_info / adb_link / …) — the ONE home, sourced not copied.
# shellcheck source=/dev/null
. "$REPO/scripts/lib/common.sh"
# bash 5.3 runtime floor (#256/#261) — SOURCED, not copied.
#
# Both issues assert the installer "cannot source common.sh — it is what installs it", and ask for
# a standalone copy of the gate as a documented exception to `source, never copy`. That premise
# does not hold: install.sh runs FROM the clone it installs, and it already sourced common.sh on
# the line above. The exception would therefore buy nothing and cost a second implementation of
# candidate resolution, version comparison and per-platform diagnostics, drifting from the first.
# What actually makes this reachable is the bootstrap carve-out on common.sh itself (D30) — that
# file stays parseable below the floor, permanently. See D31.
adb_require_bash "$@"
# The command allowlist (#288): adb_permissions_apply, called from _install_claude_locked.
# shellcheck source=/dev/null
. "$REPO/scripts/lib/permissions-lib.sh"

# WSL checkout preflight (#2). Runs here, in the installer, and NOT in every entry point: it is a
# property of this CLONE, checked once when the clone is first put to work, rather than a scan
# every gate invocation pays for. The install is also where a bad clone is cheapest to fix — the
# alternative is 59 scripts each dying at their shebang later.
#
# WHAT THIS CANNOT DO, stated because a preflight that overstates itself is worse than none: a
# FULLY CRLF-corrupted checkout cannot run this check at all. `./install.sh` dies on the `bash\r`
# shebang before line 1 executes. The guarantee for a fresh clone is .gitattributes, which pins
# these files to LF so a Windows-side clone cannot introduce CRLF in the first place; this
# preflight catches the already-cloned and partially-corrupted cases, and docs/installation.md
# names the `bash: $'\r'` symptom so the unrunnable case is still diagnosable by a human.
if ! _crlf="$(adb_crlf_scan "$REPO")"; then
  adb_info "install.sh: FATAL — CRLF line endings in this clone's shell files:"
  printf '%s\n' "$_crlf" | sed 's/^/  /' >&2
  adb_crlf_remedy
  exit 1
fi
adb_drvfs_warn "$REPO"

# THE PINNED MODEL DISPATCHES HERE, before the global argument loop, and `exec`s rather than
# returning: the two models share no state and no destination, so a run is one or the other. It
# sits after the CRLF bootstrap, the library source and the bash-floor gate above because it
# needs all three — and the pinned installer NEVER vendors this clone. It fetches and checksums a
# published release artifact even when invoked from a checkout, so what lands in a project is a
# named version rather than whatever this tree happens to say.
for _adb_arg in "$@"; do
  if [ "$_adb_arg" = "--pinned" ]; then
    _adb_pinned_args=()
    for _adb_a in "$@"; do
      [ "$_adb_a" = "--pinned" ] && continue
      _adb_pinned_args+=("$_adb_a")
    done
    exec bash "$REPO/scripts/lib/pinned-install.sh" install "${_adb_pinned_args[@]}"
  fi
done

BACKUP_DIR="$HOME/.claude/backups/ai-dev-baseline-$(date +%Y%m%d-%H%M%S)"
WIRE_HOOKS=1
WIRE_SETTINGS=1
WIRE_PERMISSIONS=1
# Set by `--optout-if-recorded`: honour a recorded `skipped-optout` and every per-hook opt-out,
# decided under the settings lock rather than by the caller before this process takes it.
OPTOUT_IF_RECORDED=0
# `--skip-hook` names, one per line, each validated against adb_claude_hook_scripts before anything
# is linked or written.
SKIP_HOOKS=""
SKIP_EXPLICIT=0   # 1 once `--skip-hook` is given: that choice must be recorded or the install fails
AGENTS=()

while [ $# -gt 0 ]; do
  case "$1" in
    --agent) AGENTS+=("$2"); shift 2 ;;
    --no-hooks) WIRE_HOOKS=0; shift ;;
    --skip-hook)
      # String equality per shipped name, never `grep -xF "$2"`: grep reads a newline inside the
      # pattern as two patterns, so `$'nope\nprecommit-gate.sh'` would be accepted.
      _adb_known=0
      if [ $# -ge 2 ]; then
        while IFS= read -r _adb_h; do [ "$_adb_h" = "$2" ] && _adb_known=1; done <<EOF
$(adb_claude_hook_scripts)
EOF
      fi
      if [ "$_adb_known" -eq 0 ]; then
        echo "--skip-hook needs one of: $(adb_claude_hook_scripts | tr '\n' ' ')(got: ${2-nothing})" >&2
        exit 2
      fi
      SKIP_HOOKS="$SKIP_HOOKS$2"$'\n'; SKIP_EXPLICIT=1; shift 2 ;;
    --no-sandbox) WIRE_SETTINGS=0; shift ;;
    --no-permissions) WIRE_PERMISSIONS=0; shift ;;
    --optout-if-recorded) OPTOUT_IF_RECORDED=1; shift ;;
    -h|--help) grep -E '^#( |$)' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done
[ "${#AGENTS[@]}" -eq 0 ] && AGENTS=(claude)

# THE SECOND SETTINGS SURFACE (#248, D95-D98): the non-hook fragment. Deliberately a separate
# function from wire_hooks and not a generalization of it — the two own different THINGS. Hooks
# own whole groups under `.hooks`, keyed by our command path; this owns individual LEAF PATHS
# anywhere else in the file, so an adopter's `sandbox.filesystem.allowWrite` survives beside our
# `sandbox.enabled`. All the ownership arithmetic lives in adb_claude_settings_merge; this
# function is the I/O, the version probe and the reporting.
#
# Returns 0 installed OR deliberately skipped (each writes a receipt saying WHICH), 1 broken,
# 3 skipped for want of jq — the same three-status contract wire_hooks uses, and for the same
# reason: an unconditional success line was the recorded defect (#242).
wire_settings() {
  local settings="$HOME/.claude/settings.json"
  local receipt payload floor version tmp result _keep_disp
  payload="$(adb_claude_settings_payload "$REPO")"
  receipt="$(adb_claude_settings_receipt "$HOME")"
  floor="$(adb_claude_settings_floor)"

  # THE LOCK IS THE CALLER'S (see adb_settings_lock_path and install_claude). It has to span
  # EVERY writer of this one file, not just this function: `wire_hooks` writes the same
  # settings.json, so a lock around the sandbox half alone let a delayed hook rename overwrite a
  # locked peer's keys — and the next merge then read that absence as operator divergence,
  # recorded `skipped-blocked`, and both installs exited successfully with the protections gone.
  # ONE READ OF THE PAYLOAD PER RUN. The merge, the digest and the receipt rows each opened the file, and
  # `bin/baseline` pulls under the clone's update lock, not this one — so a pull landing between them
  # wrote settings from one payload and recorded ownership and a digest from another. An empty or missing
  # payload is passed through as it is, so the refusal below still names the real path. (PR review)
  local snap="" rc=0
  if [ -s "$payload" ]; then
    snap="$(mktemp "${TMPDIR:-/tmp}/adb-fragment.XXXXXX" 2>/dev/null)" && cat "$payload" > "$snap" 2>/dev/null \
      || { rm -f "$snap"; adb_info "  WARN   could not copy $payload — sandbox settings NOT written"; return 1; }
  fi
  # ...AND THE GENERATION THE FLOOR CAME FROM. The floor is in the code this process sourced, and a pull
  # can raise it between that sourcing and this copy — the newly pulled payload would then be applied
  # against the old floor, writing keys the running CLI does not honour, and the updater's own installer
  # carries those rows forward rather than undoing them. The clone is the authority for both. (PR review)
  local _cfloor
  _cfloor="$(sed -n "s/^adb_claude_settings_floor() { printf '\([0-9.]*\)'; }.*/\1/p" "$REPO/scripts/lib/common.sh" 2>/dev/null | head -1)"
  if [ -z "$_cfloor" ] || [ "$_cfloor" != "$floor" ]; then
    [ -z "$snap" ] || rm -f "$snap"
    adb_info "  WARN   $REPO moved under this run — its sandbox floor reads '${_cfloor:-unreadable}' while this"
    adb_info "         run holds '$floor', so the payload and the floor are different generations."
    adb_info "         Sandbox settings NOT written; re-run ./install.sh."
    return 1   # payload-generation-moved
  fi
  _adb_wire_settings_locked "$settings" "$receipt" "${snap:-$payload}" "$floor" || rc=$?   # payload-snapshot
  [ -z "$snap" ] || rm -f "$snap"
  return "$rc"
}

_adb_wire_settings_locked() {
  local settings="$1" receipt="$2" payload="$3" floor="$4"
  local version tmp result

  # NOTHING SHIPPED, SO THE ONLY WORK IS TAKING BACK WHAT AN EARLIER INSTALL WROTE (D163). No record
  # means there is nothing to take back, and nothing is written. Otherwise every disposition is
  # withdrawn alike: neither a recorded --no-sandbox nor the CLI's version decides whether keys that
  # are no longer shipped may stay.
  local withdraw=0
  if adb_claude_settings_ships_nothing "$payload"; then
    case "$(adb_settings_doc_state "$receipt")" in
      empty|absent) return 0 ;;   # nothing-shipped-nothing-recorded
    esac
    withdraw=1; version="-"
  fi

  # THE OPT-OUT IS RECORDED BEFORE THE jq GUARD, deliberately. Its receipt is plain text and needs
  # no jq, and a missing jq is a SUPPORTED degraded environment — so returning early here would
  # leave `--no-sandbox` unrecorded, and the first `baseline update` after jq arrived would read
  # disposition `none` and apply the fragment over a choice the operator made by contract.
  # `precondition-ordering`: the step that can satisfy the guard runs first. (PR review)
  #
  # It also carries the previous run's `leaf` rows forward. Dropping them would orphan any key an
  # earlier install wrote: uninstall could no longer prove which keys were ours, and D95's
  # retirement prune would have nothing to prune.
  # THE RECORDED OPT-OUT IS RE-READ HERE, UNDER THE LOCK THIS RUN HOLDS. `bin/baseline` chooses the
  # installer's flags before this process acquires it, so a direct `--no-sandbox` landing in between was
  # overwritten by the very self-heal meant to honour it. The updater passes `--optout-if-recorded` and
  # the answer is taken here. A human running ./install.sh without it still re-applies the policy, which
  # is what running the installer by hand means. (PR review)
  # ...AND THE READ'S STATUS DECIDES WITH IT. Substituted bare, an unreadable or unclassifiable
  # receipt made the comparison simply false, so the run carried on and applied the fragment over the
  # very `--no-sandbox` choice this re-read exists to honour. (PR review)
  if [ "$withdraw" -eq 0 ] && [ "${OPTOUT_IF_RECORDED:-0}" -eq 1 ]; then   # withdraw-past-optout-read
    local _odisp _odrc
    _odisp="$(adb_claude_settings_disposition "$receipt" 2>/dev/null)"; _odrc=$?
    case "$_odrc" in
      0) [ "$_odisp" != skipped-optout ] || WIRE_SETTINGS=0 ;;   # optout-revalidated
      *) adb_info "  WARN   the recorded settings disposition could not be read — sandbox settings NOT written."
         adb_info "         A recorded --no-sandbox choice cannot be honoured from a receipt this run cannot classify."
         return 1 ;;   # optout-unreadable
    esac
  fi
  if [ "$withdraw" -eq 0 ] && [ "$WIRE_SETTINGS" -eq 0 ]; then
    # `--no-sandbox` preserves ownership so an earlier install is not orphaned, but only what it
    # can still PROVE — the shared rule, so the opt-out and the version skips cannot disagree.
    local optout_rows ocrc
    optout_rows="$(_adb_carry_rows "$receipt" "$settings" "$payload")"; ocrc=$?
    if [ "$ocrc" -ne 0 ]; then
      adb_info "  WARN   $receipt exists but could not be read, so the opt-out was NOT recorded and"
      adb_info "         the existing ownership record was left exactly as it is. Publishing over it"
      adb_info "         would replace it with an ownership-free one while the keys stay installed."
      return 1
    fi
    if ! { adb_claude_settings_source_row "$REPO"; printf '%s\n' "$optout_rows"; } \
         | adb_claude_settings_receipt_render skipped-optout "-" "$floor" \
             "$(adb_claude_settings_payload_digest "$receipt" 2>/dev/null || printf '%s' '-')" > "$receipt.adb.$$.tmp" \
         || ! adb_publish_json "$receipt.adb.$$.tmp" "$receipt"; then
      rm -f "$receipt.adb.$$.tmp"
      # THE INVALIDATOR'S STATUS IS NOT THIS BRANCH'S. It answers "is a stale claim still standing",
      # and on a FIRST opt-out there is no receipt at all — so it returns 0 and the install used to
      # succeed having recorded nothing. `baseline update` then reads disposition `none`, omits
      # `--no-sandbox`, and applies the policy over an explicit choice the operator made by
      # contract. The opt-out not reaching disk is a failure of this branch whether or not there was
      # anything to invalidate. (PR review)
      # ROWS ARE NOT THE ONLY THING WORTH KEEPING. A rowless `skipped-optout` receipt is the normal
      # shape when `--no-sandbox` was chosen before this installer owned any keys, and it is still
      # the whole evidence of that choice — deleting it because the replacement could not be written
      # makes the next update read `none` and apply the policy over an explicit decision. Keep an
      # existing record that is either still accurate OR already records this same choice.
      # A READ THAT FAILED IS NOT "IT RECORDS SOMETHING ELSE". Substituted bare, an unreadable or
      # unclassifiable receipt made this false and the existing record of an explicit `--no-sandbox`
      # was invalidated below — the next update then reads `none` and applies the policy over it.
      # (PR review)
      _keep_disp="$(adb_claude_settings_disposition "$receipt" 2>/dev/null)" || _keep_disp=""
      # A RECORD THAT IS THERE AND UNCLASSIFIABLE IS KEPT; NOTHING AT THE PATH IS NOT A RECORD. The
      # read's failure alone cannot answer this: a directory occupying the path is a FIRST opt-out
      # that could not be written, and claiming a previous choice still stands there would report a
      # record nobody wrote. Only a present receipt whose read failed is the transient case. (PR review)
      if [ -n "$optout_rows" ] || [ "$_keep_disp" = skipped-optout ] \
         || { [ -z "$_keep_disp" ] && [ "$(adb_settings_doc_state "$receipt")" = present ]; }; then
        adb_info "  WARN   --no-sandbox was honoured for this run but could NOT be recorded, and the"
        adb_info "         previous record still stands for that choice so it was KEPT. Re-run once"
        adb_info "         $receipt is writable."
        return 1   # optout-kept
      fi
      _adb_invalidate_stale_receipt "$receipt" "--no-sandbox was honoured" || true
      adb_info "  WARN   the opt-out was honoured for this run but could NOT be recorded — the next"
      adb_info "         \`baseline update\` will not know about it. Re-run once $receipt is writable."
      return 1
    fi
    adb_info "  sandbox  --no-sandbox: no settings written (recorded, so \`baseline update\` keeps honouring it)"
    return 0
  fi

  if ! command -v jq >/dev/null 2>&1; then
    if [ "$withdraw" -eq 1 ]; then
      adb_info "  WARN   jq not found — cannot withdraw the sandbox settings an earlier install wrote; install jq and re-run"
    else
      adb_info "  WARN   jq not found — cannot write the sandbox settings; install jq and re-run"
    fi
    # PROVENANCE IS STILL REFRESHED, because none of it needs jq — the render, the ownership rows
    # and the digest read are all grep and printf. Returning here without doing it leaves a
    # receipt naming the PREVIOUS clone while the root-doc link now names this one, and an
    # uninstall from here that also lacks jq removes that link before failing: the retry it advises
    # then rejects the receipt as somebody else's and strands the settings for good.
    # AN UNRESOLVED RECEIPT LINK IS NOT AN ABSENT RECEIPT. `-f` is false for a dangling or
    # traversal-denied link, so a takeover skipped the refresh and returned the tolerated 3, and the
    # record still named the previous clone once it was reachable again. (PR review)
    if [ -L "$receipt" ] && [ ! -f "$receipt" ]; then
      adb_info "  WARN   $receipt is a link that does not resolve, so its provenance was NOT refreshed."
      adb_info "         Restore or remove that link, install jq, and re-run."
      return 1   # provenance-receipt-unresolved
    fi
    if [ -f "$receipt" ]; then
      local njrows njrc
      njrows="$(_adb_owned_rows "$receipt")"; njrc=$?
      if [ "$njrc" -ne 0 ]; then
        adb_info "  WARN   $receipt could not be read, so its provenance was NOT refreshed and the"
        adb_info "         record was left as it is. Install jq and re-run once it is readable."
        return 1
      fi
      # ...AND ONLY A RECORD THAT AGREES WITH ITS OWN COUNT. The render below recounts the rows, so a lost
      # one would come back under a consistent header and the damage would be permanent. (PR review)
      local njcnt=0
      # A RECORD THAT COUNTS NOTHING IS LEFT AS IT IS while a withdrawal waits for jq. The render below
      # would give it a count and no digest, which a later run reads as damage and refuses to withdraw.
      if [ "$withdraw" -eq 1 ]; then
        adb_claude_settings_leaf_count "$receipt" >/dev/null 2>&1 || return 3   # withdraw-legacy-waits
      fi
      adb_claude_settings_count_agrees "$receipt" || njcnt=$?
      if [ "$njcnt" -ne 0 ]; then
        adb_info "  WARN   $receipt does not agree with its own leaf count, so its provenance was NOT"
        adb_info "         refreshed and the record was left as it is. Install jq and re-run."
        return 1   # provenance-count-disagrees
      fi
      # `none` IS A SENTINEL, NOT A DISPOSITION. It means "nobody has written a receipt", and the
      # reader refuses it in a receipt that exists — so persisting it here produces a record that
      # cannot be classified by anything afterwards: `adb_settings_pending` cannot read it and the
      # merge answers 21, so the policy can never be installed until somebody deletes the file by
      # hand. An empty receipt is exactly the input that yields it. (PR review)
      local njdisp
      njdisp="$(adb_claude_settings_disposition "$receipt" 2>/dev/null || true)"
      if [ -z "$njdisp" ] || [ "$njdisp" = none ]; then
        adb_info "  WARN   $receipt carries no usable disposition, so its provenance was NOT"
        adb_info "         refreshed — writing one here would leave a record nothing can classify."
        return 1
      fi
      if { adb_claude_settings_source_row "$REPO"; printf '%s\n' "$njrows"; } \
         | adb_claude_settings_receipt_render \
             "$njdisp" \
             "-" "$floor" \
             "$(adb_claude_settings_payload_digest "$receipt" 2>/dev/null || printf '%s' '-')" \
             > "$receipt.adb.$$.tmp" && adb_publish_json "$receipt.adb.$$.tmp" "$receipt"; then :; else
        rm -f "$receipt.adb.$$.tmp"
        adb_info "  WARN   ...and the receipt still names another clone; uninstall from that clone instead."
        adb_info "         Uninstalling from HERE would remove the root-doc link and stop, and the retry"
        adb_info "         it advises would then refuse these settings as that clone's — install jq first."
        # NOT THE TOLERATED SKIP. 3 says "no jq, nothing was written, come back later", which is true
        # of the settings and false of the ownership proof: this run has taken the install over and
        # the receipt still names the previous clone, so the pairing a later uninstall depends on is
        # BROKEN rather than merely deferred. (PR review)
        return 1   # provenance-broken
      fi
    fi
    return 3
  fi
  [ -s "$payload" ] || {
    adb_info "  WARN   could not read $payload — sandbox settings NOT written"; return 1; }

  # A PAYLOAD THAT SHIPS NO KEY IS NOT A POLICY unless it is the empty object. The merge reads one as
  # "everything recorded was retired" and would remove it all, so a damaged clone stops here.
  if [ "$withdraw" -eq 0 ] && [ -z "$(adb_claude_settings_leaves "$payload")" ]; then
    adb_info "  WARN   $payload ships no key and is not the empty object, so it is damaged — nothing was written or removed."
    return 1   # leafless-payload
  fi

  # THE VERSION PROBE (D98). Three outcomes, three receipts — never one silent absence. Below the
  # floor, or unreadable, we write NOTHING: a key the running CLI ignores reports protection it
  # never applied, which is the failure decision 3 already ruled out.
  # THE RECORD'S STATUS IS THE BRANCH'S. `_adb_record_skip` returns non-zero only when it could
  # neither publish the replacement receipt nor remove the stale one — so the prior `installed`
  # rows survive, still able to authorise a removal, and a self-heal that reported success would
  # never revisit it. The skip itself still stands and is still explained; what changes is that
  # the caller learns the record did not. (PR review)
  local skiprc
  # A WITHDRAWAL NEEDS NO CLI: it removes keys and asks nothing of the binary that would read them.
  if [ "$withdraw" -eq 1 ]; then :   # withdraw-past-probe
  elif ! version="$(adb_claude_cli_version)"; then
    skiprc=0; _adb_record_skip skipped-unprobeable "-" "$floor" "$receipt" || skiprc=$?
    adb_info "  sandbox  SKIPPED — no \`claude\` binary could be version-probed, so nothing was written."
    adb_info "           The sandbox keys need v$floor+; an unread version is not evidence they would be honoured."
    if [ "${_ADB_SKIP_DROPPED:-0}" -eq 1 ]; then
      adb_info "           The keys already in settings.json are no longer recorded as ours, so a re-run will"
      adb_info "           refuse them: remove them by hand, then put \`claude\` on PATH and re-run."   # unprobeable-dropped
    else
      adb_info "           Put \`claude\` on PATH and re-run ./install.sh to apply them."
    fi
    return "$skiprc"   # version-skip-return
  elif ! adb_version_ge "$version" "$floor"; then
    skiprc=0; _adb_record_skip skipped-below-floor "$version" "$floor" "$receipt" || skiprc=$?
    adb_info "  sandbox  SKIPPED — claude v$version is below the v$floor floor for \`sandbox.credentials\`."
    adb_info "           NOT applied: sandbox isolation, the ~/.aws and ~/.ssh read denials, the"
    if [ "${_ADB_SKIP_DROPPED:-0}" -eq 1 ]; then
      adb_info "           GITHUB_TOKEN scrub, and the network allowlist. The keys already in settings.json are"
      adb_info "           no longer recorded as ours, so upgrading will NOT re-apply them: remove them by hand,"
      adb_info "           then upgrade the CLI and re-run ./install.sh."   # below-floor-dropped
    else
      adb_info "           GITHUB_TOKEN scrub, and the network allowlist. Upgrade the CLI; the next"
      adb_info "           \`baseline update\` applies them by itself (a skip is never read as a choice)."
    fi
    return "$skiprc"
  fi

  # AN EMPTY OR ABSENT settings.json IS SUBSTITUTED, NEVER CREATED IN PLACE. `--slurpfile` refuses
  # an empty file, but `echo '{}' > "$settings"` FOLLOWS a symlink — so a dangling link, or one
  # pointing at an empty file, had its target created or overwritten before the publish replaced
  # the link itself. That is a write outside ~/.claude, from a path whose whole design is
  # rename-only. The merge reads a synthetic `{}` instead and the destination is touched once, by
  # the publish.
  local cur_input="$settings"
  local synth="" _docst
  # SUBSTITUTED ONLY WHEN THE DOCUMENT IS PROVABLY ABSENT, EMPTY OR A DANGLING LINK. `[ ! -s ]` was
  # also true for a symlink whose non-empty target could not be statted, so the merge read `{}`, the
  # backup below was skipped (`-e` is false too), and the publish replaced the link with a new
  # regular file — hiding every unrelated setting in the original target and losing its topology.
  # A document this run cannot see is refused, not assumed empty. (PR review)
  _docst="$(adb_settings_doc_state "$settings")"
  # A DANGLING LINK REFUSES HERE TOO, as it now does on the carry, currency and remove paths. Sent
  # through the synthetic `{}` below, an established install read every recorded leaf as missing,
  # published a rowless `skipped-blocked` over the record and left the link — so when its target came
  # back the installed keys were live with nothing recording them. (PR review)
  case "$_docst" in
    inaccessible|dangling)
      adb_info "  WARN   ~/.claude/settings.json does not resolve to a readable file — sandbox settings NOT written."
      adb_info "         Merging against an empty document would replace it with a file hiding what is in it,"
      adb_info "         and a link whose target returns brings back keys nothing records."
      return 1 ;;   # settings-inaccessible-install
  esac
  if [ "$_docst" != present ]; then
    synth="$(mktemp)" || { adb_info "  WARN   could not stage the settings input — sandbox settings NOT written"; return 1; }
    printf '{}\n' > "$synth"
    cur_input="$synth"
  fi
  # ONE BACKUP PER RUN, AND ITS STATUS IS CHECKED. wire_hooks already copied the PRISTINE file;
  # copying again here would overwrite it with the hook-wired intermediate and lose the operator's
  # original. The success line below says "backed up", and an unwritable backup destination would
  # otherwise let this mutate the operator's settings while that promise was false. (PR review)
  if [ -e "$settings" ] && [ ! -e "$BACKUP_DIR$settings" ]; then
    if ! mkdir -p "$BACKUP_DIR$(dirname "$settings")" || ! cp "$settings" "$BACKUP_DIR$settings"; then
      rm -f "$synth"
      adb_info "  WARN   could not back up $settings under $BACKUP_DIR — sandbox settings NOT written"
      return 1
    fi
  fi

  # THE MERGE'S CLASSIFICATION SURVIVES. It returns 20 for a receipt it could not READ and 21 for
  # one whose `disposition` line is damaged, precisely so a caller can name the record rather than
  # the settings file. Collapsing all three into "settings.json is invalid, restore from backup"
  # sent the operator to repair a file that is already valid, and no amount of restoring it fixes
  # a receipt they were never told about — so both a manual install and a self-heal stayed stuck.
  # The uninstall path already branches these; this is the same three answers. (PR review)
  local _mrc
  result="$(adb_claude_settings_merge "$cur_input" "$payload" "$receipt")"; _mrc=$?
  if [ "$_mrc" -eq 20 ]; then
    rm -f "$synth"
    # THE REFUSAL HAS ALREADY HAPPENED; this only chooses the right remedy. The disposition reader
    # answers 20 for anything at the receipt path that is not a readable regular file, and "fix its
    # permissions" is false for most of those — no chmod turns a directory into a receipt. Worded by
    # the path's shape, not a second gate on it. (PR review)
    if [ -e "$receipt" ] && [ ! -f "$receipt" ]; then
      adb_info "  WARN   $receipt is not a regular file — sandbox settings NOT written. Remove that"
      adb_info "         path and re-run; no receipt can be published there, so no key would be removable."
    elif [ -L "$receipt" ] && [ ! -e "$receipt" ]; then
      adb_info "  WARN   $receipt is a link that cannot be resolved — sandbox settings NOT written. It may"
      adb_info "         point at the only record of which keys are ours; restore its target and re-run."
    else
      adb_info "  WARN   $receipt exists but could not be READ — sandbox settings NOT written. It is the"
      adb_info "         only thing that can prove which keys are ours; fix its permissions and re-run."
    fi
    return 1   # merge-unreadable-receipt
  elif [ "$_mrc" -eq 21 ]; then
    rm -f "$synth"
    adb_info "  WARN   $receipt is readable but its \`disposition\` line is missing or unrecognised, so"
    adb_info "         it cannot be classified — sandbox settings NOT written. No permission change will"
    adb_info "         help; repair that line and re-run."
    return 1   # merge-damaged-receipt
  elif [ "$_mrc" -eq 23 ] || [ "$_mrc" -eq 25 ]; then
    # THE RECORD, NOT THE DOCUMENT. Under the catch-all below these told the operator settings.json was
    # invalid and to restore its backup — a remedy that changes nothing, since the unchanged record
    # refuses every later install too. (PR review)
    rm -f "$synth"
    adb_info "  WARN   $receipt cannot show it records every key it owns (a row is missing, or the check"
    adb_info "         of the record could not be performed) — sandbox settings NOT written. settings.json is"
    adb_info "         not the problem; repair or remove that record and re-run."
    return 1   # merge-incomplete-receipt
  elif [ "$_mrc" -ne 0 ]; then
    rm -f "$synth"
    adb_info "  WARN   ~/.claude/settings.json could not be read as a single JSON value — sandbox"
    adb_info "         settings NOT written (it must hold exactly one object; restore from the backup)"
    return 1
  fi
  # REMEMBER THAT THE INPUT WAS SYNTHETIC. The file is removed here, but the refusal branch below
  # has to know what the merge actually READ: with an absent or empty settings.json the merge saw a
  # synthetic `{}`, and comparing its output against the real path — which slurps to `null` — made
  # every such refusal look like a change. It then published `{}`, recreating a file the operator
  # had deleted and replacing an empty or dangling symlink with a regular file. (PR review)
  local used_synth=0
  [ -n "$synth" ] && used_synth=1
  rm -f "$synth"; synth=""
  # THE RECEIPT IS RENDERED BEFORE THE SETTINGS ARE PUBLISHED, and the old one is kept until both
  # are durable. Ownership is the load-bearing half: settings without a receipt are keys nobody
  # can prove are ours, and the NEXT install reads them as the operator's — writes an empty
  # ownership record — after which uninstall can never remove them. So a receipt this run cannot
  # render is a refusal, not a warning, and nothing is written at all. (PR review)
  # NO RECEIPT-PATH GUARD HERE, deliberately. There was one — `-e` and not `-f` refused a
  # non-regular receipt before anything was written — and it could no longer be reached: the merge
  # above reads the disposition first, and that reader now answers 20 for anything at the path that
  # is not a readable regular file, including the inaccessible symlink this guard missed. Two
  # mechanisms for one defect make each undetectable to a mutation row. (PR review)
  # ALL-OR-NOTHING: a refusal writes NO KEY. Either the whole fragment applies or the operator is
  # told exactly what is in the way, because a partial policy reports protection it does not have.
  local verdict blockers
  if ! verdict="$(_adb_result_field "$result" -r '.verdict')"; then
    adb_info "  WARN   could not read the merge verdict — sandbox settings NOT written"
    return 1
  fi
  # ...AND IT MUST BE ONE WE KNOW. An unrecognised verdict is not a reason to take the write path:
  # that is the branch that publishes keys, and it must be chosen deliberately.
  case "$verdict" in
    write|refuse|remove) ;;
    *) adb_info "  WARN   the merge returned an unrecognised verdict — sandbox settings NOT written"
       return 1 ;;
  esac
  if [ "$verdict" = refuse ]; then
    local diverged_n
    if ! blockers="$(_adb_result_field "$result" -r '[(.blocked + .diverged)[] | join(".")] | join(", ")')" \
       || ! diverged_n="$(_adb_result_field "$result" -r '.diverged | length')"; then
      adb_info "  WARN   could not read what blocked the merge — sandbox settings NOT written"
      return 1
    fi
    case "$diverged_n" in ''|*[!0-9]*) diverged_n=0 ;; esac
    if [ "$diverged_n" -gt 0 ]; then
      adb_info "  sandbox  NOT written — these keys are no longer as this install left them: $blockers"
      adb_info "           Editing or deleting one is the documented opt-out, so nothing was rewritten."
      adb_info "           To take the policy back, remove the \`sandbox\` keys and re-run ./install.sh."
    else
      adb_info "  sandbox  NOT written — you already have: $blockers"
      adb_info "           The policy applies whole or not at all, so none of it was written."
      adb_info "           Remove or rename those keys and re-run ./install.sh to take it."
      # A SATISFIABLE KEY HAS A SECOND WAY OUT (#462, D129): keep it and add what we ship to it. A
      # hint, not a decision, so a read that fails only loses the line.
      local _sat_hint
      _sat_hint="$(printf '%s' "$result" | jq -r --argjson sat "$(adb_claude_settings_satisfiable | jq -cs .)" --slurpfile f "$payload" "$(adb_claude_settings_jq_defs)"'
          [ .blocked[] | . as $p | select(member($sat; $p))
            | "\(join(".")) needs \($f[0] | getpath($p) | map("\"" + tostring + "\"") | join(" and "))" ] | join("; ")' 2>/dev/null)" || _sat_hint=""
      [ -n "$_sat_hint" ] && adb_info "           Or keep yours and add what the policy ships — $_sat_hint. An array holding all of it is yours, and is not in the way."
    fi
    # AND WHAT THE REFUSAL IS ABOUT TO STOP OWNING. A leaf we no longer ship that the operator has
    # edited lands in `.kept` — the refusal then writes a `skipped-blocked` receipt carrying NO
    # rows, so after this run nothing anywhere can identify that key: not a later update, not
    # uninstall. The write path and the uninstall path both name this bucket; the refusal was the
    # one place that returned without it. (PR review)
    # AND ITS STATUS DECIDES WHETHER THE REFUSAL MAY PROCEED. The receipt written below carries NO
    # rows, so this line is the last moment at which anything names an edited obsolete key. If the
    # read failed the name is gone for good — not from a later update, not from uninstall — so the
    # refusal stops here with the existing record untouched rather than replacing it with one that
    # remembers nothing. (PR review)
    if ! _adb_report_settings "$result" kept "kept (no longer shipped, and you edited it since we wrote it)"; then
      adb_info "           The refusal was NOT recorded: that list is the only thing that could name"
      adb_info "           the key, and the existing record was left exactly as it is. Re-run."
      return 1   # refusal-kept-unreadable
    fi
    # ITS OWN RECEIPT, not `_adb_record_skip`'s. Two things differ from a version skip, and both
    # matter. The DIGEST must be the payload this refusal evaluated — carrying the prior one (or
    # `-` on a first install) leaves `adb_settings_pending` seeing an unknown or mismatched digest
    # forever, so every update re-runs the installer and reports a repair that changed nothing.
    # And NO ROWS are carried: under the all-or-nothing contract a refusal relinquishes the
    # surface, so claiming ownership of keys the operator has taken over is what would let a later
    # uninstall delete a value they re-added by hand. A refusal where NOTHING diverged has taken
    # nothing over, so the merge WITHDRAWS what this install owned instead (`.withdrawn`, #483,
    # D139) and there is no row left to carry.
    # A REFUSAL MAY STILL CARRY A RETIREMENT. Removing a key we no longer ship is cleanup, not
    # part of the all-or-nothing decision — and dropping it here would leave that key installed
    # with no ownership record at all, since a blocked receipt carries no rows.
    local retired withdrawn gone
    if ! retired="$(_adb_result_field "$result" -r '[.pruned[] | join(".")] | join(", ")')" \
       || ! withdrawn="$(_adb_result_field "$result" -r '[.withdrawn[] | join(".")] | join(", ")')"; then
      adb_info "  WARN   could not read what the refusal removes — sandbox settings NOT written"
      return 1   # read before the deferral opens: nothing to resume
    fi
    gone="$retired${retired:+${withdrawn:+, }}$withdrawn"
    # A REFUSAL THAT PRUNES IS TWO DURABLE WRITES, so it is a transaction exactly as the write path
    # is: the settings lose the retired key, then the receipt stops claiming it. A signal in
    # between leaves the old receipt naming a leaf that is no longer there, and if the operator
    # recreates that value before the next successful install, uninstall deletes it as ours. Only
    # the normal write branch deferred; this one did its two writes in the open. (PR review)
    # ASKED BEFORE THE TRANSACTION OPENS. Computed where the receipt is rendered, a failure could only
    # be noticed after the retirement prune had already been published — too late to stop cleanly —
    # and the `-` fallback it used instead loops `baseline update` exactly as the install path's did.
    # (PR review)
    local refused_digest
    if ! refused_digest="$(adb_sha256 "$payload" 2>/dev/null)" || [ -z "$refused_digest" ]; then
      adb_info "  WARN   could not compute the payload digest — the refusal was NOT recorded and nothing"
      adb_info "         was written. A refusal with no digest would re-run the installer on every update."
      return 1   # digest-unavailable-refusal
    fi
    adb_settings_lock_defer_signals   # transaction: retirement prune + refusal receipt
    # PROVE THE RECEIPT CAN BE REPLACED BEFORE ANYTHING IS PRUNED. Retirement rewrites the settings
    # first and publishes the refusal receipt second, so a receipt that can be neither replaced nor
    # removed — an immutable flag, a delete ACL — leaves the OLD record claiming a value the prune
    # has already taken out, and an operator who recreates it has it deleted as ours. The same
    # rename-and-restore proof the uninstall side uses, for the same reason.
    # THE DOCUMENT DECIDES, NOT `$retired`. That name lists retired LEAVES, and the merge also
    # removes containers this install created — so a payload retiring a leaf the operator had
    # already deleted changes the document while `$retired` is empty, and the write was skipped
    # while the blocked receipt went on to discard all container ownership. The empty object was
    # then orphaned for good, and could block a future scalar key at that path. Same question the
    # uninstall side already asks, asked the same way. (PR review)
    # AND THE COMPARISON'S OWN FAILURE IS NOT "IT CHANGED". `jq -e` answers 1 for false and 5 for an
    # error; `|| _blk_changed=1` read both as a difference, so an unanswerable comparison moved the
    # receipt aside and wrote the document on a refusal path that had determined nothing. This is
    # the exact mirror of the no-op comparison in `unwire_settings`, which was fixed while this side
    # was not — the same predicate, the same two codes, the opposite file. (PR review)
    local _blk_changed=0 _blkrc
    if [ "$used_synth" -eq 1 ]; then
      # The pre-image was `{}`, not the file. A refusal that leaves it `{}` has nothing to write,
      # and writing anyway would CREATE the path rather than update it.
      printf '%s' "$result" | jq -e '.settings == {}' >/dev/null 2>&1
    else
      printf '%s' "$result" | jq -e --slurpfile orig "$settings" '.settings == $orig[0]' >/dev/null 2>&1
    fi
    _blkrc=$?
    if [ "$_blkrc" -gt 1 ]; then
      adb_info "  WARN   the refusal could not be compared with ~/.claude/settings.json, so the key(s)"
      adb_info "         ${gone:-<none>} were NOT removed and the ownership record was left as it is."
      adb_settings_lock_resume_signals
      return 1   # blocked-compare-unanswerable
    fi
    [ "$_blkrc" -eq 1 ] && _blk_changed=1
    if [ "$_blk_changed" -eq 1 ] && [ -f "$receipt" ]; then
      local _bprobe="$receipt.adb.$$.probe"
      if ! mv "$receipt" "$_bprobe" 2>/dev/null; then
        adb_info "  WARN   $receipt cannot be replaced, so the key(s) ${gone:-<none>} were NOT removed."
        adb_info "         Pruning them first would leave this record claiming a value that is gone."
        adb_settings_lock_resume_signals
        return 1
      fi
      if ! mv "$_bprobe" "$receipt" 2>/dev/null; then
        adb_info "  ERROR  $receipt was moved aside to test replaceability and could not be put back."
        adb_info "         It is at $_bprobe — restore it by hand; nothing else was changed."
        adb_settings_lock_resume_signals
        return 1
      fi
    fi
    if [ "$_blk_changed" -eq 1 ]; then
      local rtmp2="$settings.adb.$$.ret"
      rm -f "$rtmp2"
      if ( umask 077; : > "$rtmp2" ) && printf '%s' "$result" | jq '.settings' > "$rtmp2" \
         && [ -s "$rtmp2" ] && adb_publish_json "$rtmp2" "$settings"; then
        if [ -n "$retired" ]; then
          adb_info "  sandbox  pruned (no longer shipped): $retired"
        fi
        if [ -n "$withdrawn" ]; then
          adb_info "  sandbox  withdrawn (written by an earlier install; the policy applies whole or not at all): $withdrawn"
        fi
        if [ -z "$gone" ]; then
          adb_info "  sandbox  removed an empty object this install had created (no shipped key was in it)"
        fi
      else
        rm -f "$rtmp2"
        adb_info "  WARN   could not remove the key(s) ${gone:-<none: an empty object we created>} — they remain in $settings."
        adb_info "         The previous ownership record is LEFT IN PLACE so a later run can still"
        adb_info "         remove them; nothing was recorded about this refusal. Re-run ./install.sh."
        # ABORT BEFORE REPLACING THE RECEIPT. A `skipped-blocked` receipt carries no rows, so
        # writing one here would leave the un-pruned retired or withdrawn key with no record able
        # to remove it on any later update or uninstall.
        adb_settings_lock_resume_signals
        return 1   # prune-abort
      fi
    fi
    if adb_claude_settings_source_row "$REPO" \
       | adb_claude_settings_receipt_render skipped-blocked "$version" "$floor" \
             "$refused_digest" > "$receipt.adb.$$.tmp" \
       && adb_publish_json "$receipt.adb.$$.tmp" "$receipt"; then
      adb_settings_lock_resume_signals
      return 0
    fi
    # THE OLD RECORD MUST NOT SURVIVE THE FAILURE. Returning success here left the previous
    # `installed` receipt in place with a digest that still matched, so `adb_settings_pending`
    # would never re-report the refusal — and its ownership rows would let a later uninstall
    # delete a value the operator had since restored by hand.
    rm -f "$receipt.adb.$$.tmp"
    # THE SHARED INVALIDATOR, not a second copy of it. This path had its own `rm`-and-report body
    # saying the same thing in different words, and the duplicate is what made the mutation row
    # covering it undetectable: the structural pin matched either site, so deleting one left the
    # other answering for it. `reuse-missed`. The helper also handles the case this copy got wrong
    # — a FIRST install has no receipt to invalidate, and `rm -f` succeeds on nothing, so the copy
    # reported removing a record that never existed.
    # THE INVALIDATOR'S STATUS IS NOT THIS BRANCH'S — the same rule the opt-out path already
    # follows. It answers "does a stale claim still survive", and on a FIRST refusal there is no
    # receipt to invalidate, so it returns 0 and this branch used to report success having recorded
    # nothing: `adb_settings_pending` then retries the refusal forever and a self-heal calls it a
    # repair. The refusal not reaching disk is a failure of this branch either way. (PR review)
    # THE DOCUMENT MAY ALREADY HAVE CHANGED: a retirement or a withdrawal was published above.
    local _blk_tail=" and nothing was written"
    [ "$_blk_changed" -eq 1 ] && _blk_tail=", and ${gone:-an empty object we created} WAS removed from settings.json"
    _adb_invalidate_stale_receipt "$receipt" "the refusal stands$_blk_tail" || true
    adb_info "  WARN   the refusal was NOT recorded, so \`baseline update\` will keep retrying it and"
    adb_info "         reporting a repair that applied nothing. Re-run once $receipt is writable."
    adb_settings_lock_resume_signals
    return 1   # blocked-not-recorded
  fi

  if [ "$withdraw" -eq 1 ]; then
    _adb_publish_withdrawal "$result" "$settings" "$receipt" "$used_synth"
    return
  fi

  local rtmp="$receipt.adb.$$.tmp"
  # THE ROW INPUTS ARE CAPTURED AND CHECKED FIRST. Inline, a `jq` that failed became an EMPTY
  # argument — `adb_claude_settings_leaf_rows` then emitted fewer rows, or none, and still returned
  # success, so `pipefail` had nothing to catch. For `.wrote` that publishes every sandbox key under
  # a rowless `installed` receipt: uninstall cannot remove them and the next install reads them as
  # the operator's. Validate both as arrays before anything is written. (PR review)
  # `.satisfied` is read the same way (#462, D129): a lost one renders a record missing a path the
  # payload ships, which every later reader refuses as incomplete.
  local wrote_json created_json satisfied_json
  if ! wrote_json="$(printf '%s' "$result" | jq -c '.wrote')" \
     || ! created_json="$(printf '%s' "$result" | jq -c '.created')" \
     || ! satisfied_json="$(printf '%s' "$result" | jq -c '.satisfied')" \
     || ! printf '%s' "$wrote_json" | jq -e 'type == "array"' >/dev/null 2>&1 \
     || ! printf '%s' "$created_json" | jq -e 'type == "array"' >/dev/null 2>&1 \
     || ! printf '%s' "$satisfied_json" | jq -e 'type == "array"' >/dev/null 2>&1; then
    adb_info "  WARN   could not read back what the merge decided — sandbox settings NOT written"
    adb_info "         (an incomplete ownership record is worse than none: the keys could never be removed)"
    return 1
  fi
  # THE DIGEST IS COMPUTED FIRST, and its absence stops the run. The `|| printf '-'` fallback rendered
  # an `installed` receipt recording `payload -`, and `adb_settings_pending` deliberately reads an
  # unknown digest as pending — so while no SHA-256 backend worked, every `baseline update` and every
  # automatic currency visit re-ran the installer and reported a repair of an unchanged install.
  # Nothing has been written yet at this point. (PR review)
  local _paydig
  if ! _paydig="$(adb_sha256 "$payload" 2>/dev/null)" || [ -z "$_paydig" ]; then
    adb_info "  WARN   could not compute the payload digest — sandbox settings NOT written."
    adb_info "         A receipt with no digest reads as pending, so every later update would re-run"
    adb_info "         the installer and report a repair that changed nothing."
    return 1   # digest-unavailable-install
  fi
  if ! { adb_claude_settings_source_row "$REPO"
         adb_claude_settings_leaf_rows "$payload" "$wrote_json" "$created_json" "$satisfied_json"; } \
       | adb_claude_settings_receipt_render installed "$version" "$floor" \
             "$_paydig" > "$rtmp" \
     || [ ! -s "$rtmp" ]; then
    rm -f "$rtmp"
    adb_info "  WARN   could not render the ownership receipt $receipt — sandbox settings NOT written"
    adb_info "         (keys with no receipt could never be removed by uninstall, so none were applied)"
    return 1
  fi

  tmp="$settings.adb.$$.tmp"
  # RESTRICTED BEFORE IT IS POPULATED. The merged settings carry every unrelated key too — an
  # `env` block among them — and copying the destination's mode only at publish time leaves a
  # window in which a predictable, PID-named, umask-readable file holds all of it. On a host where
  # ~/.claude is traversable that window is readable by another user. (PR review)
  rm -f "$tmp"
  ( umask 077; : > "$tmp" ) || { adb_info "  WARN   could not create the settings temp file — NOT written"; return 1; }
  if ! printf '%s' "$result" | jq '.settings' > "$tmp" || [ ! -s "$tmp" ]; then
    rm -f "$tmp" "$rtmp"
    adb_info "  WARN   could not render the merged settings — NOT written (original left intact)"
    return 1
  fi
  # Published through the shared primitive: it refuses a destination that is not a regular file
  # (a directory would swallow the rename and report success) and carries the original's mode
  # across, so a mode-0600 settings.json is not relaxed to the umask default.
  # THE PRE-IMAGE IS KEPT so the settings write can be UNDONE. The receipt is checked and rendered
  # before anything is published, but publishing it can still fail after the settings rename has
  # succeeded — and settings without a receipt are the one unrecoverable state: the next install
  # reads those values as the operator's and records nothing, after which uninstall can never
  # remove them. So the failure path undoes what the success path did, in reverse.
  # THE PRE-IMAGE MAY BE "NOTHING". With the synthetic input above, a first install can run against
  # a destination that does not exist yet — and restoring that state means REMOVING the file, not
  # putting bytes back.
  # THE LINK ITSELF IS PART OF THE PRE-IMAGE. Recording only the dereferenced bytes meant a
  # rollback after a symlink destination had been replaced wrote those bytes back as a REGULAR
  # file and then reported that nothing was applied — the topology an operator deliberately set up
  # was gone, silently, on the path whose whole purpose is to leave no trace.
  local pre="$settings.adb.$$.pre" had_settings=0 was_link="" link_target=""
  rm -f "$pre"
  if [ -L "$settings" ]; then
    was_link=1
    # `&&`, NOT `;`. The trailing `printf x` preserves a target that ends in a newline, but chained
    # with `;` it also made the substitution SUCCEED when `readlink` failed — `was_link=1` with an
    # empty target — so a failed receipt publish skipped the symlink branch below and wrote the
    # dereferenced pre-image back as a REGULAR file while reporting a rollback, destroying the link
    # the operator set up. A link whose target cannot be read is refused here, before anything is
    # published. (PR review)
    if ! link_target="$(readlink -n "$settings" && printf x)" || [ "$link_target" = x ]; then
      rm -f "$tmp" "$rtmp" "$pre"
      adb_info "  WARN   could not read where $settings points — sandbox settings NOT written"
      adb_info "         (a rollback could restore only the bytes behind the link, not the link)"
      return 1   # link-target-unreadable
    fi
    link_target="${link_target%x}"
  fi
  if [ -e "$settings" ]; then
    had_settings=1
    if ! { ( umask 077; : > "$pre" ) && cat "$settings" > "$pre"; }; then
      rm -f "$tmp" "$rtmp" "$pre"
      adb_info "  WARN   could not snapshot $settings before writing — sandbox settings NOT written"
      return 1
    fi
  fi
  # THE TWO PUBLICATIONS ARE ONE TRANSACTION, so a signal may not land between them. The armed
  # handlers release the lock and exit immediately — correct everywhere else, and here it would
  # leave the new sandbox values installed with no ownership record and skip the rollback below,
  # which is a worse outcome than the interruption it exists to handle. Deferred, not ignored: a
  # Ctrl-C is honoured the moment the pair is complete. (PR review)
  # THE LISTS ARE READ BEFORE THE TRANSACTION, not printed after it. `.kept` names a leaf the
  # payload has RETIRED that the operator edited: the receipt about to be published no longer
  # records it, so this line is the only thing that ever identifies it — and a read that fails here
  # refuses with nothing written and the OLD receipt, which still names the key, intact (D100).
  local _b_wrote _b_pruned _b_kept _b_sat
  if ! _b_wrote="$(_adb_result_field "$result" -r '.wrote | map(join(".")) | join(", ")')" \
     || ! _b_pruned="$(_adb_result_field "$result" -r '.pruned | map(join(".")) | join(", ")')" \
     || ! _b_kept="$(_adb_result_field "$result" -r '.kept | map(join(".")) | join(", ")')" \
     || ! _b_sat="$(_adb_result_field "$result" -r '.satisfied | map(join(".")) | join(", ")')"; then
    rm -f "$tmp" "$rtmp" "$pre"
    adb_info "  WARN   could not read back what the merge decided — sandbox settings NOT written."
    adb_info "         The kept list is the only thing that names a retired key you have edited."
    return 1   # buckets-unreadable
  fi
  adb_settings_lock_defer_signals   # transaction: settings + ownership receipt
  if ! adb_publish_json "$tmp" "$settings"; then
    rm -f "$rtmp" "$pre"; adb_info "  WARN   sandbox settings NOT written"
    adb_settings_lock_resume_signals
    return 1
  fi
  if ! adb_publish_json "$rtmp" "$receipt"; then
    # THE ROLLBACK IS INSIDE THE TRANSACTION, so signals stay deferred through it. Resuming at the
    # top of this branch would let a pending Ctrl-C exit before the settings were put back — the
    # exact half-applied state the rollback exists to prevent.
    # A SYMLINK IS RESTORED AS A SYMLINK, not as the bytes it pointed at.
    if [ -n "$was_link" ] && [ -n "$link_target" ]; then
      rm -f "$pre"
      if rm -f "$settings" && ln -s "$link_target" "$settings"; then
        adb_info "  WARN   $receipt could not be published, so the sandbox settings were ROLLED BACK"
        adb_info "         and $settings restored as the symlink it was."
        adb_settings_lock_resume_signals
        return 1
      fi
      adb_info "  ERROR  $receipt could not be published AND $settings could not be restored to the"
      adb_info "         symlink it was. Re-create it by hand; it pointed at: $link_target"
      adb_settings_lock_resume_signals
      return 1
    fi
    # `--allow-empty`: the pre-image is a byte-for-byte copy of the original, and an original that
    # was a zero-byte regular file is a legitimate thing to put back. Without it the publisher's
    # nonempty guard rejected AND deleted the pre-image, so this rollback failed. (PR review)
    if { [ "$had_settings" -eq 1 ] && adb_publish_json "$pre" "$settings" --allow-empty; } \
       || { [ "$had_settings" -eq 0 ] && rm -f "$settings"; }; then
      adb_info "  WARN   $receipt could not be published, so the sandbox settings were ROLLED BACK."
      adb_info "         Nothing was applied and nothing was orphaned — fix that path and re-run ./install.sh."
    else
      rm -f "$pre"
      adb_info "  ERROR  $receipt could not be published AND the settings could not be rolled back."
      adb_info "         The sandbox keys are applied with no ownership record: uninstall cannot"
      adb_info "         remove them. Remove the \`sandbox\` keys from $settings by hand, then re-run."
    fi
    adb_settings_lock_resume_signals
    return 1
  fi
  adb_settings_lock_resume_signals
  rm -f "$pre"

  # THE HEADLINE CANNOT OVERSTATE ANY MORE, and that is the contract doing the work rather than a
  # check: a `write` verdict means every shipped leaf is in effect — written, or already satisfied by
  # a value of the operator's (#462, D129) — because anything else already there would have refused
  # the lot.
  adb_info "  sandbox  least-privilege settings applied to ~/.claude/settings.json (claude v$version, floor v$floor, backed up)"
  # Printed from what was captured before the transaction, not re-read here.
  [ -n "$_b_wrote" ]  && [ "$_b_wrote" != null ]  && adb_info "           wrote: $_b_wrote"
  [ -n "$_b_pruned" ] && [ "$_b_pruned" != null ] && adb_info "           pruned (no longer shipped): $_b_pruned"
  [ -n "$_b_kept" ]   && [ "$_b_kept" != null ]   && adb_info "           kept (no longer shipped, and you edited it since we wrote it): $_b_kept"
  [ -n "$_b_sat" ]    && [ "$_b_sat" != null ]    && adb_info "           already satisfied by your own value (left as it is, and yours — uninstall keeps it): $_b_sat"
  return 0
}

# Publish a withdrawal (D163): the merge has already taken out every recorded leaf that still holds
# its recorded value, and the containers that emptied. What is left is to publish that document, when
# it changed at all, and to delete the record.
#
# SETTINGS FIRST, RECORD SECOND. A run killed between the two leaves the record, so the next run
# finishes: it finds the keys gone and deletes it. The record is never moved aside first — a run
# killed then would leave live keys nothing records.
# Usage: _adb_publish_withdrawal <merge-result> <settings> <receipt> <merged-against-a-synthetic-{}>
_adb_publish_withdrawal() {
  local result="$1" settings="$2" receipt="$3" used_synth="$4"
  local pruned kept note stage changed=0 cmprc
  # The record is about to go, so this is the last thing that can name a key the operator edited.
  if ! pruned="$(_adb_result_field "$result" -r '.pruned | map(join(".")) | join(", ")')" \
     || ! kept="$(_adb_result_field "$result" -r '.kept | map(join(".")) | join(", ")')"; then
    adb_info "  WARN   could not read back what the withdrawal removes — sandbox settings NOT withdrawn."
    return 1   # withdraw-names-unreadable
  fi
  # AN UNCHANGED DOCUMENT IS NOT REWRITTEN: publishing it would create a file that was absent, or
  # replace the operator's symlink with a regular file.
  if [ "$used_synth" -eq 1 ]; then
    printf '%s' "$result" | jq -e '.settings == {}' >/dev/null 2>&1
  else
    printf '%s' "$result" | jq -e --slurpfile orig "$settings" '.settings == $orig[0]' >/dev/null 2>&1
  fi
  cmprc=$?
  case "$cmprc" in
    0) ;;
    1) changed=1 ;;
    *) adb_info "  WARN   the withdrawal could not be compared with ~/.claude/settings.json — sandbox settings NOT withdrawn."
       return 1 ;;   # withdraw-compare-unanswerable
  esac
  adb_settings_lock_defer_signals   # transaction: withdrawn settings + record removal
  if [ "$changed" -eq 1 ]; then
    stage="$(mktemp "$settings.adb.XXXXXX" 2>/dev/null)" || stage=""
    if [ -z "$stage" ] || ! printf '%s' "$result" | jq '.settings' > "$stage" || [ ! -s "$stage" ] \
       || ! adb_publish_json "$stage" "$settings" --strict; then
      [ -z "$stage" ] || rm -f "$stage"
      adb_info "  WARN   could not rewrite ~/.claude/settings.json — sandbox settings NOT withdrawn, and the"
      adb_info "         record of them was kept. Fix that and re-run."
      adb_settings_lock_resume_signals
      return 1   # withdraw-not-published
    fi
    adb_info "  sandbox  no longer shipped — WITHDRAWN from ~/.claude/settings.json: ${pruned:-an empty object an earlier install created}"
  fi
  [ -z "$kept" ] || adb_info "  sandbox  KEPT (no longer shipped, and you edited it since we wrote it; remove it by hand if you want it gone): $kept"
  if ! rm -f "$receipt"; then
    adb_info "  WARN   the ownership record $receipt could not be deleted. Remove it by hand."
    adb_settings_lock_resume_signals
    return 1   # withdraw-record-kept
  fi
  # UNATTENDED RUNS LEAVE A MARKER, because nobody sees the lines above: the session-start update drops
  # this output, and the update that brings this release in is the previous release's own copy. Best
  # effort, and only once the withdrawal is done: a marker that cannot be written costs a message.
  if [ "${OPTOUT_IF_RECORDED:-0}" -eq 1 ] && { [ "$changed" -eq 1 ] || [ -n "$kept" ]; }; then   # withdraw-note
    note="$(adb_claude_settings_withdrawn_note "$HOME")"
    { adb_mark_present "$note" && adb_claude_settings_withdrawn_marker "$note"; } \
      || adb_info "  WARN   could not write $note, so the next session will not be told about this withdrawal."
  fi
  adb_settings_lock_resume_signals
  return 0
}

# The ownership rows a non-writing path may still claim — ONE home, because the opt-out and the
# version skips must answer this identically and a second copy is a second chance to diverge.
#
# The rule is: claim only what can be PROVED still ours. A row is kept while the live settings
# still carry the value recorded for it; a divergence relinquishes the whole surface, exactly as it
# does on the write path, so a value the operator later recreates by hand is never deleted as ours.
# Settings that are absent, empty or unparseable are inability to prove, and drop the rows too.
#
# WITHOUT jq THE ROWS ARE CARRIED UNCHECKED, and that is deliberate rather than an oversight:
# dropping them there would relinquish every previously installed key in a supported degraded
# environment, and — under all-or-nothing — a later install would then find those keys present and
# unowned and refuse, leaving the operator to delete them by hand. The narrow risk of keeping an
# unverified claim is the better trade, and it is said out loud.
# ITS STDOUT IS ITS RETURN VALUE, so every diagnostic here goes to STDERR. Called inside `$( )`,
# an `adb_info` line would be captured into the caller's row variable and then silently dropped by
# the receipt renderer, which passes only `leaf`/`container`/`source` rows — so the operator was
# never told that ownership had been relinquished, or carried unverified, which are exactly the
# safety-relevant states this function exists to decide.
# Usage: _adb_carry_rows <receipt> <settings> <payload>
_adb_carry_rows() {
  local receipt="$1" live="$2" frag="$3" rows probe orc
  # 20 PROPAGATES. "No rows" and "could not read the rows" are the same string and opposite facts,
  # and the callers publish a replacement receipt on the strength of it.
  rows="$(_adb_owned_rows "$receipt")"; orc=$?
  [ "$orc" -eq 0 ] || return "$orc"
  [ -n "$rows" ] || return 0
  if ! command -v jq >/dev/null 2>&1; then
    # ONLY FROM A RECEIPT WHOSE DISPOSITION OWNS ROWS. The disposition needs no jq, and a
    # `skipped-blocked` record's rows carried into the opt-out became an ownership-bearing receipt that a
    # later uninstall trusted. A record that owns nothing carries nothing. (PR review)
    local _ndisp _ndrc=0
    _ndisp="$(adb_claude_settings_disposition "$receipt" 2>/dev/null)" || _ndrc=$?
    [ "$_ndrc" -eq 0 ] || return "$_ndrc"   # carry-nojq-disposition
    case "$_ndisp" in
      installed|skipped-optout|skipped-below-floor|skipped-unprobeable) ;;
      *) return 0 ;;   # carry-nojq-owns-nothing
    esac
    # Unverified, but never short of or beyond its own count: that needs no jq. (PR review)
    local _ncc=0
    adb_claude_settings_count_agrees "$receipt" || _ncc=$?
    if [ "$_ncc" -ne 0 ]; then
      adb_info "  sandbox  ownership NOT carried — $receipt does not agree with its own leaf count, so it" >&2
      adb_info "           is kept exactly as it is and this run writes none." >&2
      return "$_ncc"   # carry-nojq-count
    fi
    adb_info "  sandbox  ownership carried UNVERIFIED (no jq): if you have changed these keys by" >&2
    adb_info "           hand, install jq and re-run so the claim can be rechecked." >&2
    printf '%s\n' "$rows"
    return 0
  fi
  # RELINQUISHED ONLY WHEN THE DOCUMENT IS PROVABLY GONE. An inaccessible target is not gone: giving
  # the rows up there is the stranding the removal path refuses — when access returns the keys are
  # live and nothing records them. Every caller keeps the existing record on a non-zero status.
  # (PR review)
  case "$(adb_settings_doc_state "$live")" in
    absent|empty)
      adb_info "  sandbox  ownership relinquished — the live settings cannot be read, so this run" >&2
      adb_info "           cannot prove those keys are still ours." >&2
      return 0 ;;
    # A LINK THAT DOES NOT RESOLVE IS NOT A DELETED DOCUMENT. Relinquishing there published a rowless
    # record over a live one while the link stayed, and when its target came back the keys were there
    # with nothing recording them. Treated as unreadable, like a target we cannot inspect. (PR review)
    dangling|inaccessible)
      adb_info "  sandbox  ownership neither proved nor given up — ~/.claude/settings.json exists but" >&2
      adb_info "           cannot be inspected, so the existing record is kept and this run writes none." >&2
      return 22 ;;   # carry-settings-inaccessible
  esac
  # PROVED AGAINST THE RECEIPT, NOT AGAINST THE FRAGMENT. Asking the write path meant a clone whose
  # payload is missing or damaged dropped every row even when each live value still equalled the
  # one recorded for it — the keys stayed installed and became unremovable. Removal mode answers
  # the question directly and reads no payload at all: a recorded leaf that still carries its
  # recorded value is `pruned`, one that has changed is `kept`, and one that has gone is neither.
  # So ownership holds exactly while every recorded row comes back as `pruned`.
  # THE MERGE HAS THREE ANSWERS HERE, NOT TWO. 20 and 21 mean the RECEIPT could not be read or
  # could not be classified — the rows are still there and still name our keys — while any other
  # failure means the live settings would not parse, which is an inability to prove ownership and
  # correctly relinquishes. Folding the first two into `probe=""` turned a damaged receipt into a
  # successful relinquishment, so the caller published an ownership-free skip over it while every
  # matching leaf stayed installed. Refuse instead, and let the caller keep the old record.
  local mrc
  probe="$(adb_claude_settings_merge "$live" "$frag" "$receipt" --remove 2>/dev/null)"; mrc=$?
  # EVERY MERGE FAILURE HERE IS OPERATIONAL, so every one of them refuses. Divergence is not
  # signalled by a failure at all — it is the row count further down — so treating a failed merge as
  # "cannot prove, therefore relinquish" published a skip receipt with no ownership rows while the
  # keys stayed installed, and uninstall could then never remove them. A settings file that is
  # ABSENT or EMPTY is a different fact and is handled above: no file means no keys, so there is
  # genuinely nothing left to own. (PR review)
  if [ "$mrc" -ne 0 ]; then
    adb_info "  sandbox  the live settings could not be read, so ownership was neither proved nor" >&2
    adb_info "           given up — the existing record is kept and this run does not write one." >&2
    return "$mrc"
  fi
  # AN INCOMPLETE RECORD IS KEPT, NOT CARRIED. Carrying proves only the SURVIVING rows, and the renderer
  # then writes their count into the new header — so `leaves 4` with a row lost became a consistent-
  # looking `leaves 3`, legitimising the damage, and a later uninstall stranded the omitted key.
  # `--no-sandbox` and the below-floor and unprobeable skips all reach this before any other
  # completeness check. Asked AFTER the no-jq branch, which cannot answer and says so, and after the
  # merge probe, which already refuses a receipt it cannot read or classify. (PR review)
  local _comp=0
  _adb_claude_settings_rows_complete "$receipt" "$frag" || _comp=$?
  if [ "$_comp" -ne 0 ]; then
    if [ "$_comp" -eq 23 ]; then
      adb_info "  sandbox  ownership NOT carried — $receipt does not record every key it owns, so it is" >&2
      adb_info "           kept exactly as it is rather than rewritten with its damage made consistent." >&2
    else
      adb_info "  sandbox  ownership NOT carried — $receipt could not be checked for completeness, so it" >&2
      adb_info "           is kept exactly as it is and this run writes none." >&2
    fi
    return "$_comp"   # carry-rows-incomplete
  fi
  local recorded proved _rrows _rrrc
  # THE READER IS CAPTURED AND CHECKED BEFORE IT IS COUNTED. In a pipeline its status is the
  # `grep`'s, and `|| true` discarded even that — so a reader that failed while validating rows
  # yielded a partial or zero count that the comparison below read as OPERATOR DIVERGENCE. A
  # version-skip or an opt-out then published a rowless receipt while every installed key still
  # matched, and uninstall was left with no ownership evidence to remove them by. Same masking as
  # the heredoc one level down, through a pipe instead. (PR review)
  _rrows="$(adb_claude_settings_receipt_leaves "$receipt")"; _rrrc=$?
  if [ "$_rrrc" -ne 0 ]; then
    adb_info "  sandbox  ownership was neither proved nor given up — the ownership record could not" >&2
    adb_info "           be read back, so it is kept and this run writes none." >&2
    return "$_rrrc"   # carry-rows-reader-status
  fi
  recorded="$(printf '%s' "$_rrows" | grep -c . || true)"
  # A FAILED READ IS NOT A COUNT OF ZERO. Unchecked, a `jq` that died here made `proved` empty, the
  # normalisation below turned that into 0, and every recorded key then read as diverged — so a
  # skip published a ROWLESS receipt while all the installed values still matched, and uninstall
  # lost its only evidence of ownership. Normalising is for a value we actually read. (PR review)
  if ! proved="$(printf '%s' "$probe" | jq -r '.pruned | length' 2>/dev/null)"; then
    adb_info "  sandbox  ownership was neither proved nor given up — the removal probe could not be" >&2
    adb_info "           read back, so the existing record is kept and this run writes none." >&2
    return 20
  fi
  case "$proved" in ''|*[!0-9]*) proved=0 ;; esac
  case "$recorded" in ''|*[!0-9]*) recorded=0 ;; esac
  if [ "$proved" -ne "$recorded" ]; then
    # AN EXTENDED SATISFIABLE LEAF IS HANDED OVER, NOT TAKEN OVER — the merge's rule, on this path
    # too (#462, D129). Only when EVERY unproved row is one: those rows travel as `satisfied`.
    # THREE ANSWERS, NOT TWO: 1 is a real divergence and relinquishes; anything else is a check that
    # was not performed, and keeps the existing record exactly as it is.
    local _xfer _xrc=0 _newrows _nleaf _want
    _xfer="$(_adb_carry_handover "$probe" "$_rrows" "$live" "$frag")" || _xrc=$?
    case "$_xrc" in
      0) ;;
      1)
        adb_info "  sandbox  ownership relinquished — $((recorded - proved)) of $recorded recorded key(s)" >&2
        adb_info "           are no longer as this install left them." >&2
        return 0 ;;
      *)
        adb_info "  sandbox  ownership was neither proved nor given up — whether a changed key is one you" >&2
        adb_info "           extended could not be checked, so the existing record is kept and this run writes none." >&2
        return 25 ;;   # handover-unchecked
    esac
    # THE ROWS ARE REWRITTEN BY PATH IDENTITY, NOT BY TEXT, and the result is checked: the handed-over
    # `leaf` rows go, a `satisfied` row replaces each, and exactly that many leaf rows must be gone.
    if ! _newrows="$(printf '%s\n' "$rows" | jq -R -n -r --argjson x "$_xfer" "$(adb_claude_settings_jq_defs)"'
          ( [inputs] | map(select(. != ""))[]
            | . as $l
            | if startswith("leaf\t")
                 and member($x; (ltrimstr("leaf\t") | split("\t")[0] | try fromjson catch null))
              then empty else $l end ),
          ( $x[] | "satisfied\t" + tojson )' 2>/dev/null)"; then
      adb_info "  sandbox  ownership was neither proved nor given up — the record could not be rewritten," >&2
      adb_info "           so the existing one is kept and this run writes none." >&2
      return 20   # handover-rewrite-failed
    fi
    local _ngc
    _nleaf="$(printf '%s\n' "$_newrows" | grep -c "^leaf$(printf '\t')")"; _ngc=$?
    if [ "$_ngc" -gt 1 ] || [ -z "$_nleaf" ]; then
      adb_info "  sandbox  ownership was neither proved nor given up — the rewritten record could not be" >&2
      adb_info "           counted, so the existing one is kept and this run writes none." >&2
      return 20   # handover-leaves-uncounted
    fi
    local _nx
    if ! _nx="$(printf '%s' "$_xfer" | jq 'length' 2>/dev/null)" || [ -z "$_nx" ]; then
      adb_info "  sandbox  ownership was neither proved nor given up — the hand-over could not be counted," >&2
      adb_info "           so the existing record is kept and this run writes none." >&2
      return 20   # handover-count-unread
    fi
    _want=$(( recorded - _nx ))
    if [ "$_nleaf" != "$_want" ]; then
      adb_info "  sandbox  ownership was neither proved nor given up — the rewritten record would hold" >&2
      adb_info "           $_nleaf leaf row(s), not $_want, so the existing one is kept and this run writes none." >&2
      return 20   # handover-count-mismatch
    fi
    local _xnames
    if ! _xnames="$(printf '%s' "$_xfer" | jq -r 'map(join(".")) | join(", ")' 2>/dev/null)" || [ -z "$_xnames" ]; then
      adb_info "  sandbox  ownership was neither proved nor given up — the key being handed over could not be" >&2
      adb_info "           named, so the existing record is kept and this run writes none." >&2
      return 20   # handover-unnamed
    fi
    rows="$_newrows"
    adb_info "  sandbox  handing over to you, once this run's record is written: $_xnames — it still holds every entry the policy ships." >&2
  fi
  # ...AND EVERY SATISFIED ROW STILL HOLDS (#462, D129): the currency check asks the same question,
  # so a row that no longer holds is never carried — it relinquishes, as a diverged owned leaf does.
  # A fragment that cannot measure it (2) carries the row unchecked: a damaged fragment must not cost
  # ownership.
  local _sh=0
  _adb_claude_settings_satisfied_hold "$receipt" "$live" "$frag" || _sh=$?
  case "$_sh" in
    0) ;;
    2)
      adb_info "  sandbox  your sandbox.excludedCommands is carried UNVERIFIED — the policy fragment could not be" >&2
      adb_info "           read to recheck it; the next run with a readable fragment asks again." >&2
      ;;   # carry-satisfied-unverified
    1)
      adb_info "  sandbox  ownership relinquished — your own sandbox.excludedCommands no longer holds every" >&2
      adb_info "           entry the policy ships, so the record of it is no longer true." >&2
      return 0 ;;   # carry-satisfied-lapsed
    *)
      adb_info "  sandbox  ownership was neither proved nor given up — the satisfied rows could not be" >&2
      adb_info "           read back, so the existing record is kept and this run writes none." >&2
      return "$_sh" ;;
  esac
  printf '%s\n' "$rows"
}

# The recorded leaf paths a carry may HAND OVER rather than relinquish (#462, D129).
# Usage: _adb_carry_handover <probe-json> <receipt-leaf-rows> <settings> <payload>
# Returns: 0 with the paths on stdout as one JSON array — EVERY row the removal probe did not prove is
#          a satisfiable leaf whose live value satisfies the shipped one; 1 not so (a real divergence);
#          2 the FRAGMENT cannot measure it (missing, unparseable, or a read of the receipt failed).
# The live settings and the probe are NOT defended here: the caller's merge probe already refuses a
# document it could not read, before this is reached. Failing closed on them a second time made that
# guard undetectable to the mutation rows that delete it (one defence per defect), so here an
# unreadable live document or probe proves no hand-over, and answers 1.
_adb_carry_handover() {
  local probe="$1" rrows="$2" live="$3" frag="$4" rec sat out
  [ -s "$frag" ] || return 2
  jq -e -s 'length == 1 and (.[0] | type) == "object"' "$frag" >/dev/null 2>&1 || return 2   # handover-fragment-readable
  rec="$(printf '%s\n' "$rrows" | cut -f1 | jq -cs . 2>/dev/null)" || return 2
  sat="$(adb_claude_settings_satisfiable | jq -cs . 2>/dev/null)" || return 2
  out="$(jq -c -n --argjson probe "${probe:-null}" --argjson rec "$rec" --argjson sat "$sat" \
     --slurpfile live "$live" --slurpfile frag "$frag" "$(adb_claude_settings_jq_defs)"'
    if ($live | length) != 1 then error("not one value") else . end
    | ($rec - ($probe.pruned // [])) as $unproved
    | if ($unproved | length) > 0
         and ($unproved | all(. as $p
               | member($sat; $p)
                 and (try satisfies_value($live[0] | getpath($p); $frag[0] | getpath($p)) catch false)))   # handover-all-unproved
      then $unproved else null end' 2>/dev/null)" || return 1   # handover-live-unread-is-no-handover
  [ "$out" != null ] || return 1
  printf '%s' "$out"
}

# Record a skip, and SAY SO WHEN IT CANNOT BE RECORDED. The receipt is the entire reason a skip is
# retried instead of frozen into a permanent absence (D98), so a write that fails here is not a
# cosmetic loss: nothing else tells the operator that the reason they were just given is not on
# disk.
# The OWNERSHIP rows a receipt already carries — `leaf` AND `container` — or nothing. One home,
# because BOTH non-writing paths (the opt-out and the version skips) must preserve ownership, and a
# second copy of this grep is a second chance to lose it. Carrying the leaves without the
# containers is exactly that loss in miniature: uninstall then removes the keys and leaves the
# objects it made behind. `satisfied` rows travel with them (#462, D129): completeness subtracts
# those paths from what the payload ships, so a carry that dropped one would read the record as
# missing a `leaf` row it never had.
#
# PROVENANCE IS NOT CARRIED. `source` names the clone that LAST WROTE the receipt, and every render
# appends the current one — carrying it verbatim let a receipt keep naming clone A after clone B
# took the install over, so B's own uninstall would later refuse B's settings as somebody else's.
# Usage: _adb_owned_rows <receipt>  -> the rows on stdout; 20 when the receipt could not be READ.
#
# `|| true` turned a read failure into zero rows, and zero rows is a legitimate answer — so an
# unreadable receipt (mode 000, an ACL) let an established opt-out or version skip publish a
# readable, OWNERSHIP-FREE replacement over it while every sandbox key stayed installed. Measured
# before the fix: 4 leaf rows became 0 and the keys became permanently unremovable. grep's exit 1
# is "no matching line" and is a real answer; 2 and above are not. (PR review)
_adb_owned_rows() {
  local rows grc
  # A LINK THAT DOES NOT RESOLVE IS A REFUSAL; OTHERWISE ABSENT OR NON-REGULAR IS ZERO ROWS. `-f`
  # alone is false for a receipt SYMLINK whose target is missing or inaccessible, so `--no-sandbox`
  # and the version-skip paths — which carry rows before any disposition read — saw zero rows and
  # published a rowless skip receipt over the link, disconnecting a valid ownership record and
  # leaving every installed key unremovable. That case now refuses, and every caller keeps the
  # existing record on a non-zero status. (PR review)
  #
  # NARROWER THAN THE SHARED CLASSIFIER, deliberately. It calls a directory "inaccessible" too, and
  # refusing one here replaced the accurate "the reason did not reach disk" at the publish with "could
  # not be read" — false for a directory, which no permission change fixes. A directory still reaches
  # the publish and fails there naming the real problem; a regular file that will not open still
  # refuses below, on grep's exit 2.
  if [ -L "$1" ] && [ ! -e "$1" ]; then
    return 20   # owned-rows-unresolvable
  fi
  [ -f "$1" ] || return 0
  rows="$(grep -E "^(leaf|container|satisfied)$(printf '\t')" "$1" 2>/dev/null)"; grc=$?
  [ "$grc" -le 1 ] || return 20
  [ -n "$rows" ] && printf '%s\n' "$rows"
  return 0
}

_adb_record_skip() {
  local disposition="$1" version="$2" floor="$3" receipt="$4" carried digest
  # CARRY THE PRIOR OWNED ROWS FORWARD. A skip means "write no NEW keys" — it never means "forget
  # the ones already there". A CLI that becomes unprobeable, or is downgraded, would otherwise
  # replace an `installed` receipt with an empty one while the sandbox values stay in the file:
  # uninstall could then never remove them, and the next install would read them as the operator's
  # and record an empty ownership set permanently. (PR review)
  local crc
  carried="$(_adb_carry_rows "$receipt" "$HOME/.claude/settings.json" "$(adb_claude_settings_payload "$REPO")")"; crc=$?
  if [ "$crc" -ne 0 ]; then
    adb_info "  WARN   $receipt exists but could not be read — the skip stands, and the existing"
    adb_info "         ownership record was KEPT rather than replaced with an ownership-free one."
    return 1
  fi
  # WHETHER THIS SKIP GIVES OWNERSHIP UP, for the caller's message. A prior record that owned leaves and
  # a carry that kept none means the live keys are no longer ours: an upgrade then reads them as the
  # operator's and refuses, so promising that the next update re-applies them is false. (PR review)
  _ADB_SKIP_DROPPED=0
  local _prior
  _prior="$(_adb_owned_rows "$receipt" 2>/dev/null)" || _prior=""
  if printf '%s\n' "$_prior" | grep -q "^leaf$(printf '\t')" && [ -z "$carried" ]; then
    _ADB_SKIP_DROPPED=1   # skip-dropped-ownership
  fi
  # THE PRIOR DIGEST IS CARRIED TOO, for the same reason as the rows: a skip applied no payload, so
  # it must not claim to have applied THIS one — but neither may it erase the record of the payload
  # an earlier install really did apply, which is what `pending` compares against.
  digest="$(adb_claude_settings_payload_digest "$receipt" 2>/dev/null || printf '%s' '-')"
  [ -n "$digest" ] || digest="-"
  if { adb_claude_settings_source_row "$REPO"; printf '%s\n' "$carried"; } \
     | adb_claude_settings_receipt_render "$disposition" "$version" "$floor" "$digest" > "$receipt.adb.$$.tmp" \
     && adb_publish_json "$receipt.adb.$$.tmp" "$receipt"; then
    return 0
  fi
  rm -f "$receipt.adb.$$.tmp"
  # AN ACCURATE RECORD IS NOT A STALE ONE. `_adb_carry_rows` returns rows only when every recorded
  # leaf still carries its recorded value, so a non-empty carry means the OLD receipt is still a
  # correct ownership record — and destroying it because the replacement could not be written
  # leaves the installed keys with no owner at all: uninstall cannot remove them and the next
  # install reads them as the operator's and refuses. Invalidate only when this run actually
  # relinquished. (PR review)
  if [ -n "$carried" ]; then
    adb_info "  WARN   the skip could not be recorded, but the previous ownership record is still"
    adb_info "         accurate and was KEPT. Re-run once $receipt is writable."
    return 1   # skip-not-recorded-kept
  fi
  # SAME RULE, SWEPT RATHER THAN REPORTED. `_adb_record_skip`'s job is to record the skip; the
  # invalidator's 0 means only that no stale claim survives, which on a first skip is vacuous.
  _adb_invalidate_stale_receipt "$receipt" "the skip stands, but its REASON is not recorded" || true
  return 1   # skip-relinquished
}

# A receipt that could not be replaced must not be left ASSERTING what this run has just decided is
# no longer true. `_adb_carry_rows` may have relinquished ownership, and a surviving `installed`
# record still claims it — so a value the operator later recreates by hand would be deleted as
# ours. Remove it, or say loudly that it could not be removed.
# Usage: _adb_invalidate_stale_receipt <receipt> <what-still-holds>
_adb_invalidate_stale_receipt() {
  local receipt="$1" holds="$2"
  [ -f "$receipt" ] || { adb_info "  WARN   could not write $receipt — $holds"; return 0; }
  if rm -f "$receipt"; then
    adb_info "  WARN   could not write $receipt — $holds, and the previous ownership record was"
    adb_info "         REMOVED rather than left stale. Re-run ./install.sh."
    return 0
  fi
  adb_info "  ERROR  could not write $receipt — $holds, and the stale ownership record could not be"
  adb_info "         removed either. Delete it by hand: it still claims keys this run no longer owns."
  return 1
}

# One reporting line per non-empty bucket, naming the leaves. SAY WHAT IT DID, not merely that it
# succeeded: `skipped` and `wrote` produce identical exit codes and identical silence otherwise,
# and "which of my sandbox keys did this actually set" is the only question an operator has here.
# One field out of the merge result, or a refusal. Every one of these decides something — the
# verdict picks the branch, the counts gate messages, the names are the operator's only record — and
# a command substitution turns a failed `jq` into an EMPTY STRING that reads as a legitimate answer.
# An empty verdict fell through to the WRITE path over a refusing merge, publishing an `installed`
# receipt with no rows and the current digest, so no later update ever retried the policy.
# Usage: _adb_result_field <result-json> <jq-args...>
# Outputs: the field on stdout. Returns 1 when the read failed.
_adb_result_field() {
  local result="$1"; shift
  local out
  out="$(printf '%s' "$result" | jq "$@" 2>/dev/null)" || return 1
  printf '%s' "$out"
}

_adb_report_settings() {
  local result="$1" bucket="$2" label="$3" names
  # AN EMPTY BUCKET AND A FAILED READ ARE DIFFERENT ANSWERS. Masking the second as the first
  # returned success while saying nothing — and on the refusal path the `kept` line is the LAST
  # point at which anything names an edited obsolete key, because the receipt written next carries
  # no rows. The caller needs to know it did not get told. (PR review)
  if ! names="$(printf '%s' "$result" | jq -r --arg b "$bucket" '.[$b] | map(join(".")) | join(", ")' 2>/dev/null)"; then
    adb_info "  WARN   could not read the '$bucket' list back from the merge"
    return 1
  fi
  [ -n "$names" ] && [ "$names" != "null" ] || return 0
  adb_info "           $label: $names"
}

install_claude() {
  # THE LOCK COMES FIRST, BEFORE THE LINKS ARE READ OR REPLACED. Ownership of the settings surface
  # is decided by the root-doc link, and `adb_link_manifest` REPLACES it — so two overlapping
  # installs could each relink before contending for the lock, leaving the loser's replacements in
  # place while the winner observed a changed root link and refused its own settings write. It also
  # let an installer relink Claude while an uninstall held the lock, invalidating the ownership
  # snapshot that uninstall had already taken.
  #
  # ONE RELEASE, ON EVERY EXIT — INCLUDING A SIGNAL. The body is a helper so no ordinary return can
  # skip the unlock, and `adb_settings_lock_take` arms EXIT/TERM/INT traps so a Ctrl-C cannot
  # either: the shell would otherwise exit before any unlock statement and leave the lock refusing
  # every later run. (PR review)
  mkdir -p "$HOME/.claude" 2>/dev/null || true
  if ! adb_settings_lock_take; then
    adb_info "claude → ~/.claude"
    adb_info "  WARN   another install or uninstall is writing ~/.claude — nothing was changed."
    adb_info "         If nothing else is running, remove: $(adb_settings_lock_path "$HOME")"
    return 1
  fi
  _install_claude_locked; local icrc=$?
  # A LOCK THAT WOULD NOT RELEASE IS THIS COMMAND'S FAILURE. The helper reports it now, but a
  # wrapper that discards the status exits 0 anyway — and a self-heal suppresses the warning, so
  # the run reports success while every later install and uninstall is refused by a lock nobody
  # can see. The body's own status still wins when both fail. (PR review)
  adb_settings_lock_drop || icrc=1
  return "$icrc"
}

_install_claude_locked() {
  local rc=0 manifest
  local hooks_failed=0   # 1 when wire_hooks FAILED, not when it was skipped for want of jq
  adb_info "claude → ~/.claude"
  # THE PER-HOOK OPT-OUTS ARE READ HERE, under the settings lock and BEFORE linking: a hook this run
  # is about to link for the first time must not read as "removed by hand", and a choice read by the
  # caller before the lock can be stale by the time this process holds it. Each one joins the skip
  # set, so a newly shipped hook is wired while the removed ones stay removed.
  if [ "$WIRE_HOOKS" -eq 1 ] && [ "${OPTOUT_IF_RECORDED:-0}" -eq 1 ]; then
    local _optouts
    _optouts="$(adb_claude_hooks_missing_deliberate "$HOME/.claude/settings.json" "$REPO" "$HOME")" || {
      adb_info "  ERROR  could not read the wiring receipt $(adb_claude_hooks_receipt "$HOME") — nothing was changed."
      adb_info "         A hook entry you removed by hand cannot be told from one that never landed without it."
      adb_info "         Make it readable, or remove it (each removed entry is then read from its script link alone)."
      return 1
    }
    [ -z "$_optouts" ] || SKIP_HOOKS="$SKIP_HOOKS$_optouts"$'\n'
  fi
  # The install surface (root doc, every skill, the runtime scripts, and the shared
  # scripts/lib) is enumerated ONCE by adb_agent_manifest — install.sh links it, uninstall.sh
  # removes it, and bin/baseline verifies it, so the three can't drift (#48). scripts/lib links
  # at its canonical path; a plain `git pull` keeps pre-#34 installs working via the compat
  # shim, and this re-run self-heals them to the direct link (do NOT delete that shim).
  #
  # THE MANIFEST IS CAPTURED FIRST, AND ITS STATUS IS OBSERVED (#324, D64). This used to be
  # `adb_link_manifest … <<EOF` / `$(adb_agent_manifest …)` / `EOF`, and a command substitution
  # inside a heredoc DISCARDS the producer's status: the refusal the producer now returns for an
  # unrepresentable $REPO/$HOME would have arrived as an empty manifest and a cheerful exit 0.
  # Two statements, never one — `local manifest="$(…)"` would report `local`'s status, not the
  # producer's, which is the same trap one level down.
  manifest="$(adb_agent_manifest claude "$REPO" "$HOME")" || {
    adb_info "  ERROR  cannot enumerate the install surface — nothing was linked (see above)"
    return 1
  }
  # Capture the accumulated status so a missing source (adb_link's guard) makes the installer
  # exit non-zero rather than silently leaving a dangling link.
  # A hook link this run is about to CREATE, whose settings entry then never gets written, is an
  # interrupted install — and nothing downstream can tell that shape (our link, no entry) from a
  # per-hook opt-out, which is the documented removal and is preserved by every later self-heal
  # (adb_claude_hooks_missing_deliberate). So the links this run adds are noted before linking
  # and taken back if wiring fails; a link that already existed is an earlier run's state and is
  # left alone. (PR #443 review)
  # ...taken back to what stood there: adb_link moves a real file into $BACKUP_DIR and REPLACES a
  # foreign symlink outright, so each fresh destination's prior shape is noted here (its symlink
  # target, or nothing) and put back on rollback — a failed install must not leave the operator's
  # own hook displaced. ARRAYS, and a sentinel on the readlink: a target may end in a newline,
  # which `$(…)` alone would strip and a line-structured record could not carry.
  local -a fresh_name=() fresh_prior=()
  local s dest prior
  # ONE DEFERRAL FROM HERE THROUGH THE TAKE-BACK BELOW: a signal honoured anywhere between creating
  # this run's hook links and either wiring them or taking them back leaves owned links with no
  # entries — the per-hook opt-out's exact shape. wire_hooks defers again inside, which keeps a
  # signal held here, and resumes only after it succeeded, when there is nothing left to take back.
  adb_settings_lock_defer_signals   # transaction: this run's hook links + their wiring or take-back
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    dest="$HOME/.claude/scripts/$s"
    adb_link_into "$dest" "$REPO" && continue
    prior=""
    # `readlink -n`: GNU readlink appends a newline of its own and BSD does not, so only `-n` plus
    # the sentinel yields the target's exact bytes on both.
    if [ -L "$dest" ]; then prior="$(readlink -n "$dest"; printf x)"; prior="${prior%x}"; fi
    fresh_name+=("$s"); fresh_prior+=("$prior")
  done <<EOF
$(adb_claude_hook_scripts)
EOF
  adb_link_manifest "$BACKUP_DIR" <<EOF || rc=1
$manifest
EOF

  # Propagate a wiring failure into the install's exit status. Without this the `return 1`s in
  # wire_hooks are dead: install.sh would exit 0 with a corrupt settings.json, and bin/baseline's
  # adb_self_heal — which gates only on that status — would report "update complete" while the
  # gates sat silently unwired. (A missing jq deliberately returns 0; see wire_hooks.)
  if [ "$WIRE_HOOKS" -eq 1 ]; then
    local wrc=0 i
    wire_hooks || wrc=$?
    # NOT WIRED — failed (rc 1, the install fails too) or SKIPPED for want of jq (rc 3, a documented
    # degradation that does not fail the install). Either way the links this run added would be an
    # owned link with no entry, the per-hook opt-out's exact shape, so both take them back.
    if [ "$wrc" -ne 0 ]; then
      [ "$wrc" -eq 3 ] || rc=1
      [ "$wrc" -eq 3 ] || hooks_failed=1
      for (( i = 0; i < ${#fresh_name[@]}; i++ )); do
        dest="$HOME/.claude/scripts/${fresh_name[$i]}"
        adb_link_into "$dest" "$REPO" || continue
        rm -f "$dest" || { adb_info "  WARN   could not take back $dest — remove it by hand, or the next self-heal reads it as a per-hook opt-out"; continue; }
        adb_displaced_restore "$dest" "$BACKUP_DIR" "${fresh_prior[$i]}" \
          || adb_info "  WARN   could not restore what $dest displaced (backup under $BACKUP_DIR) — restore it by hand"
      done
      if [ "${#fresh_name[@]}" -gt 0 ]; then
        if [ "$wrc" -eq 3 ]; then
          adb_info "  (hook links added by this run were taken back: hooks were not wired without jq, and an owned link with no entry would read as a per-hook opt-out; install jq and re-run to get them)"
        else
          adb_info "  (hook links added by this run were taken back: wiring failed, and an owned link with no entry would read as a per-hook opt-out on the next self-heal)"
        fi
      fi
      # AN EXPLICIT SKIP NOBODY RECORDED is not honoured: without jq there is no receipt, and once
      # jq arrives the next self-heal reads the skipped hook as never landed and wires it.
      if [ "$wrc" -eq 3 ] && [ "$SKIP_EXPLICIT" -eq 1 ]; then
        adb_info "  WARN   --skip-hook could not be recorded without jq — install jq and re-run"
        rc=1
      fi
    fi
  else
    adb_info "  (gates not wired — --no-hooks)"
  fi
  adb_settings_lock_resume_signals

  # THE SECOND SETTINGS SURFACE (#248), and deliberately AFTER the hook wiring, not folded into
  # it: wire_hooks copies the PRISTINE settings.json into $BACKUP_DIR, and wire_settings must see
  # that backup already there so it does not overwrite it with the hook-wired intermediate.
  # Its own write is atomic (tmp + mv), so a failure here leaves the hook entries standing and the
  # sandbox keys simply unwritten — two independent surfaces, neither half-applied.
  # ONLY WHEN THE ROOT LINK IDENTIFIES THIS CLONE. `adb_link_manifest` may have failed — a missing
  # source, an unwritable destination — and the installer still exits non-zero, but this call ran
  # regardless and wrote both the settings and their receipt. Uninstall then asks the SAME question
  # before consuming that receipt (a clone that does not own ~/.claude must not remove another
  # one's settings), so a failed install left keys that nothing could ever remove. The predicate is
  # the one bin/baseline and uninstall.sh already use; asking it here is what makes the three agree.
  local src=0
  if adb_link_into "$HOME/.claude/CLAUDE.md" "$REPO"; then
    wire_settings || src=$?
    [ "$src" -eq 0 ] || [ "$src" -eq 3 ] || rc=1
    # THE THIRD SETTINGS SURFACE (#288, D155): the command allowlist. It owes nothing to the fragment
    # step, its verdict or its failure (D163): its own merge refuses a settings file it cannot read.
    # Not after a hook wiring that FAILED: that step may have just put the file back, so nothing more
    # is written over it in this run.
    if [ "$hooks_failed" -eq 0 ]; then   # allowlist-after-failure
      src=0
      adb_permissions_apply "$REPO" "$HOME" "$BACKUP_DIR" "$((1 - WIRE_PERMISSIONS))" "${OPTOUT_IF_RECORDED:-0}" || src=$?
      [ "$src" -eq 0 ] || [ "$src" -eq 3 ] || rc=1
    else
      adb_info "  allowlist  NOT written — the hook wiring in this run failed (above). Fix that and re-run ./install.sh."
    fi
  else
    adb_info "  settings  NOT written — ~/.claude/CLAUDE.md does not point into this clone, so an"
    adb_info "           uninstall from here could never remove them again. Fix the errors above and re-run."
    adb_info "  allowlist  NOT written, for the same reason."
    rc=1
  fi
  return "$rc"
}

# Merge EVERY hook-event group in agents/claude/settings.hooks.json into ~/.claude/settings.json.
# Driven by that file's own top-level keys (Stop, SessionStart, …) rather than a hardcoded event
# name, so adding an event there is the only edit a new hook needs here.
#
# Idempotent and non-destructive in one filter: for each event, drop the groups that reference
# one of OUR hook scripts (adb_claude_hook_regex — derived from the single hook enumeration in
# common.sh), then append ours. A user's own groups under the same event never match the regex,
# so they survive; a re-run replaces our previous entry instead of double-adding it.
#
# SKIP_HOOKS (one name per line) is removed from the appended copy handler by handler — the Stop
# group holds three hooks — so a skipped hook that was wired loses its entry and the rest are
# written. An event whose every handler is skipped is still visited, so our old groups under it go.
# The receipt still lists every shipped hook: a skipped one is a decision, and recording it is what
# makes the next self-heal read its absence as the operator's choice rather than as never landed.
#
# Returns 0 wired, 3 skipped (no jq — tolerated, but the caller must not leave this run's hook links
# behind), 1 on any other failure. The status matters: the previous version ended with an unconditional
# "wired" line even when jq or mv had failed, so a broken settings.json was reported as success
# and enforcement was silently off.
wire_hooks() {
  if ! command -v jq >/dev/null 2>&1; then
    # The ONE tolerated degradation, and a documented one (docs/installation.md): warn, but do
    # not fail the install. Every other failure below is a genuinely broken state and returns 1.
    adb_info "  WARN   jq not found — cannot wire hooks; install jq and re-run, or wire manually"
    return 3   # skipped, not failed: the caller takes back this run's hook links and keeps rc 0
  fi
  local settings="$HOME/.claude/settings.json"
  local tmp groups re skipped
  skipped="$(printf '%s' "$SKIP_HOOKS" | sed '/^$/d' | sort -u)"
  groups="$(sed "s@__ADB_HOME__@$HOME@g" "$REPO/agents/claude/settings.hooks.json")" || {
    adb_info "  WARN   could not read agents/claude/settings.hooks.json — hooks NOT wired"; return 1; }
  re="$(adb_claude_hook_regex "$HOME")"
  # AN EMPTY OR ABSENT settings.json IS SUBSTITUTED, NEVER CREATED IN PLACE — the rule
  # wire_settings follows, for its reason: writing `{}` follows a symlink out of ~/.claude. jq reads
  # `-n` instead (the filter builds the same document from null), and the destination is touched
  # once, by the publish. A document this run cannot see is refused, never assumed empty.
  # (An empty file is not valid JSON, and jq reads it as an empty stream: exit 0, no output — so
  # read directly it would publish a 0-byte settings.json, which the `-s` guard below also refuses.)
  local docst existed=0 prior_link=""
  local -a jqsrc=("$settings")
  docst="$(adb_settings_doc_state "$settings")"
  case "$docst" in
    absent)  jqsrc=(-n) ;;
    empty)   jqsrc=(-n); existed=1 ;;
    present) existed=1 ;;
    *)       adb_info "  WARN   ~/.claude/settings.json does not resolve to a readable file — hooks NOT wired"
             return 1 ;;
  esac
  # THE PRE-IMAGE, which a failed receipt write puts back, so no backup means no wiring: the file's
  # bytes, and for a symlink its exact target too, since the publish replaces the link and leaves
  # the target alone. A file that did not exist is removed again; its backup is a `{}`, as before.
  # CHECKED, like adb_settings_doc_state's capture: a `; printf x` sentinel succeeds when readlink
  # fails, and an empty target would then roll back to a regular file in the link's place.
  if [ -L "$settings" ]; then
    prior_link="$(readlink -n "$settings" && printf x)" || prior_link=""
    prior_link="${prior_link%x}"
    if [ -z "$prior_link" ]; then
      adb_info "  WARN   could not read where ~/.claude/settings.json links to — hooks NOT wired"
      return 1
    fi
  fi
  if ! mkdir -p "$BACKUP_DIR$(dirname "$settings")" \
     || { [ "$existed" -eq 1 ] && ! cp "$settings" "$BACKUP_DIR$settings"; } \
     || { [ "$existed" -eq 0 ] && ! printf '{}\n' > "$BACKUP_DIR$settings"; }; then
    adb_info "  WARN   could not back up ~/.claude/settings.json under $BACKUP_DIR — hooks NOT wired"
    return 1
  fi
  # A per-process temp name in the same directory: two installs (or two SessionStart-triggered
  # self-heals) racing on one fixed path could `mv` each other's half-written file into place.
  tmp="$settings.adb.$$.tmp"
  if ! jq --argjson groups "$groups" --arg re "$re" \
        --arg dir "$HOME/.claude/scripts/" --arg skipped "$skipped" '
        ($skipped | split("\n") | map(select(length > 0) | $dir + .)) as $skip
        | .hooks = (.hooks // {})
        | reduce ($groups | to_entries[]) as $e (.;
            ($e.value
              | map(.hooks |= map(select((.command // "") as $c | any($skip[]; . == $c) | not)))
              | map(select(.hooks | length > 0))) as $ours
            | (((.hooks[$e.key] // [])
                | map(select(([.hooks[]?.command // ""] | any(test($re))) | not)))
                + $ours) as $kept
            | if ($kept | length) == 0 and (.hooks | has($e.key) | not) then .
              else .hooks[$e.key] = $kept end)
      ' "${jqsrc[@]}" > "$tmp"; then
    rm -f "$tmp"
    adb_info "  WARN   ~/.claude/settings.json is not valid JSON — hooks NOT wired (restore from the backup)"
    return 1
  fi
  # Belt to the substitution above: never replace the real file with an empty one, whatever the
  # reason (a full disk truncates the write just as effectively as an empty input does).
  if [ ! -s "$tmp" ]; then
    rm -f "$tmp"
    adb_info "  WARN   hook wiring produced an empty settings.json — NOT wired (original left intact)"
    return 1
  fi
  # Through the shared primitive for the same two reasons the settings writer uses it: a directory
  # at the destination would swallow the rename and report success, and a bare `mv` publishes the
  # temp file's umask mode over a settings.json the operator may have deliberately restricted.
  # THE HOOK ENTRIES AND THEIR RECEIPT ARE A TRANSACTION TOO. Same shape as the settings writer:
  # two durable writes whose PAIRING is what a later self-heal reads, and a signal between them
  # leaves entries wired with no receipt — so a hook the operator then removes is re-wired every
  # session, because "removed by hand" and "never landed" become the same state. Milder than the
  # settings case and the same defect; found by sweeping the class rather than reported.
  adb_settings_lock_defer_signals   # transaction: hook entries + wiring receipt
  if ! adb_publish_json "$tmp" "$settings"; then
    adb_info "  WARN   could not write ~/.claude/settings.json — hooks NOT wired"
    return 1   # still deferred: the caller resumes once it has taken back this run's links
  fi
  # THE RECEIPT, after the entries are durable: what the next self-heal reads to tell a removed
  # entry from one that never landed (adb_claude_hooks_receipt), and the only record that a
  # SKIPPED hook was decided. Published like the settings. If it cannot be written the wiring
  # fails and the settings go back to their pre-image, so entries and receipt land together or
  # not at all: entries without it re-wire a skipped hook on the next self-heal.
  local receipt; receipt="$(adb_claude_hooks_receipt "$HOME")"
  if ! { adb_claude_hook_scripts > "$receipt.adb.$$.tmp" 2>/dev/null && adb_publish_json "$receipt.adb.$$.tmp" "$receipt"; }; then
    rm -f "$receipt.adb.$$.tmp"
    if [ "$existed" -eq 0 ] && rm -f "$settings"; then
      adb_info "  WARN   could not write the wiring receipt $receipt — hooks NOT wired (~/.claude/settings.json, which did not exist before the hook wiring, removed again)"
    elif [ -n "$prior_link" ] && rm -f "$settings" && ln -s -- "$prior_link" "$settings" \
       && [ "$(readlink -n "$settings" && printf x)" = "${prior_link}x" ]; then
      adb_info "  WARN   could not write the wiring receipt $receipt — hooks NOT wired (~/.claude/settings.json put back as the symlink it was before the hook wiring)"
    elif [ "$existed" -eq 1 ] && [ -z "$prior_link" ] && cp "$BACKUP_DIR$settings" "$settings.adb.$$.restore" 2>/dev/null \
       && adb_publish_json "$settings.adb.$$.restore" "$settings" --allow-empty; then
      adb_info "  WARN   could not write the wiring receipt $receipt — hooks NOT wired (~/.claude/settings.json put back as it was before the hook wiring)"
    else
      rm -f "$settings.adb.$$.restore"
      adb_info "  WARN   could not write the wiring receipt $receipt, nor put ~/.claude/settings.json back — restore it from $BACKUP_DIR$settings"
    fi
    return 1   # still deferred: the caller resumes once it has taken back this run's links
  fi
  adb_settings_lock_resume_signals
  if [ -z "$skipped" ]; then
    adb_info "  hooks  wired global Stop gates + SessionStart currency and run-state hooks into ~/.claude/settings.json (backed up)"
  elif [ "$(printf '%s\n' "$skipped" | grep -c .)" -ge "$(adb_claude_hook_scripts | grep -c .)" ]; then
    adb_info "  hooks  none of the shipped hooks wired — every one skipped (~/.claude/settings.json backed up)"
  else
    adb_info "  hooks  wired the other shipped hooks into ~/.claude/settings.json (backed up)"
  fi
  [ -z "$skipped" ] || adb_info "  hooks  skipped (not wired, entry removed if it was): $(printf '%s' "$skipped" | tr '\n' ' ')"
}

run_adapter() {
  local agent="$1"
  local adapter="$REPO/agents/$agent/adapter.sh"
  if [ -x "$adapter" ] || [ -f "$adapter" ]; then
    adb_info "$agent → (adapter)"
    bash "$adapter" install "$REPO" "$BACKUP_DIR"
  else
    adb_info "$agent → adapter not present yet (deferred) — skipping"
  fi
}

write_global_manifest() {
  local f dir
  f="$(adb_global_manifest)"; dir="$(dirname "$f")"
  mkdir -p "$dir"
  if [ ! -f "$f" ]; then
    cp "$REPO/templates/agents.toml" "$f"
    adb_info "manifest → wrote global default ${f/#$HOME/~}"
  else
    adb_info "manifest → exists ${f/#$HOME/~} (left as-is)"
  fi
}

adb_info "Installing ai-dev-baseline from ${REPO/#$HOME/~}"
adb_info ""
install_rc=0
for a in "${AGENTS[@]}"; do
  case "$a" in
    claude) install_claude || install_rc=1 ;;
    codex|gemini) run_adapter "$a" || install_rc=1 ;;
    *) adb_info "unknown agent '$a' — skipping" ;;
  esac
  # Dispose of the destinations this framework has RETIRED (#378) — paths it once linked and no
  # longer does. install.sh otherwise only ever adds or relinks, so a removed manifest row leaves
  # a dangling symlink in an existing install that nothing here would ever clean up; `git pull`
  # certainly does not. Ownership is scoped in common.sh (exact former target, and only when the
  # link no longer resolves), so a real file or a link pointing elsewhere is never touched. An
  # unknown agent token has an empty register and is a silent no-op.
  #
  # AFTER the agent's own install, not before, and for a reason rather than by taste: both
  # producers share one precondition, so an unrepresentable $REPO/$HOME refuses BOTH — running
  # this first would put its refusal where the operator expects install_claude's "nothing was
  # linked". Pruning is independent of linking (a retired destination is by definition absent
  # from the live manifest), so the order costs nothing.
  adb_prune_retired "$a" "$REPO" "$HOME" || install_rc=1
  adb_info ""
done
write_global_manifest

# The release channel (#534, D143): a first install should run a published release, never
# unreleased `main` unannounced. Never a refusal. Offline, so it cannot tell a version tag from a
# PUBLISHED release: off a version tag (`vX.Y.Z`) it warns and prints the way to the newest release;
# at one it says that publication is not verified here — unless `baseline update` is the caller and
# has just verified that very tag (ADB_RELEASE_VERIFIED), which is the case after every move.
if [ "$(adb_update_channel 2>/dev/null)" = release ] && git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then
  _adb_rel_label="$(adb_release_label "$REPO" HEAD 2>/dev/null)"
  _adb_rel_q="$(adb_display_value "$REPO")"
  if adb_is_release_tag "$_adb_rel_label"; then
    [ "${ADB_RELEASE_VERIFIED:-}" = "$_adb_rel_label" ] || printf '%s\n' \
      "install.sh: NOTE — this clone is at $_adb_rel_label, a version tag; whether it is a PUBLISHED, newest stable" \
      "            release is not checked offline. 'bash $_adb_rel_q/bin/baseline update --check' checks it." >&2
  else
    # The SAME agent set and preferences on both sides of the round trip: a bare reinstall would
    # default to Claude and drop a hook or sandbox opt-out this run was given.
    _adb_rel_agents=""; _adb_rel_flags=""
    for _adb_a in "${AGENTS[@]}"; do _adb_rel_agents="$_adb_rel_agents --agent $(adb_display_value "$_adb_a")"; done
    [ "$WIRE_HOOKS" -eq 0 ] && _adb_rel_flags="$_adb_rel_flags --no-hooks"
    # Forwarded although it does nothing here: the release that command checks out may still honour it.
    [ "$WIRE_SETTINGS" -eq 0 ] && _adb_rel_flags="$_adb_rel_flags --no-sandbox"
    [ "$WIRE_PERMISSIONS" -eq 0 ] && _adb_rel_flags="$_adb_rel_flags --no-permissions"
    while IFS= read -r _adb_h; do
      [ -n "$_adb_h" ] && _adb_rel_flags="$_adb_rel_flags --skip-hook $(adb_display_value "$_adb_h")"
    done <<EOF
$SKIP_HOOKS
EOF
    printf '%s\n' \
      "install.sh: WARNING — this clone is at ${_adb_rel_label:-an unknown commit}, not at a version tag, and every" \
      "            project on this machine now runs it. 'baseline update' moves it forward to the newest" \
      "            stable release when that is newer, and holds it otherwise. To run the newest release now," \
      "            uninstall first (an older installer must not run over what this one wrote) — one command," \
      "            which stops at the first step that fails:" \
      "              cd $_adb_rel_q && git fetch --tags origin \\" \
      "                && tag=\"\$(bin/baseline latest-release)\" && ./uninstall.sh$_adb_rel_agents \\" \
      "                && git checkout --detach \"refs/tags/\$tag\" && ./install.sh$_adb_rel_agents$_adb_rel_flags" \
      "            To follow main deliberately, set [updates] channel = \"main\" in $(adb_display_value "$(adb_global_manifest)")." >&2
  fi
fi

adb_info ""
adb_info "Done. Backups (if any): ${BACKUP_DIR/#$HOME/~}"
adb_info "Per project: run 'agent-init' at a repo root to set roles (see templates/agents.toml)."
adb_info "Note: a repo that ships its own .claude/scripts/precommit-gate.sh keeps winning —"
adb_info "      the global gate defers to it, so nothing double-runs."
# Fail loud: a missing manifest source tripped adb_link's guard somewhere above. The specific
# link error already went to stderr; exit non-zero so callers (bin/baseline self-heal, CI) see it.
if [ "$install_rc" -ne 0 ]; then
  echo "install.sh: one or more links FAILED (missing source?) — see the errors above." >&2
fi
exit "$install_rc"
