#!/usr/bin/env bash
# ai-dev-baseline — the non-hook settings fragment (#248, D95-D98).
#
# The question this answers is *which keys in ~/.claude/settings.json does the installer own, and
# what does it do to a key it does not?* Getting that wrong is not a visible crash: the failure
# mode is a settings file that looks right and has quietly eaten an adopter's own `sandbox`
# entry, or a security key silently rewritten over a deliberate opt-out, or a below-floor skip
# frozen into a permanent absence. Every one of those exits 0 and prints what success prints.
#
# So this drives the REAL primitives and the REAL install.sh/uninstall.sh over throwaway trees:
#   * the merge's five verdicts — wrote / skipped / removed / pruned / kept — each on its own input
#   * the receipt's four dispositions, and that only `skipped-optout` is read as a choice
#   * the version probe's three outcomes, with a STUB `claude` so the floor is exercised on a
#     machine whose real CLI is above it
#   * end-to-end install -> re-install -> uninstall against a fake HOME, asserting on the file
#   * `--mutation`: each rule broken in a COPY and required to make this suite go red on its own
#     witness, because a guard that cannot fail is indistinguishable from one that found nothing
#
# Usage: bash scripts/check-settings-fragment.sh [--mutation]   (exit 0 = all pass, 1 = a failure)
# Never mutates the tracked tree.

# bash 5.3 runtime floor (#256) — FIRST, before `set -u` and the cd; see check-install-guard.sh's
# header for why each of those orderings is load-bearing.
# shellcheck source=/dev/null
. "$(dirname "$0")/lib/common.sh" 2>/dev/null
command -v adb_require_bash >/dev/null 2>&1 || {
  printf '%s: FATAL — scripts/lib/common.sh is missing or corrupt\n' "${0##*/}" >&2
  exit 1
}
adb_require_bash "$@"
set -u
cd "$(dirname "$0")/.." || exit 1
ROOT="$PWD"
# shellcheck source=/dev/null
. scripts/check-lib.sh
check_blocks_init "$ROOT/scripts/check-settings-fragment.sh"

MUTATION=0
[ "${1:-}" = "--mutation" ] && MUTATION=1

command -v jq >/dev/null 2>&1 || { echo "check-settings-fragment: jq is required" >&2; exit 1; }

work="$(mktemp -d)" || { echo "check-settings-fragment: mktemp failed" >&2; exit 1; }
trap 'rm -rf "$work"' EXIT

# THE MECHANISM IS TESTED WITH A FRAGMENT THAT SHIPS SOMETHING. The shipped one is empty (D163), so
# everything below but the withdrawal runs against a copy of this tree carrying v3's fragment. The
# copy is what `$ROOT` names from here on; `$REAL` is the tree under test, `$SHIPPED` its payload.
REAL="$ROOT"; SHIPPED="$REAL/agents/claude/settings.fragment.json"
ROOT="$work/fixture-src"
check_copy_worktree "$REAL" "$ROOT" >/dev/null 2>&1 || { echo "check-settings-fragment: could not copy the tree" >&2; exit 1; }
PAYLOAD="$ROOT/agents/claude/settings.fragment.json"
cat > "$PAYLOAD" <<'FRAGMENT' || { echo "check-settings-fragment: could not write the fixture fragment" >&2; exit 1; }
{
  "sandbox": {
    "enabled": true,
    "credentials": {
      "files": [
        { "path": "~/.aws", "mode": "deny" },
        { "path": "~/.ssh", "mode": "deny" }
      ],
      "envVars": [
        { "name": "GITHUB_TOKEN", "mode": "deny" }
      ]
    },
    "network": {
      "allowedDomains": [
        "api.anthropic.com",
        "github.com",
        "api.github.com",
        "codeload.github.com",
        "objects.githubusercontent.com",
        "raw.githubusercontent.com"
      ]
    },
    "excludedCommands": ["git *", "gh *"]
  }
}
FRAGMENT
FLOOR="$(adb_claude_settings_floor)"
# A LITERAL TAB, never a BRE `\t`: GNU grep reads the backslash form as a plain `t` while BSD grep
# reads it as a tab, so a receipt built with the backslash form is empty on Linux and the assertion
# that reads it fails for a reason unrelated to what it tests.
ADB_TAB="$(printf '\t')"

if check_block the-payload-itself; then
# --- the payload itself ------------------------------------------------------------------------
#
# It ships NOTHING (D163), as exactly one empty JSON object: the byte-level answer the installer and
# the updater both withdraw on.
jq -e . "$SHIPPED" >/dev/null 2>&1 && ok || bad "the shipped fragment is not valid JSON"
[ "$(jq -cs . "$SHIPPED" 2>/dev/null)" = '[{}]' ] && ok \
  || bad "the shipped fragment must be exactly one empty object — the sandbox is no longer shipped (D163)"
adb_claude_settings_ships_nothing "$SHIPPED" && ok || bad "the shipped fragment must read as shipping nothing"
# STRICT: the answer authorizes removing an earlier install's keys, so a damaged payload is not it.
for _pn in '' ' ' '[]' 'null' '{}{}' '{"sandbox":{}}' '{"sandbox":' "$(cat "$PAYLOAD")"; do
  printf '%s' "$_pn" > "$work/pn.json"
  if adb_claude_settings_ships_nothing "$work/pn.json"; then bad "a payload of '${_pn:0:20}' must NOT read as shipping nothing"; else ok; fi
done
printf '{}\0' > "$work/pn.json"
adb_claude_settings_ships_nothing "$work/pn.json" && bad "a payload with a trailing NUL must NOT read as shipping nothing" || ok
adb_claude_settings_ships_nothing "$work/no-such-payload" && bad "a missing payload must NOT read as shipping nothing" || ok
printf '{ \r\n\t}\n' > "$work/pn.json"
adb_claude_settings_ships_nothing "$work/pn.json" && ok || bad "a reformatted empty object still ships nothing"

# The fixture the write mechanism is tested with keeps the shape v3 shipped, pinned by value: the rows
# below derive what they expect from it, so a fixture that drifted would carry them with it.
# The exact leaf set D96 decided. Listed rather than derived: deriving it from the payload would
# make this assertion true of whatever the payload happens to say, which is not a test.
want_leaves='["sandbox","enabled"]
["sandbox","credentials","files"]
["sandbox","credentials","envVars"]
["sandbox","network","allowedDomains"]
["sandbox","excludedCommands"]'
got_leaves="$(adb_claude_settings_leaves "$PAYLOAD")"
if [ "$(printf '%s\n' "$got_leaves" | sort)" = "$(printf '%s\n' "$want_leaves" | sort)" ]; then ok
else bad "the fragment's owned leaves are not D96's set; got: $(printf '%s' "$got_leaves" | tr '\n' ' ')"; fi

# NOT IN IT, and each for a stated reason (D96). A positive key-set check cannot catch an
# ADDED key, and these two are the ones whose addition would be actively harmful rather than
# merely unplanned.
jq -e '.sandbox.filesystem.disabled == null' "$PAYLOAD" >/dev/null 2>&1 && ok \
  || bad "the fragment must NOT ship sandbox.filesystem.disabled — it turns filesystem isolation OFF (the exact #214 error this issue records)"
jq -e '.sandbox.network.strictAllowlist == null' "$PAYLOAD" >/dev/null 2>&1 && ok \
  || bad "the fragment must NOT ship sandbox.network.strictAllowlist — it was not in decision 2's key set and converts the allowlist from pre-allow to deny"

# The credential entries the owner named, in the vendor's ARRAY-of-objects shape (verified against
# https://code.claude.com/docs/en/sandboxing on 2026-09-03 — one summarised rendering of the same
# docs described these as an object map, which would be silently ignored).
jq -e '(.sandbox.credentials.files | type) == "array"' "$PAYLOAD" >/dev/null 2>&1 && ok \
  || bad "sandbox.credentials.files must be an ARRAY of {path,mode} objects"
jq -e '(.sandbox.credentials.envVars | type) == "array"' "$PAYLOAD" >/dev/null 2>&1 && ok \
  || bad "sandbox.credentials.envVars must be an ARRAY of {name,mode} objects"
jq -e '[.sandbox.credentials.files[].path] | (index("~/.aws") != null) and (index("~/.ssh") != null)' "$PAYLOAD" >/dev/null 2>&1 && ok \
  || bad "sandbox.credentials.files must deny ~/.aws and ~/.ssh (decision 2)"
jq -e '[.sandbox.credentials.envVars[].name] | index("GITHUB_TOKEN") != null' "$PAYLOAD" >/dev/null 2>&1 && ok \
  || bad "sandbox.credentials.envVars must deny GITHUB_TOKEN (decision 2)"
jq -e '[.sandbox.credentials.files[].mode, .sandbox.credentials.envVars[].mode] | all(. == "deny")' "$PAYLOAD" >/dev/null 2>&1 && ok \
  || bad "every credential entry must use mode \"deny\" — \"mask\" needs network.tlsTerminate and injectHosts, keys D96 did not ship"
jq -e '.sandbox.enabled == true' "$PAYLOAD" >/dev/null 2>&1 && ok || bad "sandbox.enabled must be true"
jq -e '(.sandbox.network.allowedDomains | type) == "array" and (.sandbox.network.allowedDomains | length) > 0' "$PAYLOAD" >/dev/null 2>&1 && ok \
  || bad "sandbox.network.allowedDomains must be a non-empty array"
# THE ONE KEY THAT WIDENS, pinned EXACTLY (#462, D129) — an added entry takes another command out of the
# sandbox, so presence is not enough. Each ends in ` *` because the vendor matches a pattern with no
# wildcard exactly (verified 2026-10-13, https://code.claude.com/docs/en/settings-reference.md
# #sandbox-excludedcommands): the `["git","gh"]` the issue first named matched only the bare commands.
jq -e '.sandbox.excludedCommands == ["git *", "gh *"]' "$PAYLOAD" >/dev/null 2>&1 && ok \
  || bad "sandbox.excludedCommands must be exactly [\"git *\", \"gh *\"] — the owner decision on #462; anything more takes another command out of the sandbox"
[ "$(jq -cS . "$PAYLOAD" | cksum)" = "1992818895 368" ] && ok || bad "the fixture fragment must be exactly what v3 shipped"
[ "$(adb_claude_settings_satisfiable | jq -cs .)" = '[["sandbox","excludedCommands"]]' ] && ok \
  || bad "adb_claude_settings_satisfiable must name exactly sandbox.excludedCommands (D129)"
if jq -e '[.. | select(. == null)] | length == 0' "$PAYLOAD" >/dev/null 2>&1; then ok
else bad "the fragment must ship no null value — the merge reads null as ABSENT, so a null leaf would be rewritten over the operator's removal forever"; fi
[ "$FLOOR" = "2.1.187" ] && ok || bad "the floor is $FLOOR; D98 pinned it to sandbox.credentials' v2.1.187"
fi

if check_block the-merge-s-verdicts-under-the-all-or-no; then
# --- the merge's verdicts, under the ALL-OR-NOTHING contract -------------------------------------
#
# The earlier contract applied per leaf and had to answer, for each key independently, whether it
# was ours, theirs, ours-but-edited or ours-but-deleted. Four consecutive review rounds found
# defects in that bookkeeping rather than in the policy it carried, and the owner replaced it: the
# fragment applies whole or not at all. These assertions are the contract.

m() {   # m <settings-json> <receipt-file> [--remove] -> the merge result on stdout
  local s="$1" r="$2" mode="${3:-}"
  printf '%s' "$s" > "$work/m.json"
  adb_claude_settings_merge "$work/m.json" "$PAYLOAD" "$r" "$mode"
}
names() { printf '%s' "$1" | jq -r --arg b "$2" '.[$b] | map(join(".")) | join(",")'; }
verdict() { printf '%s' "$1" | jq -r .verdict; }

: > "$work/empty-receipt"

# A FIRST INSTALL writes everything, and records the containers it had to create.
r="$(m '{"model":"opus"}' "$work/empty-receipt")"
[ "$(verdict "$r")" = write ] && ok || bad "a clean first install must write; verdict $(verdict "$r")"
[ "$(names "$r" wrote)" = "sandbox.enabled,sandbox.credentials.files,sandbox.credentials.envVars,sandbox.network.allowedDomains,sandbox.excludedCommands" ] && ok \
  || bad "a clean first install must write every leaf; wrote: $(names "$r" wrote)"
[ "$(names "$r" created)" = "sandbox,sandbox.credentials,sandbox.network" ] && ok \
  || bad "a clean first install must record the containers it created; created: $(names "$r" created)"

# ANY leaf of ours already present BLOCKS THE LOT — no partial policy, and the refusal names it.
r="$(m '{"sandbox":{"enabled":false}}' "$work/empty-receipt")"
[ "$(verdict "$r")" = refuse ] && ok || bad "a leaf of ours already present must refuse the whole fragment; verdict $(verdict "$r")"
[ "$(names "$r" blocked)" = "sandbox.enabled" ] && ok || bad "the refusal must name what blocked it; blocked: $(names "$r" blocked)"
[ "$(printf '%s' "$r" | jq -r '.wrote | length')" = 0 ] && ok || bad "a refusal must write nothing at all"
[ "$(printf '%s' "$r" | jq -r '.settings.sandbox.enabled')" = false ] && ok || bad "a refusal must leave the operator value untouched"

# An adopter's own SIBLING key is not ours and does not block. (`excludedCommands` served here until #462
# made it a shipped key; `autoAllowBashIfSandboxed` is a real sandbox key the fragment does not ship.)
r="$(m '{"model":"opus","sandbox":{"autoAllowBashIfSandboxed":true}}' "$work/empty-receipt")"
[ "$(verdict "$r")" = write ] && ok || bad "a sibling key the fragment does not ship must not block the install"
[ "$(printf '%s' "$r" | jq -c '.settings.sandbox.autoAllowBashIfSandboxed')" = 'true' ] && ok \
  || bad "an adopter's own sandbox sibling must survive the write"
[ "$(names "$r" created)" = "sandbox.credentials,sandbox.network" ] && ok \
  || bad "a container the adopter already had must NOT be recorded as ours; created: $(names "$r" created)"
[ "$(printf '%s' "$r" | jq -r '.settings.model')" = opus ] && ok || bad "unrelated top-level keys must survive"

# Build a real `installed` receipt for the established-ownership cases.
r="$(m '{"model":"opus"}' "$work/empty-receipt")"
printf '%s' "$r" | jq '.settings' > "$work/installed.json"
adb_claude_settings_leaf_rows "$PAYLOAD" "$(printf '%s' "$r" | jq -c .wrote)" "$(printf '%s' "$r" | jq -c .created)" \
  | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" "$(adb_sha256 "$PAYLOAD")" > "$work/installed-receipt"
[ "$(adb_claude_settings_disposition "$work/installed-receipt")" = installed ] && ok || bad "a rendered install receipt must read back as 'installed'"

# ...of the FRAGMENT. A refusal governs whether the shipped keys apply; it does NOT discard a
# retirement, because removing a key we no longer ship is cleanup and is independent of whether
# the rest applies. Resetting it looked tidy and orphaned the retired key permanently — a blocked
# receipt carries no rows, so nothing could ever remove it afterwards.
r2="$(printf '{"model":"opus","sandbox":{"enabled":false,"network":{"strictAllowlist":true}}}' > "$work/ref.json"
      { cat "$work/installed-receipt"; printf 'leaf%s["sandbox","network","strictAllowlist"]%strue\n' "$ADB_TAB" "$ADB_TAB"; } | awk '/^leaves /{ $2 = $2 + 1 } {print}' | sed 's/^payload .*/payload 0000000000000000000000000000000000000000000000000000000000000000/' > "$work/ref-receipt"
      adb_claude_settings_merge "$work/ref.json" "$PAYLOAD" "$work/ref-receipt")"
[ "$(verdict "$r2")" = refuse ] && ok || bad "precondition: that fixture should refuse"
[ "$(printf '%s' "$r2" | jq -r '.wrote | length')" = 0 ] && ok \
  || bad "a refusal must write no fragment leaf"
[ "$(printf '%s' "$r2" | jq -r '[.pruned[] | join(".")] | index("sandbox.network.strictAllowlist") != null')" = true ] && ok \
  || bad "a refusal must still PRUNE a retired key — dropping it leaves the key installed with no ownership record, so nothing can ever remove it"
[ "$(printf '%s' "$r2" | jq -r '.settings.sandbox.network.strictAllowlist')" = null ] && ok \
  || bad "the retired key must actually be gone from the returned settings"

# An ESTABLISHED install with everything as we left it rewrites cleanly and reports nothing odd.
r="$(m "$(cat "$work/installed.json")" "$work/installed-receipt")"
[ "$(verdict "$r")" = write ] && ok || bad "an unchanged established install must write; verdict $(verdict "$r")"
[ "$(names "$r" kept)" = "" ] && [ "$(names "$r" blocked)" = "" ] && ok || bad "an unchanged established install must report nothing kept or blocked"

# A DELETED leaf is the documented opt-out: the surface is the operator's now, so nothing is
# rewritten — and no tombstone is recorded, which is what stops a later re-add being deleted as ours.
r="$(m "$(jq -c 'del(.sandbox.enabled)' "$work/installed.json")" "$work/installed-receipt")"
[ "$(verdict "$r")" = refuse ] && ok || bad "a leaf the operator deleted must refuse the update, not rewrite it"
[ "$(names "$r" diverged)" = "sandbox.enabled" ] && ok || bad "the refusal must name the diverged leaf; diverged: $(names "$r" diverged)"
[ "$(printf '%s' "$r" | jq -r '.settings.sandbox | has("enabled")')" = false ] && ok \
  || bad "a leaf the operator deleted must NOT be rewritten — that would undo the opt-out on every session"

# An EDITED leaf refuses the same way.
r="$(m "$(jq -c '.sandbox.enabled = false' "$work/installed.json")" "$work/installed-receipt")"
[ "$(verdict "$r")" = refuse ] && ok || bad "an edited owned leaf must refuse the update"
[ "$(printf '%s' "$r" | jq -r '.settings.sandbox.enabled')" = false ] && ok || bad "an edited owned leaf must not be overwritten"

# RETIREMENT still runs, and is not a refusal: a leaf we recorded and no longer ship is pruned when
# it still matches, and kept and named when the operator has edited it.
{ cat "$work/installed-receipt"; printf 'leaf%s["sandbox","network","strictAllowlist"]%strue\n' "$ADB_TAB" "$ADB_TAB"; } | awk '/^leaves /{ $2 = $2 + 1 } {print}' | sed 's/^payload .*/payload 0000000000000000000000000000000000000000000000000000000000000000/' > "$work/retired-receipt"
r="$(m "$(jq -c '.sandbox.network.strictAllowlist = true' "$work/installed.json")" "$work/retired-receipt")"
[ "$(names "$r" pruned)" = "sandbox.network.strictAllowlist" ] && ok \
  || bad "a recorded leaf the payload no longer ships must be PRUNED; pruned: $(names "$r" pruned)"
r="$(m "$(jq -c '.sandbox.network.strictAllowlist = false' "$work/installed.json")" "$work/retired-receipt")"
[ "$(names "$r" kept)" = "sandbox.network.strictAllowlist" ] && ok || bad "a retired leaf the operator edited must be kept, not pruned"

# REMOVAL takes what still matches, keeps what was edited, and prunes ONLY containers we created.
r="$(m "$(cat "$work/installed.json")" "$work/installed-receipt" --remove)"
[ "$(printf '%s' "$r" | jq -r '.settings | has("sandbox")')" = false ] && ok || bad "a clean removal must take the containers it created"
r="$(m "$(jq -c '.sandbox.enabled = false' "$work/installed.json")" "$work/installed-receipt" --remove)"
[ "$(names "$r" kept)" = "sandbox.enabled" ] && ok || bad "an edited owned leaf must be KEPT on removal; kept: $(names "$r" kept)"
r="$(m "$(jq -c '.sandbox.autoAllowBashIfSandboxed = true' "$work/installed.json")" "$work/installed-receipt" --remove)"
[ "$(printf '%s' "$r" | jq -c '.settings.sandbox')" = '{"autoAllowBashIfSandboxed":true}' ] && ok \
  || bad "a container we created must survive while an adopter key is still in it; got $(printf '%s' "$r" | jq -c '.settings.sandbox')"

# THE CONTAINER AN OPERATOR ALREADY HAD IS NOT OURS TO DELETE. This is the whole reason `created`
# is recorded rather than derived from the pruned leaf paths.
r="$(m '{"model":"opus","sandbox":{}}' "$work/empty-receipt")"
printf '%s' "$r" | jq '.settings' > "$work/pre-sandbox.json"
adb_claude_settings_leaf_rows "$PAYLOAD" "$(printf '%s' "$r" | jq -c .wrote)" "$(printf '%s' "$r" | jq -c .created)" \
  | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" "$(adb_sha256 "$PAYLOAD")" > "$work/pre-sandbox-receipt"
[ "$(names "$r" created)" = "sandbox.credentials,sandbox.network" ] && ok \
  || bad "a container the operator already had must not be recorded as created; created: $(names "$r" created)"
r="$(m "$(cat "$work/pre-sandbox.json")" "$work/pre-sandbox-receipt" --remove)"
[ "$(printf '%s' "$r" | jq -c '.settings.sandbox')" = '{}' ] && ok \
  || bad "an operator's pre-existing empty container must survive uninstall; got $(printf '%s' "$r" | jq -c '.settings.sandbox')"
[ "$(printf '%s' "$r" | jq -r '.settings.model')" = opus ] && ok || bad "removal must not disturb unrelated keys"
fi

if check_block the-receipt-four-dispositions-and-only-o the-merge-s-verdicts-under-the-all-or-no; then
# --- the receipt: four dispositions, and only one of them is a choice ---------------------------

for d in installed skipped-optout skipped-below-floor skipped-unprobeable; do
  : | adb_claude_settings_receipt_render "$d" 1.2.3 "$FLOOR" > "$work/d-$d"
  [ "$(adb_claude_settings_disposition "$work/d-$d")" = "$d" ] && ok || bad "disposition '$d' must round-trip through the receipt"
done
# AN UNRECOGNISED WORD IS DAMAGED, NOT `none`. This used to require it read as `none`, on the
# reasoning that a doctored value must never be trusted verbatim — which is right, and `none` is
# not the way to say it. `none` means "nobody has written a receipt", and every reader treats it as
# zero owned rows: a receipt carrying leaf rows under a damaged disposition therefore had those
# rows silently discarded, and uninstall deleted the file while every key stayed installed. The
# refusal below is strictly stronger than the old rule — it still does not trust the word, and it
# no longer answers a question it cannot answer. (PR review)
printf 'disposition wat\n' > "$work/d-bogus"
adb_claude_settings_disposition "$work/d-bogus" >/dev/null 2>&1 && \
  bad "an unrecognised disposition word must be REFUSED, not answered — 'none' means no receipt, and every reader turns that into zero owned rows" || ok
[ -z "$(adb_claude_settings_disposition "$work/d-bogus" 2>/dev/null)" ] && ok \
  || bad "...and it must print nothing, never the unrecognised word verbatim"
printf '# a receipt with rows but no disposition line\nleaf%s["sandbox","enabled"]%strue\n' "$ADB_TAB" "$ADB_TAB" > "$work/d-nodisp"
adb_claude_settings_disposition "$work/d-nodisp" >/dev/null 2>&1 && \
  bad "a receipt carrying rows but no disposition line must be refused — answering 'none' discards the rows it carries" || ok
: > "$work/d-empty"
[ "$(adb_claude_settings_disposition "$work/d-empty")" = none ] && ok \
  || bad "an EMPTY receipt is absent, not damaged — it carries no rows, so there is nothing to strand and a fresh install simply re-applies"
[ "$(adb_claude_settings_disposition "$work/does-not-exist")" = none ] && ok || bad "a missing receipt must read as 'none'"

# Ownership OUTLIVES a pause: --no-sandbox carries the rows forward, so uninstall still knows what
# it owns. Dropping them would orphan every key an earlier install wrote.
grep '^leaf	' "$work/installed-receipt" | adb_claude_settings_receipt_render skipped-optout - "$FLOOR" > "$work/optout-receipt"
r="$(m "$(cat "$work/installed.json")" "$work/optout-receipt" --remove)"
[ "$(printf '%s' "$r" | jq -r '.pruned | length')" = 5 ] && ok || bad "a skipped-optout receipt must still carry ownership, so uninstall can remove what it owns"
# A TRANSIENT SKIP STILL OWNS WHAT AN EARLIER INSTALL WROTE. `_adb_record_skip` carries the prior
# rows into a below-floor or unprobeable receipt precisely so a downgraded CLI does not orphan
# them — and a reader that discarded those rows made the carry pointless: uninstall would remove
# nothing and the next install would read the values as the operator's and drop them for good.
#
{ printf 'disposition skipped-below-floor\nversion -\nfloor %s\npayload -\n' "$FLOOR"
  grep -E "^(leaf|container)$ADB_TAB" "$work/installed-receipt"; } > "$work/below-receipt"
[ "$(grep -c "^leaf$ADB_TAB" "$work/below-receipt")" -eq 5 ] && ok || bad "precondition: the below-floor receipt should carry leaf rows"
r="$(m "$(cat "$work/installed.json")" "$work/below-receipt" --remove)"
[ "$(printf '%s' "$r" | jq -r '.pruned | length')" = 5 ] && ok \
  || bad "a transient skip must still OWN the rows it carried forward — otherwise uninstall strands every key it declined to touch"
# ...CONTAINERS INCLUDED. Carrying the leaves without the objects made for them is the same loss in
# miniature: uninstall removes the keys and leaves our empty containers behind for good.
r="$(m "$(cat "$work/installed.json")" "$work/below-receipt" --remove)"
[ "$(printf '%s' "$r" | jq -r '.settings | has("sandbox")')" = false ] && ok \
  || bad "a transient skip must take the containers it created too; left: $(printf '%s' "$r" | jq -c '.settings.sandbox')"
# What protects a doctored receipt is NOT the disposition (anyone who can edit a leaf row can edit
# the disposition line above it) — it is the value match: a row whose recorded value no longer
# equals the live one is kept, never removed.
r="$(m "$(jq -c '.sandbox.enabled = "TAMPERED"' "$work/installed.json")" "$work/below-receipt" --remove)"
[ "$(printf '%s' "$r" | jq -r '[.kept[] | join(".")] | index("sandbox.enabled") != null')" = true ] && ok \
  || bad "a recorded leaf whose live value no longer matches must be KEPT, whatever the disposition says"
# A skip the RENDERER produced from scratch carries no rows, so it owns nothing.
: | adb_claude_settings_receipt_render skipped-below-floor 2.1.100 "$FLOOR" > "$work/below-rendered"
[ "$(grep -c "^leaf$ADB_TAB" "$work/below-rendered" || true)" -eq 0 ] && ok || bad "a freshly rendered below-floor skip must carry no leaf rows"
r="$(m "$(cat "$work/installed.json")" "$work/below-rendered" --remove)"
[ "$(printf '%s' "$r" | jq -r '.pruned | length')" = 0 ] && ok || bad "a receipt with no rows must authorise no removal"

# AN EMPTY PATH IS OWNERSHIP OF THE JSON ROOT, and `delpaths([[]])` replaces the whole settings
# document with null. `all(.[]; …)` is vacuously true for `[]`, so this row passed validation and an
# ordinary uninstall destroyed every unrelated key in the file.
{ printf 'disposition installed\nversion 9.9.9\nfloor %s\npayload -\n' "$FLOOR"
  printf 'leaf%s[]%s{"sandbox":{"enabled":true}}\n' "$ADB_TAB" "$ADB_TAB"; } > "$work/rootpath-receipt"
[ -z "$(adb_claude_settings_receipt_leaves "$work/rootpath-receipt")" ] && ok \
  || bad "a receipt row whose path is the EMPTY array must be refused — it reads as ownership of the document root"
r="$(m "$(cat "$work/installed.json")" "$work/rootpath-receipt" --remove)"
[ "$(printf '%s' "$r" | jq -r '.settings | type')" = object ] && ok \
  || bad "an empty-path row must never null the settings document"
[ "$(printf '%s' "$r" | jq -r '.settings.sandbox.enabled')" = true ] && ok \
  || bad "an empty-path row must leave every unrelated key intact"

# A malformed row is DROPPED, not guessed at: a leaf we cannot prove is ours is one we must not
# remove. Checked against the READER, because that is what every consumer goes through.
{ printf 'disposition installed\n'
  printf 'leaf\tnot-json\ttrue\n'
  printf 'leaf\t["sandbox","enabled"]\t{{{\n'
  printf 'leaf\t"a-string-not-a-path"\ttrue\n'
  printf 'leaf\t["sandbox",1]\ttrue\n'
  printf 'garbage\n'; } > "$work/bad-receipt"
[ -z "$(adb_claude_settings_receipt_leaves "$work/bad-receipt")" ] && ok || bad "every malformed receipt row must be dropped by the reader"
fi

if check_block the-version-probe-three-outcomes-driven; then
# --- the version probe: three outcomes, driven with a stub ---------------------------------------

mkdir -p "$work/bin"
stub() {   # stub <version-output>
  printf '#!/bin/sh\nprintf "%%s\\n" "%s"\n' "$1" > "$work/bin/claude"
  chmod +x "$work/bin/claude"
}
stub "2.1.259 (Claude Code)"
[ "$(adb_claude_cli_version "$work/bin/claude")" = "2.1.259" ] && ok || bad "the probe must parse the leading dotted version out of the CLI banner"
stub "2.1.100 (Claude Code)"
adb_version_ge "$(adb_claude_cli_version "$work/bin/claude")" "$FLOOR" && bad "2.1.100 must not clear the $FLOOR floor" || ok
# STRICT PARSING is the point: handing a whole banner to adb_version_ge takes its awk fallback and
# compares garbage, so an unreadable version must be a DISTINCT outcome from a low one.
for junk in "Claude Code" "" "v2.1.259" "2" "abc.def"; do
  stub "$junk"
  if adb_claude_cli_version "$work/bin/claude" >/dev/null 2>&1
  then bad "the probe must refuse an unparseable version banner: '$junk'"; else ok; fi
done
# CANDIDATE ORDER: the CLI that will actually read these settings is the one PATH resolves, so a
# stale binary sitting at a fixed fallback path must never win. Driven with both present.
mkdir -p "$work/orderhome/.local/bin"
printf '#!/bin/sh\nprintf "%%s\\n" "2.1.100 (Claude Code)"\n' > "$work/orderhome/.local/bin/claude"
chmod +x "$work/orderhome/.local/bin/claude"
stub "2.1.259 (Claude Code)"
ordered="$(HOME="$work/orderhome" PATH="$work/bin:$PATH" bash -c '. "'"$ROOT"'/scripts/lib/common.sh"; adb_claude_cli_version')"
[ "$ordered" = "2.1.259" ] && ok \
  || bad "the probe must prefer the CLI on PATH over a stale binary at a fixed candidate path; got '$ordered'"

# ...and an UNPARSEABLE binary on PATH must remain a failed probe. Falling through to a fixed path
# would report a version belonging to an installation no session runs, and `wire_settings` would
# then apply keys on the strength of it — the exact state D98 says must skip.
printf '#!/bin/sh\nprintf "%%s\\n" "not-a-version"\n' > "$work/bin/claude"; chmod +x "$work/bin/claude"
if HOME="$work/orderhome" PATH="$work/bin:$PATH" bash -c '. "'"$ROOT"'/scripts/lib/common.sh"; adb_claude_cli_version' >/dev/null 2>&1
then bad "an unparseable CLI on PATH must fail the probe, not fall through to a fixed candidate path"
else ok; fi
stub "2.1.259 (Claude Code)"

printf 'not executable\n' > "$work/bin/noexec"
if adb_claude_cli_version "$work/bin/noexec" >/dev/null 2>&1; then bad "the probe must refuse a non-executable path"; else ok; fi
if adb_claude_cli_version "$work/bin/nothing-here" >/dev/null 2>&1; then bad "the probe must refuse a missing binary"; else ok; fi
fi

if check_block end-to-end-against-the-real-installer-an the-version-probe-three-outcomes-driven; then
# --- end to end, against the REAL installer and a fake HOME --------------------------------------
#
# The unit assertions above all pass against a build whose install.sh never calls wire_settings at
# all. Only running the real thing spans the gap between "the primitive is right" and "the
# installer uses it" — the same reason check-install-guard.sh runs install.sh rather than adb_link.

e2e_home="$work/e2e"; mkdir -p "$e2e_home/.claude"
# The operator already has an `excludedCommands` that holds every shipped entry beside one of their own,
# so it is SATISFIED (#462, D129): the rest applies and that key stays theirs, end to end.
echo '{"model":"opus","sandbox":{"excludedCommands":["docker *","gh *","git *"]}}' > "$e2e_home/.claude/settings.json"
HOME="$e2e_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >"$work/e2e-install.log" 2>&1
stub "2.1.259 (Claude Code)"
HOME="$e2e_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >"$work/e2e-install.log" 2>&1 \
  && ok || { bad "install.sh must succeed while writing the settings fragment"; sed 's/^/  /' "$work/e2e-install.log" >&2; }
jq -e '.sandbox.enabled == true' "$e2e_home/.claude/settings.json" >/dev/null 2>&1 && ok || bad "install.sh must write sandbox.enabled into the user settings"
jq -e '.sandbox.excludedCommands == ["docker *","gh *","git *"]' "$e2e_home/.claude/settings.json" >/dev/null 2>&1 && ok || bad "install.sh must leave a satisfying excludedCommands exactly as the operator has it"
jq -e '.model == "opus"' "$e2e_home/.claude/settings.json" >/dev/null 2>&1 && ok || bad "install.sh must preserve unrelated settings"
[ "$(adb_claude_settings_disposition "$e2e_home/.claude/.adb-settings-owned")" = installed ] && ok || bad "install.sh must leave an 'installed' receipt"
grep -q 'sandbox' "$work/e2e-install.log" && ok || bad "install.sh must SAY what it did to the settings — a silent write is indistinguishable from no write"
grep -q 'already satisfied by your own value.*sandbox.excludedCommands' "$work/e2e-install.log" && ok \
  || bad "install.sh must NAME the key it left as the operator's — otherwise nobody knows uninstall will keep it"
grep -qxF "satisfied${ADB_TAB}[\"sandbox\",\"excludedCommands\"]" "$e2e_home/.claude/.adb-settings-owned" && ok \
  || bad "the receipt must record the satisfied key as such, or completeness reads it as a missing leaf row"
grep -q "^leaf${ADB_TAB}\[\"sandbox\",\"excludedCommands\"\]" "$e2e_home/.claude/.adb-settings-owned" \
  && bad "a satisfied key must NOT be recorded as a leaf we own — uninstall would delete the operator's list" || ok

# Idempotence, byte for byte. A second run that reshuffles the file is a diff in every adopter's
# home directory on every session-start self-heal.
cp "$e2e_home/.claude/settings.json" "$work/e2e-once.json"
HOME="$e2e_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
cmp -s "$work/e2e-once.json" "$e2e_home/.claude/settings.json" && ok || bad "a re-install must leave ~/.claude/settings.json byte-identical"

# --no-sandbox writes nothing, records the choice, and keeps ownership of what is already there.
HOME="$e2e_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >"$work/e2e-optout.log" 2>&1 \
  && ok || bad "install.sh --no-sandbox must succeed"
[ "$(adb_claude_settings_disposition "$e2e_home/.claude/.adb-settings-owned")" = skipped-optout ] && ok \
  || bad "--no-sandbox must record disposition 'skipped-optout' — self-heal reads it to keep honouring the choice"
[ "$(grep -c '^leaf	' "$e2e_home/.claude/.adb-settings-owned")" -eq 4 ] && ok \
  || bad "--no-sandbox must carry the previous receipt's leaf rows forward, or it orphans the keys it declines to touch"
grep -q "^satisfied${ADB_TAB}" "$e2e_home/.claude/.adb-settings-owned" && ok \
  || bad "--no-sandbox must carry the satisfied row too — without it the carried record reads as missing a shipped leaf"

# Below the floor: nothing is written, the reason is printed, and the absence is NOT a choice.
below_home="$work/below"; mkdir -p "$below_home/.claude"
echo '{}' > "$below_home/.claude/settings.json"
stub "2.1.100 (Claude Code)"
HOME="$below_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >"$work/below.log" 2>&1 \
  && ok || bad "a below-floor CLI must not fail the install"
jq -e '.sandbox == null' "$below_home/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "below the floor install.sh must write NO sandbox key — an inert key reports protection it never applied"
[ "$(adb_claude_settings_disposition "$below_home/.claude/.adb-settings-owned")" = skipped-below-floor ] && ok \
  || bad "a below-floor skip must be RECORDED as such, so it is retried rather than read as an opt-out"
grep -q "2.1.100" "$work/below.log" && grep -q "$FLOOR" "$work/below.log" && ok \
  || bad "a below-floor skip must print the version found AND the floor required (decision 4: detect, skip, and SAY SO)"

# ...and the upgrade that clears the floor is what `baseline update` must notice. This is the
# transition the whole design exists for, and the `current` + links-OK path used to exit before
# ever asking (the #242 shape, one surface over).
stub "2.1.259 (Claude Code)"
if HOME="$below_home" PATH="$work/bin:$PATH" bash -c '. "'"$ROOT"'/scripts/lib/common.sh"
   [ "$(adb_claude_settings_disposition "$(adb_claude_settings_receipt "$HOME")")" = skipped-below-floor ]'; then ok
else bad "precondition: the below-floor home should still carry its receipt"; fi

# Uninstall removes exactly what it owns.
HOME="$e2e_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
jq '.sandbox.enabled = false' "$e2e_home/.claude/settings.json" > "$work/e.json" && mv "$work/e.json" "$e2e_home/.claude/settings.json"
HOME="$e2e_home" bash "$ROOT/uninstall.sh" --agent claude >"$work/e2e-uninstall.log" 2>&1
jq -e '.sandbox.excludedCommands == ["docker *","gh *","git *"]' "$e2e_home/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "uninstall must leave a satisfied excludedCommands in place — it is the operator's, not ours"
jq -e '.sandbox.enabled == false' "$e2e_home/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "uninstall must KEEP a leaf the operator edited since we wrote it"
jq -e '.sandbox.credentials == null and .sandbox.network == null' "$e2e_home/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "uninstall must remove the leaves it still owns"
jq -e '.model == "opus"' "$e2e_home/.claude/settings.json" >/dev/null 2>&1 && ok || bad "uninstall must not touch unrelated settings"
[ -f "$e2e_home/.claude/.adb-settings-owned" ] && bad "uninstall must remove the receipt" || ok
grep -qi 'kept' "$work/e2e-uninstall.log" && ok || bad "uninstall must NAME the leaf it kept — a value left behind in silence is one nobody knows to clean up"

# NO RECEIPT MEANS NO REMOVAL. An install predating this surface, a below-floor skip and an
# already-cleaned home are indistinguishable from settings.json alone, and guessing would delete
# `sandbox` keys we never wrote.
naive_home="$work/naive"; mkdir -p "$naive_home/.claude"
echo '{"sandbox":{"enabled":true,"credentials":{"files":[{"path":"~/.aws","mode":"deny"}]}}}' > "$naive_home/.claude/settings.json"
cp "$naive_home/.claude/settings.json" "$work/naive-pristine.json"
HOME="$naive_home" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1
# Compared as JSON, not as bytes: the hook-removal pass in the same uninstall legitimately
# rewrites this file through jq, so its FORMATTING is expected to change and its CONTENT is not.
if diff -q <(jq -S . "$naive_home/.claude/settings.json") <(jq -S . "$work/naive-pristine.json") >/dev/null 2>&1
then ok; else bad "with no receipt, uninstall must not touch sandbox keys it cannot prove it wrote"; fi
fi

if check_block an-uninstall-must-never-trade-the-owners the-merge-s-verdicts-under-the-all-or-no; then
# --- an uninstall must never trade the ownership record for nothing ------------------------------
#
# The receipt is the ONLY proof of which `sandbox` keys are ours. Deleting it while the keys stay
# installed strands them for good: no later uninstall can prove them, and the next install reads
# them as the operator's. A damaged or partial clone (missing payload) must not be able to produce
# that state, which is why removal is defined against the receipt rather than the shipped fragment.
lost_home="$work/lostpayload"; mkdir -p "$lost_home/.claude"
cp "$work/installed.json" "$lost_home/.claude/settings.json"
cp "$work/installed-receipt" "$lost_home/.claude/.adb-settings-owned"
lost_repo="$work/lostrepo"; mkdir -p "$lost_repo"
( cd "$ROOT" && cp -R . "$lost_repo" ) >/dev/null 2>&1; rm -rf "$lost_repo/.git"
: > "$lost_repo/agents/claude/settings.fragment.json"
# THE ROOT DOC MUST POINT AT THIS CLONE, or the ownership guard takes the not-ours path and the
# assertion below passes without exercising the receipt logic it exists to test.
ln -s "$lost_repo/agents/claude/CLAUDE.md" "$lost_home/.claude/CLAUDE.md"
HOME="$lost_home" bash "$lost_repo/uninstall.sh" --agent claude >"$work/lost.log" 2>&1
if jq -e '.sandbox.credentials == null and .sandbox.network == null' "$lost_home/.claude/settings.json" >/dev/null 2>&1; then ok
elif [ -f "$lost_home/.claude/.adb-settings-owned" ]; then ok   # kept the record instead: also correct
else bad "uninstall must not delete the ownership receipt while leaving the sandbox keys installed — they could never be removed again"; fi
fi

if check_block publishing-a-settings-file-a-directory-m the-version-probe-three-outcomes-driven; then
# --- publishing a settings file: a directory must not read as success, and the mode must survive -
pub_dir="$work/pub"; mkdir -p "$pub_dir/dest.json"
printf '{"a":1}\n' > "$pub_dir/tmp.json"
if adb_publish_json "$pub_dir/tmp.json" "$pub_dir/dest.json" 2>/dev/null; then
  bad "adb_publish_json must REFUSE a destination that is not a regular file — mv would move the file inside it and exit 0"
else ok; fi
[ -d "$pub_dir/dest.json" ] && ok || bad "the refusal must leave the destination alone"

# BOTH `stat` DIALECTS, driven with stubs — this runner is only ever one of them, and the whole
# defect class here is an assertion that speaks for the platform it happened to run on. The GNU
# stub reproduces the real trap: `-f` is --file-system, takes no format argument, and still PRINTS
# a block for the file while exiting non-zero, so a BSD-first `A || B` captures that text.
mkdir -p "$work/statbin"
printf '{"a":1}\n' > "$pub_dir/modeprobe.json"   # its own fixture: the refusal above removes its temp
cat > "$work/statbin/stat" <<'GNUSTAT'
#!/bin/sh
deref=no
[ "$1" = "-L" ] && { deref=yes; shift; }
case "$1" in
  -c) [ "$2" = "%a" ] && { [ "$deref" = yes ] && printf '600
' || printf '777\n'; exit 0; }; exit 1 ;;
  -f) printf '  File: "x"
    ID: 99 Namelen: 255 Type: tmpfs
'; exit 1 ;;
esac
exit 1
GNUSTAT
chmod +x "$work/statbin/stat"
gnumode="$(PATH="$work/statbin:$PATH" bash -c '. "'"$ROOT"'/scripts/lib/common.sh"; adb_file_mode "'"$pub_dir"'/modeprobe.json" 2>/dev/null')"
[ "$gnumode" = "600" ] && ok || bad "adb_file_mode must read the DEREFERENCED mode under GNU stat (where -f prints a filesystem block and exits non-zero); got '$gnumode'"
cat > "$work/statbin/stat" <<'BSDSTAT'
#!/bin/sh
deref=no
[ "$1" = "-L" ] && { deref=yes; shift; }
case "$1" in
  -f) [ "$2" = "%Lp" ] && { [ "$deref" = yes ] && printf '600
' || printf '777\n'; exit 0; }; exit 1 ;;
  -c) printf 'stat: illegal option -- c
' >&2; exit 1 ;;
esac
exit 1
BSDSTAT
chmod +x "$work/statbin/stat"
bsdmode="$(PATH="$work/statbin:$PATH" bash -c '. "'"$ROOT"'/scripts/lib/common.sh"; adb_file_mode "'"$pub_dir"'/modeprobe.json" 2>/dev/null')"
[ "$bsdmode" = "600" ] && ok || bad "adb_file_mode must read the DEREFERENCED mode under BSD stat (where -c is an illegal option); got '$bsdmode'"

# A SYMLINK'S OWN MODE IS NOT ITS TARGET'S. Without `-L`, `stat` reports the link (measured 755 on
# macOS, 777 on Linux) — so a settings.json that is a symlink to a restricted file would have had
# that mode stamped onto the regular file replacing it: world-readable, and on Linux world-WRITABLE.
printf '{"a":1}\n' > "$pub_dir/symtarget.json"; chmod 600 "$pub_dir/symtarget.json"
ln -sf "$pub_dir/symtarget.json" "$pub_dir/symlink.json"
symmode="$(adb_file_mode "$pub_dir/symlink.json")"
[ "$symmode" = "600" ] && ok || bad "adb_file_mode must read the DEREFERENCED mode through a symlink (the target's, not the link's own); got '$symmode'"

printf '{"a":1}\n' > "$pub_dir/real.json"; chmod 600 "$pub_dir/real.json"
printf '{"a":2}\n' > "$pub_dir/tmp2.json"; chmod 644 "$pub_dir/tmp2.json"
adb_publish_json "$pub_dir/tmp2.json" "$pub_dir/real.json" && ok || bad "adb_publish_json must publish over a regular file"
# Through the shared helper, not a hand-rolled `stat`: GNU reads `-f` as --file-system and still
# PRINTS a filesystem block for the file while exiting non-zero, so a BSD-first `A || B` captures
# that text with the octal mode buried in it. This assertion was written that way and was green on
# macOS and red on ubuntu — the same platform-divergent-test class as the greps above.
pubmode="$(adb_file_mode "$pub_dir/real.json")"
[ "$pubmode" = "600" ] && ok || bad "adb_publish_json must preserve the destination's mode (settings.json can hold an env block); got $pubmode"

# ...and end to end: a mode-0600 settings.json must survive a real install with its mode intact.
mode_home="$work/modehome"; mkdir -p "$mode_home/.claude"
echo '{"model":"opus"}' > "$mode_home/.claude/settings.json"; chmod 600 "$mode_home/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$mode_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
emode="$(adb_file_mode "$mode_home/.claude/settings.json")"
[ "$emode" = "600" ] && ok || bad "install.sh must not relax a restricted ~/.claude/settings.json to the umask default; got $emode"
fi

if check_block the-headline-cannot-overstate-because-th the-merge-s-verdicts-under-the-all-or-no the-version-probe-three-outcomes-driven; then
# --- the headline cannot overstate, because the contract will not let it ------------------------
#
# Under all-or-nothing a `write` verdict means every shipped leaf was applied — anything already
# there would have refused the lot — so the headline is true by construction rather than by a
# check. What must still be right is that a refusal SAYS so, and names what is in the way.
headline() {   # headline <settings-json> -> the sandbox line and its first continuation
  local h="$work/hl"; rm -rf "$h"; mkdir -p "$h/.claude"
  printf '%s\n' "$1" > "$h/.claude/settings.json"
  HOME="$h" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks 2>&1 \
    | grep -E '^  sandbox |^           ' | head -2
}
stub "2.1.259 (Claude Code)"
case "$(headline '{"model":"opus"}')" in
  *"least-privilege settings applied"*) ok ;;
  *) bad "a clean install must report least-privilege settings applied" ;;
esac
case "$(headline '{"sandbox":{"credentials":{"files":[]}}}')" in
  *"NOT written"*"sandbox.credentials.files"*) ok ;;
  *) bad "a pre-existing leaf of ours must be reported as NOT written and named — never as protection applied" ;;
esac
case "$(headline '{"sandbox":{"enabled":false}}')" in
  *"NOT written"*"sandbox.enabled"*) ok ;;
  *) bad "an operator who disabled the sandbox must be told the fragment was not written, and why" ;;
esac
case "$(headline "$(jq -c . "$PAYLOAD")")" in
  *"NOT written"*) ok ;;
  *) bad "an operator who already set our exact values owns them; the install must refuse rather than claim them" ;;
esac
fi

if check_block the-ownership-receipt-is-a-precondition the-version-probe-three-outcomes-driven; then
# --- the ownership receipt is a precondition, not an afterthought --------------------------------
# Settings without a receipt are keys nobody can prove are ours; the next install reads them as the
# operator's and records nothing, after which uninstall can never remove them. So a receipt that
# cannot be published means nothing is written at all.
ro_home="$work/rohome"; mkdir -p "$ro_home/.claude"
echo '{"model":"opus"}' > "$ro_home/.claude/settings.json"
mkdir -p "$ro_home/.claude/.adb-settings-owned"     # a directory: the receipt can never be published here
HOME="$ro_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >"$work/ro.log" 2>&1
jq -e '.sandbox == null' "$ro_home/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "install.sh must write NO sandbox key when the ownership receipt cannot be published — unremovable keys are worse than none"
# REFUSED BEFORE WRITING, not written-and-undone. The rollback below is the backstop for a publish
# that fails unexpectedly; an unpublishable receipt PATH is knowable up front, and a run that
# reached the rollback did work it never needed to do.
grep -qi "not a regular file" "$work/ro.log" && ok \
  || bad "an unpublishable receipt PATH must be refused up front, naming the reason"
grep -qi "ROLLED BACK" "$work/ro.log" && bad "the receipt precheck must refuse BEFORE writing, not write and roll back" || ok
fi

if check_block an-explicit-null-and-a-non-object-ancest the-merge-s-verdicts-under-the-all-or-no; then
# --- an EXPLICIT null, and a non-object ANCESTOR, BLOCK the install ------------------------------
#
# `getpath` answers null for a missing path AND for one whose value really is null, and it RAISES
# through a scalar — `{"a":false} | getpath(["a","b"])` is a jq error. Under all-or-nothing both
# shapes are the same answer: the operator has something there, so the fragment does not apply.
r="$(m '{"sandbox":{"enabled":null}}' "$work/empty-receipt")"
[ "$(verdict "$r")" = refuse ] && ok || bad "an explicit null is a value the operator chose and must block the install"
[ "$(printf '%s' "$r" | jq -r '.settings.sandbox.enabled')" = null ] && ok || bad "an explicit null must not be overwritten"

for anc in 'false' '5' '"str"' '[1]' 'null'; do
  printf '{"sandbox":{"credentials":%s}}\n' "$anc" > "$work/anc.json"
  r="$(m "$(cat "$work/anc.json")" "$work/empty-receipt")" \
    || { bad "a credentials ancestor of $anc must not fail the merge — getpath raises through a scalar"; continue; }
  [ "$(verdict "$r")" = refuse ] && ok || bad "a credentials ancestor of $anc must block the install; verdict $(verdict "$r")"
  [ "$(printf '%s' "$r" | jq -r '.wrote | length')" = 0 ] && ok || bad "a blocked install must write nothing (ancestor $anc)"
done
# ...and removal classifies the same shapes instead of failing.
r="$(m '{"sandbox":{"credentials":false}}' "$work/installed-receipt" --remove)" \
  && ok || bad "removal must not fail on a non-object ancestor"
fi

if check_block the-settings-root-must-be-an-object-not the-merge-s-verdicts-under-the-all-or-no; then
# --- the settings root must be an OBJECT, not merely valid JSON ---------------------------------
#
# `// {}` is false for `null` AND for `false`, so either root coerced to an empty object and the
# whole file was replaced by the merge rather than refused.
for root in 'null' 'false' '"a string"' '[1,2]' '42'; do
  printf '%s\n' "$root" > "$work/root.json"
  if adb_claude_settings_merge "$work/root.json" "$PAYLOAD" "$work/empty-receipt" >/dev/null 2>&1
  then bad "a settings root of $root must be REFUSED — it is valid JSON and is not an object"
  else ok; fi
done
fi

if check_block removal-ignores-the-payload-entirely-not the-merge-s-verdicts-under-the-all-or-no; then
# --- removal ignores the payload ENTIRELY, not just a missing one --------------------------------
#
# Ownership lives in the receipt and `--remove` writes nothing, so a payload that exists but is
# truncated must not reach the merge and strand every receipt-owned key.
printf '{"sandbox":' > "$work/truncated-payload.json"
r="$(adb_claude_settings_merge "$work/installed.json" "$work/truncated-payload.json" "$work/installed-receipt" --remove)" \
  && ok || bad "removal must ignore an unparseable payload — ownership is the receipt's, and removal writes nothing"
[ "$(printf '%s' "$r" | jq -r '.pruned | length')" = 5 ] && ok \
  || bad "removal with an unparseable payload must still remove every receipt-owned leaf"
fi

if check_block settings-json-must-hold-exactly-one-top the-merge-s-verdicts-under-the-all-or-no; then
# --- settings.json must hold EXACTLY ONE top-level value -----------------------------------------
#
# `--slurpfile` reads a STREAM, so an object followed by an appended one slurps two and `$cur[0]`
# published the first — silently discarding every later value instead of refusing.
printf '{"model":"opus"}{"appended":1}\n' > "$work/multi.json"
if adb_claude_settings_merge "$work/multi.json" "$PAYLOAD" "$work/empty-receipt" >/dev/null 2>&1
then bad "a settings.json holding more than one top-level JSON value must be REFUSED, not silently truncated to the first"
else ok; fi
fi

if check_block a-stale-leaf-is-reconciled-before-the-ne; then
# --- a stale leaf is reconciled BEFORE the new paths are evaluated -------------------------------
#
# When a payload turns an owned leaf into a container or back, evaluating the new paths first sees
# the leftover object, calls it present-but-unowned and skips it; the stale prune then removes the
# old leaf and the replacement is never written — while the receipt records the new digest, so
# nothing retries.
printf '{"x": 5}\n' > "$work/typechange-payload.json"
printf '{"x": {"y": 1}, "keep": "mine"}\n' > "$work/typechange.json"
{ printf 'disposition installed\nversion 9.9.9\nfloor %s\npayload -\n' "$FLOOR"
  printf 'leaf%s["x","y"]%s1\n' "$ADB_TAB" "$ADB_TAB"
  # THE CONTAINER MATTERS HERE: `x` exists only because a previous install made it, so it must be
  # recorded as ours — otherwise the very container we created blocks the replacement.
  printf 'container%s["x"]\n' "$ADB_TAB"; } > "$work/typechange-receipt"
r="$(adb_claude_settings_merge "$work/typechange.json" "$work/typechange-payload.json" "$work/typechange-receipt")"
[ "$(printf '%s' "$r" | jq -r '.settings.x')" = 5 ] && ok \
  || bad "an owned leaf whose ancestor becomes a scalar must be reconciled first, so the replacement is written; got $(printf '%s' "$r" | jq -c '.settings')"
[ "$(printf '%s' "$r" | jq -r '.settings.keep')" = "mine" ] && ok || bad "the reconciliation must not disturb an unrelated sibling"
fi

if check_block a-refusal-relinquishes-the-surface-a-blo the-merge-s-verdicts-under-the-all-or-no; then
# --- a REFUSAL relinquishes the surface: a blocked receipt owns NOTHING --------------------------
#
# Under all-or-nothing a divergence means the operator has taken the keys over. Carrying the rows
# into the blocked receipt would let a later uninstall delete a value they re-added by hand — the
# tombstone hazard returning through a different door.
{ printf 'disposition skipped-blocked\nversion 9.9.9\nfloor %s\npayload %s\n' "$FLOOR" "$(adb_sha256 "$PAYLOAD")"
  grep -E "^(leaf|container)$ADB_TAB" "$work/installed-receipt"; } > "$work/blocked-receipt"
r="$(m "$(cat "$work/installed.json")" "$work/blocked-receipt" --remove)"
[ "$(printf '%s' "$r" | jq -r '.pruned | length')" = 0 ] && ok \
  || bad "a blocked receipt must own NOTHING — a refusal relinquishes the surface, and claiming it lets uninstall delete a value the operator re-added"
fi

if check_block a-refusal-over-only-a-newly-shipped-leaf the-merge-s-verdicts-under-the-all-or-no; then
# --- a refusal over ONLY a newly shipped leaf WITHDRAWS what this install owns (#483, D139) -------
#
# The operator took nothing over: they already had a key the payload has just started shipping. The
# blocked receipt owns nothing, so leaving our values in place orphans them, and uninstall could
# never remove them. A refusal WITH a divergence still relinquishes, as above.
jq 'del(.sandbox.enabled)' "$PAYLOAD" > "$work/v1-payload.json"
printf '{"model":"opus"}\n' > "$work/v1.json"
r="$(adb_claude_settings_merge "$work/v1.json" "$work/v1-payload.json" "$work/empty-receipt")"
[ "$(verdict "$r")" = write ] && ok || bad "precondition: payload v1 must install cleanly; verdict $(verdict "$r")"
printf '%s' "$r" | jq '.settings' > "$work/v1-installed.json"
adb_claude_settings_leaf_rows "$work/v1-payload.json" "$(printf '%s' "$r" | jq -c .wrote)" "$(printf '%s' "$r" | jq -c .created)" \
  | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" "$(adb_sha256 "$work/v1-payload.json")" > "$work/v1-receipt"
v2() {   # v2 <jq edit of the v1-installed settings> [receipt] -> the merge of payload v2 over it
  jq "$1" "$work/v1-installed.json" > "$work/v2-live.json"
  adb_claude_settings_merge "$work/v2-live.json" "$PAYLOAD" "${2:-$work/v1-receipt}"
}

# The issue's reproduction: the operator sets the key v2 starts shipping, and nothing else.
r="$(v2 '.sandbox.enabled = false')"
[ "$(verdict "$r")" = refuse ] && [ "$(names "$r" blocked)" = sandbox.enabled ] && [ "$(names "$r" diverged)" = "" ] && ok \
  || bad "precondition: payload v2 must refuse over the newly shipped sandbox.enabled alone; $(printf '%s' "$r" | jq -c '{verdict,blocked,diverged}')"
[ "$(names "$r" withdrawn)" = "sandbox.credentials.files,sandbox.credentials.envVars,sandbox.network.allowedDomains,sandbox.excludedCommands" ] && ok \
  || bad "a refusal over only a newly shipped leaf must WITHDRAW every leaf this install owns; withdrawn: $(names "$r" withdrawn)"
[ "$(printf '%s' "$r" | jq -c '.settings')" = '{"model":"opus","sandbox":{"enabled":false}}' ] && ok \
  || bad "after the withdrawal only the operator's keys may remain, and the containers we created must go with ours; got $(printf '%s' "$r" | jq -c '.settings')"
# ...and uninstall, over the rowless receipt that refusal records, then has nothing of ours to find.
printf '%s' "$r" | jq '.settings' > "$work/withdrawn.json"
: | adb_claude_settings_receipt_render skipped-blocked 9.9.9 "$FLOOR" "$(adb_sha256 "$PAYLOAD")" > "$work/withdrawn-receipt"
r="$(adb_claude_settings_merge "$work/withdrawn.json" "$PAYLOAD" "$work/withdrawn-receipt" --remove)"
[ "$(printf '%s' "$r" | jq -c '.settings')" = '{"model":"opus","sandbox":{"enabled":false}}' ] && ok \
  || bad "uninstall after a withdrawal must leave the operator's own value; got $(printf '%s' "$r" | jq -c '.settings')"

# A refusal WITH a divergence is the operator taking the surface over: nothing is withdrawn.
r="$(v2 '.sandbox.enabled = false | .sandbox.credentials.files = []')"
[ "$(names "$r" diverged)" = sandbox.credentials.files ] && [ "$(names "$r" withdrawn)" = "" ] && ok \
  || bad "a refusal WITH a divergence must relinquish, not withdraw; $(printf '%s' "$r" | jq -c '{diverged,withdrawn}')"
[ "$(printf '%s' "$r" | jq -c '.settings.sandbox.network.allowedDomains')" = "$(jq -c '.sandbox.network.allowedDomains' "$PAYLOAD")" ] && ok \
  || bad "a relinquishing refusal must leave every value in place"

# A value the operator EXTENDED satisfies rather than diverges, and is theirs: it is not withdrawn.
r="$(v2 '.sandbox.enabled = false | .sandbox.excludedCommands += ["make *"]')"
[ "$(names "$r" diverged)" = "" ] && ok || bad "precondition: an extended excludedCommands must not diverge"
[ "$(printf '%s' "$r" | jq -r '.settings.sandbox.excludedCommands | index("make *") != null')" = true ] && ok \
  || bad "an extended value is the operator's and must survive the withdrawal"

# Only a container THIS withdrawal emptied goes. One recorded for a retired leaf the operator had
# already deleted stays, as it does in the retirement pass.
{ cat "$work/v1-receipt"; printf 'leaf%s["zz","k"]%s1\ncontainer%s["zz"]\n' "$ADB_TAB" "$ADB_TAB" "$ADB_TAB"; } \
  | awk '/^leaves /{ $2 = $2 + 1 } {print}' > "$work/v1-zz-receipt"
r="$(v2 '.sandbox.enabled = false | .zz = {}' "$work/v1-zz-receipt")"
[ "$(names "$r" withdrawn | tr ',' '\n' | wc -l | tr -d ' ')" = 4 ] && ok || bad "precondition: the four owned leaves must still be withdrawn"
[ "$(printf '%s' "$r" | jq -c '.settings.zz')" = '{}' ] && ok \
  || bad "the withdrawal must delete only the containers it emptied; got zz=$(printf '%s' "$r" | jq -c '.settings.zz')"
fi

if check_block the-withdrawal-end-to-end-install-v1-a-n the-version-probe-three-outcomes-driven; then
# --- the withdrawal end to end: install v1, a newly shipped key the operator has, uninstall (#483) --
#
# The merge above can be right while the installer drops `.withdrawn` on the floor, or publishes the
# rowless receipt without the settings that go with it. Only the real installer spans that.
wd_home="$work/wdhome"; mkdir -p "$wd_home/.claude"
printf '{"model":"opus"}\n' > "$wd_home/.claude/settings.json"
wd_repo="$work/wdrepo"
check_copy_worktree "$ROOT" "$wd_repo" >/dev/null 2>&1 && ok || bad "precondition: the clone copy for the withdrawal must succeed"
jq 'del(.sandbox.enabled)' "$PAYLOAD" > "$wd_repo/agents/claude/settings.fragment.json"
stub "2.1.259 (Claude Code)"
HOME="$wd_home" PATH="$work/bin:$PATH" bash "$wd_repo/install.sh" --agent claude --no-hooks >"$work/wd-v1.log" 2>&1 \
  && ok || { bad "precondition: payload v1 must install"; sed 's/^/  /' "$work/wd-v1.log" >&2; }
jq '.sandbox.enabled = false' "$wd_home/.claude/settings.json" > "$work/wd-edit.json" && cp "$work/wd-edit.json" "$wd_home/.claude/settings.json"
cp "$PAYLOAD" "$wd_repo/agents/claude/settings.fragment.json"
HOME="$wd_home" PATH="$work/bin:$PATH" bash "$wd_repo/install.sh" --agent claude --no-hooks >"$work/wd-v2.log" 2>&1 \
  && ok || { bad "an install whose refusal withdraws must still succeed"; sed 's/^/  /' "$work/wd-v2.log" >&2; }
grep -q 'sandbox  withdrawn' "$work/wd-v2.log" && ok \
  || { bad "the installer must report the keys a refusal withdraws"; sed 's/^/  /' "$work/wd-v2.log" >&2; }
# `permissions` is the command allowlist's (#288), a separate surface this install also applies.
[ "$(jq -c 'del(.permissions)' "$wd_home/.claude/settings.json")" = '{"model":"opus","sandbox":{"enabled":false}}' ] && ok \
  || bad "the installer must publish the withdrawal, leaving only the operator's keys; got $(jq -c . "$wd_home/.claude/settings.json")"
[ "$(adb_claude_settings_disposition "$wd_home/.claude/.adb-settings-owned")" = skipped-blocked ] && ok \
  || bad "the withdrawal must still be recorded as a refusal"
HOME="$wd_home" bash "$wd_repo/uninstall.sh" --agent claude >"$work/wd-un.log" 2>&1 \
  && ok || { bad "uninstall after a withdrawal must succeed"; sed 's/^/  /' "$work/wd-un.log" >&2; }
[ ! -e "$wd_home/.claude/.adb-settings-owned" ] && ok || bad "uninstall after a withdrawal must remove the refusal receipt"
[ "$(jq -c . "$wd_home/.claude/settings.json")" = '{"model":"opus","sandbox":{"enabled":false}}' ] && ok \
  || bad "uninstall after a withdrawal must leave the operator's keys exactly as they are; got $(jq -c . "$wd_home/.claude/settings.json")"
# The automatic update discards the installer's output, so its refusal line is the only place the
# withdrawal can be told. Both refusal reports must say the keys may have been removed.
# "may have been": a refusal receipt from before D139 looks the same and left its keys in place.
awk '/^    7\)/{f=1} f && /may have been REMOVED/{print "ok"; exit} f && /^      ;;/{exit}' "$ROOT/scripts/lib/currency-lib.sh" | grep -q ok && ok \
  || bad "the automatic update's refusal line must say the earlier protections may have been REMOVED"
awk '/^adb_settings_refused_now\(\)/{f=1} f && /may have been REMOVED/{print "ok"; exit} f && /^}/{exit}' "$ROOT/bin/baseline" | grep -q ok && ok \
  || bad "baseline's refusal message must say the earlier protections may have been REMOVED"
fi

if check_block the-created-container-cleanup-is-guarded the-merge-s-verdicts-under-the-all-or-no; then
# --- the created-container cleanup is guarded like the leaf reads --------------------------------
#
# `getpath` raises through a scalar, and this loop is the sibling of the leaf reads that learned it
# two rounds earlier. A recorded child container under an ancestor the operator replaced with
# `false` killed the whole removal pass.
r="$(m '{"model":"opus","sandbox":false}' "$work/installed-receipt" --remove)" \
  && ok || bad "removal must not fail when a recorded container sits under a scalar ancestor"
[ "$(printf '%s' "$r" | jq -r '.settings.sandbox')" = false ] && ok \
  || bad "the operator's scalar must survive that removal untouched"
# ...AND A CONTAINER RECORDED DEEPER THAN THE SCALAR. `present` reads one level up, so for a
# two-deep path it is itself safe; only the ancestor walk saves a THREE-deep container whose
# grandparent is a scalar. Without that case the two guards cover each other and neither can be
# shown to matter.
{ cat "$work/installed-receipt"; printf 'leaf%s["sandbox","credentials","deep","x"]%s1\n' "$ADB_TAB" "$ADB_TAB"
  printf 'container%s["sandbox","credentials","deep"]\n' "$ADB_TAB"; } > "$work/deep-receipt"
r="$(m '{"model":"opus","sandbox":false}' "$work/deep-receipt" --remove)" \
  && ok || bad "removal must not fail when a recorded container is DEEPER than the scalar that blocks the walk"
[ "$(printf '%s' "$r" | jq -r '.settings.sandbox')" = false ] && ok \
  || bad "the operator's scalar must survive the deep-container removal untouched"
fi

if check_block provenance-survives-the-root-doc-unlink; then
# --- provenance survives the root-doc unlink ----------------------------------------------------
#
# `uninstall_claude` removes the root-doc link BEFORE the settings cleanup can fail, so a cleanup
# that could not run leaves a receipt whose live proof is gone — and the retry it tells the
# operator to make would refuse its own settings as another clone's.
[ -n "$(adb_claude_settings_source_row "$ROOT")" ] && ok || bad "an ordinary clone path must be recordable as a source"
[ -z "$(adb_claude_settings_source_row "$(printf '/a\tb')")" ] && ok || bad "a source path containing a TAB must be refused — the receipt is tab-delimited"
[ -z "$(adb_claude_settings_source_row "$(printf '/a\nb')")" ] && ok \
  || bad "a source path containing a NEWLINE must be refused — a truncated path resolves to a real sibling"
fi

if check_block one-run-at-a-time-per-home-across-the-wh the-merge-s-verdicts-under-the-all-or-no the-version-probe-three-outcomes-driven; then
# --- one run at a time per HOME, across the whole read-to-publish window -------------------------
#
# The settings and the receipt are published by two separate renames, and distinct temp names do
# not make the pair atomic: a normal install and a concurrent `--no-sandbox` can both read the old
# state, and if the opt-out publishes its ownership-free receipt LAST the keys the other run just
# applied are left unowned — both commands report success and uninstall can never remove them.
lk_home="$work/lockhome"; rm -rf "$lk_home"; mkdir -p "$lk_home/.claude"
echo '{"model":"opus"}' > "$lk_home/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$lk_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
[ -e "$lk_home/.claude/.adb-settings.lock" ] && bad "the settings lock must be released on the success path" || ok
# A LIVE holder refuses rather than racing. `$$` is this suite, which is alive by construction.
mkdir -p "$lk_home/.claude/.adb-settings.lock"
printf '%s %s\n' "$$" "$(date +%s)" > "$lk_home/.claude/.adb-settings.lock/owner"
HOME="$lk_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >"$work/lock.log" 2>&1
grep -qi "another install or uninstall is writing" "$work/lock.log" && ok \
  || bad "a live settings lock must refuse the run and name the lock, not publish over it"
rm -rf "$lk_home/.claude/.adb-settings.lock"
# ...and every documented non-writing path releases it too, since they all return from inside.
for arg in "--no-sandbox" ""; do
  HOME="$lk_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks $arg >/dev/null 2>&1
  [ -e "$lk_home/.claude/.adb-settings.lock" ] && bad "the settings lock must be released after '$arg'" || ok
done
HOME="$lk_home" PATH="/usr/bin:/bin" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
[ -e "$lk_home/.claude/.adb-settings.lock" ] && bad "the settings lock must be released after an unprobeable-CLI skip" || ok
fi

if check_block the-lock-covers-every-writer-of-settings the-version-probe-three-outcomes-driven; then
# --- the lock covers EVERY writer of settings.json, not just the sandbox half --------------------
#
# `wire_hooks` writes the same file. A lock around the sandbox half alone let a delayed hook rename
# overwrite a locked peer's keys — and the next merge read that absence as operator divergence,
# recorded `skipped-blocked`, and both installs exited successfully with the protections gone.
lk2="$work/lockall"; rm -rf "$lk2"; mkdir -p "$lk2/.claude"
echo '{"model":"opus"}' > "$lk2/.claude/settings.json"
stub "2.1.259 (Claude Code)"
mkdir -p "$(adb_settings_lock_path "$lk2")"
printf '%s %s\n' "$$" "$(date +%s)" > "$(adb_settings_lock_path "$lk2")/owner"
HOME="$lk2" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude >"$work/lockall.log" 2>&1
grep -qi "nothing was changed" "$work/lockall.log" && ok \
  || bad "a live settings lock must block the HOOK writer too — it writes the same file"
jq -e '.hooks == null' "$lk2/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "...and nothing may be written to settings.json while the lock is held"
rm -rf "$(adb_settings_lock_path "$lk2")"
# uninstall contends for the same lock
HOME="$lk2" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude >/dev/null 2>&1
mkdir -p "$(adb_settings_lock_path "$lk2")"
printf '%s %s\n' "$$" "$(date +%s)" > "$(adb_settings_lock_path "$lk2")/owner"
HOME="$lk2" bash "$ROOT/uninstall.sh" --agent claude >"$work/unlockall.log" 2>&1
jq -e '.sandbox.enabled == true' "$lk2/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "uninstall must take the same lock and remove nothing while an install holds it"
rm -rf "$(adb_settings_lock_path "$lk2")"
fi

if check_block the-lock-precedes-the-relink-and-is-rele the-version-probe-three-outcomes-driven; then
# --- the lock precedes the RELINK, and is released on every exit ---------------------------------
#
# Ownership of the settings surface is decided by the root-doc link, and `adb_link_manifest`
# REPLACES it — so two overlapping installs could each relink before contending for the lock,
# leaving the loser's replacements in place while the winner observed a changed root link and
# refused its own settings write.
pre_home="$work/prelink"; rm -rf "$pre_home"; mkdir -p "$pre_home/.claude"
mkdir -p "$(adb_settings_lock_path "$pre_home")"
printf '%s %s\n' "$$" "$(date +%s)" > "$(adb_settings_lock_path "$pre_home")/owner"
stub "2.1.259 (Claude Code)"
HOME="$pre_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude >"$work/prelink.log" 2>&1
[ -e "$pre_home/.claude/CLAUDE.md" ] && bad "a held lock must be taken BEFORE the links are replaced — the root-doc link is what decides ownership" || ok
grep -qi "nothing was changed" "$work/prelink.log" && ok || bad "...and the refusal must say that nothing was changed"
rm -rf "$(adb_settings_lock_path "$pre_home")"

# EVERY EXIT RELEASES IT. A lock left behind refuses every later install and uninstall for the
# stale interval, or longer if the recorded pid is reused — so the release cannot sit only on the
# happy path.
rel_home="$work/release"; rm -rf "$rel_home"; mkdir -p "$rel_home/.claude"
echo '{"model":"opus"}' > "$rel_home/.claude/settings.json"
for variant in "--no-hooks" "--no-hooks --no-sandbox" ""; do
  HOME="$rel_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude $variant >/dev/null 2>&1
  [ -e "$(adb_settings_lock_path "$rel_home")" ] && bad "the lock must be released after install '$variant'" || ok
done
HOME="$rel_home" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1
[ -e "$(adb_settings_lock_path "$rel_home")" ] && bad "the lock must be released after uninstall" || ok
# ...including the refusal path, where the body never runs at all.
nl_home="$work/nlrelease"$'\n'"shadow"; rm -rf "$nl_home"; mkdir -p "$nl_home/.claude"
HOME="$nl_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude >/dev/null 2>&1
[ -e "$(adb_settings_lock_path "$nl_home")" ] && bad "the lock must be released when the manifest itself is refused" || ok
fi

if check_block the-carry-diagnostics-reach-the-operator the-version-probe-three-outcomes-driven; then
# --- the carry diagnostics reach the OPERATOR, not the row capture -------------------------------
#
# `_adb_carry_rows` returns its rows on stdout and is called inside `$( )`, so an `adb_info` line
# there was captured into the caller's variable and then silently filtered by the receipt renderer.
# Every "ownership relinquished" and "carried unverified" message was invisible.
diag_home="$work/diag"; rm -rf "$diag_home"; mkdir -p "$diag_home/.claude"
echo '{"model":"opus"}' > "$diag_home/.claude/settings.json"
HOME="$diag_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
jq 'del(.sandbox.enabled)' "$diag_home/.claude/settings.json" > "$work/dg.json" && mv "$work/dg.json" "$diag_home/.claude/settings.json"
HOME="$diag_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >"$work/diag.log" 2>&1
_diag_ok=1
grep -qi "relinquish" "$work/diag.log" && ok \
  || { _diag_ok=0; bad "the operator must be TOLD that ownership was relinquished — the message is the only signal that a safety-relevant state changed"; }
[ "$(grep -c "^leaf$ADB_TAB" "$diag_home/.claude/.adb-settings-owned" || true)" -eq 0 ] && ok \
  || { _diag_ok=0; bad "...and the rows must still be dropped"; }
# THE EVIDENCE GOES WITH THE FAILURE: `$work` is deleted on exit, so an unshown log is a red nobody
# can explain afterwards.
[ "$_diag_ok" -eq 1 ] || { printf '  --- the --no-sandbox run said:\n'; sed 's/^/  | /' "$work/diag.log"
  printf '  --- and left this record:\n'; sed 's/^/  | /' "$diag_home/.claude/.adb-settings-owned" 2>&1
  ls -la "$diag_home/.claude" 2>&1 | sed 's/^/  | /'; } >&2
# EVERY diagnostic in that function, not only the one the fixture above happens to reach. The
# behavioural check proves one message escapes the capture; a diagnostic added later without `>&2`
# would be swallowed exactly as these five were, and nothing would say so. The set is closed and
# enumerable, so it is asserted rather than trusted.
[ "$(awk '/^_adb_carry_rows\(\) \{/{i=1} i && /adb_info/ && !/>&2$/{n++} i && /^}/{exit} END{print n+0}' \
     "$ROOT/install.sh")" -eq 0 ] && ok \
  || bad "every adb_info inside _adb_carry_rows must redirect to stderr — its stdout is its return value, so a diagnostic there is captured into the caller's rows and dropped"
fi

if check_block the-merge-s-absence-rule-has-exactly-one; then
# --- the merge's absence rule has exactly ONE spelling ---------------------------------------------
#
# `def present` is pinned by a mutation row. A second copy defined EARLIER in common.sh was matched
# first by that row, which silently stopped testing the merge and reported green — the guard was
# disarmed by a duplicate, not by an edit to the thing it guards.
[ "$(grep -c 'def present(\$p)' "$ROOT/scripts/lib/common.sh")" -eq 1 ] && ok \
  || bad "common.sh must define \`present\` exactly once — a second copy is matched first by the mutation row pinning the merge's, disarming it"
fi

if check_block an-unreadable-receipt-is-not-an-absent-o the-version-probe-three-outcomes-driven; then
# --- an UNREADABLE receipt is not an absent one ---------------------------------------------------
#
# `-f` is true for a file with mode 000 or a denying ACL, so a receipt that exists and cannot be
# read reported disposition `none`; the owned-rows readers answered `[]`, the remove pass pruned
# nothing, and uninstall published the unchanged settings, DELETED the receipt and reported
# success. Every sandbox key stayed installed with nothing left able to remove them — permanent,
# silent, and reported as a clean uninstall. `status-swallowed`.
unread="$work/unreadable"; rm -rf "$unread"; mkdir -p "$unread/.claude"
echo '{"model":"opus"}' > "$unread/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$unread" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
chmod 000 "$unread/.claude/.adb-settings-owned"
HOME="$unread" bash "$ROOT/uninstall.sh" --agent claude >"$work/unread.log" 2>&1 && \
  bad "an uninstall that could not read the ownership receipt must FAIL, not report success" || ok
[ -f "$unread/.claude/.adb-settings-owned" ] && ok \
  || bad "...and must KEEP the receipt — it is the only thing that can prove which keys are ours"
jq -e '.sandbox.enabled == true' "$unread/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "...and must not have half-removed the keys it could not prove ownership of"
grep -qi "cannot be read" "$work/unread.log" && ok \
  || bad "...and must say the RECEIPT could not be read"
# ...and it refuses BEFORE anything is unlinked, because the root-doc link may be that receipt's
# only proof and this run cannot tell. Warning and carrying on removed the proof and then relied on
# the settings cleanup to succeed — which is the retryable failure the stamp exists to survive.
[ -L "$unread/.claude/CLAUDE.md" ] && ok \
  || bad "...and must unlink NOTHING: the link may be that receipt's only proof of ownership, and this run cannot tell"
grep -qi "settings.json could not be read as a single JSON value" "$work/unread.log" && \
  bad "...and must not blame settings.json — that is a different failure with a different remedy" || ok
# ...and the retry works once it is readable again, which is what makes the refusal a hold and not a wall.
chmod 600 "$unread/.claude/.adb-settings-owned"
HOME="$unread" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1 && ok \
  || bad "the retry must succeed once the receipt is readable"
jq -e '.sandbox == null' "$unread/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "...and must then remove the keys it held on to"
fi

if check_block an-unreadable-receipt-is-refused-by-the the-version-probe-three-outcomes-driven; then
# --- an unreadable receipt is refused by the ROW reader too, not only by the disposition ----------
#
# `_adb_owned_rows` answered zero rows for a receipt it could not open, and zero rows is a
# legitimate answer — so an established opt-out or version skip published a readable,
# OWNERSHIP-FREE receipt over it while every sandbox key stayed installed. Measured before the fix:
# 4 leaf rows became 0 and the keys became permanently unremovable.
ur="$work/unreadrows"; rm -rf "$ur"; mkdir -p "$ur/.claude"
echo '{"model":"opus"}' > "$ur/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$ur" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
ur_before="$(grep -c "^leaf$ADB_TAB" "$ur/.claude/.adb-settings-owned")"
[ "$ur_before" -gt 0 ] && ok || bad "precondition: the fixture must have owned rows to lose"
chmod 000 "$ur/.claude/.adb-settings-owned"
HOME="$ur" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >"$work/ur.log" 2>&1 && \
  bad "an opt-out over a receipt that could not be READ must fail, not publish an ownership-free replacement" || ok
stub "2.1.100 (Claude Code)"
HOME="$ur" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >"$work/ur2.log" 2>&1 && \
  bad "a version skip over an unreadable receipt must fail for the same reason" || ok
chmod 600 "$ur/.claude/.adb-settings-owned"
[ "$(grep -c "^leaf$ADB_TAB" "$ur/.claude/.adb-settings-owned")" -eq "$ur_before" ] && ok \
  || bad "...and every owned row must survive both attempts"
# ...while a receipt that is merely ABSENT, or a path occupied by something that is not a file, is
# zero rows and goes on to fail at the publish and SAY so. Only a regular file can hold rows.
fi

if check_block a-damaged-disposition-is-not-none-either the-version-probe-three-outcomes-driven an-unreadable-receipt-is-not-an-absent-o; then
# --- a damaged disposition is not `none` either ---------------------------------------------------
#
# The unreadable case had a twin: a receipt that reads fine but whose `disposition` line is missing
# or unrecognised. `none` means "nobody has written a receipt", and every reader turns that into
# zero owned rows — so uninstall pruned nothing, published the unchanged settings, deleted the last
# record of which keys were ours and reported success.
dd="$work/damaged"; rm -rf "$dd"; mkdir -p "$dd/.claude"
echo '{"model":"opus"}' > "$dd/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$dd" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
grep -v '^disposition' "$dd/.claude/.adb-settings-owned" > "$work/dd.tmp" && mv "$work/dd.tmp" "$dd/.claude/.adb-settings-owned"
HOME="$dd" bash "$ROOT/uninstall.sh" --agent claude >"$work/dd.log" 2>&1 && \
  bad "an uninstall against a receipt whose disposition is damaged must FAIL, not report success" || ok
[ -f "$dd/.claude/.adb-settings-owned" ] && ok \
  || bad "...and must KEEP it — its leaf rows are the only record of which keys are ours"
jq -e '.sandbox.enabled == true' "$dd/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "...and must leave the keys it could not prove ownership of alone"
# DAMAGED AND UNREADABLE ARE DIFFERENT REMEDIES, so they are different messages. Sending an
# operator to fix permissions on a file that is already readable wastes the one hint they get.
grep -qi "disposition" "$work/dd.log" && ok \
  || bad "...and must name the damaged disposition line, not send the operator to fix permissions"
grep -qi "could not be READ" "$work/dd.log" && \
  bad "...and must not report a readable-but-damaged receipt as unreadable" || ok
# THE DISTINCTION IS THE MERGE'S, so it is asked of the merge. Since round 51 the removal path refuses a
# damaged count before reaching it, which is a second route to the same message — and a rule whose only
# witness is a message another guard also prints cannot be observed failing.
_mm="$work/mergestatus"; rm -rf "$_mm"; mkdir -p "$_mm"
adb_claude_settings_leaf_rows "$PAYLOAD" "$(adb_claude_settings_leaves "$PAYLOAD" | jq -cs .)" \
  | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" "$(adb_sha256 "$PAYLOAD")" > "$_mm/receipt"
chmod 000 "$_mm/receipt"
printf '{"model":"opus"}\n' > "$_mm/settings.json"
_mmr=0; adb_claude_settings_merge "$_mm/settings.json" "$PAYLOAD" "$_mm/receipt" --remove >/dev/null 2>&1 || _mmr=$?
chmod 600 "$_mm/receipt"
printf 'not json\n' > "$_mm/bad.json"
_mms=0; adb_claude_settings_merge "$_mm/bad.json" "$PAYLOAD" "$_mm/receipt" --remove >/dev/null 2>&1 || _mms=$?
[ "$_mmr" = 20 ] && [ "$_mms" = 2 ] && ok \
  || bad "the merge must answer an unreadable RECEIPT 20 and unparseable SETTINGS 2 — collapsed to one status, no caller can name the damaged disposition line (receipt $_mmr, settings $_mms)"
grep -qi "cannot be read" "$work/unread.log" && ok \
  || bad "...while a genuinely unreadable one must still say exactly that"
fi

if check_block the-lock-is-the-owner-file-so-a-write-th; then
# --- the lock is the OWNER FILE, so a write that fails is an acquisition that failed --------------
#
# `mkdir` succeeded and the owner write did not, and the unchecked redirection returned success:
# the run proceeded believing it held the lock, while `adb_update_unlock` found no token matching
# its own and deliberately left the DIRECTORY behind. Every later settings operation was then
# refused until the stale interval elapsed. A full filesystem, a quota or an ACL is enough; the
# fixture uses a umask that makes the new directory unwritable, which needs no privileges.
lo="$work/lockowner"; rm -rf "$lo"; mkdir -p "$lo"
( umask 777; _adb_take_lock "$lo/lk" ) 2>/dev/null && \
  bad "taking the lock must FAIL when its owner file cannot be written — the token is the lock" || ok
[ -e "$lo/lk" ] && \
  bad "...and must not leave the directory behind: it can never be released, so it refuses every later run" || ok
fi

if check_block a-signal-may-not-land-between-the-two-pu; then
# --- a signal may not land BETWEEN the two publications -------------------------------------------
#
# The settings and the receipt are published separately. The armed handlers release the lock and
# exit immediately — right everywhere else, and here it would leave the new sandbox values
# installed with no ownership record AND skip the rollback, which is worse than the interruption it
# handles. Deferred, not ignored: the signal is honoured the moment the pair is complete.
sd="$work/deferhome"; rm -rf "$sd"; mkdir -p "$sd/.claude"
rm -f "$work/defer.after" "$work/defer.past"
HOME="$sd" bash -c '
  . "'"$ROOT"'/scripts/lib/common.sh"
  adb_settings_lock_take || exit 9
  adb_settings_lock_defer_signals
  kill -TERM $$
  : > "'"$work"'/defer.after"
  adb_settings_lock_resume_signals
  : > "'"$work"'/defer.past"
'
sd_rc=$?
[ -f "$work/defer.after" ] && ok \
  || bad "a signal arriving mid-transaction must be DEFERRED — the second publication has to complete"
[ -f "$work/defer.past" ] && \
  bad "...and must then be honoured, not swallowed: nothing after the resume may run" || ok
[ "$sd_rc" -eq 143 ] && ok || bad "...and must exit with the signal's own status (got $sd_rc)"
[ -e "$(adb_settings_lock_path "$sd")" ] && \
  bad "...and must still release the lock on its way out" || ok
fi

if check_block a-no-jq-provenance-refresh-that-could-no the-merge-s-verdicts-under-the-all-or-no; then
# --- a no-jq provenance refresh that could not publish is not a tolerated skip --------------------
#
# 3 means "no jq, nothing was written, come back later", which is true of the settings and false of
# the ownership proof: when clone B takes over from clone A without jq and the refresh fails, B's
# root link is paired with a receipt naming A. Uninstalling from B then removes the link and stops,
# and the retry it advises refuses the settings as A's.
#
# A STRUCTURAL PIN, and the reason is the same one that forced the others in this file — stated
# once here because it keeps recurring: the lock, the receipt and the receipt's temp file all live
# in ~/.claude, so every way of making the receipt publish fail (an unwritable directory) fails the
# LOCK's mkdir first and the run refuses before it reaches this branch at all. A fixture that tries
# anyway does not exercise it; it exits 1 somewhere else and passes for the wrong reason, which is
# how the first version of this guard was written and why it is not written that way now.
awk '/uninstall from that clone instead/{f=1} f && /^        return 1   # provenance-broken$/{print "fails"; exit} f && /return 3/{exit}' \
  "$ROOT/install.sh" | grep -q fails && ok \
  || bad "a provenance refresh that could not be published must FAIL, not return the tolerated no-jq skip — the root link names this clone while the receipt names another, and that pairing is what a later uninstall depends on"
grep -qF 'NOT THE TOLERATED SKIP' "$ROOT/install.sh" && ok \
  || bad "...and must say why it is not the ordinary no-jq case"
fi

if check_block the-other-transactions-defer-too; then
# --- the OTHER transactions defer too --------------------------------------------------------------
#
# Three more pairs of durable writes were outside the deferral the write path got: the refusal that
# also prunes a retired key (settings, then a receipt that stops claiming it), the uninstall side
# (settings, then the receipt is deleted), and the hook wiring (entries, then their receipt). Each
# leaves a receipt describing a state the file no longer has.
#
# Driven on the MECHANISM rather than by racing a signal into each branch: the library call is what
# every one of them shares, and it is proven above to hold a signal and honour it at the boundary.
# What is asserted per site is that the branch is inside a deferral at all — see the pins below.
# PINNED ON THE CODE, NOT ON THE COMMENT. The first version of these three greps matched the
# explanatory comment above each deferral — so deleting the `adb_settings_lock_defer_signals` call
# and leaving the prose would have kept them green, which is the failure mode this file has already
# recorded once. What each asserts now is the ORDER: the deferral is reached before the first
# durable write of its pair.
# ANCHORED ON A CALL, here and in every scan of these helpers below. Unanchored, a COMMENT naming the
# helper satisfied them: the note in unwire_settings' no-op branch sits before the real deferral, so
# a row deleting the deferral left two of these printing `ok` and their witnesses never fired.
awk '/retired="\$\(_adb_result_field/{f=1}
     f && /^[[:space:]]*adb_settings_lock_defer_signals/{print "ok"; exit}
     f && /adb_publish_json "\$rtmp2" "\$settings"/{exit}' "$ROOT/install.sh" | grep -q ok && ok \
  || bad "the refusal-that-prunes branch must defer signals BEFORE it publishes the pruned settings — the receipt that stops claiming the retired leaf is its second write"
awk '/^unwire_settings\(\)/{f=1}
     f && /^[[:space:]]*adb_settings_lock_defer_signals/{print "ok"; exit}
     f && /adb_publish_json "\$tmp" "\$settings"/{exit}' "$ROOT/uninstall.sh" | grep -q ok && ok \
  || bad "uninstall must defer signals BEFORE it publishes the rewritten settings — the receipt removal is its second write"
awk '/^wire_hooks\(\)/{f=1}
     f && /^[[:space:]]*adb_settings_lock_defer_signals/{print "ok"; exit}
     f && /adb_publish_json "\$tmp" "\$settings"/{exit}' "$ROOT/install.sh" | grep -q ok && ok \
  || bad "the hook wiring must defer signals BEFORE it publishes settings.json — its wiring receipt is the second write of the pair"
# ...and the prune-abort path, which returns from the middle of the transaction, must resume.
awk '/return 1   # prune-abort/{if (prev !~ /^[[:space:]]*adb_settings_lock_resume_signals/) {print "leaked"; exit}} {prev=$0}' \
  "$ROOT/install.sh" | grep -q leaked && \
  bad "the prune-abort return sits inside the deferral — it must resume on the way out or the signal is held for the rest of the run" || ok
fi

if check_block an-operational-failure-is-never-a-semant; then
# --- an OPERATIONAL failure is never a semantic answer ------------------------------------------------
#
# The class this suite has now met at nine sites: a command substitution or a predicate whose
# failure is indistinguishable from a legitimate result. `jq -e` is the sharpest case — it answers
# **1 for false and 5 for an error**, and code that tests only "non-zero" reads a dead process as a
# considered "no".
#
# Each of these is one site where that difference decides whether ownership survives.
awk '/^_adb_carry_rows\(\)/{f=1}
     f && /if ! proved="\$\(printf/{print "ok"; exit}
     f && /^}/{exit}' "$ROOT/install.sh" | grep -q ok && ok \
  || bad "the pruned-count read must be checked before it is normalised — an empty value normalises to 0, which reads as every recorded key having diverged and publishes a rowless receipt"
awk '/^_adb_report_settings\(\)/{f=1}
     f && /if ! names="\$\(printf/{print "ok"; exit}
     f && /^}/{exit}' "$ROOT/install.sh" | grep -q ok && ok \
  || bad "the bucket reporter must distinguish an empty bucket from a failed read — on the refusal path its `kept` line is the last thing that ever names an edited obsolete key"
# THE ROW PREDICATES, ASSERTED BEHAVIOURALLY (#471). This was two greps — a count of THREE
# `case $? in 0) ;; 1) continue ;; *) return 20 ;; esac` predicates and a count of ZERO bare
# `|| continue` spellings — and both pinned a SPELLING the per-row `jq -e` loop had. The readers
# now ask one jq for the whole receipt, so neither string can occur, and the two greps fail in
# OPPOSITE ways: the count-of-three would go red (0 != 3) and send the reader to look for a
# predicate that no longer exists, while the count-of-zero would go green forever, scanning for a
# string nothing can write. Neither is a check of the property. What they stood for is the
# semantics, so the semantics is what is checked here, on both readers and in both directions —
# strictly stronger, because a spelling pin cannot see a rewrite that keeps the spelling and
# breaks the meaning.
_rp="$work/rowpred"; rm -rf "$_rp"; mkdir -p "$_rp"
# A row the predicate REJECTS is skipped, and the rows around it survive.
printf 'disposition\tinstalled\nleaf\t["sandbox",1]\ttrue\nleaf\t["sandbox","enabled"]\ttrue\n' > "$_rp/r"
_rpout="$(adb_claude_settings_receipt_leaves "$_rp/r")"; _rprc=$?
[ "$_rprc" -eq 0 ] && [ "$_rpout" = "$(printf '["sandbox","enabled"]\ttrue')" ] && ok \
  || bad "a leaf row the predicate REJECTS must be skipped while its neighbours survive — dropping the read instead loses every leaf after it (rc $_rprc)"
# A row the predicate CANNOT EVALUATE refuses the whole read: a leaf we cannot prove is ours is one
# we must not silently stop owning.
printf 'disposition\tinstalled\nleaf\tnot-json\ttrue\nleaf\t["sandbox","enabled"]\ttrue\n' > "$_rp/r"
adb_claude_settings_receipt_leaves "$_rp/r" >/dev/null 2>&1; _rprc=$?
[ "$_rprc" -eq 20 ] && ok \
  || bad "a leaf row the predicate could not EVALUATE must refuse the whole read (20), not read as a rejected row — conflating them drops a valid row, so the merge owns fewer leaves and uninstall leaves the live key behind (rc $_rprc)"
# ...and the container reader splits the two the same way, which is the predicate the first pass missed.
printf 'disposition\tinstalled\ncontainer\t[]\ncontainer\t["sandbox"]\n' > "$_rp/r"
_rpout="$(adb_claude_settings_receipt_containers "$_rp/r")"; _rprc=$?
[ "$_rprc" -eq 0 ] && [ "$_rpout" = '["sandbox"]' ] && ok \
  || bad "a container row the predicate REJECTS must be skipped while its neighbours survive (rc $_rprc)"
# A GOOD ROW AFTER THE BAD ONE, deliberately: with the bad row last, a reader that evaluates
# per line still exits 5 on its final input and the refusal looks correct. The defect only shows
# when a later row succeeds after an earlier one errored.
printf 'disposition\tinstalled\ncontainer\tnot-json\ncontainer\t["ok"]\n' > "$_rp/r"
adb_claude_settings_receipt_containers "$_rp/r" >/dev/null 2>&1; _rprc=$?
[ "$_rprc" -eq 20 ] && ok \
  || bad "a container row the predicate could not EVALUATE must refuse the whole read (20) — the same masking, the same consequence for a container this install created (rc $_rprc)"
# A ROW ON THE FIRST LINE IS STILL A ROW. Real receipts open with `disposition`, so every fixture
# here has a header and none of them would notice a reader that silently dropped line 1 — which is
# exactly what `-n` prevents, and what a reader without it does.
printf 'leaf\t["first"]\t1\nleaf\t["second"]\t2\n' > "$_rp/r"
_rpout="$(adb_claude_settings_receipt_leaves "$_rp/r")"; _rprc=$?
[ "$_rprc" -eq 0 ] && [ "$(printf '%s\n' "$_rpout" | wc -l | tr -d ' ')" = 2 ] && ok \
  || bad "a leaf row on the receipt's FIRST line must be read, not lost because it is the first line (rc $_rprc)"
printf 'container\t["first"]\ncontainer\t["second"]\n' > "$_rp/r"
_rpout="$(adb_claude_settings_receipt_containers "$_rp/r")"; _rprc=$?
[ "$_rprc" -eq 0 ] && [ "$(printf '%s\n' "$_rpout" | wc -l | tr -d ' ')" = 2 ] && ok \
  || bad "a container row on the receipt's FIRST line must be read even as the first line (rc $_rprc)"

# A FIELD HOLDING TWO JSON VALUES IS REFUSED, NOT SKIPPED (#471, D110). The per-row `jq -e` form
# fed each field to jq as a STREAM, so `["a"] []` was two values and the predicate's verdict was
# the LAST one — and a leaf VALUE of `true false` was accepted outright, recording a row whose
# value no reader can reproduce. `fromjson` takes one value, so both now refuse the read. This is
# a behaviour change on malformed input and is deliberate: a field we cannot read as one value is
# one we cannot prove we own.
printf 'disposition\tinstalled\ncontainer\t["a"] []\ncontainer\t["ok"]\n' > "$_rp/r"
adb_claude_settings_receipt_containers "$_rp/r" >/dev/null 2>&1; _rprc=$?
[ "$_rprc" -eq 20 ] && ok \
  || bad "a container path holding TWO JSON values must refuse the read (20) — as a stream its verdict was the last value's, which is not a verdict on the row (rc $_rprc)"
printf 'disposition\tinstalled\nleaf\t["a"]\ttrue false\n' > "$_rp/r"
adb_claude_settings_receipt_leaves "$_rp/r" >/dev/null 2>&1; _rprc=$?
[ "$_rprc" -eq 20 ] && ok \
  || bad "a leaf VALUE holding two JSON values must refuse the read (20) — it used to be ACCEPTED, recording ownership of a value no reader can reproduce (rc $_rprc)"

# A REFUSED READ EMITS NO ROWS AT ALL. The per-row loop printed each good row as it went, so a
# refusal that fired on row 5 still left rows 1-4 on stdout — a truncated answer beside a failure
# code, which is the one shape a caller that forgets the status acts on. Every caller in this repo
# does check it, so this is a tightening rather than a fix; it is asserted so it stays one.
printf 'disposition\tinstalled\nleaf\t["ok"]\t1\nleaf\tnot-json\ttrue\n' > "$_rp/r"
_rpout="$(adb_claude_settings_receipt_leaves "$_rp/r" 2>/dev/null)"; _rprc=$?
[ "$_rprc" -eq 20 ] && [ -z "$_rpout" ] && ok \
  || bad "a refused leaf read must emit NOTHING, not the rows it had already accepted — a partial prefix beside a refusal is a truncated answer (rc $_rprc, out [$_rpout])"
# ...and the PATH is judged before the VALUE, so a row that fails the path predicate is skipped
# without its unparseable value ever being reached.
printf 'disposition\tinstalled\nleaf\t["a",1]\t{{{\nleaf\t["ok"]\t1\n' > "$_rp/r"
_rpout="$(adb_claude_settings_receipt_leaves "$_rp/r")"; _rprc=$?
[ "$_rprc" -eq 0 ] && [ "$_rpout" = "$(printf '["ok"]\t1')" ] && ok \
  || bad "a row rejected on its PATH must never be refused on its VALUE — the order decides whether a bad neighbour costs one row or the whole receipt (rc $_rprc)"
awk '/^unwire_settings\(\)/{f=1}
     f && /\[ "\$_nochange" -gt 1 \]/{print "ok"; exit}
     f && /^}/{exit}' "$ROOT/uninstall.sh" | grep -q ok && ok \
  || bad "the no-op comparison must tell an execution error from an inequality — treating both as a difference republishes an unchanged document, which turns a settings.json symlink into a regular file"
awk '/_lrkept="\$\(printf/{f=1}
     f && /\[ "\$_grc" -gt 1 \]/{print "ok"; exit}
     f && /adb_publish_json/{exit}' "$ROOT/uninstall.sh" | grep -q ok && ok \
  || bad "the legacy filter must be run and checked on its own — inside a brace group its status is discarded, so a failed grep publishes a receipt with every leaf row destroyed"
# ...and the currency wrapper, which cannot tell the two downgrade cases apart and must therefore
# not promise the one that is sometimes false.
grep -q "if the sandbox keys are still in settings.json afterwards they are no longer owned" \
  "$ROOT/scripts/lib/currency-lib.sh" && ok \
  || bad "the exit-9 message must hold whether or not ownership was also relinquished: this wrapper discards baseline's output by design and reads only the exit code, so it cannot detect the mixed case"
awk '/^    9\)/{f=1} f && /\$out/{print "bad"; exit} f && /^    5\)/{exit}' \
  "$ROOT/scripts/lib/currency-lib.sh" | grep -q bad && \
  bad "...and must not reach for baseline's prose to find out: the outcome contract here is the EXIT CODE, and \$out is not in scope in that arm" || ok
fi

if check_block and-a-caller-that-ignores-the-status-is; then
# --- ...and a CALLER that ignores the status is the same defect one level out ----------------------
#
# Round 30 gave three of these functions a non-zero return. Round 31's findings are the callers that
# do not look at it, which is the same class arriving from the other side: the failure is reported
# and then discarded, so the run continues on the benign branch anyway.
#
# NEITHER reader may be fed straight into a heredoc: there its status is unobservable, the loop
# walks whatever arrived, and a partial or empty array leaves the function returning 0.
[ "$(grep -c 'done <<EOF' "$ROOT/scripts/lib/common.sh")" -ge 2 ] && \
  [ "$(grep -c '^\$(adb_claude_settings_receipt' "$ROOT/scripts/lib/common.sh")" -eq 0 ] && ok \
  || bad "no receipt reader may be substituted directly inside a heredoc — its status is discarded there, and a merge run against fewer ownership rows deletes the receipt afterwards and strands the keys"
grep -q 'return "$_rrc"   # leaves-reader-status' "$ROOT/scripts/lib/common.sh" && ok \
  || bad "the leaves reader's status must be captured and checked before the loop that consumes it"
grep -q 'return "$_crrc"   # containers-reader-status' "$ROOT/scripts/lib/common.sh" && ok \
  || bad "the containers reader's status must be captured and checked before the loop that consumes it"
# The installer must keep the merge's THREE answers apart. 20 and 21 name the receipt; collapsing
# them sends the operator to restore a settings.json that was never the problem.
grep -q 'return 1   # merge-unreadable-receipt' "$ROOT/install.sh" && \
  grep -q 'return 1   # merge-damaged-receipt' "$ROOT/install.sh" && ok \
  || bad "install must report an unreadable receipt (20) and a damaged one (21) as themselves, as the uninstall path already does — restoring a valid settings.json cannot fix either"
# The refusal path may not proceed past a report it could not make: the receipt it writes next
# carries no rows, so that line is the last thing that ever names an edited obsolete key.
grep -q 'return 1   # refusal-kept-unreadable' "$ROOT/install.sh" && ok \
  || bad "a refusal whose kept-list could not be read must stop with the existing record untouched, not replace it with one that remembers nothing"
# BOTH uninstall branches, and the second pair was NOT reported — found by sweeping the class
# across the file rather than visiting the site the finding named.
grep -q 'return 1   # noop-kept-unreadable' "$ROOT/uninstall.sh" && ok \
  || bad "when nothing was pruned, an unreadable kept-list must keep the receipt: every recorded leaf was edited and all of them stay active"
grep -q 'return 1   # published-kept-unreadable' "$ROOT/uninstall.sh" && ok \
  || bad "after the settings are published, an unreadable kept-list must still keep the receipt — aborting cannot un-publish, but the record is what names the values left active"
# ANCHORED ON THE BARE SPELLING. The first attempt matched `if ! names="$(...` too and so fired on
# the fix itself — a guard that cannot tell the defect from its repair checks nothing.
[ "$(grep -c '^[[:space:]]*names="\$(printf' "$ROOT/uninstall.sh")" -eq 0 ] && \
  [ "$(grep -c 'if ! names="\$(printf' "$ROOT/uninstall.sh")" -eq 3 ] && ok \
  || bad "all three bucket reads in uninstall must be checked, and none may still be spelled bare — the bare form is the masking itself"
fi

if check_block a-predicate-whose-own-output-is-the-answ; then
# --- a PREDICATE whose own output is the answer, and the readers behind it -------------------------
#
# `jq -e` takes the FILTER'S OUTPUT as its predicate. Decoding a value and testing IT therefore
# conflates a legitimate falsey leaf with a rejected row: probed on jq-1.7.1, `printf false | jq -e .`
# exits 1, exactly like a malformed path. `type` is a non-empty string for every JSON value, so it
# is truthy for all of them and 1 cannot arise.
# BEHAVIOURAL since #471. This grepped for the per-row `printf '%s' "$v" | jq -e 'type'` spelling,
# and the per-row loop is gone — a grep for a string that cannot occur is a guard that scans
# nothing and reports exactly what a clean run reports. The property is unchanged, so it is the
# property that is checked: every falsey JSON value is a legitimate leaf and must survive.
_pv="$work/predval"; rm -rf "$_pv"; mkdir -p "$_pv"
{ printf 'disposition\tinstalled\n'
  printf 'leaf\t["a"]\tfalse\n'
  printf 'leaf\t["b"]\tnull\n'
  printf 'leaf\t["c"]\t0\n'
  printf 'leaf\t["d"]\t""\n'; } > "$_pv/r"
_pvout="$(adb_claude_settings_receipt_leaves "$_pv/r")"; _pvrc=$?
[ "$_pvrc" -eq 0 ] && [ "$(printf '%s\n' "$_pvout" | wc -l | tr -d ' ')" = 4 ] && ok \
  || bad "the recorded-value check must validate PARSEABILITY, not truthiness — a leaf of false or null is valid JSON, and discarding its row loses the ownership evidence for a key uninstall then leaves in place"
[ "$(grep -c "jq -e \. >/dev/null" "$ROOT/scripts/lib/common.sh")" -eq 0 ] && ok \
  || bad "...and no bare \`jq -e .\` may survive there, which is the conflation itself"
# The row COUNT reads a checked reader: in a pipeline the status is the grep's, and `|| true`
# discards even that.
grep -q 'return "$_rrrc"   # carry-rows-reader-status' "$ROOT/install.sh" && ok \
  || bad "the carried-row count must check the reader before counting it — a partial count reads as operator divergence and publishes a rowless receipt while every installed key still matches"
[ "$(grep -c 'adb_claude_settings_receipt_leaves "$receipt" | grep -c' "$ROOT/install.sh")" -eq 0 ] && ok \
  || bad "...and the reader may not be piped straight into a counter, which is the masking itself"
# THE BLOCKED PATH'S COMPARISON, the mirror of the one in unwire_settings. Same predicate, same two
# codes, opposite file — fixed on one side only until this assertion existed.
grep -q 'return 1   # blocked-compare-unanswerable' "$ROOT/install.sh" && ok \
  || bad "the refusal's document comparison must tell an execution error from a difference — reading both as a change moves the receipt aside and writes on a path that determined nothing"
# An uninterpretable ownership record is not a report of "not pending".
grep -q 'return "$_disprc" ;;   # pending-unanswerable' "$ROOT/bin/baseline" && ok \
  || bad "an unreadable (20) or damaged (21) receipt must travel out of adb_settings_pending, not collapse into the status the caller reads as nothing-to-do"
grep -q 'return 22 ;;   # settings-unanswerable' "$ROOT/bin/baseline" && ok \
  || bad "an unanswerable intactness comparison must not fall through to be decided on the payload digest, which cannot speak for rows nobody could compare"
[ "$(grep -c 'adb_settings_unreadable_record "\$[A-Z]*SPRC"; exit 1' "$ROOT/bin/baseline")" -eq 2 ] && ok \
  || bad "both adb_settings_pending call sites must fail loud on 20/21 — reporting a healthy install over a record nothing could interpret is the defect"
fi

if check_block a-guard-that-kills-the-shell-and-a-reade; then
# --- a GUARD THAT KILLS THE SHELL, and a reader that cannot say why it found nothing ---------------
#
# BEHAVIOURAL, not a grep. Both globals are assigned on exactly one path, every entry point runs
# `set -u`, and the EXIT trap calls `adb_settings_lock_drop` — so a read reached before that path
# terminated the process on the way out of a failure the caller was about to report. Run it.
bash -c 'set -uo pipefail; . "$1/scripts/lib/common.sh"; adb_settings_lock_resume_signals' _ "$ROOT" >/dev/null 2>&1 && ok \
  || bad "resuming signals before any deferral must RETURN, not terminate the shell — under set -u an unset _ADB_SIGNAL_PENDING killed the uninstaller instead of letting it report the incomplete run"
bash -c 'set -uo pipefail; . "$1/scripts/lib/common.sh"; adb_settings_lock_drop' _ "$ROOT" >/dev/null 2>&1 && ok \
  || bad "dropping a lock that was never taken must RETURN, not terminate the shell — this one runs from the EXIT trap, so it fires on every failure path"
# THE SOURCE READER ANSWERS TWO DIFFERENT QUESTIONS WITH TWO CODES. 1 is "no source row", which is
# the legacy receipt some callers are FOR; 20 is "the search could not be performed", which is
# evidence of nothing.
grep -q 'return 20   # source-search-failed' "$ROOT/scripts/lib/common.sh" && ok \
  || bad "the source reader must tell a failed search from an absent row — one code for both let a failed-takeover state consume another clone's receipt and the settings it owns"
[ "$(cat "$ROOT/uninstall.sh" "$ROOT/bin/baseline" | grep -c 'adb_claude_settings_receipt_source "[^"]*" 2>/dev/null || true')" -eq 0 ] && ok \
  || bad "...and no caller may still swallow it with \`|| true\`, which is the conflation itself"
grep -q 'return 1   # stamp-source-unreadable' "$ROOT/uninstall.sh" && ok \
  || bad "the provenance stamp must stop when the receipt could not be searched — it unlinks the root doc a few lines later, and the link is the only other proof"
grep -q 'return 1   # cleanup-source-unreadable' "$ROOT/uninstall.sh" && ok \
  || bad "sandbox cleanup must stop when the receipt could not be searched, rather than falling back to the link snapshot"
grep -q 'return 20   # source-unanswerable' "$ROOT/bin/baseline" && ok \
  || bad "the currency check must not read a failed source search as 'no source' — a record naming another clone would pass the foreign-source guard as ours"
# A ZERO-BYTE RECEIPT IS ABSENT. `disposition` already says so; this branch did not.
grep -q 'if \[ -s "\$_lr" \] && _lrbody=' "$ROOT/uninstall.sh" && ok \
  || bad "a zero-byte receipt must be treated as absent, not stamped — stamping makes it non-empty with no disposition, which the reader then rejects as DAMAGED on every retry over a record that owned nothing"
# The HOOK half of the no-op comparison, which the settings half was fixed for and this was not.
grep -q 'elif \[ "\$_hkrc" -gt 1 \]; then' "$ROOT/uninstall.sh" && ok \
  || bad "the hook removal's comparison must tell an execution error from a difference — an elif chain published the staged document on a failed compare, reformatting a file we did not change and replacing a settings.json symlink with a regular file"
fi

if check_block round-34-an-open-that-failed-a-publisher; then
# --- round 34: an OPEN that failed, a publisher that deletes, and two answers wearing one code -----
#
# BEHAVIOURAL. A receipt that cannot be OPENED must refuse, not report "no rows": the merge would
# otherwise uninstall with no owned leaves, delete the receipt, and strand every sandbox key.
_ro="$work/openfail"; rm -rf "$_ro"; mkdir -p "$_ro"
printf 'disposition\tinstalled\nleaf\t["sandbox","enabled"]\ttrue\n' > "$_ro/r"
chmod 000 "$_ro/r"
_lrc=0; bash -c '. "$1/scripts/lib/common.sh"; adb_claude_settings_receipt_leaves "$2" >/dev/null 2>&1' _ "$ROOT" "$_ro/r" || _lrc=$?
[ "$_lrc" -eq 20 ] && ok || bad "an unreadable receipt must make the leaf reader refuse (20), not answer zero rows — the merge then owns nothing and deletes the record"
_crc=0; bash -c '. "$1/scripts/lib/common.sh"; adb_claude_settings_receipt_containers "$2" >/dev/null 2>&1' _ "$ROOT" "$_ro/r" || _crc=$?
[ "$_crc" -eq 20 ] && ok || bad "...and the container reader with it — the same masking, the same consequence for a container this install created"
chmod 600 "$_ro/r"
_orc=0; bash -c '. "$1/scripts/lib/common.sh"; adb_claude_settings_receipt_leaves "$2" >/dev/null 2>&1' _ "$ROOT" "$_ro/r" || _orc=$?
[ "$_orc" -eq 0 ] && ok || bad "...and a READABLE receipt must still be read — a refusal that fires on the healthy case is worse than the masking"
grep -q 'return 20   # receipt-open-failed-leaves' "$ROOT/scripts/lib/common.sh" && \
  grep -q 'return 20   # receipt-open-failed-containers' "$ROOT/scripts/lib/common.sh" && ok \
  || bad "both receipt readers must check the read before iterating it"
# ANCHORED, for the reason the deferral scans were: unanchored it matched the COMMENTS above each
# reader, which quote the old spelling to explain it — a guard a comment can satisfy, this time
# failing on a clean tree instead of passing on a broken one.
[ "$(grep -c '^[[:space:]]*done < "\$receipt" || true' "$ROOT/scripts/lib/common.sh")" -eq 0 ] && ok \
  || bad "...and neither may still absorb the open failure with \`done < \$receipt || true\`, which is the masking itself"

# BEHAVIOURAL. The publisher deletes a zero-byte temp by design; the rollback's pre-image is a
# byte-for-byte copy of the original, and a zero-byte original is a legitimate thing to restore.
_pe="$work/emptypub"; rm -rf "$_pe"; mkdir -p "$_pe"
: > "$_pe/tmp"; printf '{"a":1}' > "$_pe/dest"
bash -c '. "$1/scripts/lib/common.sh"; adb_publish_json "$2/tmp" "$2/dest" --allow-empty' _ "$ROOT" "$_pe" >/dev/null 2>&1 \
  && [ -f "$_pe/dest" ] && [ ! -s "$_pe/dest" ] && ok \
  || bad "adb_publish_json --allow-empty must publish a zero-byte pre-image — without it the rollback's own restore is rejected AND deleted, leaving the sandbox keys applied with no receipt"
: > "$_pe/tmp2"; printf '{"a":1}' > "$_pe/dest2"
bash -c '. "$1/scripts/lib/common.sh"; adb_publish_json "$2/tmp2" "$2/dest2"' _ "$ROOT" "$_pe" >/dev/null 2>&1 \
  && bad "...and WITHOUT the opt-in a zero-byte temp must still be refused: that guard catches a truncated write" \
  || { [ ! -e "$_pe/tmp2" ] && [ -s "$_pe/dest2" ] && ok \
       || bad "...and the refusal must remove the temp and leave the destination untouched"; }
grep -q 'adb_publish_json "$pre" "$settings" --allow-empty' "$ROOT/install.sh" && ok \
  || bad "the rollback must restore its pre-image with the empty-capable publish"

# An `installed` receipt owns EVERY shipped leaf, because the fragment applies whole or not at all.
grep -q 'return 23   # installed-rows-incomplete' "$ROOT/scripts/lib/common.sh" && ok \
  || bad "an installed receipt that lost leaf rows must be reported as an ERROR and PRESERVED — 23, not 1: divergence sends it through the self-heal, which discards the rows it does list"
# ...and the settings file's own error is not the receipt's.
grep -q 'return 22 ;;   # settings-unanswerable' "$ROOT/bin/baseline" && ok \
  || bad "an unreadable or malformed settings.json must not be reported as a receipt error — repairing a valid receipt cannot unblock the update"
[ "$(grep -c '2\[0-9\]) adb_settings_unreadable_record' "$ROOT/bin/baseline")" -eq 2 ] && ok \
  || bad "...and both pending call sites must accept the settings-file code"
fi

if check_block round-35-a-release-that-lied-a-signal-dr; then
# --- round 35: a release that lied, a signal dropped in the handoff, and a record not to reconcile -
#
# BEHAVIOURAL. An `owner` file we cannot READ is not somebody else's lock: treating it as a mismatch
# dropped the token, reported a clean release and left the directory standing, after which every
# settings operation is refused until the stale interval expires.
_lt="$work/locktest"; rm -rf "$_lt"; mkdir -p "$_lt"
_lrc=0
bash -c '. "$1/scripts/lib/common.sh"; adb_update_lock "$2" || exit 9; chmod 000 "$2/owner"; adb_update_unlock "$2"' \
  _ "$ROOT" "$_lt/lock" >/dev/null 2>&1 || _lrc=$?
[ "$_lrc" -eq 1 ] && ok \
  || bad "releasing a lock whose owner file cannot be read must FAIL (1), not report success — the wrappers trust that success and finish while the lock is still there (got $_lrc)"
[ -d "$_lt/lock" ] && ok || bad "...and the lock directory must still be there, since nothing proved it was ours to remove"
chmod 600 "$_lt/lock/owner" 2>/dev/null
_arc=0; bash -c '. "$1/scripts/lib/common.sh"; adb_update_unlock "$2/nosuch"' _ "$ROOT" "$_lt" >/dev/null 2>&1 || _arc=$?
[ "$_arc" -eq 0 ] && ok \
  || bad "...but a lock that is ABSENT is released: the EXIT trap calls this after an ordinary release and must not report a failure (got $_arc)"
grep -q 'return 1   # lock-owner-unreadable' "$ROOT/scripts/lib/common.sh" && ok \
  || bad "the owner read must be captured and checked, not collapsed into the token comparison"

# The handlers are re-armed BEFORE the pending signal is read, or a signal arriving in the handoff
# is written by the still-deferred handler and thrown away by the very next assignment.
awk '/^adb_settings_lock_resume_signals\(\) \{/{f=1}
     f && /^[[:space:]]*local pending=/{print "read-first"; exit}
     f && /^[[:space:]]*_adb_arm_lock_traps/{print "armed-first"; exit}
     f && /^}/{exit}' "$ROOT/scripts/lib/common.sh" | grep -q armed-first && ok \
  || bad "resume must re-arm the handlers BEFORE it reads the pending signal — read first, and a Ctrl-C arriving in that window is stored by the deferred handler and cleared unseen, so the run continues into the writes that follow"

# An incomplete `installed` receipt is reported and preserved, never reconciled.
grep -q 'return 23 ;;  # receipt-incomplete' "$ROOT/bin/baseline" && ok \
  || bad "the incomplete-receipt code must reach the caller intact, so the update fails loud instead of self-healing over it"
fi

if check_block round-36-the-completeness-question-every round-34-an-open-that-failed-a-publisher; then
# --- round 36: the completeness question every mutator must ask, and three swallowed statuses -----
#
# BEHAVIOURAL. An `installed` receipt whose recorded digest IS this payload but which has lost a
# shipped leaf must stop the MERGE, not just `bin/baseline` — install.sh and uninstall.sh reach the
# merge directly, and acting on that record strands the leaves it does list.
_ic="$work/incomplete"; rm -rf "$_ic"; mkdir -p "$_ic"
{ printf 'disposition installed\nversion 9.9.9\nfloor %s\npayload %s\n' "$FLOOR" "$(adb_sha256 "$PAYLOAD")"
  adb_claude_settings_leaf_rows "$PAYLOAD" "$(adb_claude_settings_leaves "$PAYLOAD" | jq -c -s . | jq -c '.[1:]')" \
    | grep "^leaf$ADB_TAB"; } > "$_ic/r"
cp "$PAYLOAD" "$_ic/settings.json"
_icrc=0; adb_claude_settings_merge "$_ic/settings.json" "$PAYLOAD" "$_ic/r" >/dev/null 2>&1 || _icrc=$?
[ "$_icrc" -eq 23 ] && ok \
  || bad "the merge itself must refuse an incomplete installed receipt (23) — install.sh and uninstall.sh call it directly and would otherwise replace all surviving ownership with a rowless refusal (got $_icrc)"
# ...and `--remove` must STILL ignore the payload: that is what keeps a truncated fragment from
# stranding a receipt-owned key. The uninstaller asks the question itself instead.
_rmrc=0; adb_claude_settings_merge "$_ic/settings.json" "$PAYLOAD" "$_ic/r" --remove >/dev/null 2>&1 || _rmrc=$?
[ "$_rmrc" -eq 0 ] && ok \
  || bad "--remove must not consult the payload for completeness — a fragment that is missing or malformed must never block a removal (got $_rmrc)"
grep -q 'return 1   # remove-rows-incomplete' "$ROOT/uninstall.sh" && ok \
  || bad "...so the uninstaller must ask it before removing, refusing ONLY on 23"
[ "$(grep -c '_adb_claude_settings_rows_complete' "$ROOT/scripts/lib/common.sh")" -ge 3 ] && ok \
  || bad "the completeness question needs ONE home called by both the currency check and the merge"

# A receipt fault is not a settings-file fault.
[ "$(grep -c 'case "$_orc" in 0) ;; 20|21) return "$_orc" ;;' "$ROOT/scripts/lib/common.sh")" -eq 2 ] && ok \
  || bad "an unreadable (20) or damaged (21) receipt must keep its own code out of leaves_intact — folded into 2 it is rendered as 22, which tells the operator to repair a settings.json that is fine"
grep -q '20|21) return $? ;;' "$ROOT/bin/baseline" && ok \
  || bad "...and the currency check must carry those codes out rather than absorbing them"

# A lock we cannot read the owner of is never broken.
grep -q 'return 1   # lock-owner-unreadable-break' "$ROOT/scripts/lib/common.sh" && ok \
  || bad "the stale-lock breaker must distinguish a missing owner record from an unreadable one — empty reads as 'no live holder', so it broke a lock whose process was still running"

# A failed hook rewrite is an incomplete uninstall.
[ "$(grep -c 'rc=1   # hook-\(publish\|filter\)-failed' "$ROOT/uninstall.sh")" -eq 2 ] && ok \
  || bad "a hook rewrite that failed must set the accumulated status — the manifest links are already gone, so exit 0 prints Uninstalled while settings.json still runs commands that no longer exist"

# The three bucket lists are read before the transaction.
grep -q 'return 1   # buckets-unreadable' "$ROOT/install.sh" && ok \
  || bad "the wrote/pruned/kept lists must be read BEFORE the receipt is published — .kept is the only thing naming a retired leaf the operator edited, and the new receipt no longer records it"
fi

if check_block round-37-skips-own-rows-too-hup-is-termi; then
# --- round 37: skips own rows too, HUP is terminating, and an occupied path is not an absent one --
#
# BEHAVIOURAL. A skip PRESERVES the previous install's ownership rows, so one lost while the digest
# is current strands its key exactly as under `installed`.
_sk="$work/skipincomplete"; rm -rf "$_sk"; mkdir -p "$_sk"
{ printf 'disposition skipped-optout\nversion 9.9.9\nfloor %s\npayload %s\n' "$FLOOR" "$(adb_sha256 "$PAYLOAD")"
  adb_claude_settings_leaf_rows "$PAYLOAD" "$(adb_claude_settings_leaves "$PAYLOAD" | jq -c -s . | jq -c '.[1:]')" \
    | grep "^leaf$ADB_TAB"; } > "$_sk/r"
_skrc=0; _adb_claude_settings_rows_complete "$_sk/r" "$PAYLOAD" || _skrc=$?
[ "$_skrc" -eq 23 ] && ok \
  || bad "an ownership-bearing skip that lost a leaf row must answer 23 — uninstall would remove the survivors, delete the receipt, and leave the omitted key applied with no owner (got $_skrc)"
# ...but a first-time skip installed nothing and legitimately records nothing.
printf 'disposition skipped-optout\nversion 9.9.9\nfloor %s\npayload %s\n' "$FLOOR" "$(adb_sha256 "$PAYLOAD")" > "$_sk/r0"
_sk0=0; _adb_claude_settings_rows_complete "$_sk/r0" "$PAYLOAD" || _sk0=$?
[ "$_sk0" -eq 0 ] && ok \
  || bad "a ROWLESS skip must stay valid — it never installed anything, and refusing it would block every first-time opt-out and below-floor run (got $_sk0)"
# ...and `installed` with no rows is still the damaged record, not a first-time anything.
printf 'disposition installed\nversion 9.9.9\nfloor %s\npayload %s\n' "$FLOOR" "$(adb_sha256 "$PAYLOAD")" > "$_sk/ri"
_ski=0; _adb_claude_settings_rows_complete "$_sk/ri" "$PAYLOAD" || _ski=$?
[ "$_ski" -eq 23 ] && ok \
  || bad "a rowless INSTALLED receipt must still answer 23 — the rowless carve-out is for skips only (got $_ski)"

# HUP is a terminating signal and must be armed, deferred and disarmed with the other two.
grep -q "trap 'adb_settings_lock_drop; exit 129' HUP" "$ROOT/scripts/lib/common.sh" && ok \
  || bad "HUP must be armed alongside TERM and INT — a closed terminal kills the shell between the two writes of a transaction"
grep -q "trap '_ADB_SIGNAL_PENDING=129' HUP" "$ROOT/scripts/lib/common.sh" && ok \
  || bad "...and DEFERRED with them, or the transaction it interrupts leaves keys with no ownership evidence"
grep -q 'trap - EXIT TERM INT HUP' "$ROOT/scripts/lib/common.sh" && ok \
  || bad "...and disarmed with them, or a released lock leaves a handler behind"

# An occupied non-regular receipt path is not an absent receipt.
grep -q 'return 1   # receipt-not-regular' "$ROOT/uninstall.sh" && ok \
  || bad "a receipt path occupied by a directory must fail the uninstall — read as absent it prints Uninstalled with every key applied, and no later install can publish a replacement"
fi

if check_block round-38-a-document-the-run-cannot-see-i round-35-a-release-that-lied-a-signal-dr; then
# --- round 38: a document the run cannot SEE is not a document that is not there ------------------
#
# BEHAVIOURAL. `-s` is false for a symlink whose non-empty target cannot be statted, exactly as for an
# absent or empty file; every site that used it as "nothing there" acted on a document it could not
# read. The classifier must keep the supported cases apart from the one to refuse.
_ds="$work/docstate"; rm -rf "$_ds"; mkdir -p "$_ds/locked" "$_ds/open"
printf '{"a":1}' > "$_ds/locked/s.json"; printf '{"a":1}' > "$_ds/open/s.json"; : > "$_ds/open/empty.json"
printf '{"a":1}' > "$_ds/open/unr.json"; chmod 000 "$_ds/open/unr.json"; chmod 000 "$_ds/locked"
ln -s "$_ds/locked/s.json" "$_ds/traversal_denied"; ln -s "$_ds/open/nowhere.json" "$_ds/dangling"
ln -s "nowhere-rel.json" "$_ds/open/dangling_relative"; ln -s "$_ds/open/empty.json" "$_ds/empty_link"
mkdir "$_ds/a_directory"; : > "$_ds/plain_empty"; printf '{"a":1}' > "$_ds/plain_present"
_dsq() { adb_settings_doc_state "$_ds/$1"; }
[ "$(_dsq traversal_denied)" = inaccessible ] && ok \
  || bad "a link whose target cannot be statted must be INACCESSIBLE, not dangling — read as absent, the installer replaced it with a file hiding the original settings (got $(_dsq traversal_denied))"
[ "$(_dsq dangling)" = dangling ] && ok \
  || bad "a genuinely dangling link must stay DANGLING — the installer supports it by merging against {} (got $(_dsq dangling))"
[ "$(_dsq open/dangling_relative)" = dangling ] && ok \
  || bad "...including a RELATIVE one, resolved against the link's own directory (got $(_dsq open/dangling_relative))"
[ "$(_dsq open/unr.json)" = inaccessible ] && ok \
  || bad "an unreadable regular file must be INACCESSIBLE, not present (got $(_dsq open/unr.json))"
[ "$(_dsq a_directory)" = inaccessible ] && ok || bad "a directory at the path must be INACCESSIBLE (got $(_dsq a_directory))"
[ "$(_dsq empty_link)" = empty ] && [ "$(_dsq plain_empty)" = empty ] && ok || bad "a zero-byte document, linked or not, must be EMPTY"
[ "$(_dsq plain_present)" = present ] && ok || bad "a readable non-empty document must be PRESENT"
[ "$(_dsq no_such_path)" = absent ] && ok || bad "nothing at the path must be ABSENT"
chmod 700 "$_ds/locked"; chmod 600 "$_ds/open/unr.json"

# Every site that used `-s` as "nothing there" now refuses an unseeable document instead.
grep -q 'return 1 ;;   # settings-inaccessible-install' "$ROOT/install.sh" && ok \
  || bad "the installer must refuse an inaccessible settings.json rather than merge against {} and replace it"
grep -q 'return 22 ;;   # carry-settings-inaccessible' "$ROOT/install.sh" && ok \
  || bad "carrying ownership must not relinquish on an inaccessible document — the keys come back unowned when access returns"
grep -q 'return 1 ;;   # settings-inaccessible-remove' "$ROOT/uninstall.sh" && ok \
  || bad "uninstall must keep the receipt when the document cannot be inspected"
grep -q 'return 2 ;;   # settings-inaccessible-intact' "$ROOT/scripts/lib/common.sh" && ok \
  || bad "an unseeable document is UNANSWERABLE, not provably gone — diverged schedules a self-heal against a file nobody could read"

# The payload digest is computed before anything is written, and never replaced by `-`.
grep -q 'return 1   # digest-unavailable-install' "$ROOT/install.sh" && \
  grep -q 'return 1   # digest-unavailable-refusal' "$ROOT/install.sh" && ok \
  || bad "both receipt writers must stop when the payload digest cannot be computed — a '-' digest reads as pending and loops every update"
grep -qF 'adb_sha256 "$payload" 2>/dev/null || printf' "$ROOT/install.sh" && \
  bad "...and no '-' fallback for the payload digest may survive in install.sh" || ok

# The post-heal classifiers fail loud on a receipt they cannot read.
grep -q '# downgrade-read-failed' "$ROOT/bin/baseline" && grep -q '# refusal-read-failed' "$ROOT/bin/baseline" && ok \
  || bad "a receipt the heal published but this process cannot read must end the update loud — answering 'not downgraded' or 'not refused' loses exit 9 and exit 7"
fi

if check_block round-39-completeness-judged-against-the and-a-caller-that-ignores-the-status-is round-35-a-release-that-lied-a-signal-dr; then
# --- round 39: completeness judged against the receipt itself, and three more unseen reads ------------
#
# BEHAVIOURAL. The receipt records how many leaf rows it wrote, IN ITS HEADER, so completeness no
# longer depends on the payload that happens to be checked out — the digest gate that turned the
# check off after every routine pull is no longer what decides it.
_lc="$work/leafcount"; rm -rf "$_lc"; mkdir -p "$_lc"
adb_claude_settings_leaf_rows "$PAYLOAD" "$(adb_claude_settings_leaves "$PAYLOAD" | jq -cs .)" \
  | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" "$(adb_sha256 "$PAYLOAD")" > "$_lc/full"
[ "$(adb_claude_settings_leaf_count "$_lc/full")" = "$(grep -c "^leaf$ADB_TAB" "$_lc/full")" ] && ok \
  || bad "the rendered receipt must record in its header exactly how many leaf rows it wrote"
awk -v n=0 '/^leaf\t/ && n==0 {n=1; next} {print}' "$_lc/full" \
  | sed 's/^payload .*/payload 0000000000000000000000000000000000000000000000000000000000000000/' > "$_lc/lost_changed"
_lcr=0; _adb_claude_settings_rows_complete "$_lc/lost_changed" "$PAYLOAD" || _lcr=$?
[ "$_lcr" -eq 23 ] && ok \
  || bad "a receipt that lost a leaf row must answer 23 EVEN WHEN THE PAYLOAD HAS SINCE CHANGED — gating on the digest let a routine pull switch the check off, and uninstall then stranded the missing key (got $_lcr)"
{ cat "$_lc/full"; printf 'leaf%s["sandbox","network","strictAllowlist"]%strue\n' "$ADB_TAB" "$ADB_TAB"; } > "$_lc/extra"
_lce=0; _adb_claude_settings_rows_complete "$_lc/extra" "$PAYLOAD" || _lce=$?
[ "$_lce" -eq 21 ] && ok \
  || bad "a row beyond the recorded count is DAMAGE (21) — the renderer counts every row it writes, so uninstall would delete whatever live value the surplus names (got $_lce)"
# Recorded under a DIFFERENT digest: while it is current the identity check answers too, and the count is
# then no longer the only thing that can catch this.
adb_claude_settings_leaf_rows "$PAYLOAD" '[]' \
  | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" 0000000000000000000000000000000000000000000000000000000000000000 > "$_lc/installed_zero"
_lcz=0; _adb_claude_settings_rows_complete "$_lc/installed_zero" "$PAYLOAD" || _lcz=$?
[ "$_lcz" -eq 23 ] && ok || bad "an installed receipt recording 'leaves 0' must answer 23 — the installer never writes one (got $_lcz)"
sed 's/^leaves .*/leaves 4x/' "$_lc/full" > "$_lc/malformed"
_lcm=0; adb_claude_settings_leaf_count "$_lc/malformed" >/dev/null 2>&1 || _lcm=$?
[ "$_lcm" -eq 21 ] && ok || bad "a malformed leaf count is DAMAGE (21), not a legacy receipt (got $_lcm)"
cp "$_lc/full" "$_lc/unreadable"; chmod 000 "$_lc/unreadable"
_lcu=0; adb_claude_settings_leaf_count "$_lc/unreadable" >/dev/null 2>&1 || _lcu=$?; chmod 600 "$_lc/unreadable"
[ "$_lcu" -eq 20 ] && ok || bad "an unreadable receipt must make the count reader refuse (20), not read as having no count (got $_lcu)"
grep -q 'return 2   # legacy-hash-unanswerable' "$ROOT/scripts/lib/common.sh" && ok \
  || bad "on the legacy path a payload that cannot be hashed is UNANSWERABLE, not complete"

# BEHAVIOURAL. A receipt PATH this run cannot resolve is not an absent receipt.
_rp="$work/receiptpath"; rm -rf "$_rp"; mkdir -p "$_rp/locked"
cp "$_lc/full" "$_rp/locked/r"; ln -s "$_rp/locked/r" "$_rp/inaccessible"; chmod 000 "$_rp/locked"
_rpi=0; adb_claude_settings_disposition "$_rp/inaccessible" >/dev/null 2>&1 || _rpi=$?; chmod 700 "$_rp/locked"
[ "$_rpi" -eq 20 ] && ok \
  || bad "a receipt symlink whose target is inaccessible must answer 20, not 'none' — read as absent, a rowless refusal replaced the link and every installed key became unremovable (got $_rpi)"
ln -s "$_rp/nowhere" "$_rp/dangling"
_rpd=0; adb_claude_settings_disposition "$_rp/dangling" >/dev/null 2>&1 || _rpd=$?
[ "$_rpd" -eq 20 ] && ok || bad "a dangling receipt link must answer 20, not 'none' (got $_rpd)"

# The currency reader fails loud on a payload it cannot hash, and the rollback never loses a link.
grep -q 'return 24   # payload-unhashable' "$ROOT/bin/baseline" && grep -q 'if \[ "$1" = "24" \]' "$ROOT/bin/baseline" && ok \
  || bad "a payload that cannot be hashed must be 24 with its own remedy — 'not pending' reported stale protections as current"
grep -q 'return 1   # link-target-unreadable' "$ROOT/install.sh" && ok \
  || bad "a settings link whose target cannot be read must be refused before anything is published — the rollback would restore only the bytes behind it"
fi

if check_block round-40-distinct-paths-a-row-count-that and-a-caller-that-ignores-the-status-is round-39-completeness-judged-against-the; then
# --- round 40: distinct paths, a row count that refuses, the carry path, and a stale-lock race ------
#
# BEHAVIOURAL. Rows net out at the count when a missing leaf is replaced by a duplicate; distinct
# paths do not.
_d1="$(grep -m1 "^leaf$ADB_TAB" "$_lc/full")"; _d2="$(grep "^leaf$ADB_TAB" "$_lc/full" | sed -n 2p)"
# Under a changed digest, for the same reason as installed_zero above.
awk -v a="$_d1" -v b="$_d2" '$0==a {print b; next} {print}' "$_lc/full" | sed 's/^payload .*/payload 0000000000000000000000000000000000000000000000000000000000000000/' > "$_lc/dup"
_dup=0; _adb_claude_settings_rows_complete "$_lc/dup" "$PAYLOAD" || _dup=$?
[ "$_dup" -eq 23 ] && ok \
  || bad "a missing row replaced by a duplicate of another must answer 23 — the rows net out at the count, the distinct paths do not (got $_dup)"

# BEHAVIOURAL. A receipt link that does not resolve is not a receipt with no rows.
_rl="$work/rowcountlink"; rm -rf "$_rl"; mkdir -p "$_rl/.claude" "$_rl/locked"
cp "$_lc/full" "$_rl/locked/r"; ln -s "$_rl/locked/r" "$_rl/.claude/.adb-settings-owned"; chmod 000 "$_rl/locked"
_rli=0; _rlo="$(HOME="$_rl" bash -c '. "$1/scripts/lib/common.sh"
  eval "$(sed -n "/^adb_settings_row_count() {/,/^}/p" "$1/bin/baseline")"; adb_settings_row_count' _ "$ROOT")" || _rli=$?
chmod 700 "$_rl/locked"
[ "$_rli" -eq 20 ] && ok \
  || bad "an unresolvable receipt link must make the row count refuse (20), not read as zero rows (got rc=$_rli out='$_rlo')"
# EVERY CALLER, not a fixed number of them: a count pinned here goes stale the first time a call site
# is added, and the added one is exactly the unguarded one this rule exists to catch.
_rcall="$(grep -c 'adb_settings_row_count)"' "$ROOT/bin/baseline")"
_rguard="$(grep -c 'adb_settings_row_count)" || { adb_settings_unreadable_record 20; exit 1; }' "$ROOT/bin/baseline")"
[ "$_rcall" -gt 0 ] && [ "$_rcall" = "$_rguard" ] && ok \
  || bad "every caller of the row count must fail loud on its refusal — assigned inside a substitution, the status is otherwise simply lost (guarded $_rguard of $_rcall)"

# BEHAVIOURAL. The carry path refuses an unresolved receipt link, and ONLY that: a directory must stay
# zero rows so the publish fails and names the real problem, which "could not be read" would not.
_or="$work/ownedrows"; rm -rf "$_or"; mkdir -p "$_or/a_dir"; ln -s "$_or/nowhere" "$_or/dangling"
_orq() { bash -c '. "$1/scripts/lib/common.sh"; eval "$(sed -n "/^_adb_owned_rows() {/,/^}/p" "$1/install.sh")"; _adb_owned_rows "$2" >/dev/null' _ "$ROOT" "$1"; }
_ord=0; _orq "$_or/dangling" || _ord=$?
[ "$_ord" -eq 20 ] && ok \
  || bad "an unresolved receipt link must refuse (20) on the carry path — read as zero rows, a skip published a rowless receipt over it (got $_ord)"
_ora=0; _orq "$_or/a_dir" || _ora=$?
[ "$_ora" -eq 0 ] && ok \
  || bad "a directory at the receipt path must stay ZERO ROWS, so the publish fails and names the real problem (got $_ora)"
fi

if check_block round-41-identity-when-the-count-holds-a and-a-caller-that-ignores-the-status-is round-39-completeness-judged-against-the; then
# --- round 41: identity when the count holds, an incomplete record never carried, the lock in place --
#
# BEHAVIOURAL. Count and distinct paths can both hold while the receipt records the WRONG paths — one
# shipped leaf replaced by a path the payload does not ship. While the recorded digest is this payload's
# the identity is checkable, and a shipped leaf with no row answers 23.
_s1="$(grep -m1 "^leaf$ADB_TAB" "$_lc/full")"
awk -v a="$_s1" -v t="$ADB_TAB" '$0==a {print "leaf" t "[\"sandbox\",\"network\",\"strictAllowlist\"]" t "true"; next} {print}' \
  "$_lc/full" > "$_lc/substituted"
_sub=0; _adb_claude_settings_rows_complete "$_lc/substituted" "$PAYLOAD" || _sub=$?
[ "$_sub" -eq 23 ] && ok \
  || bad "a receipt whose count holds but which records a path the payload does not ship in place of one it does must answer 23 while the digest is current — uninstall strands the shipped key it omits (got $_sub)"

# BEHAVIOURAL. An incomplete record is kept, never carried: carrying proves only the rows that survive,
# and the new header then counts those, publishing the loss as a consistent receipt.
_cr="$work/carryincomplete"; rm -rf "$_cr"; mkdir -p "$_cr"; cp "$PAYLOAD" "$_cr/settings.json"
awk -v n=0 '/^leaf\t/ && n==0 {n=1; next} {print}' "$_lc/full" > "$_cr/lost"
_crq() { bash -c '. "$1/scripts/lib/common.sh"
  for fn in _adb_owned_rows _adb_carry_handover _adb_carry_rows; do eval "$(sed -n "/^${fn}() {/,/^}/p" "$1/install.sh")"; done
  _adb_carry_rows "$2" "$3" "$4"' _ "$ROOT" "$@"; }
_crr=0; _cro="$(_crq "$_cr/lost" "$_cr/settings.json" "$PAYLOAD" 2>/dev/null)" || _crr=$?
[ "$_crr" -eq 23 ] && [ -z "$_cro" ] && ok \
  || bad "carrying ownership must refuse a record that has lost a leaf row (23) and carry nothing — carried, its survivors were republished under a header counting only them (got $_crr, $(printf '%s' "$_cro" | grep -c '^leaf') rows)"
_cfo="$(_crq "$_lc/full" "$_cr/settings.json" "$PAYLOAD" 2>/dev/null)"
[ "$(printf '%s\n' "$_cfo" | grep -c "^leaf$ADB_TAB")" = "$(grep -c "^leaf$ADB_TAB" "$_lc/full")" ] && ok \
  || bad "...while a complete record still carries every row"
# ...and live settings that DO NOT PARSE are an operational failure, not divergence. The merge probe is the
# only check that reads them; the completeness question reads the receipt, and a receipt it cannot read
# or classify is refused there too, so this is the case that proves the probe's refusal on its own.
printf '{"sandbox": {"enabled": true,\n' > "$_cr/broken.json"
_cbr=0; _cbo="$(_crq "$_lc/full" "$_cr/broken.json" "$PAYLOAD" 2>/dev/null)" || _cbr=$?
[ "$_cbr" -ne 0 ] && [ -z "$_cbo" ] && ok \
  || bad "carrying against live settings that do not parse must refuse and keep the record — relinquished, a skip publishes a rowless receipt while the keys stay installed (got $_cbr)"

# BEHAVIOURAL. A stale-lock break happens IN PLACE under `$lock/.claim`, and every owner write — a fresh
# take's included — holds that claim. Each interleaving is made to happen on cue by shadowing `mkdir` (or
# `mv`) at the call that opens its window.
_bl="$work/breaker"; rm -rf "$_bl"; mkdir -p "$_bl"
_mkstale() { rm -rf "$1"; mkdir "$1"; printf '999999 1\n' > "$1/owner"; touch -t 200001010000 "$1"; }
_lkq() { bash -c '. "$1/scripts/lib/common.sh"; L="$2"; eval "$3"; printf "%s|%s" "$?" "$_ADB_LOCK_TOKEN"' _ "$ROOT" "$1" "$2"; }
_mkstale "$_bl/control"
_ctl="$(_lkq "$_bl/control" '_ADB_LOCK_STALE_SECS=1; adb_update_lock "$L"')"
[ "${_ctl%%|*}" = 0 ] && [ -n "${_ctl#*|}" ] && [ ! -e "$_bl/control/.claim" ] && ok \
  || bad "a stale lock with a dead holder must still be broken and taken, its claim released (got $_ctl)"
# Three contenders. B has judged the lock stale; before B's claim, A breaks the same lock and holds it;
# C arrives next. Renamed away, the path stood vacant for C, and two owner records were live at once.
_mkstale "$_bl/raced"
_rcd="$(_lkq "$_bl/raced" '_ADB_LOCK_STALE_SECS=1
  mkdir() { if [ "$1" = "$L/.claim" ] && [ -z "${_raced:-}" ]; then _raced=1; ( adb_update_lock "$L" ); fi; command mkdir "$@"; }
  adb_update_lock "$L"')"
_c3="$(_lkq "$_bl/raced" 'adb_update_lock "$L"')"
_n3="$(find "$_bl/raced" -name owner | wc -l | tr -d ' ')"
[ "${_rcd%%|*}" = 1 ] && [ -z "${_rcd#*|}" ] && [ "${_c3%%|*}" = 1 ] && [ "$_n3" = 1 ] \
  && [ "$(cat "$_bl/raced/owner" 2>/dev/null)" != "999999 1" ] && ok \
  || bad "a breaker must stand down when its claim finds another record than the one it judged stale, and the next contender must find the lock held — never two live owners (B $_rcd, C $_c3, owner records $_n3)"
_mkstale "$_bl/held"; mkdir "$_bl/held/.claim"; touch -t 200001010000 "$_bl/held"
_hld="$(_lkq "$_bl/held" '_ADB_LOCK_STALE_SECS=1; adb_update_lock "$L"')"
[ "${_hld%%|*}" = 1 ] && [ -z "${_hld#*|}" ] && [ "$(cat "$_bl/held/owner" 2>/dev/null)" = "999999 1" ] && ok \
  || bad "a stale lock another breaker has already claimed must be left to it — two breakers each writing an owner both proceed (got $_hld)"
rm -rf "$_bl/fresh"
_frs="$(_lkq "$_bl/fresh" 'mkdir() { command mkdir "$@" || return; if [ "$1" = "$L" ]; then command mkdir "$L/.claim"; fi; }
  adb_update_lock "$L"')"
[ "${_frs%%|*}" = 1 ] && [ -z "${_frs#*|}" ] && [ ! -e "$_bl/fresh/owner" ] && [ -d "$_bl/fresh/.claim" ] && ok \
  || bad "a fresh take must not write an owner while a breaker holds the claim (got $_frs)"
rm -rf "$_bl/over"
_ovr="$(_lkq "$_bl/over" 'mkdir() { command mkdir "$@" || return; if [ "$1" = "$L" ]; then touch -t 200001010000 "$L"; ( _ADB_LOCK_STALE_SECS=1; adb_update_lock "$L" ); fi; }
  adb_update_lock "$L"')"
[ "${_ovr%%|*}" = 1 ] && [ -z "${_ovr#*|}" ] && [ "$(find "$_bl/over" -name owner | wc -l | tr -d ' ')" = 1 ] && [ ! -e "$_bl/over/.claim" ] && ok \
  || bad "a fresh take must stand down when a breaker has already published an owner into its directory (got $_ovr)"
rm -rf "$_bl/unpub"
_unp="$(_lkq "$_bl/unpub" 'mv() { return 1; }; _adb_take_lock "$L"')"
[ "${_unp%%|*}" = 1 ] && [ -z "${_unp#*|}" ] && [ ! -e "$_bl/unpub" ] && ok \
  || bad "taking the lock must FAIL when its owner record cannot be published, leaving nothing behind — the token is the lock (got $_unp)"

# BEHAVIOURAL. The operational failure the finding names happens AFTER the receipt looked fine, so the
# classifier cannot see it: the file is readable. `grep` is shadowed to fail exactly as an I/O error
# would — the classifier does not use it — and the count must refuse rather than come back as a number.
# Without this, the mode-000 fixture above was caught by the classifier first and the check on grep's
# own status was never reached, so disabling it stayed GREEN.
_gf="$work/grepfail"; rm -rf "$_gf"; mkdir -p "$_gf/.claude"; cp "$_lc/full" "$_gf/.claude/.adb-settings-owned"
_gfr=0; _gfo="$(HOME="$_gf" bash -c '. "$1/scripts/lib/common.sh"
  eval "$(sed -n "/^adb_settings_row_count() {/,/^}/p" "$1/bin/baseline")"
  grep() { return 2; }
  adb_settings_row_count' _ "$ROOT")" || _gfr=$?
[ "$_gfr" -eq 20 ] && [ -z "$_gfo" ] && ok \
  || bad "a grep that fails on a readable receipt must make the row count refuse (20) — reached after the file looked fine, an absorbed failure became a fabricated count (got rc=$_gfr out='$_gfo')"
fi

if check_block the-merge-result-is-read-through-one-che the-merge-s-verdicts-under-the-all-or-no and-a-caller-that-ignores-the-status-is round-41-identity-when-the-count-holds-a; then
# --- the merge result is read through ONE checked reader --------------------------------------------
#
# Every field here decides something: the verdict picks the branch, the counts gate messages, the
# names are the operator's only record. A command substitution turns a failed `jq` into an EMPTY
# STRING that reads as a legitimate answer — and an empty verdict fell through to the WRITE path
# over a refusing merge, publishing an `installed` receipt with no rows and the current digest, so
# no later update ever retried the policy.
grep -q '_adb_result_field() {' "$ROOT/install.sh" && ok \
  || bad "the merge result must be read through one checked helper, not by unchecked command substitution at each site"
# EVERY FIELD THROUGH THE HELPER. Counted as call sites rather than by hunting the old spelling: an
# unchecked read left beside the helper is precisely the defect the helper exists to remove.
[ "$(grep -c '_adb_result_field "\$result"' "$ROOT/install.sh")" -ge 4 ] && ok \
  || bad "...and every field must go through it — the verdict, the blockers, the diverged count and the retirement list are four separate reads and each one decides something"
grep -qE "jq -r '\.verdict'" "$ROOT/install.sh" && \
  bad "...with no unchecked read left beside it: reading .verdict directly is what let an empty string fall through to the write path" || ok
awk '/verdict="\$\(_adb_result_field/{f=1}
     f && /write\|refuse\|remove\)/{print "ok"; exit}
     f && /if \[ "\$verdict" = refuse \]/{exit}' "$ROOT/install.sh" | grep -q ok && ok \
  || bad "...and the verdict must be one of the KNOWN values before the write path is taken — that branch publishes keys and must be chosen, not fallen into"
# ...and the row writer's path enumerations, which fail the same way one level out. EVERY GUARD,
# COUNTED — written, created and (#462) satisfied — and the pin watches the `|| return 1`, not the
# assignment, which survives the mutation that deletes the guard.
[ "$(awk '/^adb_claude_settings_leaf_rows\(\)/{f=1} f && /_paths="\$\(printf/ && /\|\| return 1/{n++} f && /^}/{exit} END{print n+0}' \
     "$ROOT/scripts/lib/common.sh")" -eq 3 ] && ok \
  || bad "every leaf-row enumeration must be captured AND checked before any row is printed — inside the heredoc a failed jq walks zero paths and the writer still returns 0"
fi

if check_block and-so-is-each-leaf-value-one-level-down round-41-identity-when-the-count-holds-a; then
# --- and so is EACH LEAF VALUE, one level down -------------------------------------------------------
#
# The arrays were fixed one level up; each value inside them was still extracted by an unchecked
# command substitution. A `jq` that failed emitted `leaf<TAB><path><TAB>` with an empty value and
# the writer still returned 0 — every reader discards a malformed row, so the written leaf had no
# owner at all: uninstall could not remove it, and the matching payload digest stopped later
# updates from repairing the ownership.
lv="$work/leafvalue"; rm -rf "$lv"; mkdir -p "$lv"
echo '{"sandbox":{"enabled":true}}' > "$lv/payload.json"
lv_out="$(adb_claude_settings_leaf_rows "$lv/payload.json" '[["sandbox","enabled"]]')"
[ "$lv_out" = "leaf${ADB_TAB}[\"sandbox\",\"enabled\"]${ADB_TAB}true" ] && ok \
  || bad "a leaf row must carry its value: got [$lv_out]"
# A path the payload does not have is a legitimate `null`, NOT a failure — the check must tell an
# extraction that failed from a value that is legitimately null, or every absent path aborts.
adb_claude_settings_leaf_rows "$lv/payload.json" '[["nope","missing"]]' >/dev/null 2>&1 && ok \
  || bad "a path yielding null must still emit a row — jq prints 'null', which is a value, not a failure"
# ...and the row writer must REFUSE rather than emit an empty value.
awk '/^adb_claude_settings_leaf_rows\(\)/{f=1}
     f && /v="\$\(jq -c --argjson path/{print "ok"; exit}
     f && /^}/{exit}' "$ROOT/scripts/lib/common.sh" | grep -q ok && ok \
  || bad "each leaf value must be captured before the row is printed — inline, a failed jq becomes an empty field and the writer still returns 0"
awk '/^adb_claude_settings_leaf_rows\(\)/{f=1}
     f && /\[ -z "\$v" \]/{print "ok"; exit}
     f && /^}/{exit}' "$ROOT/scripts/lib/common.sh" | grep -q ok && ok \
  || bad "...and an empty extraction must fail the writer, since that is exactly what the failure looks like"
fi

if check_block the-merge-s-decision-is-read-back-and-ch round-41-identity-when-the-count-holds-a; then
# --- the merge's decision is read back and CHECKED before anything is published ----------------------
#
# `.wrote` and `.created` were extracted inline, so a `jq` that failed became an EMPTY argument:
# `adb_claude_settings_leaf_rows` emitted fewer rows, or none, and still returned success, which
# `pipefail` cannot catch. For `.wrote` that publishes every sandbox key under a ROWLESS `installed`
# receipt — uninstall cannot remove them and the next install reads them as the operator's.
awk '/local rtmp=/{f=1}
     f && /wrote_json="\$\(printf/{print "ok"; exit}
     f && /adb_claude_settings_receipt_render installed/{exit}' "$ROOT/install.sh" | grep -q ok && ok \
  || bad "the merge's .wrote and .created must be captured before the receipt is rendered — inline, a failed jq becomes an empty argument and the row writer reports success"
# BOTH, counted. Asserting only that SOME array check exists let a mutation delete one of the two
# and stay green — `.wrote` and `.created` are separate reads and either one failing produces the
# same empty string, so one check covers one of them and nothing covers the other.
[ "$(grep -c 'type == "array"' "$ROOT/install.sh")" -eq 3 ] && ok \
  || bad "...and ALL THREE (.wrote, .created, .satisfied) must be VALIDATED as arrays: an empty string is what any failure looks like, and it renders as a receipt with no rows"
fi

if check_block a-no-op-uninstall-stages-nothing-it-leav the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- a no-op uninstall stages nothing it leaves behind ------------------------------------------------
#
# The staged file is created before the "nothing of ours is here" comparison, so every cycle that
# removed nothing left a zero-byte `settings.json.adb.<pid>.tmp` in ~/.claude.
nz="$work/nostage"; rm -rf "$nz"; mkdir -p "$nz/.claude"
echo '{"sandbox":{"enabled":false}}' > "$nz/.claude/settings.json"
stub "2.1.259 (Claude Code)"
# `--no-permissions`: with the command allowlist (#288) installed the uninstall is not a no-op, and
# its rewrite stages under this same name and publishes it.
HOME="$nz" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-permissions >/dev/null 2>&1
HOME="$nz" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1
[ "$(find "$nz/.claude" -name 'settings.json.adb.*' | wc -l | tr -d ' ')" -eq 0 ] && ok \
  || bad "an uninstall that removed nothing must not leave its staged temp behind — one per cycle accumulates in ~/.claude"
fi

if check_block a-downgrade-outranks-a-link-repair round-41-identity-when-the-count-holds-a; then
# --- a downgrade outranks a link repair ---------------------------------------------------------------
#
# The reconciliation report is gated on `LINKS_OK` because with a broken link there really was a
# repair, so that line is only a matter of accuracy. A downgrade is not: the protections have
# stopped being applied, and a run that ALSO fixed a link exited 6 and let the wrapper render it as
# repaired links alone. Same rule as the refusal — a security-relevant fact does not wait its turn.
awk '/adb_self_heal && adb_verify_links/{f=1}
     f && /adb_settings_downgraded_now/{print "ok"; exit}
     f && /\[ "\$SETTINGS_PENDING" -eq 1 \] && \[ "\$LINKS_OK" -eq 1 \]/{exit}' \
  "$ROOT/bin/baseline" | grep -q ok && ok \
  || bad "the downgrade classification must run BEFORE the LINKS_OK gate — a run that also repaired a link would otherwise report the repair and drop the downgrade"
fi

if check_block a-refusal-names-what-it-is-about-to-stop the-version-probe-three-outcomes-driven and-a-caller-that-ignores-the-status-is round-41-identity-when-the-count-holds-a; then
# --- a refusal names what it is about to stop owning --------------------------------------------------
#
# A leaf we no longer ship that the operator has edited lands in `.kept`. The refusal then writes a
# `skipped-blocked` receipt carrying NO rows, so after that run nothing can identify the key — not a
# later update, not uninstall. The write path and the uninstall path both name this bucket; the
# refusal was the one place that returned without it.
kb="$work/keptblocked"; rm -rf "$kb"; mkdir -p "$kb/.claude"
echo '{"model":"opus"}' > "$kb/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$kb" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
printf 'leaf%s["sandbox","retired"]%s"ours"\n' "$ADB_TAB" "$ADB_TAB" >> "$kb/.claude/.adb-settings-owned"
# ...under the count the renderer would have written for it: a receipt never carries rows beyond its header.
awk '/^leaves /{ $2 = $2 + 1 } /^payload /{ $2 = "0000000000000000000000000000000000000000000000000000000000000000" } {print}' "$kb/.claude/.adb-settings-owned" > "$work/kb.r" && mv "$work/kb.r" "$kb/.claude/.adb-settings-owned"
jq '.sandbox.retired = "EDITED" | .sandbox.enabled = false' "$kb/.claude/settings.json" > "$work/kb.tmp" \
  && mv "$work/kb.tmp" "$kb/.claude/settings.json"
HOME="$kb" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >"$work/kb.log" 2>&1
grep -qi "NOT written" "$work/kb.log" && ok \
  || bad "precondition: an edited shipped leaf must make this a refusal"
grep -qi "kept (no longer shipped" "$work/kb.log" && ok \
  || bad "a refusal must NAME the retired leaf it kept — the blocked receipt it is about to write carries no rows, so this line is the last chance anything identifies that key"
fi

if check_block a-refusal-over-a-synthetic-pre-image-wri the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- a refusal over a SYNTHETIC pre-image writes nothing --------------------------------------------
#
# When settings.json is absent or empty the merge reads a synthetic `{}` — deleting a managed leaf
# is a documented opt-out, so this is a state operators reach on purpose. Comparing the merge's
# output against the REAL path slurps `null`, so every such refusal looked like a change and the
# branch published `{}`: it recreated a file the operator had deleted, and replaced an empty or
# dangling symlink with a regular file.
sy="$work/synthrefusal"; rm -rf "$sy"; mkdir -p "$sy/.claude"
echo '{"model":"opus"}' > "$sy/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$sy" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
[ "$(grep -c "^leaf$ADB_TAB" "$sy/.claude/.adb-settings-owned")" -gt 0 ] && ok \
  || bad "precondition: the fixture needs recorded rows, so their absence reads as divergence"
rm -f "$sy/.claude/settings.json"
HOME="$sy" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >"$work/sy.log" 2>&1
grep -qi "no longer as this install left them" "$work/sy.log" && ok \
  || bad "precondition: recorded leaves that are gone must read as divergence and refuse"
[ -e "$sy/.claude/settings.json" ] && \
  bad "a refusal must not CREATE settings.json — the merge read a synthetic {}, and comparing its output against the absent path made every such refusal look like a change" || ok
# AND IT MUST REACH ITS VERDICT, not abort. Since the blocked comparison started treating an
# execution error as unanswerable, comparing against the ABSENT path no longer writes `{}` — a
# `--slurpfile` of a missing file makes jq exit 2, so the new guard stops the run instead. Safe, but
# it means the key that refusal should have pruned is never pruned and the previous assertion can no
# longer see the difference. This is the consequence that survives.
grep -qi "could not be compared" "$work/sy.log" && \
  bad "a refusal over an absent settings.json must compare against the synthetic {} it actually read, not abort as unanswerable — the retired keys would then never be pruned on any run" || ok
# ...and the same for a DANGLING symlink, which is the other way to reach an empty pre-image. A
# FRESH fixture, because the refusal above recorded a rowless `skipped-blocked` receipt — reusing
# that home would leave nothing to diverge, so the next run takes the WRITE path and replaces the
# link legitimately. The assertion would then fail for a reason that has nothing to do with the rule.
syl="$work/synthsymlink"; rm -rf "$syl"; mkdir -p "$syl/.claude"
echo '{"model":"opus"}' > "$syl/.claude/settings.json"
HOME="$syl" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
[ "$(grep -c "^leaf$ADB_TAB" "$syl/.claude/.adb-settings-owned")" -gt 0 ] && ok \
  || bad "precondition: the symlink fixture needs live ownership rows too"
rm -f "$syl/.claude/settings.json"
ln -s "$syl/.claude/nowhere.json" "$syl/.claude/settings.json"
HOME="$syl" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
[ -L "$syl/.claude/settings.json" ] && ok \
  || bad "...and must leave a dangling settings symlink as a symlink rather than replacing it with a regular file"
[ -e "$syl/.claude/nowhere.json" ] && \
  bad "...and must not create the link's missing target either" || ok
fi

if check_block a-mode-we-read-and-could-not-set-is-a-pu round-41-identity-when-the-count-holds-a; then
# --- a mode we READ and could not SET is a publication failure ---------------------------------------
#
# The hook writers build their temp under the caller's ordinary umask, so publishing anyway replaces
# a 0600 settings.json with a 0644 one — and that file carries unrelated values, an `env` block
# among them. Failing to READ the mode still proceeds; failing to APPLY one we read does not.
pm="$work/publishmode"; rm -rf "$pm"; mkdir -p "$pm/bin"
printf '%s\n' '{"a":1}' > "$pm/dest.json"; chmod 600 "$pm/dest.json"
printf '%s\n' '{"a":2}' > "$pm/new.json"
cat > "$pm/bin/chmod" <<'PMSTUB'
#!/bin/sh
exit 1
PMSTUB
chmod +x "$pm/bin/chmod"
( PATH="$pm/bin:$PATH"; adb_publish_json "$pm/new.json" "$pm/dest.json" ) >"$work/pm.log" 2>&1 && \
  bad "a chmod that failed on a mode we successfully READ must fail the publication — publishing anyway exposes the destination's contents at the umask default" || ok
[ "$(adb_file_mode "$pm/dest.json")" = "600" ] && ok \
  || bad "...and the destination must be untouched"
[ -e "$pm/new.json" ] && \
  bad "...and the temp must be removed rather than left behind" || ok
grep -qi "could not preserve" "$work/pm.log" && ok \
  || bad "...and the refusal must say what it could not preserve"
fi

if check_block the-row-count-is-one-integer-whatever-th round-41-identity-when-the-count-holds-a; then
# --- the row count is ONE integer, whatever the receipt holds ---------------------------------------
#
# `grep -c` PRINTS the count and EXITS 1 when it is zero, so a `|| printf 0` fallback appended a
# second zero and the function returned "0\n0". The caller compares it arithmetically, so a rowless
# receipt made the classifier say "integer expression expected" and fall through to the wrong
# outcome — a rowless `skipped-optout` being refreshed is exactly that case.
rc_home="$work/rowcount"; rm -rf "$rc_home"; mkdir -p "$rc_home/.claude"
printf 'disposition skipped-optout\nversion -\nfloor 2.1.187\n' > "$rc_home/.claude/.adb-settings-owned"
rc_out="$(HOME="$rc_home" bash -c '. "'"$ROOT"'/scripts/lib/common.sh"
  eval "$(sed -n "/^adb_settings_row_count() {/,/^}/p" "'"$ROOT"'/bin/baseline")"
  adb_settings_row_count')"
[ "$(printf '%s' "$rc_out" | wc -l | tr -d ' ')" -eq 0 ] && ok \
  || bad "the row count must be ONE value — grep -c prints its zero AND exits 1, and a printf fallback then emits a second one"
HOME="$rc_home" bash -c '. "'"$ROOT"'/scripts/lib/common.sh"
  eval "$(sed -n "/^adb_settings_row_count() {/,/^}/p" "'"$ROOT"'/bin/baseline")"
  n="$(adb_settings_row_count)"; [ "$n" -eq 0 ]' 2>/dev/null && ok \
  || bad "...and must survive the arithmetic comparison its only caller performs"
# ...and it still counts correctly when there ARE rows.
printf 'disposition installed\nleaf%s["a","b"]%strue\nleaf%s["c","d"]%s1\n' \
  "$ADB_TAB" "$ADB_TAB" "$ADB_TAB" "$ADB_TAB" > "$rc_home/.claude/.adb-settings-owned"
[ "$(HOME="$rc_home" bash -c '. "'"$ROOT"'/scripts/lib/common.sh"
  eval "$(sed -n "/^adb_settings_row_count() {/,/^}/p" "'"$ROOT"'/bin/baseline")"
  adb_settings_row_count')" = "2" ] && ok \
  || bad "...and must still report the real count when the receipt carries rows"
# ...and when the receipt exists but cannot be READ at all, grep fails and prints nothing, so the
# normalisation is what stands between that and an empty string reaching the caller's arithmetic.
chmod 000 "$rc_home/.claude/.adb-settings-owned"
_rcu=0
rc_unread="$(HOME="$rc_home" bash -c '. "'"$ROOT"'/scripts/lib/common.sh"
  eval "$(sed -n "/^adb_settings_row_count() {/,/^}/p" "'"$ROOT"'/bin/baseline")"
  adb_settings_row_count')" || _rcu=$?
chmod 600 "$rc_home/.claude/.adb-settings-owned"
# The count is NOT a number to print when the receipt cannot be read: a fabricated zero is what told a
# downgrade from a relinquishment wrongly. It refuses, and every caller checks that before arithmetic.
[ "$_rcu" -eq 20 ] && [ -z "$rc_unread" ] && ok \
  || bad "an unreadable receipt must make the row count REFUSE (20, nothing on stdout) — a printed zero is a fabricated count (got rc=$_rcu out='$rc_unread')"
fi

if check_block a-malformed-source-row-is-not-provenance the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- a malformed source row is not provenance -------------------------------------------------------
#
# `source<TAB>` with nothing after it satisfies a raw grep for the row and is REJECTED by the reader,
# so the stamp was skipped and the receipt kept provenance nobody can use — and then the link went.
ms="$work/malformedsrc"; rm -rf "$ms"; mkdir -p "$ms/.claude"
echo '{"model":"opus"}' > "$ms/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$ms" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
sed "s|^source$ADB_TAB.*|source$ADB_TAB|" "$ms/.claude/.adb-settings-owned" > "$work/ms.tmp" && mv "$work/ms.tmp" "$ms/.claude/.adb-settings-owned"
[ -z "$(adb_claude_settings_receipt_source "$ms/.claude/.adb-settings-owned" 2>/dev/null)" ] && ok \
  || bad "precondition: the reader must reject a source row with no value"
printf 'not json' > "$ms/.claude/settings.json"
HOME="$ms" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1
[ "$(adb_claude_settings_receipt_source "$ms/.claude/.adb-settings-owned" 2>/dev/null)" = "$ROOT" ] && ok \
  || bad "a receipt whose source row is malformed must be stamped like one that has none — a row is not a value, and the link is about to be removed"
[ "$(grep -c "^source$ADB_TAB" "$ms/.claude/.adb-settings-owned")" -eq 1 ] && ok \
  || bad "...and the malformed row must be REPLACED, not left to outrank the good one appended after it"
fi

if check_block the-post-pull-path-asks-both-questions round-41-identity-when-the-count-holds-a; then
# --- the post-pull path asks both questions ---------------------------------------------------------
#
# It exited 0 on any successful heal, so an update that also lost the protections was rendered as a
# plain `updated` with the installer's own warning suppressed by the wrapper.
# The post-move steps live in ONE function every forward move ends in (#534: a release checkout, a
# main-channel re-attach, a fast-forward pull), so the question is asked there, and every move in the
# `behind` arm must hand over to it.
awk '/^_bl_after_move\(\) \{/{f=1}
     f && /adb_settings_downgraded_now/{print "ok"; exit}
     f && /baseline: update complete\./{exit}' "$ROOT/bin/baseline" | grep -q ok && ok \
  || bad "the post-pull path must ask whether the protections were downgraded before it reports the update complete"
[ "$(awk '/^  behind\)/{f=1} f && /^  ahead-of-release\)/{exit} f && /^ *_bl_after_move /{n++} END{print n+0}' "$ROOT/bin/baseline")" -eq 3 ] && ok \
  || bad "every forward move in the behind arm (release checkout, re-attach, pull) must end in _bl_after_move"
[ "$(grep -c 'adb_settings_downgraded_now' "$ROOT/bin/baseline")" -ge 3 ] && ok \
  || bad "...through the shared predicate both self-heal paths use, not a second copy of the question"
fi

if check_block the-downgrade-message-does-not-contradic round-41-identity-when-the-count-holds-a; then
# --- the downgrade message does not contradict itself ------------------------------------------------
#
# When a reconciliation runs alongside the downgrade the rows really are dropped — so the trailing
# "ownership of the keys already written is unchanged" was false in exactly the case the preceding
# line had just announced, and the promise of automatic re-application went with it: an upgrade then
# meets keys nobody owns and refuses. The follow-up text is conditional on whether the count fell.
awk '/^adb_settings_downgraded_now\(\)/{f=1}
     f && /\[ "\$_nowrows" -lt "\$2" \]/{print "ok"; exit}
     f && /^}/{exit}' "$ROOT/bin/baseline" | grep -q ok && ok \
  || bad "the downgrade report must BRANCH on whether the row count fell — Stale ownership was ALSO relinquished is a different instruction to the operator than ownership being unchanged"
awk '/^adb_settings_downgraded_now\(\)/{f=1}
     f && /Remove them by hand, then re-run/{print "ok"; exit}
     f && /^}/{exit}' "$ROOT/bin/baseline" | grep -q ok && ok \
  || bad "...and when ownership WAS relinquished it must not promise automatic re-application: an upgrade meets keys nobody owns and refuses"
fi

if check_block a-downgrade-is-not-a-reconciliation-eith round-41-identity-when-the-count-holds-a; then
# --- a DOWNGRADE is not a reconciliation either -----------------------------------------------------
#
# Both leave a skip disposition behind, and classifying them by that label printed "relinquished
# stale sandbox ownership" over a CLI that had dropped below the floor — while the SessionStart
# wrapper suppresses the installer's own warning, so that false line was the only thing an operator
# saw. What actually distinguishes them is the ownership rows: a reconciliation drops them, a
# downgrade keeps every one and stops the protections being applied at all.
#
# STRUCTURAL, for the reason its siblings give: driving the `current)` arm needs a clone, a network
# classification and the update lock.
awk '/skipped-optout\|skipped-below-floor\|skipped-unprobeable\)/{f=1}
     f && /adb_settings_downgraded_now/{print "ok"; exit}
     f && /relinquished stale sandbox ownership/{exit}' "$ROOT/bin/baseline" | grep -q ok && ok \
  || bad "a skip left by a self-heal must be classified by whether ownership rows were actually relinquished, not by the disposition label — the sandbox protections are NOT being applied is a different fact from a reconciliation"
# THE DISPOSITION IS THE FACT, NOT THE ROW DELTA. This rule USED to be the reverse — the predicate
# required the row count unchanged, on the reasoning that a reconciliation drops rows and a
# downgrade keeps them. That lost the mixed case: a CLI dropping below the floor WHILE a recorded
# leaf was also edited relinquishes its rows, so the counts differ and the run was reported as a
# tidy-up while the protections had silently stopped being applied. A reconciliation alongside it is
# reported too, not instead.
awk '/^adb_settings_downgraded_now\(\)/{f=1}
     f && /skipped-below-floor\|skipped-unprobeable/{print "ok"; exit}
     f && /^}/{exit}' "$ROOT/bin/baseline" | grep -q ok && ok \
  || bad "the downgrade predicate must decide on the DISPOSITION left behind by the heal — the row count cannot tell a mixed downgrade-plus-reconciliation from a reconciliation alone"
awk '/^adb_settings_downgraded_now\(\)/{f=1}
     f && /\[ "\$\(adb_settings_row_count\)" -eq "\$2" \] \|\| return 1/{print "bad"; exit}
     f && /^}/{exit}' "$ROOT/bin/baseline" | grep -q bad && \
  bad "...and must NOT require the row count unchanged: that is exactly what hid the mixed case" || ok
grep -qE '^\s*9\)' "$ROOT/scripts/lib/currency-lib.sh" && ok \
  || bad "currency-lib.sh must classify the downgrade code explicitly rather than letting it fall through to the catch-all as a failure"
awk '/^    9\)/{f=1} f && /_adb_cu_emit refused/{print "ok"; exit} f && /^    5\)/{exit}' \
  "$ROOT/scripts/lib/currency-lib.sh" | grep -q ok && ok \
  || bad "...and must report it as REFUSED: nothing was relinquished and nothing was repaired, what changed is that the protections stopped being applied"
fi

if check_block a-reconciliation-is-not-a-repair round-35-a-release-that-lied-a-signal-dr round-41-identity-when-the-count-holds-a; then
# --- a reconciliation is not a repair --------------------------------------------------------------
#
# Divergent rows under a skip or an opt-out make the settings pending so the installer can
# relinquish them, and the receipt keeps that skip disposition — so the blocked check does not fire
# and the run reported "repaired." for a visit in which no link and no setting changed. The
# SessionStart caller renders that as "repaired the installed links".
#
# STRUCTURAL, for the reason the sibling pin gives: driving the `current)` arm end to end needs a
# clone, a network classification and the update lock.
awk '/adb_self_heal && adb_verify_links/{f=1}
     f && /skipped-optout\|skipped-below-floor\|skipped-unprobeable\)/{print "ok"; exit}
     f && /baseline: repaired\./{exit}' "$ROOT/bin/baseline" | grep -q ok && ok \
  || bad "a visit that only relinquished stale ownership must not report a repair — no link and no setting was changed"
grep -qE '^\s*8\)' "$ROOT/scripts/lib/currency-lib.sh" && ok \
  || bad "currency-lib.sh must classify that code explicitly rather than letting it fall through to the catch-all as a failure"
fi

if check_block a-refused-sandbox-install-is-not-a-repai the-version-probe-three-outcomes-driven round-35-a-release-that-lied-a-signal-dr round-41-identity-when-the-count-holds-a; then
# --- a refused sandbox install is not a "repair" ---------------------------------------------------
#
# When the settings were what was pending and the operator already owns one of the shipped keys,
# the all-or-nothing contract makes `install.sh` write `skipped-blocked` and return 0 — nothing
# applied. `bin/baseline` printed "repaired." and exited 6, and `currency-lib.sh` renders 6 as
# "repaired the installed links" while suppressing the installer's own output, so the refusal was
# invisible in the automatic SessionStart flow.
#
# STRUCTURAL PINS, and named as such: driving the `current)` arm end to end needs a git clone, a
# network classification and the update lock, which is the same reason the `pending()` harness above
# sources the predicate rather than running the updater. What IS driven behaviourally is the
# premise — that a blocked install really does return 0 with `skipped-blocked` recorded.
blk="$work/blocked-repair"; rm -rf "$blk"; mkdir -p "$blk/.claude"
echo '{"sandbox":{"enabled":false}}' > "$blk/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$blk" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1 && ok \
  || bad "premise: a blocked sandbox install must still return 0 — that is what makes the caller's success line wrong"
[ "$(adb_claude_settings_disposition "$blk/.claude/.adb-settings-owned")" = skipped-blocked ] && ok \
  || bad "premise: and must record skipped-blocked"
jq -e '.sandbox.enabled == false' "$blk/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "premise: and must have applied nothing"
grep -qF '_rd="$(adb_claude_settings_disposition "$(adb_claude_settings_receipt "$HOME")" 2>/dev/null)"; _rdrc=$?' "$ROOT/bin/baseline" \
  && grep -qF '[ "$_rd" = skipped-blocked ] || return 1' "$ROOT/bin/baseline" && ok \
  || bad "bin/baseline must re-read the receipt after self-heal — a successful installer run is not the same as a repair"
# EVERY SELF-HEAL, not the one that repaired nothing else. Gating the refusal on \`LINKS_OK\` meant a
# run that ALSO fixed a broken link fell through to "repaired." and exit 6, and the \`behind\` branch
# exited 0 after a pull without asking at all — so the refusal vanished behind a success line
# exactly when something else had gone wrong too.
# BY POSITION, NOT BY COUNT. A `grep -c` over the name counts the function definition and the
# comment above it too, so deleting one of the two CALLS still cleared the threshold and the row
# covering it could not go red. Each call site is asserted where it has to be: before the line that
# reports success.
awk '/adb_self_heal && adb_verify_links/{f=1}
     f && /adb_settings_refused_now/{print "ok"; exit}
     f && /baseline: repaired\./{exit}' "$ROOT/bin/baseline" | grep -q ok && ok \
  || bad "the same-HEAD repair path must ask whether the policy came back refused BEFORE it reports \"repaired\""
grep -qE '\[ "\$LINKS_OK" -eq 1 \] && exit 7' "$ROOT/bin/baseline" && \
  bad "the refusal must not be gated on LINKS_OK — a run that also repaired a link would report the repair and drop the refusal" || ok
awk '/^_bl_after_move\(\) \{/{f=1} f && /adb_settings_refused_now/{print "ok"; exit} f && /^}/{exit}' "$ROOT/bin/baseline" | grep -q ok && ok \
  || bad "...and the post-pull path must ask before it reports the update complete"
grep -qE '^\s*7\)' "$ROOT/scripts/lib/currency-lib.sh" && ok \
  || bad "currency-lib.sh must classify that code explicitly — falling through to the catch-all reports it as a failure it is not"
awk '/^    7\)/{f=1} f && /_adb_cu_emit refused/{print "ok"; exit}' "$ROOT/scripts/lib/currency-lib.sh" | grep -q ok && ok \
  || bad "...and must report it as REFUSED, never as repaired or silent — a security-relevant omission may not read as success"
fi

if check_block the-publish-transaction-defers-signals-a round-35-a-release-that-lied-a-signal-dr round-41-identity-when-the-count-holds-a the-merge-s-decision-is-read-back-and-ch; then
# --- the publish transaction defers signals, and resumes on EVERY way out --------------------------
#
# One deferral, and a resume on each exit from the pair — the rollback included. A resume placed at
# the top of the failure branch would let a pending Ctrl-C exit before the settings were put back,
# which is the half-applied state the rollback exists to prevent.
# EVERY TRANSACTION DEFERS, not just the one that was reported. This said "exactly once" when it
# was written, which encoded the count of transactions that happened to be guarded rather than the
# rule — and three more pairs of durable writes were sitting in the open: the refusal that also
# prunes a retired key, the uninstall side, and the hook wiring and its receipt. A count is the
# wrong shape for "every"; what is checkable is that install.sh guards all three of its own pairs
# and that no deferral is left without a way back.
# ANCHORED TO A CALL, not a mention. These counted any occurrence, so a comment naming the helper
# was counted as a deferral — and the uninstall assertion, which pins an EXACT count of 1, went red
# the moment one was written. A guard that a comment can satisfy is a guard a comment can break.
[ "$(grep -c '^[[:space:]]*adb_settings_lock_defer_signals' "$ROOT/install.sh")" -ge 3 ] && ok \
  || bad "install.sh has three pairs of durable writes — the settings+receipt write, the refusal that prunes, and the hook wiring+receipt — and each must defer signals across its pair"
[ "$(grep -c '^[[:space:]]*adb_settings_lock_resume_signals' "$ROOT/install.sh")" \
  -ge "$(grep -c '^[[:space:]]*adb_settings_lock_defer_signals' "$ROOT/install.sh")" ] && ok \
  || bad "...and every deferral needs at least one way back: a transaction that defers and never resumes leaves the signal held for the rest of the run"
[ "$(grep -c '^[[:space:]]*adb_settings_lock_defer_signals' "$ROOT/uninstall.sh")" -eq 1 ] && ok \
  || bad "uninstall.sh publishes the rewritten settings and then removes the receipt — that pair must defer signals too"
[ "$(grep -c '^[[:space:]]*adb_settings_lock_resume_signals' "$ROOT/uninstall.sh")" -ge 3 ] && ok \
  || bad "...and must resume on each of its three exits (published, receipt-removal failed, rewrite failed)"
# THE CONSTRAINT, stated as itself: the receipt-publish failure branch must not resume on its FIRST
# line. Everything after that line is the rollback, and a pending signal honoured before it runs
# leaves exactly the half-applied state the rollback exists to undo.
awk '/if ! adb_publish_json "\$rtmp" "\$receipt"; then/{getline; if ($0 ~ /^[[:space:]]*adb_settings_lock_resume_signals/) {print "early"; exit}}' \
  "$ROOT/install.sh" | grep -q early && \
  bad "the rollback runs INSIDE the transaction — resuming at the top of the failure branch lets a pending signal exit before the settings are put back" || ok
fi

if check_block an-opt-out-that-could-not-be-recorded-is round-41-identity-when-the-count-holds-a; then
# --- an opt-out that could not be RECORDED is a failed install ------------------------------------
#
# `_adb_invalidate_stale_receipt` answers "is a stale claim still standing", and on a FIRST opt-out
# there is nothing to invalidate — so it returned 0 and the install succeeded having recorded
# nothing. The next `baseline update` then reads disposition `none`, omits `--no-sandbox`, and
# applies the policy over a choice the operator made by contract.
oo="$work/optoutfail"; rm -rf "$oo"; mkdir -p "$oo/.claude"
echo '{"model":"opus"}' > "$oo/.claude/settings.json"
mkdir "$oo/.claude/.adb-settings-owned"       # occupies the path; there is no prior receipt
HOME="$oo" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >"$work/oo.log" 2>&1 && \
  bad "a --no-sandbox install whose opt-out could not be recorded must FAIL — an unrecorded opt-out is silently overridden by the next update" || ok
grep -qi "could NOT be recorded" "$work/oo.log" && ok \
  || bad "...and must say so, naming what the next update will do"
rmdir "$oo/.claude/.adb-settings-owned"
HOME="$oo" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >/dev/null 2>&1 && ok \
  || bad "an opt-out that CAN be recorded must still succeed"
[ "$(adb_claude_settings_disposition "$oo/.claude/.adb-settings-owned")" = "skipped-optout" ] && ok \
  || bad "...and must record skipped-optout"
fi

if check_block a-container-is-owned-only-while-it-still round-41-identity-when-the-count-holds-a; then
# --- a container is owned only while it still holds a leaf we own ----------------------------------
#
# Existence alone was not enough. When a payload retires the last owned leaf under a container we
# created AND the operator had edited that leaf, retirement keeps the edited value and writes no
# leaf row — but the container was carried forward because the object is still there. The receipt
# then claimed a container with no owned descendant, and an operator who deleted that subtree and
# recreated an empty object in its place had THEIR object removed by uninstall.
cw="$work/container"; rm -rf "$cw"; mkdir -p "$cw"
printf 'disposition installed\nversion 2.1.259\nfloor 2.1.187\npayload deadbeef\nsource%s%s\nleaf%s["x","y"]%s"ours"\ncontainer%s["x"]\n' \
  "$ADB_TAB" "$ROOT" "$ADB_TAB" "$ADB_TAB" "$ADB_TAB" > "$cw/receipt"
echo '{"x":{"y":"EDITED-BY-OPERATOR"}}' > "$cw/settings.json"
echo '{"other":1}' > "$cw/fragment.json"
cw_out="$(adb_claude_settings_merge "$cw/settings.json" "$cw/fragment.json" "$cw/receipt")"
[ "$(printf '%s' "$cw_out" | jq -c '.kept')" = '[["x","y"]]' ] && ok \
  || bad "an edited retired leaf must be KEPT, not pruned"
[ "$(printf '%s' "$cw_out" | jq -c '.created')" = '[]' ] && ok \
  || bad "a container with no owned descendant left must not be carried into the new receipt — uninstall would remove an object the operator recreated there"
# ...and one that DOES still hold an owned leaf survives, or the rule above would relinquish everything.
echo '{"x":{"y":"ours"}}' > "$cw/s2.json"
echo '{"x":{"y":"ours","z":"new"}}' > "$cw/f2.json"
[ "$(adb_claude_settings_merge "$cw/s2.json" "$cw/f2.json" "$cw/receipt" | jq -c '.created')" = '[["x"]]' ] && ok \
  || bad "a container that still holds an owned leaf must be retained"
fi

if check_block currency-asks-the-live-file-too-not-only the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- currency asks the LIVE file too, not only the payload digest ----------------------------------
#
# The digest says the payload has not changed; it says nothing about what is in settings.json. An
# operator who edits a recorded leaf has taken the surface over, and until the installer observes
# that it never records the ownership-free refusal — so an edit made, left through an update, and
# later reverted by hand ended with uninstall deleting the restored value as installer-owned.
li="$work/liveint"; rm -rf "$li"; mkdir -p "$li/.claude"
echo '{"model":"opus"}' > "$li/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$li" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
li_r="$li/.claude/.adb-settings-owned"; li_s="$li/.claude/settings.json"
adb_claude_settings_leaves_intact "$li_r" "$li_s"; [ $? -eq 0 ] && ok \
  || bad "a clean install must read as intact"
jq '.sandbox.enabled = false' "$li_s" > "$work/li.tmp" && mv "$work/li.tmp" "$li_s"
adb_claude_settings_leaves_intact "$li_r" "$li_s"; [ $? -eq 1 ] && ok \
  || bad "an edited recorded leaf must read as DIVERGED"
jq 'del(.sandbox.enabled)' "$li_s" > "$work/li.tmp" && mv "$work/li.tmp" "$li_s"
adb_claude_settings_leaves_intact "$li_r" "$li_s"; [ $? -eq 1 ] && ok \
  || bad "a deleted recorded leaf must read as diverged too"
jq '.sandbox = false' "$li_s" > "$work/li.tmp" && mv "$work/li.tmp" "$li_s"
adb_claude_settings_leaves_intact "$li_r" "$li_s"; [ $? -eq 1 ] && ok \
  || bad "an ancestor replaced by a SCALAR must answer diverged — getpath raises through one, and an unguarded read took the whole predicate down"
printf 'not json' > "$li_s"
adb_claude_settings_leaves_intact "$li_r" "$li_s"; [ $? -eq 2 ] && ok \
  || bad "an unparseable settings file must answer UNANSWERABLE, never divergence — treating it as divergence is the repair loop"
# ...but ABSENT and ZERO-BYTE are definite answers, not reads this run could not perform: every
# recorded leaf is provably gone. Reporting them as "cannot tell" meant the reconciliation was never
# scheduled, so an operator who deleted the file, let an update run, and later recreated the
# recorded values had them deleted by uninstall as installer-owned.
rm -f "$li_s"
adb_claude_settings_leaves_intact "$li_r" "$li_s"; [ $? -eq 1 ] && ok \
  || bad "an ABSENT settings file must read as DIVERGED — the recorded leaves are provably gone, which is an answer rather than a failure to look"
: > "$li_s"
adb_claude_settings_leaves_intact "$li_r" "$li_s"; [ $? -eq 1 ] && ok \
  || bad "...and so must a zero-byte one"
# ...and with NOTHING recorded there is nothing to diverge, however absent the file is.
: | adb_claude_settings_receipt_render skipped-optout - "$FLOOR" > "$work/li-rowless"
rm -f "$li_s"
adb_claude_settings_leaves_intact "$work/li-rowless" "$li_s"; [ $? -eq 0 ] && ok \
  || bad "a rowless receipt must read as intact whatever the settings file is — the absence check has to come after the rowless one"
fi

if check_block a-signal-releases-the-lock-too-not-only the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- a signal releases the lock too, not only an ordinary return ---------------------------------
#
# A helper wrapper covers every `return`; it covers no signal. A TERM or INT while the body runs
# exits the shell before any unlock statement, and the lock left behind refuses every later install
# and uninstall for the stale interval — longer if the recorded pid is reused. `bin/baseline`
# already traps for this on the same primitive.
#
# THE SIGNAL LANDS DETERMINISTICALLY, WITH NO CLOCK IN IT. A plain install finishes in well under
# a second, so a timed kill against it is a coin flip that passes either way. A *slow* stub plus a
# fixed delay is no better: under `selfcheck`'s parallel load the install had not yet taken the
# lock when the timer fired, and this fixture failed in CI-like conditions while passing unloaded —
# the timing class `ci-discipline.md` calls "'flaky' causes that are actually real".
#
# So the stub HANDSHAKES instead. It is executed by the version probe, which runs inside the locked
# region: it announces itself, then blocks until released. The test waits for that announcement
# (bounded, never a bare clock), asserts the lock is held, signals, and lets the stub go. No step
# depends on how fast the machine is.
sig_home="$work/signal"; rm -rf "$sig_home"; mkdir -p "$sig_home/.claude" "$work/slowbin"
export ADB_SIG_READY="$work/sig.ready" ADB_SIG_GO="$work/sig.go"
rm -f "$ADB_SIG_READY" "$ADB_SIG_GO"
cat > "$work/slowbin/claude" <<'SIGSTUB'
#!/bin/sh
if [ "$1" = "--version" ]; then
  : > "$ADB_SIG_READY"
  i=0
  while [ ! -f "$ADB_SIG_GO" ] && [ "$i" -lt 900 ]; do sleep 0.1; i=$((i+1)); done
  echo "2.1.259 (Claude Code)"
  exit 0
fi
exit 1
SIGSTUB
chmod +x "$work/slowbin/claude"
HOME="$sig_home" PATH="$work/slowbin:$PATH" bash "$ROOT/install.sh" --agent claude >/dev/null 2>&1 &
sig_pid=$!
sig_i=0
while [ ! -f "$ADB_SIG_READY" ] && [ "$sig_i" -lt 900 ]; do sleep 0.1; sig_i=$((sig_i+1)); done
[ -f "$ADB_SIG_READY" ] && ok || bad "the install never reached the version probe — the signal fixture proves nothing"
[ -e "$(adb_settings_lock_path "$sig_home")" ] && ok \
  || bad "the fixture must signal the install WHILE it holds the lock, or it proves nothing"
kill -TERM "$sig_pid" 2>/dev/null
: > "$ADB_SIG_GO"
wait "$sig_pid" 2>/dev/null; sig_rc=$?
rm -f "$ADB_SIG_READY" "$ADB_SIG_GO"
unset ADB_SIG_READY ADB_SIG_GO
[ "$sig_rc" -eq 143 ] && ok || bad "a TERM must terminate the install as a TERM (143), not be swallowed (got $sig_rc)"
[ -e "$(adb_settings_lock_path "$sig_home")" ] && \
  bad "a TERM mid-install must not leave the settings lock behind — it refuses every later run" || ok
fi

if check_block the-wrapper-s-result-carries-a-failed-re round-41-identity-when-the-count-holds-a; then
# --- the wrapper's result carries a failed release ------------------------------------------------
#
# The helper reports it; a wrapper that discards the status still exits 0, and a self-heal
# suppresses the warning — so the command reports success while every later install and uninstall
# is refused by a lock nobody can see.
awk '/^install_claude\(\)/{f=1} f && /adb_settings_lock_drop \|\| icrc=1/{print "ok"; exit} f && /^}/{exit}' \
  "$ROOT/install.sh" | grep -q ok && ok \
  || bad "install_claude must fold a failed lock release into its own status — the helper's warning is not an exit code"
awk '/^uninstall_claude\(\)/{f=1} f && /adb_settings_lock_drop \|\| ucrc=1/{print "ok"; exit} f && /^}/{exit}' \
  "$ROOT/uninstall.sh" | grep -q ok && ok \
  || bad "uninstall_claude must do the same"
fi

if check_block an-unreadable-receipt-is-not-one-without the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- an unreadable receipt is not one WITHOUT a source ------------------------------------------------
#
# With the root-doc link already gone, `|| true` turned a failed read into an empty source, which
# reads as "legacy, and not ours" — so uninstall returned 0, the outer script printed `Uninstalled`,
# and every owned sandbox setting stayed active with nobody told.
us2="$work/unreadsource"; rm -rf "$us2"; mkdir -p "$us2/.claude"
echo '{"model":"opus"}' > "$us2/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$us2" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
rm -f "$us2/.claude/CLAUDE.md"
chmod 000 "$us2/.claude/.adb-settings-owned"
HOME="$us2" bash "$ROOT/uninstall.sh" --agent claude >"$work/us2.log" 2>&1 && \
  bad "an uninstall that cannot read the receipt must FAIL — with the link gone, an empty source reads as another clone's and every owned key is silently left behind" || ok
chmod 600 "$us2/.claude/.adb-settings-owned"
grep -qiE '^Uninstalled' "$work/us2.log" && \
  bad "...and must not print Uninstalled over settings it never touched" || ok
jq -e '.sandbox.enabled == true' "$us2/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "...and the keys must still be there, since nothing proved they were ours to remove"
fi

if check_block none-is-a-sentinel-and-is-never-persiste round-41-identity-when-the-count-holds-a; then
# --- `none` is a sentinel and is never persisted ------------------------------------------------------
#
# It means "nobody has written a receipt", and the reader refuses it in a receipt that EXISTS — so
# writing it produces a record nothing afterwards can classify: `adb_settings_pending` cannot read
# it, the merge answers 21, and the policy can never be installed until the file is deleted by hand.
# An empty receipt is exactly the input that yields it.
grep -q 'njdisp' "$ROOT/install.sh" && ok \
  || bad "the no-jq provenance path must not render whatever the disposition reader returned — `none` is a sentinel for an ABSENT receipt and cannot be written into a present one"
awk '/njdisp="\$\(adb_claude_settings_disposition/{f=1}
     f && /= none \]/{print "ok"; exit}
     f && /receipt_render/{exit}' "$ROOT/install.sh" | grep -q ok && ok \
  || bad "...and must refuse specifically when it reads `none`, which is what an empty receipt produces"
fi

if check_block an-unstamped-legacy-install-is-not-unlin round-41-identity-when-the-count-holds-a; then
# --- an unstamped legacy install is not unlinked ----------------------------------------------------
#
# A stamp that failed used to warn and carry on into `adb_unlink_manifest`, which removes the only
# proof a legacy receipt has — and then relied on the settings cleanup succeeding, which is exactly
# the retryable failure the stamp exists to survive.
#
# A STRUCTURAL PIN, and the first version of this was a behavioural fixture that PASSED WITHOUT EVER
# REACHING THE STAMP. Making the stamp fail needs ~/.claude unwritable, and the settings lock is a
# directory inside ~/.claude — so the run refuses at the lock, three assertions go green, and none
# of them has exercised anything. That is the third time this file has met that wall; it is stated
# here rather than rediscovered a fourth time.
awk '/could not record provenance on this legacy/{f=1}
     f && /return 1   # stamp-failed/{print "ok"; exit}
     f && /^  fi$/{exit}' "$ROOT/uninstall.sh" | grep -q ok && ok \
  || bad "a legacy receipt whose provenance could not be stamped must FAIL rather than unlink the proof it depends on"
awk '/^_uninstall_claude_locked\(\)/{f=1}
     f && /could not record provenance on this legacy/{print "ok"; exit}
     f && /^  adb_unlink_manifest "\$REPO"/{exit}' "$ROOT/uninstall.sh" | grep -q ok && ok \
  || bad "...and that refusal must come BEFORE adb_unlink_manifest, or the proof is already gone when it fires"
fi

if check_block a-legacy-receipt-gains-durable-provenanc the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- a legacy receipt gains durable provenance before the link that proves it is removed ------------
#
# `adb_unlink_manifest` runs before `unwire_settings`, so a receipt with no `source` row whose
# cleanup then fails in a retryable way is left with no proof at all — the next run reads it as
# foreign and can never clean it up, even once the original problem is fixed.
lp="$work/legacyprov"; rm -rf "$lp"; mkdir -p "$lp/.claude"
echo '{"model":"opus"}' > "$lp/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$lp" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
grep -v "^source$ADB_TAB" "$lp/.claude/.adb-settings-owned" > "$work/lp.tmp" && mv "$work/lp.tmp" "$lp/.claude/.adb-settings-owned"
[ -z "$(adb_claude_settings_receipt_source "$lp/.claude/.adb-settings-owned")" ] && ok \
  || bad "precondition: the legacy fixture must carry no source row"
# Make the settings unparseable so the cleanup fails RETRYABLY, after the link has gone.
printf 'not json' > "$lp/.claude/settings.json"
HOME="$lp" bash "$ROOT/uninstall.sh" --agent claude >"$work/lp.log" 2>&1
[ "$(adb_claude_settings_receipt_source "$lp/.claude/.adb-settings-owned")" = "$ROOT" ] && ok \
  || bad "a legacy receipt must be stamped with this clone as its source BEFORE the root-doc link is removed — otherwise a retryable failure strands it as foreign forever"
# ...and the retry, once the settings are valid again, can still prove ownership with no link left.
cp "$PAYLOAD" "$lp/.claude/settings.json"
HOME="$lp" bash "$ROOT/uninstall.sh" --agent claude >"$work/lp2.log" 2>&1
jq -e '.sandbox == null' "$lp/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "...so the retry must succeed on the strength of that recorded source alone"
# AN UNREADABLE RECEIPT IS LEFT ALONE BY THAT STAMP. It reports no source row for the same reason it
# reports nothing else, and a stamp driven off that answer published a receipt carrying ONLY the new
# source row — every ownership row destroyed by the step meant to preserve provenance.
lu="$work/legacyunreadable"; rm -rf "$lu"; mkdir -p "$lu/.claude"
echo '{"model":"opus"}' > "$lu/.claude/settings.json"
HOME="$lu" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
lu_rows="$(grep -c "^leaf$ADB_TAB" "$lu/.claude/.adb-settings-owned")"
chmod 000 "$lu/.claude/.adb-settings-owned"
HOME="$lu" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1
chmod 600 "$lu/.claude/.adb-settings-owned"
[ "$(grep -c "^leaf$ADB_TAB" "$lu/.claude/.adb-settings-owned")" -eq "$lu_rows" ] && ok \
  || bad "an unreadable receipt must be left untouched by the provenance stamp — writing from an empty read destroys every ownership row"
fi

if check_block every-file-this-suite-reads-is-declared; then
# --- every file this suite READS is declared as a gate input ---------------------------------------
#
# `mutation-gate.sh` dispatches the harness only when the change touches its declared inputs, so a
# file the suite reads but the registry does not name means a PR changing only that file skips the
# falsifiability check entirely. This suite grew pins on `currency-lib.sh` when the exit-code
# classifications landed, and the input set was not swept with them — `declared-inputs-incomplete`,
# which is on this project's promoted checklist.
sf_inputs="$(bash "$ROOT/scripts/selfcheck.sh" --list | awk -F'\t' '$1=="settings-fragment-mutation"{print $5}')"
for _f in scripts/lib/common.sh install.sh uninstall.sh bin/baseline scripts/lib/currency-lib.sh \
          scripts/lib/pinned-install.sh agents/claude/settings.fragment.json; do
  case ",$sf_inputs," in
    *",$_f,"*) ok ;;
    *) bad "settings-fragment-mutation must declare $_f as an input — this suite reads it, and a PR touching only that file would skip the harness" ;;
  esac
done
fi

if check_block a-container-the-operator-recreated-survi the-merge-s-verdicts-under-the-all-or-no round-41-identity-when-the-count-holds-a; then
# --- a container the OPERATOR recreated survives a mixed refusal --------------------------------------
#
# The retirement pass used to walk every container the receipt records and delete any that was
# empty. In a mixed refusal — one recorded leaf retired, another still-shipped leaf taken over by
# the operator — the retirement publishes the document, so an empty object the operator had
# recreated at one of those paths was deleted before the receipt relinquished anything. A container
# is a candidate only while it is a proper ancestor of a leaf THIS pass actually pruned.
mx="$work/mixedrefusal"; rm -rf "$mx"; mkdir -p "$mx"
printf 'disposition installed\nversion 2.1.259\nfloor 2.1.187\npayload deadbeef\nsource%s%s\nleaf%s["a","gone"]%s"ours"\nleaf%s["b","kept"]%s"ours"\ncontainer%s["a"]\ncontainer%s["b"]\n' \
  "$ADB_TAB" "$ROOT" "$ADB_TAB" "$ADB_TAB" "$ADB_TAB" "$ADB_TAB" "$ADB_TAB" "$ADB_TAB" > "$mx/receipt"
echo '{"a":{"gone":"ours"},"b":{}}' > "$mx/s.json"
echo '{"b":{"kept":"ours"}}' > "$mx/f.json"
mx_out="$(adb_claude_settings_merge "$mx/s.json" "$mx/f.json" "$mx/receipt")"
[ "$(printf '%s' "$mx_out" | jq -r '.verdict')" = refuse ] && ok \
  || bad "precondition: a still-shipped leaf the operator deleted must make this a refusal"
[ "$(printf '%s' "$mx_out" | jq -c '.pruned')" = '[["a","gone"]]' ] && ok \
  || bad "precondition: the retired leaf must still be pruned — retirement is independent of the refusal"
printf '%s' "$mx_out" | jq -e '.settings | has("a") | not' >/dev/null 2>&1 && ok \
  || bad "a container THIS run emptied by retiring its last owned leaf must be removed with it"
printf '%s' "$mx_out" | jq -e '.settings.b == {}' >/dev/null 2>&1 && ok \
  || bad "...but an empty object at a path the operator has taken over must SURVIVE — we cannot tell it from one of ours, so we must not delete it"
fi

if check_block and-the-coupling-that-makes-the-blocked a-container-the-operator-recreated-survi; then
# --- and the coupling that makes the blocked writer's condition exact -------------------------------
#
# The blocked path asks whether the DOCUMENT changed, as the uninstall side does. Given the rule
# above, that is equivalent today to "a leaf was pruned": containers are only removed as ancestors
# of pruned leaves, and nothing is written on a refusal. The equivalence is asserted rather than
# assumed, so relaxing the container rule cannot silently reintroduce the skip that finding
# described — it breaks this instead.
cp_out="$(adb_claude_settings_merge "$mx/s.json" "$mx/f.json" "$mx/receipt")"
if printf '%s' "$cp_out" | jq -e --slurpfile orig "$mx/s.json" '.settings == $orig[0]' >/dev/null 2>&1; then
  [ "$(printf '%s' "$cp_out" | jq -r '.pruned | length')" -eq 0 ] && ok \
    || bad "a refusal that left the document unchanged must have pruned nothing"
else
  [ "$(printf '%s' "$cp_out" | jq -r '.pruned | length')" -gt 0 ] && ok \
    || bad "a refusal that CHANGED the document must have pruned a leaf — if a container can move on its own, the blocked writer's \$retired guard is no longer exact"
fi
fi

if check_block an-owned-container-is-still-something-of the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- an owned CONTAINER is still something of ours ---------------------------------------------------
#
# "Did the file change" was asked of `.pruned`, which counts LEAVES — and the removal also deletes
# the containers this install created. An operator who had deleted every recorded leaf but left our
# empty `sandbox` object behind pruned nothing, so the write was skipped and that object was
# orphaned in settings.json permanently.
oc="$work/orphancontainer"; rm -rf "$oc"; mkdir -p "$oc/.claude"
echo '{"model":"opus"}' > "$oc/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$oc" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
[ "$(grep -c "^container$ADB_TAB" "$oc/.claude/.adb-settings-owned")" -gt 0 ] && ok \
  || bad "precondition: the install must have recorded the containers it created"
jq '.sandbox = {}' "$oc/.claude/settings.json" > "$work/oc.tmp" && mv "$work/oc.tmp" "$oc/.claude/settings.json"
HOME="$oc" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1
jq -e 'has("sandbox") | not' "$oc/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "an empty container this install created must still be removed — a zero LEAF count is not proof that nothing of ours is left"
jq -e '.model == "opus"' "$oc/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "...and the operator's own keys must survive that removal"
fi

if check_block an-accurate-ownership-record-is-never-de round-41-identity-when-the-count-holds-a; then
# --- an ACCURATE ownership record is never destroyed because its replacement failed -----------------
#
# `_adb_carry_rows` returns rows only when every recorded leaf still carries its recorded value, so
# a non-empty carry means the OLD receipt is still correct. Invalidating it because the replacement
# could not be written leaves the installed keys with no owner at all: uninstall cannot remove them,
# and the next install reads them as the operator's and refuses the policy.
#
# STRUCTURAL for the same measured reason as its siblings: the only drivable publish failure is a
# non-regular receipt path, which an earlier check catches first.
awk '/^_adb_record_skip\(\)/{f=1}
     f && /if \[ -n "\$carried" \]; then/{print "ok"; exit}
     f && /_adb_invalidate_stale_receipt/{exit}' "$ROOT/install.sh" | grep -q ok && ok \
  || bad "a version skip whose receipt could not be published must KEEP a still-accurate record rather than invalidating it"
awk '/if \[ -n "\$carried" \]; then/{f=1}
     f && /return 1   # skip-not-recorded-kept/{print "ok"; exit}
     f && /^  fi$/{exit}' "$ROOT/install.sh" | grep -q ok && ok \
  || bad "...and that kept-record branch must still FAIL the run: the skip was not recorded, so reporting success leaves the next update unaware of it"
awk '/optout_rows="\$\(_adb_carry_rows/{f=1}
     f && /if \[ -n "\$optout_rows" \]/{print "ok"; exit}
     f && /_adb_invalidate_stale_receipt/{exit}' "$ROOT/install.sh" | grep -q ok && ok \
  || bad "...and the --no-sandbox sibling must do the same"
# ...and it keeps a ROWLESS opt-out record too, which is the normal shape when `--no-sandbox` was
# chosen before this installer owned any keys. Deleting that because the replacement could not be
# written makes the next update read `none` and apply the policy over an explicit decision.
awk '/optout_rows="\$\(_adb_carry_rows/{f=1}
     f && /= skipped-optout/{print "ok"; exit}
     f && /_adb_invalidate_stale_receipt/{exit}' "$ROOT/install.sh" | grep -q ok && ok \
  || bad "...and must keep an existing opt-out record even when it carries no rows — the record IS the evidence of the choice"
fi

if check_block nothing-is-pruned-until-the-receipt-is-k round-41-identity-when-the-count-holds-a; then
# --- nothing is pruned until the receipt is known to be replaceable ---------------------------------
#
# Retirement rewrites the settings first and publishes the refusal receipt second, so a receipt that
# can be neither replaced nor removed leaves the old record claiming a value the prune already took
# out — and an operator who recreates it has it deleted as ours.
awk '/transaction: retirement prune \+ refusal receipt/{f=1}
     f && /mv "\$receipt" "\$_bprobe"/{print "ok"; exit}
     f && /adb_publish_json "\$rtmp2" "\$settings"/{exit}' "$ROOT/install.sh" | grep -q ok && ok \
  || bad "the retirement prune must prove the receipt is replaceable BEFORE it rewrites settings.json"
fi

if check_block nothing-of-ours-in-the-file-means-the-fi the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- nothing of ours in the file means the file is not touched -------------------------------------
#
# A rowless receipt — a first blocked refusal, a below-floor skip — or one whose every owned leaf
# the operator has since edited prunes nothing, and republishing the document anyway rewrote it for
# no reason. Measured before the fix: an operator's settings.json SYMLINK became a regular file and
# the contents were reformatted, by an uninstall that had nothing of ours to remove.
#
# BOTH WRITERS, because the hook half had the same defect and the review named only the settings
# half: it republished unconditionally AND through a bare `mv` rather than the shared publish, so it
# neither refused a non-regular destination nor carried the original's mode across.
nt="$work/nottouched"; rm -rf "$nt"; mkdir -p "$nt/.claude" "$nt/real"
printf '{\n  "sandbox": { "enabled": false },\n  "model": "opus"\n}\n' > "$nt/real/settings.json"
ln -s "$nt/real/settings.json" "$nt/.claude/settings.json"
nt_sum="$(adb_sha256 "$nt/real/settings.json")"
stub "2.1.259 (Claude Code)"
# `--no-permissions`: the command allowlist (#288) WOULD write to the file, and this block is about
# an install that writes nothing to it.
HOME="$nt" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-permissions >/dev/null 2>&1
[ "$(adb_claude_settings_disposition "$nt/.claude/.adb-settings-owned")" = skipped-blocked ] && ok \
  || bad "precondition: the operator already owns a shipped key, so the install must refuse and record no rows"
HOME="$nt" bash "$ROOT/uninstall.sh" --agent claude >"$work/nt.log" 2>&1
[ -L "$nt/.claude/settings.json" ] && ok \
  || bad "an uninstall with nothing of ours to remove must leave settings.json alone — republishing it turns the operator's SYMLINK into a regular file"
[ "$(adb_sha256 "$nt/real/settings.json")" = "$nt_sum" ] && ok \
  || bad "...and must leave it byte-for-byte, not reformatted by a round trip through jq"
grep -qi "left untouched" "$work/nt.log" && ok \
  || bad "...and must say that nothing of ours was there, rather than reporting a removal it did not make"
[ -e "$nt/.claude/.adb-settings-owned" ] && \
  bad "...but the ownership record itself must still go — that is what uninstall is for" || ok
# ...and a real removal still happens, or the rule above would be satisfied by never removing anything.
rt="$work/realremove"; rm -rf "$rt"; mkdir -p "$rt/.claude"
echo '{"model":"opus"}' > "$rt/.claude/settings.json"
HOME="$rt" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude >/dev/null 2>&1
jq -e '.hooks != null and .sandbox.enabled == true' "$rt/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "precondition: this fixture must have both hooks and sandbox keys installed"
HOME="$rt" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1
jq -e '(.hooks | length) == 0 and .sandbox == null' "$rt/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "...and an uninstall that DOES own things must still remove them from both surfaces"
fi

if check_block a-refused-removal-leaves-no-temp-file-be the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- a refused removal leaves no temp file behind ---------------------------------------------------
#
# `--remove` mode creates its synthetic empty payload BEFORE the receipt is parsed, so the early
# returns that propagate a receipt-classification failure walked past the cleanup at the end of the
# function. Every failed install or uninstall retry against a damaged receipt left another one.
#
# COUNTED IN A PRIVATE SPOOL, via a stubbed `mktemp` on PATH. The first version counted the real
# temp directory, and that directory is SHARED: under `selfcheck`'s parallel run the neighbouring
# steps create files there constantly, so the check failed on a clean tree with "3 attempts left 1
# file(s)". Counting a shared namespace cannot be made reliable — isolating the namespace can.
# (It also cannot use TMPDIR: macOS `mktemp` with no template ignores it and takes the per-user
# confstr path, which is what made the version before THAT report no leak at all.)
tl="$work/tmpleak"; rm -rf "$tl"; mkdir -p "$tl/bin" "$tl/spool"
cat > "$tl/bin/mktemp" <<TLSTUB
#!/bin/sh
# No template and no flags is the call the merge makes; everything else passes through untouched.
if [ \$# -eq 0 ]; then exec $(command -v mktemp) "$tl/spool/tmp.XXXXXX"; fi
exec $(command -v mktemp) "\$@"
TLSTUB
chmod +x "$tl/bin/mktemp"
printf 'disposition wat\nleaf%s["sandbox","enabled"]%strue\n' "$ADB_TAB" "$ADB_TAB" > "$tl/receipt"
echo '{"sandbox":{"enabled":true}}' > "$tl/s.json"; echo '{}' > "$tl/f.json"
( PATH="$tl/bin:$PATH"
  for _i in 1 2 3; do adb_claude_settings_merge "$tl/s.json" "$tl/f.json" "$tl/receipt" --remove >/dev/null 2>&1; done )
[ "$(find "$tl/spool" -type f | wc -l | tr -d ' ')" -eq 0 ] && ok \
  || bad "a removal refused for a damaged receipt must not leak its synthetic payload — 3 attempts left $(find "$tl/spool" -type f | wc -l | tr -d ' ') file(s)"
# ...and the stub must actually have been reached, or the count above is zero for the wrong reason.
( PATH="$tl/bin:$PATH"; adb_claude_settings_merge "$tl/s.json" "$tl/f.json" "$tl/receipt" >/dev/null 2>&1 ) || true
mktemp_probe="$(PATH="$tl/bin:$PATH" mktemp)"; case "$mktemp_probe" in "$tl/spool/"*) ok ;; *) bad "the mktemp stub was not on PATH, so the leak count above proved nothing" ;; esac
rm -f "$mktemp_probe"
fi

if check_block the-reader-still-tells-unreadable-from-d round-41-identity-when-the-count-holds-a; then
# --- the reader still tells UNREADABLE from DAMAGED, even though uninstall now refuses earlier ------
#
# `unwire_settings` prints a different message for each, and that was their only behavioural
# observable — but uninstall now refuses an unreadable receipt BEFORE it gets there, so the 20 path
# is reachable only by a race between that check and the merge's own read. The branch is kept as
# defence in depth against exactly that race, and pinned here because nothing else can fail on it.
awk '/^adb_claude_settings_disposition\(\)/{f=1}
     f && /\[ "\$grc" -le 1 \] \|\| return 20/{print "ok"; exit}
     f && /^}/{exit}' "$ROOT/scripts/lib/common.sh" | grep -q ok && ok \
  || bad "the disposition reader must still answer 20 for a receipt it could not READ, distinct from 21 for one it could not classify — uninstall re-reads after its own check and the two need different remedies"
awk '/^unwire_settings\(\)/{f=1}
     f && /elif \[ "\$mrc" -eq 21 \]; then/{print "ok"; exit}
     f && /^}/{exit}' "$ROOT/uninstall.sh" | grep -q ok && ok \
  || bad "...and unwire_settings must keep a distinct arm for each, or the remedies collapse into one wrong message"
fi

if check_block a-receipt-that-could-not-be-classified-i the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- a receipt that could not be CLASSIFIED is not an unparseable live file -------------------------
#
# The merge answers 20 and 21 for a receipt it could not read or classify — the rows are still there
# and still name our keys — while any other failure means the live settings would not parse, which
# really is an inability to prove ownership. Folding the first two into `probe=""` turned a damaged
# receipt into a successful relinquishment, so a non-writing install published an ownership-free
# skip over it while every matching leaf stayed installed.
dm="$work/damaged-carry"; rm -rf "$dm"; mkdir -p "$dm/.claude"
echo '{"model":"opus"}' > "$dm/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$dm" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
dm_before="$(grep -c "^leaf$ADB_TAB" "$dm/.claude/.adb-settings-owned")"
[ "$dm_before" -gt 0 ] && ok || bad "precondition: the fixture must have rows to lose"
grep -v '^disposition' "$dm/.claude/.adb-settings-owned" > "$work/dm.tmp" && mv "$work/dm.tmp" "$dm/.claude/.adb-settings-owned"
HOME="$dm" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >/dev/null 2>&1 && \
  bad "an opt-out over a receipt that could not be CLASSIFIED must fail, not publish an ownership-free replacement" || ok
[ "$(grep -c "^leaf$ADB_TAB" "$dm/.claude/.adb-settings-owned")" -eq "$dm_before" ] && ok \
  || bad "...and every owned row must survive"
jq -e '.sandbox.enabled == true' "$dm/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "...and the keys it could not prove ownership of must be left alone"
fi

if check_block a-present-source-row-decides-and-the-lin the-version-probe-three-outcomes-driven and-a-caller-that-ignores-the-status-is round-41-identity-when-the-count-holds-a; then
# --- a present source row decides, and the link is only the fallback --------------------------------
#
# The failed-takeover state is reachable: clone B replaces the root-doc link and then fails before
# refreshing the receipt — the no-jq provenance path does exactly that. The link then says "ours"
# while the source row still names A, and B's uninstall consumed and deleted settings whose record
# explicitly named somebody else. A source row is evidence about the RECEIPT; the link is evidence
# about the tree around it.
ft="$work/failedtakeover"; rm -rf "$ft"; mkdir -p "$ft/.claude"
echo '{"model":"opus"}' > "$ft/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$ft" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
sed "s|^source$ADB_TAB.*|source$ADB_TAB/some/other/clone|" "$ft/.claude/.adb-settings-owned" > "$work/ft.tmp" \
  && mv "$work/ft.tmp" "$ft/.claude/.adb-settings-owned"
HOME="$ft" bash "$ROOT/uninstall.sh" --agent claude >"$work/ft.log" 2>&1
jq -e '.sandbox.enabled == true' "$ft/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "a receipt naming ANOTHER clone must be left alone even when the root-doc link says this one — the link can be replaced by a takeover that then failed"
[ -f "$ft/.claude/.adb-settings-owned" ] && ok \
  || bad "...and its record must survive, since the clone that owns it still needs it"
grep -qi "names another clone" "$work/ft.log" && ok \
  || bad "...and the run must say whose it is, so the operator knows where to uninstall from"
fi

if check_block a-release-that-did-not-release-is-report round-41-identity-when-the-count-holds-a; then
# --- a release that did not release is reported, not reported as success ---------------------------
#
# The token used to be cleared BEFORE the removal, so an `rm`/`rmdir` defeated by an ACL or a
# read-only parent left the directory standing while the run reported a clean release — and every
# later install and uninstall was refused until the stale interval elapsed. Every path calls the
# helper now, which was the point of having one; a helper that swallows the failure just moves the
# silence one level down.
ur2="$work/unrelease"; rm -rf "$ur2"; mkdir -p "$ur2/.claude"
HOME="$ur2" bash -c '
  . "'"$ROOT"'/scripts/lib/common.sh"
  adb_settings_lock_take || exit 9
  chmod 500 "$HOME/.claude"          # the lock survives: its parent is no longer writable
  adb_settings_lock_drop; drc=$?
  chmod 700 "$HOME/.claude"
  exit "$drc"
' >"$work/unrelease.log" 2>&1 && \
  bad "a settings lock that could not be removed must NOT report a clean release — every later run is refused until somebody deletes it" || ok
grep -qi "could not be released" "$work/unrelease.log" && ok \
  || bad "...and must say so, naming the path, because the operator is the only one who can clear it"
rm -rf "$(adb_settings_lock_path "$ur2")" 2>/dev/null
fi

if check_block a-record-that-was-not-written-is-not-a-s round-41-identity-when-the-count-holds-a; then
# --- a record that was not written is not a success, whoever asks ----------------------------------
#
# `_adb_invalidate_stale_receipt` answers "does a stale claim still survive". On a FIRST refusal or
# skip there is nothing to invalidate, so it returns 0 — and two callers were still returning that
# as their own status, reporting success having recorded nothing. The opt-out was fixed when it was
# reported; these two are its siblings, swept rather than waited for.
#
# STRUCTURAL, and the reason is the one this file has recorded twice: the only drivable way to fail
# these publishes is a non-regular receipt path, and an earlier check catches that and returns 1
# before either branch is reached. What is checkable is that neither branch returns the
# invalidator's status any more.
awk '/_adb_invalidate_stale_receipt "\$receipt" "the refusal stands/{f=1}
     f && /return 1   # blocked-not-recorded/{print "ok"; exit}
     f && /return "\$invrc"|return \$\?/{exit}' "$ROOT/install.sh" | grep -q ok && ok \
  || bad "a blocked refusal whose receipt was not published must return non-zero — the invalidator's 0 means only that no stale claim survives"
awk '/_adb_invalidate_stale_receipt "\$receipt" "the skip stands/{f=1}
     f && /return 1   # skip-relinquished/{print "ok"; exit}
     f && /return \$\?/{exit}' "$ROOT/install.sh" | grep -q ok && ok \
  || bad "...and a skip whose receipt was not published must do the same"
[ "$(grep -c 'return \$?' "$ROOT/install.sh")" -eq 0 ] && ok \
  || bad "no path may hand the invalidator's benign status back as its own — that is the defect, and it is spelled the same way each time"
fi

if check_block the-receipt-must-be-proved-removable-bef the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- the receipt must be PROVED removable before the settings are rewritten ------------------------
#
# Deferring signals closed the interruption window and did nothing for an ordinary I/O failure
# between the same two durable changes: with the receipt made immutable, uninstall removed every
# owned leaf and then could not delete the record, leaving it claiming four values that were gone.
awk '/^unwire_settings\(\)/{f=1}
     f && /mv "\$receipt" "\$_rprobe"/{print "ok"; exit}
     f && /adb_publish_json "\$tmp" "\$settings"/{exit}' "$ROOT/uninstall.sh" | grep -q ok && ok \
  || bad "uninstall must prove the receipt can be removed BEFORE it rewrites settings.json — discovering it afterwards leaves the transaction half-applied"
# ...and the PROBE IS ITSELF TWO RENAMES, so the deferral opens before it. A signal between the
# move-aside and the restore strands the receipt at the `.probe` path, and the next install then
# reads the still-installed values as the operator's and publishes an ownership-free refusal over
# the evidence. Guarding the write while leaving the probe exposed is the same window one step
# earlier.
awk '/^unwire_settings\(\)/{f=1}
     f && /^[[:space:]]*adb_settings_lock_defer_signals/{print "ok"; exit}
     f && /mv "\$receipt" "\$_rprobe"/{exit}' "$ROOT/uninstall.sh" | grep -q ok && ok \
  || bad "the removability probe is itself two renames — signals must already be deferred when the first one runs"
# ORDERING, and it lives HERE rather than beside the crash it enabled. Every assertion above is
# about whether a deferral exists and where; this one is about a RESUME that precedes it. Placed
# earlier, it fired first on any mutation that moved the deferral at all and claimed those rows'
# witnesses — a correct assertion in the wrong place makes other guards look like accidents.
awk '/^unwire_settings\(\)/{f=1}
     f && /^[[:space:]]*adb_settings_lock_resume_signals/ && !d {print "early"; exit}
     f && /^[[:space:]]*adb_settings_lock_defer_signals/{d=1}
     f && /^}/{exit}' "$ROOT/uninstall.sh" | grep -q early && \
  bad "a resume inside unwire_settings must come after the deferral — before it there is nothing to resume" || ok
# ...and driven for real where the platform can make a file undeletable without privileges. macOS
# has `chflags uchg`; Linux's equivalent needs root, so this says SKIP rather than pretending.
if command -v chflags >/dev/null 2>&1; then
  im="$work/immutable"; rm -rf "$im"; mkdir -p "$im/.claude"
  echo '{"model":"opus"}' > "$im/.claude/settings.json"
  stub "2.1.259 (Claude Code)"
  HOME="$im" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
  chflags uchg "$im/.claude/.adb-settings-owned" 2>/dev/null
  HOME="$im" bash "$ROOT/uninstall.sh" --agent claude >"$work/im.log" 2>&1 && \
    bad "an uninstall that cannot remove the receipt must fail" || ok
  jq -e '.sandbox.enabled == true' "$im/.claude/settings.json" >/dev/null 2>&1 && ok \
    || bad "...and must leave settings.json UNTOUCHED — removing the leaves first is what strands the record"
  [ "$(grep -c "^leaf$ADB_TAB" "$im/.claude/.adb-settings-owned")" -gt 0 ] && ok \
    || bad "...and must leave the record's rows intact for the retry"
  chflags nouchg "$im/.claude/.adb-settings-owned" 2>/dev/null
  HOME="$im" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1 && ok \
    || bad "...and the retry must succeed once the receipt is removable"
else
  echo "SKIP: no chflags on this platform — the immutable-receipt case is pinned structurally above"
fi
fi

if check_block arming-is-what-makes-an-un-deferred-sign round-41-identity-when-the-count-holds-a; then
# --- arming is what makes an un-deferred signal release the lock --------------------------------
#
# Asserted at the LIBRARY, with no transaction in the way, and that is the point. Driven through
# `install.sh` this cannot fail: `wire_hooks` runs first and its deferring TERM handler survives
# into the version probe, so a signal there is recorded rather than fatal and the lock is released
# by the ordinary path — the fixture reports success while the arming it claims to cover is gone.
# Measured: with `_adb_arm_lock_traps` neutered the installer still exited 143 with the lock
# released. A guard whose subject is masked by a neighbouring mechanism is not a guard.
ad="$work/armdirect"; rm -rf "$ad"; mkdir -p "$ad/.claude"; rm -f "$work/arm.past"
HOME="$ad" bash -c '
  . "'"$ROOT"'/scripts/lib/common.sh"
  adb_settings_lock_take || exit 9
  kill -TERM $$
  : > "'"$work"'/arm.past"
'
ad_rc=$?
[ ! -f "$work/arm.past" ] && ok \
  || bad "an un-deferred TERM must be fatal — nothing after it may run"
[ "$ad_rc" -eq 143 ] && ok \
  || bad "...and must exit with the signal's own status, which is what the armed handler adds over bash's default (got $ad_rc)"
[ -e "$(adb_settings_lock_path "$ad")" ] && \
  bad "...and must release the lock on its way out — without the armed handler bash dies with the lock still held" || ok
fi

if check_block the-lock-is-released-when-the-phase-ends round-41-identity-when-the-count-holds-a; then
# --- the lock is released WHEN THE PHASE ENDS, not merely when the process does -------------------
#
# A STRUCTURAL PIN, and the reason it has to be one is worth stating: the EXIT trap releases the
# lock at process exit, so deleting the explicit release is invisible to every assertion made after
# the run finishes — which is every behavioural assertion available here. Both rows covering these
# call sites were observed staying GREEN for exactly that reason before this pin existed.
#
# The explicit call is not redundant. `install.sh` goes on to install the other agents and to prune
# retired payloads after the Claude phase; without it the settings lock would be held for the whole
# remaining process, blocking a concurrent `baseline update` far longer than the window it guards.
# What the trap covers is the ABNORMAL exit; what this covers is the ordinary one.
[ "$(grep -c 'adb_settings_lock_drop' "$ROOT/install.sh")" -eq 1 ] && ok \
  || bad "install.sh must release the settings lock explicitly when the Claude phase ends — the EXIT trap covers a crash, not a phase boundary"
[ "$(grep -c 'adb_settings_lock_drop' "$ROOT/uninstall.sh")" -eq 1 ] && ok \
  || bad "uninstall.sh must release the settings lock explicitly when the Claude phase ends, for the same reason"
fi

if check_block an-uninstall-with-no-claude-state-is-don round-41-identity-when-the-count-holds-a; then
# --- an uninstall with no Claude state is DONE, not blocked ---------------------------------------
#
# The lock directory is nested inside ~/.claude, so on a home that never had one — a clean machine,
# or someone who installed only Codex or Gemini — `adb_update_lock` cannot create it and fails
# exactly as a contended lock does. That reported "an install is writing" over a home with no
# Claude state at all, and ended the run "INCOMPLETE".
bare_home="$work/barehome"; rm -rf "$bare_home"; mkdir -p "$bare_home"
HOME="$bare_home" bash "$ROOT/uninstall.sh" --agent claude >"$work/bare.log" 2>&1 && ok \
  || bad "an uninstall on a home with no ~/.claude must succeed — there is nothing to remove"
grep -qi "INCOMPLETE" "$work/bare.log" && \
  bad "...and must not report the run INCOMPLETE" || ok
grep -qi "an install is writing" "$work/bare.log" && \
  bad "...and must not blame a concurrent install for an absent directory" || ok
[ -e "$bare_home/.claude" ] && \
  bad "...and must not CREATE ~/.claude in order to lock it — an uninstall may not materialise the tree it removes" || ok
fi

if check_block a-version-skip-returns-the-record-s-stat the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- a version skip returns the RECORD's status ----------------------------------------------------
#
# `_adb_record_skip` returns non-zero only when it could neither publish the replacement receipt nor
# remove the stale one, which leaves the prior `installed` rows able to authorise a removal. A
# branch that discarded that status let an automatic self-heal report success over it.
#
# A STRUCTURAL PIN for the propagation, and the reason is measured rather than assumed: the only
# portable way to make the invalidator's `rm -f` fail is a read-only parent directory, and that same
# condition makes the LOCK's `mkdir` fail first — so the run never reaches the receipt. The
# behavioural half that IS drivable is asserted below it.
[ "$(grep -c '_adb_record_skip skipped-[a-z-]* .*|| skiprc=\$?' "$ROOT/install.sh")" -eq 2 ] && ok \
  || bad "both version-skip branches must capture _adb_record_skip's status, not discard it"
[ "$(grep -c 'return "\$skiprc"' "$ROOT/install.sh")" -eq 2 ] && ok \
  || bad "...and both must RETURN it — capturing a status nobody returns is the same defect"
# ...and a skip that records cleanly still succeeds, which is what stops the pin above being
# satisfied by a branch that simply always fails.
okskip="$work/okskip"; rm -rf "$okskip"; mkdir -p "$okskip/.claude"
stub "2.1.100 (Claude Code)"
HOME="$okskip" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1 && ok \
  || bad "a below-floor skip whose receipt WAS written must still succeed"
fi

if check_block a-skip-whose-record-could-not-be-written the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- a skip whose RECORD could not be written says so, on both non-writing paths -----------------
#
# The receipt is the entire reason a skip is retried rather than frozen into a permanent absence
# (D98), and `_adb_carry_rows` may have relinquished ownership on the way here — so a surviving
# `installed` record still claims keys this run just decided are no longer ours. Silence there is
# the worst of the three outcomes: the operator is told the skip happened and never told that its
# reason, and the ownership decision behind it, did not reach disk.
inv_home="$work/invalidate"; rm -rf "$inv_home"; mkdir -p "$inv_home/.claude"
echo '{"model":"opus"}' > "$inv_home/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$inv_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
# The receipt path is OCCUPIED BY A DIRECTORY, so `adb_publish_json` refuses it while everything
# around it still works — the one shape that fails the publish without also breaking the fixture.
rm -f "$inv_home/.claude/.adb-settings-owned"; mkdir "$inv_home/.claude/.adb-settings-owned"
stub "2.1.100 (Claude Code)"
HOME="$inv_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >"$work/inv1.log" 2>&1
grep -qi "the skip stands, but its REASON is not recorded" "$work/inv1.log" && ok \
  || bad "a version skip whose receipt could not be published must say the reason did not reach disk"
stub "2.1.259 (Claude Code)"
HOME="$inv_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >"$work/inv2.log" 2>&1
grep -qi "\-\-no-sandbox was honoured" "$work/inv2.log" && ok \
  || bad "...and the opt-out path must say the same — it reaches the identical invalidator"
rm -rf "$inv_home/.claude/.adb-settings-owned"
fi

if check_block ownership-is-proved-against-the-receipt the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- ownership is proved against the RECEIPT, never against the fragment -------------------------
#
# Asking the write path meant a clone whose payload is missing or damaged dropped every row even
# when each live value still equalled the one recorded for it — the keys stayed installed and
# became unremovable.
dmg="$work/damagedfrag"; rm -rf "$dmg"; mkdir -p "$dmg/.claude"
echo '{"model":"opus"}' > "$dmg/.claude/settings.json"
HOME="$dmg" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
dmg_clone="$work/dmgclone"; rm -rf "$dmg_clone"; mkdir -p "$dmg_clone"
( cd "$ROOT" && cp -R . "$dmg_clone" ) >/dev/null 2>&1; rm -rf "$dmg_clone/.git"
printf '{"sandbox":' > "$dmg_clone/agents/claude/settings.fragment.json"
HOME="$dmg" PATH="$work/bin:$PATH" bash "$dmg_clone/install.sh" --agent claude --no-hooks --no-sandbox >/dev/null 2>&1
[ "$(grep -c "^leaf$ADB_TAB" "$dmg/.claude/.adb-settings-owned" || true)" -eq 5 ] && ok \
  || bad "a damaged FRAGMENT must not cost ownership — every live value still equals its recorded one, and the keys would otherwise stay installed and unremovable"
fi

if check_block a-container-retirement-deletes-is-no-lon the-merge-s-verdicts-under-the-all-or-no and-a-caller-that-ignores-the-status-is; then
# --- a container retirement deletes is no longer ours --------------------------------------------
#
# Carrying it forward would claim an empty object the operator later creates at that path.
r="$(m '{"model":"opus"}' "$work/empty-receipt")"
printf '%s' "$r" | jq '.settings' > "$work/cret.json"
adb_claude_settings_leaf_rows "$PAYLOAD" "$(printf '%s' "$r" | jq -c .wrote)" "$(printf '%s' "$r" | jq -c .created)" \
  | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" "$(adb_sha256 "$PAYLOAD")" > "$work/cret-receipt"
jq 'del(.sandbox.network)' "$PAYLOAD" > "$work/cret-payload.json"
r="$(adb_claude_settings_merge "$work/cret.json" "$work/cret-payload.json" "$work/cret-receipt")"
[ "$(names "$r" created)" = "sandbox,sandbox.credentials" ] && ok \
  || bad "a container retirement emptied must be dropped from ownership; created: $(names "$r" created)"
fi

if check_block a-rollback-restores-the-symlink-not-the round-41-identity-when-the-count-holds-a; then
# --- a rollback restores the SYMLINK, not the bytes behind it ------------------------------------
grep -qF 'ln -s "$link_target" "$settings"' "$ROOT/install.sh" && ok \
  || bad "the rollback must restore a symlink destination as a symlink — the pre-image is dereferenced bytes, and writing them back loses the topology permanently"
fi

if check_block the-opt-out-rechecks-what-it-carries the-version-probe-three-outcomes-driven an-unreadable-receipt-is-not-an-absent-o round-41-identity-when-the-count-holds-a; then
# --- the opt-out rechecks what it carries --------------------------------------------------------
#
# `--no-sandbox` preserves ownership so an earlier install is not orphaned, but carrying it BLINDLY
# kept claiming a leaf the operator had since deleted — and if they later recreated that value by
# hand, uninstall would remove it as ours. A divergence relinquishes the surface, and the opt-out
# is not an exception.
oo_home="$work/optoutrecheck"; rm -rf "$oo_home"; mkdir -p "$oo_home/.claude"
echo '{"model":"opus"}' > "$oo_home/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$oo_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
[ "$(grep -c "^leaf$ADB_TAB" "$oo_home/.claude/.adb-settings-owned")" -eq 5 ] && ok || bad "precondition: the install should own five leaves"
# unchanged: --no-sandbox keeps ownership, so an earlier install is not orphaned
HOME="$oo_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >/dev/null 2>&1
[ "$(grep -c "^leaf$ADB_TAB" "$oo_home/.claude/.adb-settings-owned")" -eq 5 ] && ok \
  || bad "--no-sandbox over an UNCHANGED install must keep its ownership rows"
# the SAME rule governs the version skips, which is the finding one path over: a below-floor or
# unprobeable run must not keep claiming a leaf the operator has since changed.
skip_home="$work/skiprecheck"; rm -rf "$skip_home"; mkdir -p "$skip_home/.claude"
echo '{"model":"opus"}' > "$skip_home/.claude/settings.json"
HOME="$skip_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
jq 'del(.sandbox.enabled)' "$skip_home/.claude/settings.json" > "$work/sk.json" && mv "$work/sk.json" "$skip_home/.claude/settings.json"
stub "2.1.100 (Claude Code)"
HOME="$skip_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
[ "$(grep -c "^leaf$ADB_TAB" "$skip_home/.claude/.adb-settings-owned" || true)" -eq 0 ] && ok \
  || bad "a below-floor skip over a DIVERGED install must relinquish ownership, exactly as the opt-out does"
stub "2.1.259 (Claude Code)"

# settings that cannot be READ are inability to prove, and drop the rows too
unread_home="$work/unreadable"; rm -rf "$unread_home"; mkdir -p "$unread_home/.claude"
echo '{"model":"opus"}' > "$unread_home/.claude/settings.json"
HOME="$unread_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
rm -f "$unread_home/.claude/settings.json"
HOME="$unread_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >/dev/null 2>&1
[ "$(grep -c "^leaf$ADB_TAB" "$unread_home/.claude/.adb-settings-owned" || true)" -eq 0 ] && ok \
  || bad "an absent settings.json is inability to prove ownership and must drop the carried rows"
# ...but one that EXISTS and cannot be READ OR PARSED is a different fact, and this rule is the
# REVERSE of the one that stood here. It used to require the rows dropped, on the reasoning that an
# unprovable claim must not be kept — and the consequence was worse than the premise: the run
# published a skip receipt with NO ownership rows while every sandbox key stayed installed, so
# uninstall could never remove them and the next install read them as the operator's and refused.
#
# Keeping them is safe because removal is value-gated independently: a recorded leaf is deleted only
# while its live value still equals the recorded one, so a retained row can never delete something
# the operator put there. An ABSENT or EMPTY file stays a relinquishment, because no file means no
# keys and there is genuinely nothing left to own.
bad_home="$work/unparseable"; rm -rf "$bad_home"; mkdir -p "$bad_home/.claude"
echo '{"model":"opus"}' > "$bad_home/.claude/settings.json"
HOME="$bad_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
bad_rows="$(grep -c "^leaf$ADB_TAB" "$bad_home/.claude/.adb-settings-owned")"
printf '{"sandbox": \n' > "$bad_home/.claude/settings.json"
HOME="$bad_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >"$work/bad.log" 2>&1 && \
  bad "an opt-out over settings that cannot be parsed must FAIL — writing a rowless receipt there leaves every installed key unremovable" || ok
[ "$(grep -c "^leaf$ADB_TAB" "$bad_home/.claude/.adb-settings-owned")" -eq "$bad_rows" ] && ok \
  || bad "...and must keep every carried row: ownership was neither proved nor given up, and removal is value-gated anyway"
grep -qi "neither proved nor" "$work/bad.log" && ok \
  || bad "...and must say which of the two it is, rather than reporting a relinquishment it did not make"

# diverged: the surface is the operator's, so the opt-out records the choice without claiming it
jq 'del(.sandbox.enabled)' "$oo_home/.claude/settings.json" > "$work/oo.json" && mv "$work/oo.json" "$oo_home/.claude/settings.json"
HOME="$oo_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >"$work/oo.log" 2>&1
[ "$(grep -c "^leaf$ADB_TAB" "$oo_home/.claude/.adb-settings-owned" || true)" -eq 0 ] && ok \
  || bad "--no-sandbox over a DIVERGED install must relinquish ownership, or a value the operator recreates by hand is later deleted as ours"
[ "$(adb_claude_settings_disposition "$oo_home/.claude/.adb-settings-owned")" = skipped-optout ] && ok \
  || bad "...and must still record the opt-out itself"
fi

if check_block an-empty-or-absent-settings-json-is-subs the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- an empty or absent settings.json is SUBSTITUTED, never created in place ---------------------
#
# `echo '{}' > "$settings"` follows a symlink, so a dangling link had its target created before the
# publish replaced the link — a write outside ~/.claude from a path whose design is rename-only.
sym_home="$work/symhome"; rm -rf "$sym_home"; mkdir -p "$sym_home/.claude"
ln -s "$sym_home/outside-target.json" "$sym_home/.claude/settings.json"
HOME="$sym_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
# A LINK TO AN EMPTY TARGET IS THE CASE THE SUBSTITUTION STILL HANDLES. Since round 50 a DANGLING link
# is refused before this path, so the in-place write is only reachable through `empty` — where it
# follows the link out of ~/.claude exactly as it used to.
sym_e="$work/symempty"; rm -rf "$sym_e"; mkdir -p "$sym_e/.claude"
: > "$sym_e/outside-empty.json"
ln -s "$sym_e/outside-empty.json" "$sym_e/.claude/settings.json"
HOME="$sym_e" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
[ -s "$sym_e/outside-empty.json" ] && bad "an empty settings target reached through a link must not be written in place — the publish is rename-only for exactly this reason" || ok
[ -e "$sym_home/outside-target.json" ] && bad "a dangling settings symlink must not have its target created — the publish is rename-only for exactly this reason" || ok
# ...and a HOME with no settings.json at all still installs.
none_home="$work/nonehome"; rm -rf "$none_home"; mkdir -p "$none_home/.claude"
HOME="$none_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
jq -e '.sandbox.enabled == true' "$none_home/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "an absent settings.json must still receive the fragment"
fi

if check_block a-failed-retirement-prune-must-not-be-fo round-41-identity-when-the-count-holds-a; then
# --- a failed retirement prune must not be followed by an ownership-free receipt -----------------
#
# A `skipped-blocked` receipt carries no rows, so writing one after a prune that could not be
# published leaves the retired key installed with nothing able to remove it.
# A STRUCTURAL PIN on the abort itself, not on the comment beside it: driving this needs a
# settings publish that fails while the receipt publish would succeed, and every fixture that
# blocks the one blocks the other. Pinning the comment would have been worse than useless — it
# stays green while the `return` it describes is removed.
grep -qF 'return 1   # prune-abort' "$ROOT/install.sh" && ok \
  || bad "a prune that could not be published must abort before replacing the receipt, not leave the retired key unrecorded"
fi

if check_block a-damaged-fragment-is-refused-not-read-a the-merge-s-verdicts-under-the-all-or-no; then
# --- a damaged FRAGMENT is refused, not read as "ships nothing" ----------------------------------
#
# A payload that is non-empty but holds only whitespace slurps to `[]`, and the old `// {}` turned
# that into an empty fragment — so an established install classified EVERY recorded leaf as
# retired, removed the protections, and published a receipt whose digest made the damaged file
# look current.
for frag in '   ' '' '{"a":1}{"b":2}' 'null' 'false' '[1]' '"str"'; do
  printf '%s\n' "$frag" > "$work/badfrag.json"
  if adb_claude_settings_merge "$work/installed.json" "$work/badfrag.json" "$work/installed-receipt" >/dev/null 2>&1
  then bad "a fragment of [$frag] must be REFUSED, never read as shipping nothing"
  else ok; fi
done
# ...and removal is unaffected, because it never reads the payload at all.
adb_claude_settings_merge "$work/installed.json" "$work/badfrag.json" "$work/installed-receipt" --remove >/dev/null 2>&1 \
  && ok || bad "removal must still ignore the payload entirely"
fi

if check_block provenance-names-the-clone-that-last-wro the-version-probe-three-outcomes-driven and-a-caller-that-ignores-the-status-is round-41-identity-when-the-count-holds-a; then
# --- provenance names the clone that LAST WROTE the receipt --------------------------------------
#
# `source` is not ownership and must not be carried forward: a receipt that kept naming clone A
# after clone B took the install over would make B's own uninstall refuse B's settings as somebody
# else's — the exact failure the source row was added to prevent, one clone over.
prov_home="$work/provhome"; rm -rf "$prov_home"; mkdir -p "$prov_home/.claude"
echo '{"model":"opus"}' > "$prov_home/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$prov_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
[ "$(adb_claude_settings_receipt_source "$prov_home/.claude/.adb-settings-owned")" = "$ROOT" ] && ok \
  || bad "an install must record its own clone as the receipt source"
clone_b2="$work/cloneB2"; rm -rf "$clone_b2"; mkdir -p "$clone_b2"
( cd "$ROOT" && cp -R . "$clone_b2" ) >/dev/null 2>&1; rm -rf "$clone_b2/.git"
HOME="$prov_home" PATH="$work/bin:$PATH" bash "$clone_b2/install.sh" --agent claude --no-hooks --no-sandbox >/dev/null 2>&1
[ "$(adb_claude_settings_receipt_source "$prov_home/.claude/.adb-settings-owned")" = "$clone_b2" ] && ok \
  || bad "a non-writing path must refresh the source to the clone that wrote it, not carry the previous one"
[ "$(grep -c "^leaf$ADB_TAB" "$prov_home/.claude/.adb-settings-owned")" -eq 5 ] && ok \
  || bad "refreshing the source must not drop the ownership rows"
[ "$(grep -c "^source$ADB_TAB" "$prov_home/.claude/.adb-settings-owned")" -eq 1 ] && ok \
  || bad "a receipt must carry exactly one source row"

# ...and the no-jq path refreshes it too. Every primitive that render needs is grep and printf, so
# returning early without doing it leaves a receipt naming the PREVIOUS clone while the root-doc
# link names this one — and an uninstall from here that also lacks jq removes that link before
# failing, so the retry it advises rejects the receipt as somebody else's.
grep -qF 'PROVENANCE IS STILL REFRESHED' "$ROOT/install.sh" && ok \
  || bad "the no-jq path must refresh the receipt source — none of that render needs jq"
fi

if check_block a-refusal-that-cannot-be-recorded-must-n round-41-identity-when-the-count-holds-a; then
# --- a refusal that cannot be recorded must not leave the old claim standing ---------------------
#
# Returning success left the previous `installed` receipt in place with a matching digest, so the
# refusal was never re-reported and its ownership rows could still authorise a removal.
# A STRUCTURAL PIN, and named as one. Driving the REMOVAL behaviourally needs a publish that fails
# while the subsequent `rm` succeeds, and the temp path is PID-derived — every fixture that breaks
# the one breaks the other. (The branch ABOVE it is drivable, and is: see the occupied-receipt
# fixture earlier in this file.) What is checkable here is that the failure path invalidates rather
# than returning success, and that it fails loudly when it cannot.
#
# ONE SITE, and the pin depends on that. The blocked-refusal path used to carry its own copy of
# this body, so this unanchored grep matched either one and the mutation row covering it stayed
# green with the other still answering — the row could not fail. Every failed-publish path now
# routes through `_adb_invalidate_stale_receipt`; a second copy would silently disarm this pin
# again, so the count is asserted, not assumed.
[ "$(grep -cF 'if rm -f "$receipt"; then' "$ROOT/install.sh")" -eq 1 ] && ok \
  || bad "a refusal whose record could not be published must remove the previous ownership record through the ONE shared invalidator — a second copy disarms the pin below"
awk '/stale ownership record could not be/{print "loud"; exit}' "$ROOT/install.sh" | grep -q loud && ok \
  || bad "...and must fail loudly when even that removal is impossible"
fi

if check_block the-pinned-model-says-what-it-omitted-on round-41-identity-when-the-count-holds-a; then
# --- the pinned model says what it omitted, on EVERY path ----------------------------------------
#
# The omission is security-relevant, and the branch that lacks jq is precisely where going unsaid
# matters most.
# A STRUCTURAL PIN, and named as one: driving the pinned installer without jq needs a published
# artifact and belongs to check-pinned-install.sh. What is checkable here is WHERE the line sits.
# Inside the `else` it is indented six spaces; at the loop body level it is four — and only the
# second prints on both paths.
grep -qE '^    _pi_say "  allowlist  NOT written' "$ROOT/scripts/lib/pinned-install.sh" && ok \
  || bad "the pinned allowlist omission must sit at the loop body level, not inside the jq-success branch — the degraded path is where an unsaid omission matters most"
grep -qE '^      _pi_say "  allowlist  NOT written' "$ROOT/scripts/lib/pinned-install.sh" && \
  bad "the pinned allowlist omission is indented inside a branch — it will not print without jq" || ok
fi

if check_block a-skip-must-never-discard-ownership-of-k the-merge-s-verdicts-under-the-all-or-no the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- a SKIP must never discard ownership of keys already written ---------------------------------
#
# "Write no new keys" is not "forget the ones already there". A CLI that becomes unprobeable, or is
# downgraded below the floor, must not replace an `installed` receipt with an empty one while the
# values stay in settings.json — uninstall could then never remove them, and the next install would
# read them as the operator's and record an empty ownership set for good.
for d in unprobeable belowfloor; do
  sk_home="$work/skip-$d"; mkdir -p "$sk_home/.claude"
  cp "$work/installed.json" "$sk_home/.claude/settings.json"
  cp "$work/installed-receipt" "$sk_home/.claude/.adb-settings-owned"
  case "$d" in
    unprobeable) sk_path="/usr/bin:/bin" ;;
    belowfloor)  stub "2.1.100 (Claude Code)"; sk_path="$work/bin:/usr/bin:/bin" ;;
  esac
  HOME="$sk_home" PATH="$sk_path" bash "$ROOT/install.sh" --agent claude --no-hooks >"$work/skip-$d.log" 2>&1
  [ "$(grep -c "^leaf$ADB_TAB" "$sk_home/.claude/.adb-settings-owned" 2>/dev/null || true)" -eq 5 ] && ok \
    || bad "a '$d' skip must carry the previous receipt's leaf rows forward — dropping them strands every key it just declined to touch"
  # ...and it still records WHICH skip, so the retry/opt-out distinction survives.
  case "$(adb_claude_settings_disposition "$sk_home/.claude/.adb-settings-owned")" in
    skipped-unprobeable|skipped-below-floor) ok ;;
    *) bad "a '$d' skip must still record its disposition" ;;
  esac
done
stub "2.1.259 (Claude Code)"
fi

if check_block no-sandbox-is-recorded-even-without-jq round-41-identity-when-the-count-holds-a a-skip-must-never-discard-ownership-of-k; then
# --- --no-sandbox is recorded even without jq ----------------------------------------------------
# A missing jq is a supported degraded environment, and the opt-out receipt is plain text. If the
# flag went unrecorded there, the first update after jq arrived would apply the fragment over a
# choice the operator made by contract.
nojq_home="$work/nojq"; mkdir -p "$nojq_home/.claude"
# THE SAME ENVIRONMENT MINUS jq, built by mirroring every PATH directory as symlinks and omitting
# only `jq`. Dropping jq's whole directory is not equivalent — on this machine jq lives in
# /usr/bin beside `sed` and `mktemp`, so removing it starves the installer's own CRLF bootstrap
# scan and the run would test the fixture rather than the flag.
nojq_bin="$work/nojqbin"; mkdir -p "$nojq_bin"
printf '%s' "$PATH" | tr ':' '\n' | while IFS= read -r d; do
  [ -n "$d" ] && [ -d "$d" ] || continue
  for f in "$d"/*; do
    b="${f##*/}"
    [ "$b" = "jq" ] && continue
    [ -e "$nojq_bin/$b" ] && continue
    [ -x "$f" ] && ln -s "$f" "$nojq_bin/$b" 2>/dev/null
  done
done
nojq_path="$nojq_bin"
if PATH="$nojq_path" command -v jq >/dev/null 2>&1; then
  printf 'NOTE: jq is still reachable in the mirrored PATH — skipping the no-jq opt-out case\n' >&2
elif ! PATH="$nojq_path" command -v sed >/dev/null 2>&1; then
  printf 'NOTE: the mirrored PATH is missing core tools — skipping the no-jq opt-out case\n' >&2
else
  HOME="$nojq_home" PATH="$nojq_path" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >"$work/nojq.log" 2>&1
  [ "$(adb_claude_settings_disposition "$nojq_home/.claude/.adb-settings-owned")" = skipped-optout ] && ok \
    || bad "--no-sandbox must be recorded even when jq is absent — its receipt is plain text, and an unrecorded opt-out is overridden by the next update"
fi
fi

if check_block round-42-unresolved-receipt-links-counts the-version-probe-three-outcomes-driven round-39-completeness-judged-against-the round-41-identity-when-the-count-holds-a no-sandbox-is-recorded-even-without-jq; then
# --- round 42: unresolved receipt links, counts without jq, and exact counts --------------------------
#
# BEHAVIOURAL, each through the real entry point in its own HOME.
_r42() { mkdir -p "$1/.claude"; echo '{}' > "$1/.claude/settings.json"; stub "2.1.259 (Claude Code)"
         HOME="$1" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1; }
_r42r=.claude/.adb-settings-owned
_r42nojq=1
if PATH="$nojq_path" command -v jq >/dev/null 2>&1 || ! PATH="$nojq_path" command -v sed >/dev/null 2>&1; then
  _r42nojq=0; printf 'NOTE: no usable jq-free PATH — skipping the round-42 no-jq cases\n' >&2
fi
# The jq-free count check answers the header, not the payload.
_ca() { local r=0; adb_claude_settings_count_agrees "$1" || r=$?; printf '%s' "$r"; }
{ cat "$_lc/full"; printf 'leaf%s["model"]%s"opus"\n' "$ADB_TAB" "$ADB_TAB"; } > "$_lc/surplus"
[ "$(_ca "$_lc/full")" = 0 ] && ok || bad "the jq-free count check must accept a receipt whose rows match its header (got $(_ca "$_lc/full"))"
[ "$(_ca "$_cr/lost")" = 23 ] && ok \
  || bad "the jq-free count check must answer 23 for a receipt short of its own count (got $(_ca "$_cr/lost"))"
[ "$(_ca "$_lc/surplus")" = 21 ] && ok \
  || bad "the jq-free count check must answer 21 for rows beyond the recorded count (got $(_ca "$_lc/surplus"))"
if [ "$_r42nojq" -eq 1 ]; then
  # An unresolved receipt link stops the no-jq provenance refresh: it is not an absent receipt.
  _h="$work/r42-unresolved-refresh"; rm -rf "$_h"; _r42 "$_h"
  mv "$_h/$_r42r" "$_h/receipt-target"; ln -s "$_h/missing" "$_h/$_r42r"
  _rc=0; HOME="$_h" PATH="$nojq_path" bash "$ROOT/install.sh" --agent claude --no-hooks >"$work/r42-ur.log" 2>&1 || _rc=$?
  [ "$_rc" -ne 0 ] && grep -q 'does not resolve' "$work/r42-ur.log" && ok \
    || bad "a no-jq run over a receipt link that does not resolve must fail and say so — skipped as absent, the record kept naming the previous clone (got $_rc)"
  # The no-jq refresh re-renders, so a record short of its own count must not be refreshed.
  _h="$work/r42-count-refresh"; rm -rf "$_h"; _r42 "$_h"
  awk '/^leaf\t/ && !n {n=1; next} {print}' "$_h/$_r42r" > "$work/r42.r" && mv "$work/r42.r" "$_h/$_r42r"
  _before="$(cat "$_h/$_r42r")"
  _rc=0; HOME="$_h" PATH="$nojq_path" bash "$ROOT/install.sh" --agent claude --no-hooks >"$work/r42-cr.log" 2>&1 || _rc=$?
  [ "$_rc" -ne 0 ] && [ "$(cat "$_h/$_r42r")" = "$_before" ] && ok \
    || bad "a no-jq provenance refresh must refuse a receipt short of its own count and leave it untouched — re-rendered, the loss came back under a consistent header (got $_rc)"
  # ...and the no-jq carry can count what it cannot validate.
  _ncr=0; _nco="$(PATH="$nojq_path" _crq "$_cr/lost" "$_cr/settings.json" "$PAYLOAD" 2>/dev/null)" || _ncr=$?
  [ "$_ncr" -eq 23 ] && [ -z "$_nco" ] && ok \
    || bad "without jq, carrying ownership must refuse a record short of its own count and carry nothing — it cannot validate rows, but it can count them (got $_ncr)"
fi
# Uninstall refuses an unresolved receipt link BEFORE it unlinks the root doc.
_h="$work/r42-unresolved-uninstall"; rm -rf "$_h"; _r42 "$_h"
mv "$_h/$_r42r" "$_h/receipt-target"; ln -s "$_h/missing" "$_h/$_r42r"
_rc=0; HOME="$_h" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1 || _rc=$?
[ "$_rc" -ne 0 ] && [ -L "$_h/.claude/CLAUDE.md" ] && ok \
  || bad "uninstall must refuse a receipt link that does not resolve BEFORE unlinking the root doc — once the target is back, a legacy record has nothing left to prove it ours (got $_rc)"
# A malformed count is read from the receipt, so it blocks a removal.
_h="$work/r42-malformed-count"; rm -rf "$_h"; _r42 "$_h"
awk '/^leaf\t/ && !n {n=1; next} {print}' "$_h/$_r42r" | sed 's/^leaves .*/leaves 4x/' > "$work/r42.r" && mv "$work/r42.r" "$_h/$_r42r"
_rc=0; HOME="$_h" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1 || _rc=$?
[ "$_rc" -ne 0 ] && [ -e "$_h/$_r42r" ] && ok \
  || bad "uninstall must refuse a receipt whose leaf count is malformed, and keep it — removal never reads the header again, so a hidden lost row was stranded with the record deleted (got $_rc)"
fi

if check_block round-43-rows-counted-both-ways-exact-pa round-39-completeness-judged-against-the round-41-identity-when-the-count-holds-a round-42-unresolved-receipt-links-counts; then
# --- round 43: rows counted both ways, exact pairs, anchored containers, an unusable ~/.claude ---------
#
# BEHAVIOURAL. A duplicate row keeps the header and the distinct paths intact; only the ROW count sees it.
# Recorded under a changed digest, so the pair check cannot answer for it.
_z=0000000000000000000000000000000000000000000000000000000000000000
awk -v t="$ADB_TAB" '/^leaf\t/ && !d {d=1; print "leaf" t "[\"sandbox\",\"enabled\"]" t "false"} {print}' "$_lc/full" \
  | sed "s/^payload .*/payload $_z/" > "$_lc/duprow"
_dr=0; _adb_claude_settings_rows_complete "$_lc/duprow" "$PAYLOAD" || _dr=$?
[ "$_dr" -eq 21 ] && ok \
  || bad "a duplicate leaf row under an unchanged header is DAMAGE (21) — the removal trusts the first row, so a doctored duplicate made an operator edit look ours (got $_dr)"
# While the digest is current the recorded pairs must EQUAL the payload's: no extra path under a raised
# header, and no value the payload never shipped.
{ cat "$_lc/full"; printf 'leaf%s["model"]%s"opus"\n' "$ADB_TAB" "$ADB_TAB"; } | awk '/^leaves /{ $2 = $2 + 1 } {print}' > "$_lc/raised"
_pr=0; _adb_claude_settings_rows_complete "$_lc/raised" "$PAYLOAD" || _pr=$?
[ "$_pr" -eq 21 ] && ok \
  || bad "an extra path under a raised header must answer 21 while the digest is current — uninstall deleted the unrelated live key it named (got $_pr)"
sed "s/^\(leaf${ADB_TAB}\[\"sandbox\",\"enabled\"\]${ADB_TAB}\)true$/\1false/" "$_lc/full" > "$_lc/revalued"
[ "$(grep -c "${ADB_TAB}false$" "$_lc/revalued")" -eq 1 ] && ok || bad "precondition: the revalued receipt must record a changed value"
_vr=0; _adb_claude_settings_rows_complete "$_lc/revalued" "$PAYLOAD" || _vr=$?
[ "$_vr" -eq 21 ] && ok \
  || bad "a recorded value the payload never shipped must answer 21 while the digest is current — removal deletes a live value because it equals the recorded one (got $_vr)"
# A container row is ours only as the ancestor of a leaf the receipt records.
_h="$work/r43-container"; rm -rf "$_h"; _r42 "$_h"
{ cat "$_h/$_r42r"; printf 'container%s["operator_object"]\n' "$ADB_TAB"; } > "$work/r43.r" && mv "$work/r43.r" "$_h/$_r42r"
jq '.operator_object = {}' "$_h/.claude/settings.json" > "$work/r43.s" && mv "$work/r43.s" "$_h/.claude/settings.json"
HOME="$_h" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1
jq -e '.operator_object == {}' "$_h/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "a container row with no recorded leaf beneath it must not authorize a deletion — uninstall removed the operator's own empty object (got $(jq -c . "$_h/.claude/settings.json" 2>/dev/null))"
# Only an ABSENT ~/.claude is nothing to remove.
_h="$work/r43-root-file"; rm -rf "$_h"; mkdir -p "$_h"; echo x > "$_h/.claude"
_rc=0; HOME="$_h" bash "$ROOT/uninstall.sh" --agent claude >"$work/r43-rf.log" 2>&1 || _rc=$?
_h2="$work/r43-root-link"; rm -rf "$_h2"; mkdir -p "$_h2"; ln -s "$_h2/gone" "$_h2/.claude"
_rc2=0; HOME="$_h2" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1 || _rc2=$?
[ "$_rc" -ne 0 ] && [ "$_rc2" -ne 0 ] && grep -q 'not a directory this run can enter' "$work/r43-rf.log" && ok \
  || bad "an occupied ~/.claude that is not an enterable directory must fail — reported as nothing to remove, the install came back when the link target did (file $_rc, link $_rc2)"
_h3="$work/r43-root-absent"; rm -rf "$_h3"; mkdir -p "$_h3"
_rc3=0; HOME="$_h3" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1 || _rc3=$?
[ "$_rc3" -eq 0 ] && ok || bad "...while a ~/.claude that is truly absent is still nothing to remove (got $_rc3)"
fi

if check_block round-44-exact-pairs-on-the-legacy-branc the-version-probe-three-outcomes-driven round-39-completeness-judged-against-the round-41-identity-when-the-count-holds-a no-sandbox-is-recorded-even-without-jq round-42-unresolved-receipt-links-counts; then
# --- round 44: exact pairs on the legacy branch, a disposition before a no-jq carry, one payload read ---
#
# BEHAVIOURAL. A legacy receipt (no `leaves` header) under a matching digest carries exactly the shipped
# pairs, as a counted one does: an extra row is damage, not a retirement.
{ grep -v '^leaves ' "$_lc/full"; printf 'leaf%s["operator"]%s"keep"\n' "$ADB_TAB" "$ADB_TAB"; } > "$_lc/legacy-extra"
_le=0; _adb_claude_settings_rows_complete "$_lc/legacy-extra" "$PAYLOAD" || _le=$?
[ "$_le" -eq 21 ] && ok \
  || bad "a legacy receipt under a matching digest must carry exactly the shipped pairs — an extra row answered 0 and uninstall deleted the operator key it named (got $_le)"
grep -v '^leaves ' "$_lc/full" > "$_lc/legacy-intact"
_li=0; _adb_claude_settings_rows_complete "$_lc/legacy-intact" "$PAYLOAD" || _li=$?
[ "$_li" -eq 0 ] && ok || bad "...while an intact legacy receipt still passes (got $_li)"
if [ "$_r42nojq" -eq 1 ]; then
  # Without jq, only a disposition that owns rows may carry them.
  _h="$work/r44-blocked-optout"; rm -rf "$_h"; _r42 "$_h"
  sed 's/^disposition .*/disposition skipped-blocked/' "$_h/$_r42r" > "$work/r44.r" && mv "$work/r44.r" "$_h/$_r42r"
  HOME="$_h" PATH="$nojq_path" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >/dev/null 2>&1
  _bn="$(grep -c "^leaf$ADB_TAB" "$_h/$_r42r" 2>/dev/null)"
  [ "$_bn" = 0 ] && ok \
    || bad "without jq, an opt-out over a record that owns nothing must carry nothing — a skipped-blocked receipt's rows became an ownership-bearing opt-out (got $_bn rows)"
  _h="$work/r44-damaged-optout"; rm -rf "$_h"; _r42 "$_h"
  grep -v '^disposition' "$_h/$_r42r" > "$work/r44.r" && mv "$work/r44.r" "$_h/$_r42r"; _before="$(cat "$_h/$_r42r")"
  _rc=0; HOME="$_h" PATH="$nojq_path" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >/dev/null 2>&1 || _rc=$?
  [ "$_rc" -ne 0 ] && [ "$(cat "$_h/$_r42r")" = "$_before" ] && ok \
    || bad "without jq, an opt-out over a receipt whose disposition cannot be read must refuse and keep it unchanged (got $_rc)"
fi
# The install reads its payload ONCE: a clone that changes mid-run cannot split settings from their record.
# The rewrite happens at the first hash call, where a pull landing between the merge and the digest would.
_sc="$work/r44-snapshot-clone"; rm -rf "$_sc" "$work/r44wrap" "$work/r44.swapped"; mkdir -p "$_sc" "$work/r44wrap"
( cd "$ROOT" && tar cf - --exclude .git . ) | ( cd "$_sc" && tar xf - )
_sf="$_sc/agents/claude/settings.fragment.json"
for _b in sha256sum shasum openssl; do
  _real="$(command -v "$_b" 2>/dev/null)" || continue
  printf '#!/bin/sh\nif [ ! -f "%s" ]; then : > "%s"; jq %s "%s" > "%s.v2" && cat "%s.v2" > "%s"; fi\nexec "%s" "$@"\n' \
    "$work/r44.swapped" "$work/r44.swapped" "'.sandbox.network.allowedDomains |= .[0:2]'" "$_sf" "$_sf" "$_sf" "$_sf" "$_real" > "$work/r44wrap/$_b"
  chmod +x "$work/r44wrap/$_b"
done
_h="$work/r44-snapshot-home"; rm -rf "$_h"; mkdir -p "$_h/.claude"; echo '{"model":"opus"}' > "$_h/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$_h" PATH="$work/r44wrap:$work/bin:$PATH" bash "$_sc/install.sh" --agent claude --no-hooks >/dev/null 2>&1
[ -f "$work/r44.swapped" ] && ok || bad "precondition: the payload must have been rewritten during the install"
_live="$(jq -c '.sandbox.network.allowedDomains' "$_h/.claude/settings.json" 2>/dev/null)"
_rec="$(grep "^leaf$ADB_TAB\[\"sandbox\",\"network\",\"allowedDomains\"\]" "$_h/$_r42r" 2>/dev/null | cut -f3 | jq -c . 2>/dev/null)"
[ -n "$_live" ] && [ "$_rec" = "$_live" ] && ok \
  || bad "an install must read its payload once — a pull landing mid-run wrote settings from one payload and recorded ownership from another (live $_live, recorded $_rec)"
fi

if check_block round-45-legacy-duplicate-paths-whatever round-35-a-release-that-lied-a-signal-dr round-39-completeness-judged-against-the round-41-identity-when-the-count-holds-a round-42-unresolved-receipt-links-counts; then
# --- round 45: legacy duplicate paths whatever the digest, and the jq-free currency questions first ------
#
# BEHAVIOURAL. No payload change produces two rows for one path, so a legacy receipt carrying one is
# damaged even after a pull moved its digest on.
awk -v t="$ADB_TAB" '/^leaves /{next} /^payload /{print "payload 0000000000000000000000000000000000000000000000000000000000000000"; next} /^leaf\t/ && !d {d=1; print "leaf" t "[\"sandbox\",\"enabled\"]" t "false"} {print}' \
  "$_lc/full" > "$_lc/legacy-dup"
_ld=0; _adb_claude_settings_rows_complete "$_lc/legacy-dup" "$PAYLOAD" || _ld=$?
[ "$_ld" -eq 21 ] && ok \
  || bad "a legacy receipt with a duplicate path must answer 21 whatever its digest — removal trusts the first row, so a doctored duplicate made an operator edit look ours (got $_ld)"
awk '/^leaves /{next} /^payload /{print "payload 0000000000000000000000000000000000000000000000000000000000000000"; next} {print}' "$_lc/full" > "$_lc/legacy-moved"
_lm=0; _adb_claude_settings_rows_complete "$_lc/legacy-moved" "$PAYLOAD" || _lm=$?
[ "$_lm" -eq 0 ] && ok || bad "...while a legacy receipt whose digest moved on, with no duplicate, still passes (got $_lm)"
# `baseline update`'s currency check reads the source row and the disposition without jq, so it must ask
# them before it gives up for want of jq.
_pq() { bash -c '. "$1/scripts/lib/common.sh"; eval "$(sed -n "/^adb_settings_pending() {/,/^}/p" "$1/bin/baseline")"
  command() { if [ "$1" = -v ] && [ "$2" = jq ]; then return 1; fi; builtin command "$@"; }
  HOME="$2"; r=0; adb_settings_pending "$1" >/dev/null 2>&1 || r=$?; printf "%s" "$r"' _ "$ROOT" "$1"; }
_h="$work/r45-pending-nodisp"; rm -rf "$_h"; _r42 "$_h"
grep -v '^disposition' "$_h/$_r42r" > "$work/r45.r" && mv "$work/r45.r" "$_h/$_r42r"
_pn="$(_pq "$_h")"
[ "$_pn" = 21 ] && ok \
  || bad "without jq, the currency check must still refuse a receipt whose disposition cannot be read (21) — returning first reported a damaged record as nothing to do (got $_pn)"
_h="$work/r45-pending-foreign"; rm -rf "$_h"; _r42 "$_h"
awk -v t="$ADB_TAB" '/^source\t/{print "source" t "/somewhere/else"; next} {print}' "$_h/$_r42r" > "$work/r45.r" && mv "$work/r45.r" "$_h/$_r42r"
_pf="$(_pq "$_h")"
[ "$_pf" = 0 ] && ok \
  || bad "without jq, a receipt naming another clone must still be pending — returning first skipped the no-jq provenance refresh (got $_pf)"
fi

if check_block round-46-one-generation-per-run-a-dangli the-version-probe-three-outcomes-driven round-35-a-release-that-lied-a-signal-dr round-39-completeness-judged-against-the round-41-identity-when-the-count-holds-a round-42-unresolved-receipt-links-counts round-45-legacy-duplicate-paths-whatever; then
# --- round 46: one generation per run, a dangling link is not a deletion, receipt-side failures, ------
# --- a rowless legacy record, and a post-heal classification that is not stale ------------------------
#
# BEHAVIOURAL. The payload and the floor must come from the same generation: the clone moves at the
# lock's `date` call, which is after this process sourced its code and before it copies the fragment.
_gc="$work/r46-gen-clone"; rm -rf "$_gc" "$work/r46wrap" "$work/r46.swapped"; mkdir -p "$_gc" "$work/r46wrap"
( cd "$ROOT" && tar cf - --exclude .git . ) | ( cd "$_gc" && tar xf - )
_gf="$_gc/agents/claude/settings.fragment.json"; _gl="$_gc/scripts/lib/common.sh"
_realdate="$(command -v date)"
{ printf '#!/bin/sh\n'
  printf 'if [ ! -f "%s" ]; then : > "%s"\n' "$work/r46.swapped" "$work/r46.swapped"
  printf '  sed "s/adb_claude_settings_floor() { printf '"'"'2.1.187'"'"'; }/adb_claude_settings_floor() { printf '"'"'9.9.9'"'"'; }/" "%s" > "%s.new" && cat "%s.new" > "%s"\n' "$_gl" "$_gl" "$_gl" "$_gl"
  printf '  jq %s "%s" > "%s.new" && cat "%s.new" > "%s"\nfi\n' "'.sandbox.network.strictAllowlist = true'" "$_gf" "$_gf" "$_gf" "$_gf"
  printf 'exec "%s" "$@"\n' "$_realdate"; } > "$work/r46wrap/date"
chmod +x "$work/r46wrap/date"
_h="$work/r46-gen-home"; rm -rf "$_h"; mkdir -p "$_h/.claude"; echo '{"model":"opus"}' > "$_h/.claude/settings.json"
stub "2.1.259 (Claude Code)"
_grc=0; HOME="$_h" PATH="$work/r46wrap:$work/bin:$PATH" bash "$_gc/install.sh" --agent claude --no-hooks >"$work/r46-gen.log" 2>&1 || _grc=$?
[ -f "$work/r46.swapped" ] && ok || bad "precondition: the clone must have moved during the install"
[ "$_grc" -ne 0 ] && [ "$(jq -c 'has("sandbox")' "$_h/.claude/settings.json" 2>/dev/null)" = false ] && ok \
  || bad "an install must apply a payload only against the floor of its own generation — a pull mid-run wrote a key the running CLI does not honour (rc $_grc, settings $(jq -c '.sandbox // "none"' "$_h/.claude/settings.json" 2>/dev/null | cut -c1-40))"
# A settings link that does not resolve is not a document the operator deleted.
_h="$work/r46-dangling"; rm -rf "$_h"; _r42 "$_h"
mv "$_h/.claude/settings.json" "$_h/real.json"; ln -s "$_h/gone.json" "$_h/.claude/settings.json"
_drc=0; HOME="$_h" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >/dev/null 2>&1 || _drc=$?
_drows="$(grep -c "^leaf$ADB_TAB" "$_h/$_r42r" 2>/dev/null)"
[ "$_drc" -ne 0 ] && [ "$_drows" -gt 0 ] && ok \
  || bad "a dangling settings link must keep the ownership record — relinquished there, the keys came back with nothing recording them when the target returned (rc $_drc, rows $_drows)"
# A check that fails ON THE RECEIPT is not payload uncertainty: 25, and a removal refuses it.
mkdir -p "$work/r46jq"; _realjq="$(command -v jq)"
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in *"[.[].p] | unique | length"*) exit 5 ;; esac; done\nexec %s "$@"\n' "$_realjq" > "$work/r46jq/jq"
chmod +x "$work/r46jq/jq"
_h="$work/r46-recv-fail"; rm -rf "$_h"; _r42 "$_h"
awk '/^leaf\t/ && !n {n=1; next} {print}' "$_h/$_r42r" > "$work/r46.r" && mv "$work/r46.r" "$_h/$_r42r"
_rf=0; ( PATH="$work/r46jq:$PATH"; _adb_claude_settings_rows_complete "$_h/$_r42r" "$PAYLOAD" ) || _rf=$?
[ "$_rf" -eq 25 ] && ok \
  || bad "a jq that dies while validating the RECEIPT must answer 25, not the 2 that means payload-only uncertainty — removal proceeds on 2 and stranded the omitted key (got $_rf)"
_urc=0; HOME="$_h" PATH="$work/r46jq:$work/bin:$PATH" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1 || _urc=$?
[ "$_urc" -ne 0 ] && [ -e "$_h/$_r42r" ] && ok \
  || bad "...and uninstall must refuse it and keep the record (rc $_urc)"
# A legacy `installed` record with no rows is damaged, whatever its digest says.
grep -m1 '^disposition' "$_lc/full" > "$_lc/legacy-rowless"
_lr=0; _adb_claude_settings_rows_complete "$_lc/legacy-rowless" "$PAYLOAD" || _lr=$?
[ "$_lr" -eq 23 ] && ok \
  || bad "a receipt truncated after 'disposition installed' must answer 23 — read as complete, uninstall removed nothing, deleted it, and left every key unowned (got $_lr)"
# The post-heal classification asks about THIS run, not the pre-heal snapshot.
_h="$work/r46-heal"; rm -rf "$_h"; _r42 "$_h"
_ht="$(bash -c '. "$1/scripts/lib/common.sh"; eval "$(sed -n "/^adb_settings_receipt_sig() {/,/^}/p;/^adb_settings_heal_touched() {/,/^}/p" "$1/bin/baseline")"
  HOME="$2"; s="$(adb_settings_receipt_sig)"; a="$(adb_settings_heal_touched 1 "$s")"; b="$(adb_settings_heal_touched 0 "$s")"
  printf "x" >> "$2/.claude/.adb-settings-owned"; c="$(adb_settings_heal_touched 0 "$s")"; printf "%s%s%s" "$a" "$b" "$c"' _ "$ROOT" "$_h")"
[ "$_ht" = "101" ] && ok \
  || bad "a self-heal that rewrote the receipt must be classified whatever the pre-heal snapshot said — gating on it reported 'repaired' over a refusal the child installer had just recorded (pending/unchanged/rewritten = $_ht, want 101)"
fi

if check_block round-47-25-travels-out-of-the-currency the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a round-42-unresolved-receipt-links-counts round-45-legacy-duplicate-paths-whatever round-46-one-generation-per-run-a-dangli; then
# --- round 47: 25 travels out of the currency check, a dangling link on the REMOVE path, and the -------
# --- opt-out re-read under the lock -------------------------------------------------------------------
#
# BEHAVIOURAL. A check that failed on the RECORD must not read as "nothing to do".
mkdir -p "$work/r47jq"; _r47jq="$(command -v jq)"
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in *"[.[].p] | unique | length"*) exit 5 ;; esac; done\nexec %s "$@"\n' "$_r47jq" > "$work/r47jq/jq"
chmod +x "$work/r47jq/jq"
_h="$work/r47-pending"; rm -rf "$_h"; _r42 "$_h"
_pr="$(bash -c '. "$1/scripts/lib/common.sh"; eval "$(sed -n "/^adb_settings_pending() {/,/^}/p" "$1/bin/baseline")"
  PATH="$3:$PATH"; HOME="$2"; r=0; adb_settings_pending "$1" >/dev/null 2>&1 || r=$?; printf "%s" "$r"' _ "$ROOT" "$_h" "$work/r47jq")"
[ "$_pr" = 25 ] && ok \
  || bad "a receipt-side check failure must travel out of the currency check (25) — it fell through and the update reported nothing to do over a record it never validated (got $_pr)"
# A settings link that does not resolve keeps the ownership record on the REMOVE path too.
_h="$work/r47-dangling-remove"; rm -rf "$_h"; _r42 "$_h"
mv "$_h/.claude/settings.json" "$_h/real.json"; ln -s "$_h/gone.json" "$_h/.claude/settings.json"
_urc=0; HOME="$_h" bash "$ROOT/uninstall.sh" --agent claude >/dev/null 2>&1 || _urc=$?
[ "$_urc" -ne 0 ] && [ -e "$_h/$_r42r" ] && ok \
  || bad "uninstall must keep the receipt when settings.json is a link that does not resolve — deleted there, the keys came back with nothing able to remove them (rc $_urc)"
# The recorded opt-out is re-read by the installer, under the lock it holds.
_h="$work/r47-optout"; rm -rf "$_h"; mkdir -p "$_h/.claude"; echo '{"model":"opus"}' > "$_h/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$_h" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >/dev/null 2>&1
[ "$(adb_claude_settings_disposition "$_h/$_r42r")" = skipped-optout ] && ok || bad "precondition: --no-sandbox must record the opt-out"
HOME="$_h" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --optout-if-recorded >/dev/null 2>&1
[ "$(adb_claude_settings_disposition "$_h/$_r42r")" = skipped-optout ] \
  && [ "$(jq -c 'has("sandbox")' "$_h/.claude/settings.json" 2>/dev/null)" = false ] && ok \
  || bad "--optout-if-recorded must honour a recorded opt-out read under the lock — decided before the child took it, a self-heal applied the fragment over a choice made in between (now $(adb_claude_settings_disposition "$_h/$_r42r"))"
HOME="$_h" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
[ "$(adb_claude_settings_disposition "$_h/$_r42r")" = installed ] && ok \
  || bad "...while a plain ./install.sh still re-applies the policy: running the installer by hand is the operator asking for it (now $(adb_claude_settings_disposition "$_h/$_r42r"))"
# STRUCTURAL: the updater passes the question to the child rather than answering it before the lock.
grep -q 'args+=(--optout-if-recorded)' "$ROOT/bin/baseline" && ok \
  || bad "the updater must pass --optout-if-recorded so the installer decides under the lock"
[ "$(grep -c 'args+=(--no-sandbox)' "$ROOT/bin/baseline")" -eq 0 ] && ok \
  || bad "...and must not decide the opt-out itself from a read taken before the child acquires the settings lock"
fi

if check_block round-48-a-dangling-link-is-unanswerable round-39-completeness-judged-against-the round-41-identity-when-the-count-holds-a round-42-unresolved-receipt-links-counts; then
# --- round 48: a dangling link is unanswerable to the currency check, and a counted record's digest ----
#
# BEHAVIOURAL. Diverged schedules a self-heal that merges against `{}`; a link that does not resolve
# must not reach that path.
_h="$work/r48-dangling-intact"; rm -rf "$_h"; _r42 "$_h"
mv "$_h/.claude/settings.json" "$_h/real.json"; ln -s "$_h/gone.json" "$_h/.claude/settings.json"
_di=0; adb_claude_settings_leaves_intact "$_h/$_r42r" "$_h/.claude/settings.json" "$PAYLOAD" >/dev/null 2>&1 || _di=$?
[ "$_di" -eq 2 ] && ok \
  || bad "a dangling settings link must be unanswerable (2) to the currency check — read as diverged, the self-heal published a rowless skipped-blocked over the record (got $_di)"
# A counted record's digest is part of the record: missing, malformed, or `-` under `installed` is damage.
_cd() { local r=0; _adb_claude_settings_rows_complete "$1" "$PAYLOAD" || r=$?; printf '%s' "$r"; }
grep -v '^payload' "$_lc/full" > "$_lc/counted-nodigest"
[ "$(_cd "$_lc/counted-nodigest")" = 21 ] && ok \
  || bad "a counted receipt with no payload line must answer 21 — read as unavailable, a substituted row that kept the count was trusted by uninstall (got $(_cd "$_lc/counted-nodigest"))"
sed 's/^payload .*/payload 12zz/' "$_lc/full" > "$_lc/counted-baddigest"
[ "$(_cd "$_lc/counted-baddigest")" = 21 ] && ok || bad "...and a malformed payload digest must answer 21 (got $(_cd "$_lc/counted-baddigest"))"
sed 's/^payload .*/payload -/' "$_lc/full" > "$_lc/counted-dash-installed"
[ "$(_cd "$_lc/counted-dash-installed")" = 21 ] && ok \
  || bad "an installed counted receipt recording payload - must answer 21 — the installer always writes a real digest for it (got $(_cd "$_lc/counted-dash-installed"))"
sed 's/^payload .*/payload -/; s/^disposition .*/disposition skipped-optout/' "$_lc/full" > "$_lc/counted-dash-skip"
[ "$(_cd "$_lc/counted-dash-skip")" = 0 ] && ok \
  || bad "...while a skip recording payload - still passes: that is the renderer's own sentinel (got $(_cd "$_lc/counted-dash-skip"))"
fi

if check_block the-settings-temp-file-is-never-world-re round-41-identity-when-the-count-holds-a; then
# --- the settings temp file is never world-readable, even for an instant -------------------------
# It holds the WHOLE merged settings, unrelated `env` entries included, and a predictable PID-named
# file under a traversable ~/.claude is readable by another user for as long as that window lasts.
# A SOURCE PIN, and named as one: the temp file is gone by the time any assertion could stat it, so
# what is checkable is that the creation is restricted. Pinned to the EXACT line — a bare
# `grep umask 077` also matched the pre-image snapshot added later and went on matching after the
# line under test had been mutated away.
grep -qF '( umask 077; : > "$tmp" )' "$ROOT/install.sh" && ok \
  || bad "the settings temp file must be created restricted BEFORE it is populated, not chmod'd after the write"
grep -qF '( umask 077; : > "$tmp" )' "$ROOT/uninstall.sh" && ok \
  || bad "uninstall's settings temp file must be created restricted too — it holds the same whole document"
fi

if check_block a-receipt-that-cannot-be-published-rolls the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a the-merge-s-decision-is-read-back-and-ch; then
# --- a receipt that cannot be published ROLLS THE SETTINGS BACK ----------------------------------
#
# The receipt is checked and rendered before anything is published, but publishing it can still
# fail after the settings rename succeeded. Settings with no receipt are the one unrecoverable
# state: the next install reads those values as the operator's and records nothing, after which
# uninstall can never remove them. So the failure path must undo the write, not warn past it.
rb_home="$work/rollback"; mkdir -p "$rb_home/.claude"
printf '{"model":"opus"}\n' > "$rb_home/.claude/settings.json"
cp "$rb_home/.claude/settings.json" "$work/rollback-pristine.json"
rb_repo="$work/rollbackrepo"; mkdir -p "$rb_repo"
( cd "$ROOT" && cp -R . "$rb_repo" ) >/dev/null 2>&1; rm -rf "$rb_repo/.git"
# Fault the receipt publish ONLY — the settings publish must still succeed, or this would prove
# nothing about the ordering it exists to test.
python3 - "$rb_repo/install.sh" <<'RBPY'
import sys
p=sys.argv[1]; s=open(p).read()
s=s.replace('  if ! adb_publish_json "$rtmp" "$receipt"; then',
            '  if ! { rm -f "$rtmp"; false; }; then',1)
open(p,'w').write(s)
RBPY
stub "2.1.259 (Claude Code)"
HOME="$rb_home" PATH="$work/bin:$PATH" bash "$rb_repo/install.sh" --agent claude --no-hooks >"$work/rollback.log" 2>&1
if diff -q <(jq -S . "$rb_home/.claude/settings.json") <(jq -S . "$work/rollback-pristine.json") >/dev/null 2>&1; then ok
else bad "a receipt that cannot be published must ROLL BACK the settings — applied keys with no ownership record can never be removed"; fi
grep -qi "ROLLED BACK" "$work/rollback.log" && ok || bad "the rollback must be reported, not silent"
fi

if check_block baseline-update-must-notice-a-pending-su the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a round-45-legacy-duplicate-paths-whatever; then
# --- `baseline update` must NOTICE a pending surface (bin/baseline) ------------------------------
#
# The `current` + links-OK path exits "nothing to do" without consulting the settings at all, so
# the CLI upgrade that clears the floor — the one transition the whole detect-skip-say design
# exists for — moved nothing that path was looking at. `adb_settings_pending` is the third
# question that fixes it, and it is a predicate whose failure mode is silence: answering "no"
# forever looks exactly like answering "no" correctly.
#
# Driven by SOURCING bin/baseline's predicate rather than running the whole updater: the updater
# needs a git clone, a network classification and a lock, none of which this claim depends on.
pending() {   # pending <disposition> <stub-version> [settings-file] [carry] -> 0 if pending
  local disp="$1" ver="$2" live="${3:-}" carry="${4:-}" ph="$work/pending-home"
  rm -rf "$ph"; mkdir -p "$ph/.claude"
  ln -s "$ROOT/agents/claude/CLAUDE.md" "$ph/.claude/CLAUDE.md"
  [ -n "$live" ] && cp "$live" "$ph/.claude/settings.json"
  if [ "$disp" = installed ]; then
    # A CURRENT installed receipt: its leaf set must equal the payload's, or `pending` correctly
    # reports it stale and this case would pass for the wrong reason.
    adb_claude_settings_leaf_rows "$PAYLOAD" "$(adb_claude_settings_leaves "$PAYLOAD" | jq -c -s .)" \
      | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" "$(adb_sha256 "$PAYLOAD")" \
      > "$ph/.claude/.adb-settings-owned"
  elif [ "$disp" != none ]; then
    # `carry` renders the skip or opt-out WITH the previous install's ownership rows, which is what
    # those dispositions really look like on disk — `_adb_record_skip` and the opt-out both carry
    # them forward deliberately. A rowless fixture cannot reach the live-divergence question at all,
    # which is why every case here used to pass without exercising it.
    if [ "$carry" = carry ]; then
      adb_claude_settings_leaf_rows "$PAYLOAD" "$(adb_claude_settings_leaves "$PAYLOAD" | jq -c -s .)" \
        | adb_claude_settings_receipt_render "$disp" - "$FLOOR" "$(adb_sha256 "$PAYLOAD")" \
        > "$ph/.claude/.adb-settings-owned"
    else
      : | adb_claude_settings_receipt_render "$disp" - "$FLOOR" > "$ph/.claude/.adb-settings-owned"
    fi
  fi
  stub "$ver"
  HOME="$ph" PATH="$work/bin:$PATH" bash -c '
    . "'"$ROOT"'/scripts/lib/common.sh"
    SRC="'"$ROOT"'"
    eval "$(sed -n "/^adb_settings_pending() {/,/^}/p" "'"$ROOT"'/bin/baseline")"
    adb_settings_pending "$SRC"'
}
# ASSERT THE FUNCTION IS THERE FIRST. Three of the six cases below are NEGATIVE, and a
# `command not found` returns exactly the non-zero status they treat as a pass — so without this
# the whole block would go green against a `bin/baseline` that had lost the predicate entirely.
bash -c '. "'"$ROOT"'/scripts/lib/common.sh"
  eval "$(sed -n "/^adb_settings_pending() {/,/^}/p" "'"$ROOT"'/bin/baseline")"
  command -v adb_settings_pending >/dev/null' && ok \
  || bad "adb_settings_pending must be extractable from bin/baseline — the negative cases below cannot tell its absence from a correct 'no'"

pending none            "2.1.259 (Claude Code)" && ok || bad "an install predating this surface (no receipt) must be PENDING — that is how existing installs receive it"
pending skipped-below-floor "2.1.259 (Claude Code)" && ok || bad "a below-floor skip must become PENDING once the CLI clears the floor — the transition the design exists for"
pending skipped-unprobeable "2.1.259 (Claude Code)" && ok || bad "an unprobeable skip must become PENDING once a probeable CLI is on PATH"
pending skipped-optout  "2.1.259 (Claude Code)" && bad "an explicit --no-sandbox opt-out must NEVER be pending — self-heal would overrule a supported choice on every session" || ok
pending installed "2.1.259 (Claude Code)" "$PAYLOAD" && bad "an installed surface must not be pending" || ok

# ...and a matching digest is NOT the whole answer: the LIVE file is asked too. An operator who
# edits a recorded leaf has taken the surface over, and until the installer OBSERVES that it never
# records the ownership-free refusal — so an edit made, left through an update, and later reverted
# by hand ended with uninstall deleting the restored value as installer-owned.
pending installed "2.1.259 (Claude Code)" "$PAYLOAD" && \
  bad "an installed surface whose recorded leaves all still match must not be pending" || ok
jq '.sandbox.enabled = false' "$PAYLOAD" > "$work/pend-edited.json"
pending installed "2.1.259 (Claude Code)" "$work/pend-edited.json" && ok \
  || bad "an installed surface whose recorded leaf the operator EDITED must be pending once, so the installer can observe the divergence and relinquish"
printf 'not json' > "$work/pend-broken.json"
# ...and an installed surface stops being current when the CLI stops honouring it. A downgrade below
# the floor touches neither the payload nor the live file, so digest and rows both still match while
# the credential protections the floor exists for may no longer be applied at all.
pending installed "2.1.100 (Claude Code)" "$PAYLOAD" && ok \
  || bad "an installed surface whose CLI has been downgraded BELOW the floor must be pending once, so the installer can record and surface the skip"
pending installed "2.1.259 (Claude Code)" "$PAYLOAD" && \
  bad "...but one whose CLI still clears the floor must stay not-pending" || ok

pending installed "2.1.259 (Claude Code)" "$work/pend-broken.json" && \
  bad "an unreadable settings file must NOT read as divergence — 'cannot tell' becomes a repair loop that re-runs the installer every session" || ok
fi

if check_block and-every-disposition-that-carries-rows baseline-update-must-notice-a-pending-su; then
# --- and EVERY disposition that carries rows is asked the same question -----------------------------
#
# A skip and an opt-out deliberately keep the previous install's ownership rows, and those rows were
# rechecked only inside the installer — so an operator could edit an owned leaf, run the automatic
# update while it was divergent, restore the value later, and have uninstall delete it as ours,
# because nothing ever invoked the installer to relinquish. Pending once is enough: self-heal passes
# `--no-sandbox` for an opt-out and re-takes the version skip otherwise, so no policy key is newly
# applied by the visit.
pending skipped-optout "2.1.259 (Claude Code)" "$PAYLOAD" carry && \
  bad "an opt-out whose carried rows all still match must NOT be pending — that would re-run the installer every session over a supported choice" || ok
pending skipped-optout "2.1.259 (Claude Code)" "$work/pend-edited.json" carry && ok \
  || bad "an opt-out whose carried rows have DIVERGED must be pending once, so the installer can relinquish them — it is re-run with --no-sandbox, so the opt-out survives"
pending skipped-below-floor "2.1.100 (Claude Code)" "$work/pend-edited.json" carry && ok \
  || bad "a below-floor skip whose carried rows have diverged must be pending even though the CLI is STILL below the floor — the version question is not the ownership question"
pending skipped-unprobeable "2.1.100 (Claude Code)" "$work/pend-edited.json" carry && ok \
  || bad "an unprobeable skip whose carried rows have diverged must be pending for the same reason"
pending skipped-below-floor "2.1.100 (Claude Code)" "$PAYLOAD" carry && \
  bad "...but a below-floor skip whose rows all still match must stay not-pending while the CLI is below the floor" || ok
fi

if check_block a-receipt-naming-another-clone-is-never the-version-probe-three-outcomes-driven and-a-caller-that-ignores-the-status-is round-41-identity-when-the-count-holds-a baseline-update-must-notice-a-pending-su; then
# --- a receipt naming ANOTHER clone is never current -----------------------------------------------
#
# The failed-takeover state leaves this clone's root link paired with the previous clone's record.
# Uninstall now correctly refuses a foreign record, so a currency check that never compares `source`
# leaves the keys installed and removable by neither clone while the update reports the install
# healthy. The installer rewrites `source` on every path, so one visit converges.
fs_home="$work/foreignsrc"; rm -rf "$fs_home"; mkdir -p "$fs_home/.claude"
ln -s "$ROOT/agents/claude/CLAUDE.md" "$fs_home/.claude/CLAUDE.md"
cp "$PAYLOAD" "$fs_home/.claude/settings.json"
# Everything about it is current EXCEPT the source, which names somebody else. The renderer does
# not invent a source row — every caller pipes one in — so the fixture supplies it the same way.
{ adb_claude_settings_source_row "/some/other/clone"
  adb_claude_settings_leaf_rows "$PAYLOAD" "$(adb_claude_settings_leaves "$PAYLOAD" | jq -c -s .)"; } \
  | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" "$(adb_sha256 "$PAYLOAD")" \
  > "$fs_home/.claude/.adb-settings-owned"
[ "$(adb_claude_settings_receipt_source "$fs_home/.claude/.adb-settings-owned")" = "/some/other/clone" ] && ok \
  || bad "precondition: the fixture receipt must actually record another clone as its source"
stub "2.1.259 (Claude Code)"
if HOME="$fs_home" PATH="$work/bin:$PATH" bash -c '
    . "'"$ROOT"'/scripts/lib/common.sh"
    SRC="'"$ROOT"'"
    eval "$(sed -n "/^adb_settings_pending() {/,/^}/p" "'"$ROOT"'/bin/baseline")"
    adb_settings_pending "$SRC"'
then ok; else bad "a receipt whose source names another clone must be PENDING — otherwise provenance is never refreshed and uninstall refuses it from both clones"; fi

# ...unless the PAYLOAD ITSELF changed since it was applied. Currency is a digest question: a leaf
# the operator already owned is never recorded, so a path-set comparison reports pending forever
# and re-runs the installer every session; and changing a shipped VALUE leaves the path set
# identical, so the same comparison never notices a payload a plain `git pull` just changed.
pending_receipt() {   # pending_receipt <home> <payload-digest>
  adb_claude_settings_leaf_rows "$PAYLOAD" "$(adb_claude_settings_leaves "$PAYLOAD" | jq -c -s .)" \
    | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" "$2" > "$1/.claude/.adb-settings-owned"
  # AND THE LIVE FILE THE RECEIPT DESCRIBES. An `installed` receipt whose recorded leaves are
  # nowhere in settings.json is not "installed and current" — it is provable divergence, and since
  # that became pending-once these fixtures were asserting a state that cannot exist.
  cp "$PAYLOAD" "$1/.claude/settings.json"
}
ask_pending() {       # ask_pending <home>
  HOME="$1" PATH="$work/bin:$PATH" bash -c '
    . "'"$ROOT"'/scripts/lib/common.sh"
    eval "$(sed -n "/^adb_settings_pending() {/,/^}/p" "'"$ROOT"'/bin/baseline")"
    adb_settings_pending "'"$ROOT"'"'
}
stub "2.1.259 (Claude Code)"

# (a) the payload MOVED — a value changed, the path set did not.
moved="$work/movedhome"; rm -rf "$moved"; mkdir -p "$moved/.claude"
ln -s "$ROOT/agents/claude/CLAUDE.md" "$moved/.claude/CLAUDE.md"
pending_receipt "$moved" "0000000000000000000000000000000000000000000000000000000000000000"
ask_pending "$moved" && ok \
  || bad "a payload whose CONTENT changed must be PENDING — a value-only change leaves the leaf paths identical, so a path-set comparison never applies it"

# (b) an `installed` receipt that does NOT own every shipped leaf. This assertion is INVERTED from
# what it was, deliberately: it encoded D95's per-leaf model, where a leaf the operator already
# owned was skipped and simply absent from the receipt. D100 removed that state — the fragment
# applies WHOLE or not at all, so an install that meets any shipped key already present refuses the
# lot and records `skipped-blocked`. An `installed` receipt missing a leaf is therefore not a
# legitimate partial record; it is a damaged one, and reporting it current is what let uninstall
# remove only the surviving rows, delete the receipt, and strand the rest with no owner. (PR review)
skipped="$work/skippedhome"; rm -rf "$skipped"; mkdir -p "$skipped/.claude"
ln -s "$ROOT/agents/claude/CLAUDE.md" "$skipped/.claude/CLAUDE.md"
{ printf 'disposition installed\nversion 9.9.9\nfloor %s\npayload %s\n' "$FLOOR" "$(adb_sha256 "$PAYLOAD")"
  adb_claude_settings_leaf_rows "$PAYLOAD" "$(adb_claude_settings_leaves "$PAYLOAD" | jq -c -s . | jq -c '.[1:]')" \
    | grep "^leaf$ADB_TAB"; } > "$skipped/.claude/.adb-settings-owned"
cp "$PAYLOAD" "$skipped/.claude/settings.json"
_incrc=0; ask_pending "$skipped" || _incrc=$?
[ "$_incrc" -eq 23 ] && ok \
  || bad "an installed receipt that does not own every shipped leaf must answer 23 (report and preserve), not 0 (pending) and not 1 — the self-heal a pending answer triggers is what discards the rows it DOES list (got $_incrc)"

# (c) a receipt predating the digest field is unknown, and unknown must mean pending ONCE.
nodigest="$work/nodigesthome"; rm -rf "$nodigest"; mkdir -p "$nodigest/.claude"
ln -s "$ROOT/agents/claude/CLAUDE.md" "$nodigest/.claude/CLAUDE.md"
pending_receipt "$nodigest" "-"
# ...and WITHOUT the `leaves` header, which postdates the digest. A counted `installed` receipt recording
# `-` is not a pre-digest record but a damaged one — the installer only ever writes `installed` with a
# real digest — so that shape is refused as 21 and is guarded with the other counted-digest cases.
grep -v '^leaves ' "$nodigest/.claude/.adb-settings-owned" > "$work/nodigest.r" && mv "$work/nodigest.r" "$nodigest/.claude/.adb-settings-owned"
ask_pending "$nodigest" && ok || bad "a receipt with no payload digest is UNKNOWN, and unknown must be pending — never trusted forever on no evidence"

# ...unless its recorded leaf set no longer matches the payload. A plain `git pull` of the
# install-source clone can add or retire a fragment leaf without touching one installed symlink,
# and the fast path exits before anything else would notice.
# A CURRENT receipt — right digest — is not pending, so the fast path stays fast.
current_home="$work/currenthome"; rm -rf "$current_home"; mkdir -p "$current_home/.claude"
ln -s "$ROOT/agents/claude/CLAUDE.md" "$current_home/.claude/CLAUDE.md"
pending_receipt "$current_home" "$(adb_sha256 "$PAYLOAD")"
ask_pending "$current_home" && bad "a receipt recording THIS payload's digest must not be pending" || ok
pending skipped-below-floor "2.1.100 (Claude Code)" && bad "a below-floor skip must stay put while the CLI is STILL below the floor" || ok
stub "2.1.259 (Claude Code)"
fi

if check_block a-blocked-refusal-records-the-payload-it the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a baseline-update-must-notice-a-pending-su; then
# --- a blocked refusal records the payload it refused, so it is not retried forever --------------
#
# Carrying the PRIOR digest (or `-` on a first install) leaves `adb_settings_pending` seeing an
# unknown digest on every update, re-running the installer and reporting a repair that changed
# nothing — the loop that reporting pending-forever already caused once.
blk_home="$work/blockedhome"; rm -rf "$blk_home"; mkdir -p "$blk_home/.claude"
echo '{"sandbox":{"enabled":false}}' > "$blk_home/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$blk_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
[ "$(adb_claude_settings_disposition "$blk_home/.claude/.adb-settings-owned")" = skipped-blocked ] && ok \
  || bad "a blocked install must record skipped-blocked"
[ "$(adb_claude_settings_payload_digest "$blk_home/.claude/.adb-settings-owned")" = "$(adb_sha256 "$PAYLOAD")" ] && ok \
  || bad "a blocked receipt must record the digest of the payload it REFUSED, or every update re-runs the installer and reports a repair"
[ "$(grep -c "^leaf$ADB_TAB" "$blk_home/.claude/.adb-settings-owned" || true)" -eq 0 ] && ok \
  || bad "a blocked receipt must carry no ownership rows"
ln -sf "$ROOT/agents/claude/CLAUDE.md" "$blk_home/.claude/CLAUDE.md"
if HOME="$blk_home" PATH="$work/bin:$PATH" bash -c '
    . "'"$ROOT"'/scripts/lib/common.sh"
    eval "$(sed -n "/^adb_settings_pending() {/,/^}/p" "'"$ROOT"'/bin/baseline")"
    adb_settings_pending "'"$ROOT"'"'
then bad "a blocked receipt recording THIS payload must not be pending — that is the repair loop"; else ok; fi
fi

if check_block an-uninstall-from-another-clone-must-not the-version-probe-three-outcomes-driven round-41-identity-when-the-count-holds-a; then
# --- an uninstall from ANOTHER clone must not consume this one's settings ------------------------
#
# Two clones can each install globally: the second overwrites the first's links and its receipt.
# Running the FIRST clone's uninstaller must then leave the second's settings alone — the link half
# is already true (`adb_unlink_if_ours` refuses a link into another clone), and the settings half
# read the global receipt as proof of ownership.
two_home="$work/twoclone"; mkdir -p "$two_home/.claude"
clone_b="$work/cloneB"; mkdir -p "$clone_b"
( cd "$ROOT" && cp -R . "$clone_b" ) >/dev/null 2>&1; rm -rf "$clone_b/.git"
echo '{"model":"opus"}' > "$two_home/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$two_home" PATH="$work/bin:$PATH" bash "$clone_b/install.sh" --agent claude --no-hooks >/dev/null 2>&1
jq -e '.sandbox.enabled == true' "$two_home/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "precondition: clone B's install should have written the sandbox keys"
# Now run THIS clone's uninstaller over an install that belongs to clone B.
HOME="$two_home" bash "$ROOT/uninstall.sh" --agent claude >"$work/twoclone.log" 2>&1
jq -e '.sandbox.enabled == true' "$two_home/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "uninstalling from a clone that does not own ~/.claude must NOT remove another clone's sandbox settings"
grep -qi "another clone" "$work/twoclone.log" && ok || bad "leaving another clone's settings alone must be SAID, not silent"

# ...and the LEGACY path, where the receipt carries no source row at all. Since a present source row
# became the deciding evidence, the case above is answered by that row and never reaches the link
# fallback — so without this fixture the fallback had no coverage, and the mutation row aiming at it
# went red on a different assertion instead. A receipt written before provenance was recorded has
# only the link to go on, and the link says this is not ours.
legacy_home="$work/legacyclone"; rm -rf "$legacy_home"; mkdir -p "$legacy_home/.claude"
echo '{"model":"opus"}' > "$legacy_home/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$legacy_home" PATH="$work/bin:$PATH" bash "$clone_b/install.sh" --agent claude --no-hooks >/dev/null 2>&1
grep -v "^source$ADB_TAB" "$legacy_home/.claude/.adb-settings-owned" > "$work/legacy.tmp" \
  && mv "$work/legacy.tmp" "$legacy_home/.claude/.adb-settings-owned"
[ -z "$(adb_claude_settings_receipt_source "$legacy_home/.claude/.adb-settings-owned" 2>/dev/null)" ] && ok \
  || bad "precondition: the legacy fixture must carry no source row"
HOME="$legacy_home" bash "$ROOT/uninstall.sh" --agent claude >"$work/legacy.log" 2>&1
jq -e '.sandbox.enabled == true' "$legacy_home/.claude/settings.json" >/dev/null 2>&1 && ok \
  || bad "a receipt with NO source row must fall back to the link — and the link says this clone does not own ~/.claude, so its settings must NOT be removed"
fi

if check_block round-49-zero-owns-nothing-and-the-firs round-39-completeness-judged-against-the round-41-identity-when-the-count-holds-a; then
# --- round 49: zero owns nothing, an unreadable header is a receipt failure, and the first CLI wins ---
#
# A `leaves 0` receipt owns nothing, so a row under it is damage whatever the disposition: the skip
# branch used to accept a rowless skip on the header alone, and a damaged one carrying a live
# operator path was trusted by `--remove`.
_z="$work/r49"; rm -rf "$_z"; mkdir -p "$_z"
_zc() { local r=0; _adb_claude_settings_rows_complete "$1" "${2-$PAYLOAD}" || r=$?; printf '%s' "$r"; }
: | adb_claude_settings_receipt_render skipped-optout 9.9.9 "$FLOOR" - > "$_z/skip-zero"
[ "$(_zc "$_z/skip-zero")" = 0 ] && ok \
  || bad "a rowless zero-count skip is a first-time skip and must still pass (got $(_zc "$_z/skip-zero"))"
{ cat "$_z/skip-zero"; printf 'leaf%s["operator"]%s"keep"\n' "$ADB_TAB" "$ADB_TAB"; } > "$_z/skip-zero-row"
[ "$(_zc "$_z/skip-zero-row")" = 23 ] && ok \
  || bad "a zero-count skip carrying a leaf row must answer 23 — accepted, uninstall deletes the live value that row names (got $(_zc "$_z/skip-zero-row"))"
# ...and `installed` reaches zero only against the payload it names, once that payload ships nothing.
printf '{}\n' > "$_z/empty-payload.json"
: | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" "$(adb_sha256 "$_z/empty-payload.json")" > "$_z/installed-zero"
[ "$(_zc "$_z/installed-zero" "$_z/empty-payload.json")" = 0 ] && ok \
  || bad "an installed receipt recording leaves 0 must pass against a payload that ships no leaves — refused, the record every later run reads is permanently damaged (got $(_zc "$_z/installed-zero" "$_z/empty-payload.json"))"
[ "$(_zc "$_z/installed-zero" "$PAYLOAD")" = 23 ] && ok \
  || bad "...while an installed leaves 0 recorded against another payload stays 23 (got $(_zc "$_z/installed-zero" "$PAYLOAD"))"
# ...and zero UNDER THIS PAYLOAD, while it still ships leaves, is the damaged record the rule is for.
: | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" "$(adb_sha256 "$PAYLOAD")" > "$_z/installed-zero-ships"
[ "$(_zc "$_z/installed-zero-ships" "$PAYLOAD")" = 23 ] && ok \
  || bad "an installed leaves 0 whose own payload DOES ship leaves must answer 23 (got $(_zc "$_z/installed-zero-ships" "$PAYLOAD"))"
: | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" - > "$_z/installed-zero-nodigest"
[ "$(_zc "$_z/installed-zero-nodigest" "$_z/empty-payload.json")" = 21 ] && ok \
  || bad "an installed leaves 0 with no digest names no payload and must stay damaged (got $(_zc "$_z/installed-zero-nodigest" "$_z/empty-payload.json"))"
# A `leaves` header this run could not READ is a receipt-side failure (25), never payload uncertainty:
# uninstall proceeds on 20 because the removal merge refuses an unreadable receipt, and `--remove`
# never reads the count.
_zu="$( adb_claude_settings_leaf_count() { return 20; }
        r=0; _adb_claude_settings_rows_complete "$_lc/full" "$PAYLOAD" || r=$?; printf '%s' "$r" )"
[ "$_zu" = 25 ] && ok \
  || bad "an unreadable leaves header must answer 25 — as 20, uninstall removes the rows it could read and deletes the record (got $_zu)"
# THE FIRST FALLBACK CANDIDATE THAT EXISTS DECIDES, probeable or not — the same rule the PATH binary
# already follows. Falling through applied the fragment on a version the resolved CLI never reported.
_zb="$work/r49bin"; rm -rf "$_zb"; mkdir -p "$_zb/first" "$_zb/second" "$work/emptybin"
printf '#!/bin/sh\nprintf "not a version\\n"\n' > "$_zb/first/claude"; chmod +x "$_zb/first/claude"
printf '#!/bin/sh\nprintf "2.1.259 (Claude Code)\\n"\n' > "$_zb/second/claude"; chmod +x "$_zb/second/claude"
_zv="$( adb_claude_cli_candidates() { printf '%s\n' "$_zb/first/claude" "$_zb/second/claude"; }
        export PATH="$work/emptybin"
        v="$(adb_claude_cli_version 2>/dev/null)"; printf '%s|%s' "$?" "$v" )"
[ "$_zv" = "1|" ] && ok \
  || bad "an existing but unprobeable higher-priority CLI must end the search — falling through applies the fragment on a lower-priority binary's version (got $_zv)"
_zv2="$( adb_claude_cli_candidates() { printf '%s\n' "$_zb/missing/claude" "$_zb/second/claude"; }
         export PATH="$work/emptybin"
         v="$(adb_claude_cli_version 2>/dev/null)"; printf '%s|%s' "$?" "$v" )"
[ "$_zv2" = "0|2.1.259" ] && ok \
  || bad "...while a candidate that does not exist is still skipped, so a real lower-priority install is found (got $_zv2)"
# RELINQUISHED MEANS ROWS DROPPED, in the message too. Structural, for the reason its siblings give:
# driving the `current)` arm needs a clone, a network classification and the update lock.
awk '/skipped-optout\|skipped-below-floor\|skipped-unprobeable\)/{f=1}
     f && /SETTINGS_ROWS_AFTER.*adb_settings_row_count/{print "ok"; exit}
     f && /relinquished stale sandbox ownership/{exit}' "$ROOT/bin/baseline" | grep -q ok && ok \
  || bad "the skip arm must compare ownership rows before claiming a relinquishment — a provenance-only refresh still owns every leaf it names"
fi

if check_block round-50-an-unreadable-opt-out-refuses round-39-completeness-judged-against-the round-41-identity-when-the-count-holds-a round-42-unresolved-receipt-links-counts; then
# --- round 50: an unreadable opt-out refuses, and a dangling link never reaches the merge ---------
#
# BEHAVIOURAL. `--optout-if-recorded` re-reads the recorded choice under the lock; substituted bare,
# a receipt this run cannot classify made the comparison false and the fragment was applied over the
# very `--no-sandbox` the re-read exists to honour.
_o5="$work/r50-optout"; rm -rf "$_o5"; mkdir -p "$_o5/.claude"; printf '{}\n' > "$_o5/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$_o5" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >/dev/null 2>&1
sed 's/^disposition .*/disposition wat/' "$_o5/$_r42r" > "$_o5/r.tmp" && mv "$_o5/r.tmp" "$_o5/$_r42r"
_o5out="$(HOME="$_o5" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --optout-if-recorded 2>&1)"
case "$_o5out" in
  *"disposition could not be read"*) ok ;;
  *) bad "an unclassifiable receipt must SAY it stopped --optout-if-recorded — silent, the operator sees a normal install over their recorded --no-sandbox choice" ;;
esac
# STRUCTURAL, and the reason is the finding's own shape: the damage needs a TRANSIENT failure — this
# read fails, the later receipt reads succeed — and a fixture can only make it permanent, where the
# receipt validation refuses anyway. What is checkable is that this read refuses rather than falling
# through, which is the one thing a transient failure would otherwise slip past.
grep -q 'return 1 ;;   # optout-unreadable' "$ROOT/install.sh" && ok \
  || bad "a disposition read this run could not classify must stop --optout-if-recorded, not fall through to the merge that overwrites the recorded --no-sandbox choice"
# BEHAVIOURAL. A dangling link refuses the direct install too: through the synthetic {} it published a
# rowless skipped-blocked over the record and left the link, so the keys came back unowned.
_d5="$work/r50-dangling"; rm -rf "$_d5"; _r42 "$_d5"
_d5rows="$(grep -c "^leaf$ADB_TAB" "$_d5/$_r42r")"
mv "$_d5/.claude/settings.json" "$_d5/real.json"; ln -s "$_d5/gone.json" "$_d5/.claude/settings.json"
_d5out="$(HOME="$_d5" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks 2>&1)"
# The sandbox step's own line: the allowlist step (#288) refuses a dangling link in the same words.
case "$_d5out" in
  *"does not resolve to a readable file — sandbox settings NOT written"*) ok ;;
  *) bad "a dangling settings link must refuse the install rather than merge against {} — the record is replaced by a rowless refusal while the link stays" ;;
esac
[ "$(grep -c "^leaf$ADB_TAB" "$_d5/$_r42r")" = "$_d5rows" ] && ok \
  || bad "...and the established receipt keeps its ownership rows (had $_d5rows, now $(grep -c "^leaf$ADB_TAB" "$_d5/$_r42r"))"
[ -L "$_d5/.claude/settings.json" ] && ok || bad "...and the link itself is left alone"
# A RECEIPT-SIDE READ THAT FAILS IS 25, NOT PAYLOAD UNCERTAINTY. Structural, like its siblings: making
# one jq invocation fail in place is not reachable from a fixture.
grep -q 'return 25   # recorded-paths-unreadable' "$ROOT/scripts/lib/common.sh" && ok \
  || bad "reading the RECORDED paths is a receipt-side check: a jq failure there must answer 25, which uninstall refuses on, not the 2 it proceeds on"
grep -q 'return 25   # identity-diff-unreadable' "$ROOT/scripts/lib/common.sh" && ok \
  || bad "the identity comparison's own failure must answer 25 too — as an empty result it read as a shortfall and reported damage it never established"
fi

if check_block round-51-a-second-read-that-fails-refu round-39-completeness-judged-against-the round-41-identity-when-the-count-holds-a round-42-unresolved-receipt-links-counts; then
# --- round 51: a second read that fails refuses, it does not fall through ------------------------
#
# BEHAVIOURAL. Completeness has already called this record damaged (21); the disposition read here only
# picks the wording. Folded into the condition, a read that failed made the whole test false and
# removal CONTINUED on the damaged rows.
_u5="$work/r51-remove"; rm -rf "$_u5"; _r42 "$_u5"
sed 's/^leaves .*/leaves 4x/; s/^disposition .*/disposition wat/' "$_u5/$_r42r" > "$_u5/r.tmp" && mv "$_u5/r.tmp" "$_u5/$_r42r"
_u5out="$(HOME="$_u5" PATH="$work/bin:$PATH" bash "$ROOT/uninstall.sh" --agent claude 2>&1)"
[ -f "$_u5/$_r42r" ] && ok \
  || bad "a receipt completeness called damaged must be KEPT by removal even when the diagnostic read fails — the rows it could read are otherwise removed with the record"
case "$_u5out" in
  *"NOTHING was removed"*) ok ;;
  *) bad "...and removal must say it kept the record rather than reporting a clean removal" ;;
esac
grep -q '"sandbox"' "$_u5/.claude/settings.json" && ok \
  || bad "...and the installed keys must still be there, since nothing was removed"
# BEHAVIOURAL. `--no-sandbox` whose replacement receipt cannot be written keeps an existing record of
# that same choice. A read that failed is not "it records something else": invalidated, the next
# update reads `none` and applies the policy over an explicit decision.
_k5="$work/r51-keep"; rm -rf "$_k5"; mkdir -p "$_k5/.claude"; printf '{}\n' > "$_k5/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$_k5" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >/dev/null 2>&1
# A DIRECTORY AT THE RECEIPT PATH is both halves of the case at once: the replacement cannot be
# published over it, and it cannot be classified either. A read-only ~/.claude would not do — the
# LOCK is taken there, so the run never reaches this decision at all.
rm -f "$_k5/$_r42r"; mkdir -p "$_k5/$_r42r/x"
_k5out="$(HOME="$_k5" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox 2>&1)"
case "$_k5out" in
  *"could NOT be recorded"*) ok ;;
  *) bad "nothing at the receipt path is a FIRST opt-out that could not be written, not a record that still stands — the run must fail and say so" ;;
esac
# STRUCTURAL, for the reason round 50's opt-out pin gives: the case needs a PRESENT receipt whose read
# fails while the replacement cannot be published, and the lock lives in the same directory, so a
# fixture cannot hold both at once.
grep -qF 'adb_settings_doc_state "$receipt")" = present' "$ROOT/install.sh" && ok \
  || bad "a present receipt whose disposition read failed must be KEPT — invalidated, the recorded --no-sandbox choice is gone and the next update applies the policy over it"
# STRUCTURAL, for the reason round 50's opt-out pin gives: the damage needs a read that fails while the
# reads around it succeed, which a fixture cannot produce.
grep -q 'return 25   # counted-digest-reread-failed' "$ROOT/scripts/lib/common.sh" && ok \
  || bad "a counted receipt's digest re-read must refuse on failure — as an empty string it skipped the exact path/value comparison and a substituted row passed as complete"
grep -q 'return 25   # zero-digest-reread-failed' "$ROOT/scripts/lib/common.sh" && ok \
  || bad "the zero branch's digest re-read must refuse on failure too — as an empty string it reported damage it never established"
fi

if check_block round-52-the-record-is-named-a-recreat round-39-completeness-judged-against-the round-41-identity-when-the-count-holds-a round-42-unresolved-receipt-links-counts; then
# --- round 52: the record is named, and no promise outlives the ownership it depends on ----------
#
# BEHAVIOURAL. An incomplete record refuses a reinstall; the message must name the RECORD. Sending the
# operator to restore settings.json changes nothing, because the unchanged record refuses again.
_m5="$work/r52-incomplete"; rm -rf "$_m5"; _r42 "$_m5"
awk -v n=0 '/^leaf\t/ && n==0 {n=1; next} {print}' "$_m5/$_r42r" > "$_m5/r.tmp" && mv "$_m5/r.tmp" "$_m5/$_r42r"
_m5out="$(HOME="$_m5" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks 2>&1)"
case "$_m5out" in
  *"cannot show it records every key it owns"*) ok ;;
  *) bad "an incomplete ownership record must be named as the thing to repair — reported as invalid settings.json, the operator restores a backup and stays blocked" ;;
esac
case "$_m5out" in
  *"could not be read as a single JSON value"*) bad "...and must not blame settings.json, which is valid" ;;
  *) ok ;;
esac
# BEHAVIOURAL. A skip that drops ownership must not promise re-application: the keys are no longer ours,
# so an upgrade reads them as the operator's and refuses.
_s5="$work/r52-skip"; rm -rf "$_s5"; _r42 "$_s5"
jq '.sandbox.enabled = false' "$_s5/.claude/settings.json" > "$_s5/s.tmp" && mv "$_s5/s.tmp" "$_s5/.claude/settings.json"
stub "2.1.100 (Claude Code)"
_s5out="$(HOME="$_s5" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks 2>&1)"
stub "2.1.259 (Claude Code)"
case "$_s5out" in
  *"upgrading will NOT re-apply them"*) ok ;;
  *) bad "a below-floor skip that relinquished ownership must say an upgrade will NOT re-apply the keys — the promised self-heal refuses instead" ;;
esac
_u5b="$work/r52-skip-unprobeable"; rm -rf "$_u5b"; _r42 "$_u5b"
jq '.sandbox.enabled = false' "$_u5b/.claude/settings.json" > "$_u5b/s.tmp" && mv "$_u5b/s.tmp" "$_u5b/.claude/settings.json"
stub "not a version"
_u5bout="$(HOME="$_u5b" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks 2>&1)"
stub "2.1.259 (Claude Code)"
case "$_u5bout" in
  *"refuse them: remove them by hand"*) ok ;;
  *) bad "an unprobeable skip that relinquished ownership must say a re-run will refuse the keys, not promise to apply them" ;;
esac
# ...while a skip that KEPT ownership still makes the promise, which is true there.
_k5b="$work/r52-skip-kept"; rm -rf "$_k5b"; _r42 "$_k5b"
stub "2.1.100 (Claude Code)"
_k5bout="$(HOME="$_k5b" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks 2>&1)"
stub "2.1.259 (Claude Code)"
case "$_k5bout" in
  *"applies them by itself"*) ok ;;
  *) bad "a below-floor skip that kept ownership must still say the next update applies the keys by itself" ;;
esac
fi

if check_block an-operator-s-own-excludedcommands-can-s the-merge-s-verdicts-under-the-all-or-no the-version-probe-three-outcomes-driven; then
# --- an operator's own excludedCommands can SATISFY the shipped one (#462, D129) -----------------
#
# The one key that widens is the one an operator is most likely to have already, and the one they are
# most likely to extend. Under D100 alone either would refuse the whole policy, so an array holding
# every shipped entry counts as satisfied: left exactly as it is, recorded as theirs, never removed.
sat_names() { printf '%s' "$1" | jq -r '.satisfied | map(join(".")) | join(",")'; }
# What a failed installer fixture saw, printed before `$work` is deleted on exit.
sat_evidence() {   # sat_evidence <installer-log> <home>
  { printf '  --- the installer said:\n'; sed 's/^/  | /' "$1" 2>&1
    printf '  --- and left this record:\n'; sed 's/^/  | /' "$2/.claude/.adb-settings-owned" 2>&1; } >&2
}

# A pre-existing superset is satisfied: the rest is written, that key is not.
r="$(m '{"sandbox":{"excludedCommands":["docker *","gh *","git *"]}}' "$work/empty-receipt")"
[ "$(verdict "$r")" = write ] && ok \
  || bad "an excludedCommands holding every shipped entry must not refuse the install; verdict $(verdict "$r")"
[ "$(sat_names "$r")" = "sandbox.excludedCommands" ] && ok \
  || bad "...it must be reported as satisfied; satisfied: $(sat_names "$r")"
[ "$(names "$r" wrote)" = "sandbox.enabled,sandbox.credentials.files,sandbox.credentials.envVars,sandbox.network.allowedDomains" ] && ok \
  || bad "...and the rest of the policy written, but not that key; wrote: $(names "$r" wrote)"
[ "$(printf '%s' "$r" | jq -c '.settings.sandbox.excludedCommands')" = '["docker *","gh *","git *"]' ] && ok \
  || bad "a satisfied excludedCommands must be left exactly as the operator has it, order and extras included"

# Anything short of EVERY shipped entry still blocks the lot. `["git","gh"]` is the recipe the docs
# carried before #462 (exact-match patterns); `["git *x",…]` would "contain" `git *` under jq's
# substring `contains`; a string is not the array the vendor reads, and neither is an array holding
# a `null` or an object beside the right entries — the vendor reads every element as a pattern.
for ec in '["docker *"]' '["git","gh"]' '["git *x","gh *"]' '"git * gh *"' '["gh *"]' '["git *","gh *",null]' '["git *","gh *",{"x":1}]'; do
  r="$(m "{\"sandbox\":{\"excludedCommands\":$ec}}" "$work/empty-receipt")"
  [ "$(verdict "$r")" = refuse ] && [ "$(names "$r" blocked)" = "sandbox.excludedCommands" ] && ok \
    || bad "an excludedCommands of $ec does not hold every shipped entry and must still refuse the lot; verdict $(verdict "$r"), blocked $(names "$r" blocked)"
done

# OURS, EXTENDED, is handed over rather than read as a takeover: the other leaves stay ours and current.
ext="$(jq -c '.sandbox.excludedCommands += ["docker *"]' "$work/installed.json")"
r="$(m "$ext" "$work/installed-receipt")"
[ "$(verdict "$r")" = write ] && [ "$(names "$r" diverged)" = "" ] && ok \
  || bad "extending the excludedCommands we wrote must not be read as a takeover; verdict $(verdict "$r"), diverged $(names "$r" diverged)"
[ "$(sat_names "$r")" = "sandbox.excludedCommands" ] && ok || bad "...it must move to satisfied; satisfied: $(sat_names "$r")"
[ "$(printf '%s' "$r" | jq -c '.settings.sandbox.excludedCommands')" = '["git *","gh *","docker *"]' ] && ok \
  || bad "...and keep the operator's extension"
# ...but OURS, UNTOUCHED, stays ours: recorded as satisfied, uninstall would leave our value behind.
r="$(m "$(cat "$work/installed.json")" "$work/installed-receipt")"
[ "$(sat_names "$r")" = "" ] && ok || bad "an excludedCommands still equal to the recorded value must stay OURS, not satisfied"
# ...and ours, REDUCED, is the ordinary D100 takeover.
r="$(m "$(jq -c '.sandbox.excludedCommands = ["git *"]' "$work/installed.json")" "$work/installed-receipt")"
[ "$(verdict "$r")" = refuse ] && [ "$(names "$r" diverged)" = "sandbox.excludedCommands" ] && ok \
  || bad "dropping a shipped entry from the excludedCommands we wrote must refuse as diverged; verdict $(verdict "$r"), diverged $(names "$r" diverged)"

# THE UPGRADE every established install takes: a record of the four-leaf payload gains the new key on
# the next run, because nothing of the operator's is in the way.
jq 'del(.sandbox.excludedCommands)' "$PAYLOAD" > "$work/four-leaf.json"
printf '{"model":"opus"}' > "$work/up.json"
r="$(adb_claude_settings_merge "$work/up.json" "$work/four-leaf.json" "$work/empty-receipt")"
printf '%s' "$r" | jq '.settings' > "$work/up.json"
adb_claude_settings_leaf_rows "$work/four-leaf.json" "$(printf '%s' "$r" | jq -c .wrote)" "$(printf '%s' "$r" | jq -c .created)" \
  | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" "$(adb_sha256 "$work/four-leaf.json")" > "$work/up-receipt"
r="$(adb_claude_settings_merge "$work/up.json" "$PAYLOAD" "$work/up-receipt")"
[ "$(verdict "$r")" = write ] && [ "$(printf '%s' "$r" | jq -c '.settings.sandbox.excludedCommands')" = '["git *","gh *"]' ] && ok \
  || bad "an install recorded against the four-leaf payload must take the new key on its next run; verdict $(verdict "$r")"

# THE RECEIPT. A satisfied row accounts for a shipped leaf without owning it.
r="$(m "$ext" "$work/installed-receipt")"
printf '%s' "$r" | jq '.settings' > "$work/sat.json"
adb_claude_settings_leaf_rows "$PAYLOAD" "$(printf '%s' "$r" | jq -c .wrote)" "$(printf '%s' "$r" | jq -c .created)" "$(printf '%s' "$r" | jq -c .satisfied)" \
  | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" "$(adb_sha256 "$PAYLOAD")" > "$work/sat-receipt"
grep -qxF "satisfied${ADB_TAB}[\"sandbox\",\"excludedCommands\"]" "$work/sat-receipt" && ok || bad "the receipt must carry the satisfied row"
_src=0; _adb_claude_settings_rows_complete "$work/sat-receipt" "$PAYLOAD" || _src=$?
[ "$_src" -eq 0 ] && ok || bad "a receipt whose satisfied row covers the one leaf it does not own must be COMPLETE; rc $_src"
_src=0; adb_claude_settings_leaves_intact "$work/sat-receipt" "$work/sat.json" "$PAYLOAD" || _src=$?
[ "$_src" -eq 0 ] && ok || bad "a satisfied key that still holds every shipped entry must read as intact; rc $_src"
jq '.sandbox.excludedCommands = ["docker *","git *"]' "$work/sat.json" > "$work/sat-short.json"
_src=0; adb_claude_settings_leaves_intact "$work/sat-receipt" "$work/sat-short.json" "$PAYLOAD" || _src=$?
[ "$_src" -eq 1 ] && ok || bad "a satisfied key that has lost a shipped entry must read as DIVERGED, so the next update re-decides it; rc $_src"
jq '.sandbox.excludedCommands += [null]' "$work/sat.json" > "$work/sat-null.json"
_src=0; adb_claude_settings_leaves_intact "$work/sat-receipt" "$work/sat-null.json" "$PAYLOAD" || _src=$?
[ "$_src" -eq 1 ] && ok || bad "a satisfied key that gained a non-string element no longer satisfies and must read as DIVERGED; rc $_src"
jq 'del(.sandbox.excludedCommands)' "$work/sat.json" > "$work/sat-gone.json"
_src=0; adb_claude_settings_leaves_intact "$work/sat-receipt" "$work/sat-gone.json" "$PAYLOAD" || _src=$?
[ "$_src" -eq 1 ] && ok || bad "a satisfied key that is gone must read as DIVERGED; rc $_src"
# Removal takes what we own and leaves the satisfied key, with the container that still holds it.
r="$(m "$(cat "$work/sat.json")" "$work/sat-receipt" --remove)"
[ "$(printf '%s' "$r" | jq -c '.settings.sandbox')" = '{"excludedCommands":["git *","gh *","docker *"]}' ] && ok \
  || bad "uninstall must leave a satisfied key exactly where it is; sandbox: $(printf '%s' "$r" | jq -c '.settings.sandbox')"

# THE ROW WRITER ENFORCES ITS OWN CONTRACT: every list an array, every satisfied path one the reader
# accepts. A `null` walked as no rows, and an unreadable row, are records nothing can use.
adb_claude_settings_leaf_rows "$PAYLOAD" '[]' '[]' 'null' >/dev/null 2>&1 \
  && bad "the row writer must refuse a satisfied list that is not an array" || ok
adb_claude_settings_leaf_rows "$PAYLOAD" '[]' '[]' '[["sandbox","enabled"]]' >/dev/null 2>&1 \
  && bad "the row writer must refuse a satisfied path the reader would reject as damage" || ok
adb_claude_settings_leaf_rows "$PAYLOAD" 'null' '[]' '[]' >/dev/null 2>&1 \
  && bad "the row writer must refuse a written list that is not an array — its siblings get the same rule" || ok
adb_claude_settings_leaf_rows "$PAYLOAD" '' '[]' '[]' >/dev/null 2>&1 \
  && bad "the row writer must refuse an EMPTY written argument — no input is not one array" || ok
adb_claude_settings_leaf_rows "$PAYLOAD" '[] []' '[]' '[]' >/dev/null 2>&1 \
  && bad "the row writer must refuse TWO documents where one array is required" || ok
adb_claude_settings_leaf_rows "$PAYLOAD" '[]' '[]' '[["sandbox","excludedCommands"],["sandbox","excludedCommands"]]' >/dev/null 2>&1 \
  && bad "the row writer must refuse a satisfied path listed twice — its reader rejects the duplicate" || ok
adb_claude_settings_leaf_rows "$PAYLOAD" '[["sandbox","excludedCommands"]]' '[]' '[["sandbox","excludedCommands"]]' >/dev/null 2>&1 \
  && bad "the row writer must refuse a path both written and satisfied — completeness rejects that record" || ok
adb_claude_settings_leaf_rows "$PAYLOAD" '[[]]' '[]' '[]' >/dev/null 2>&1 \
  && bad "the row writer must refuse an EMPTY written path — it reads as ownership of the document root" || ok
adb_claude_settings_leaf_rows "$PAYLOAD" '[["sandbox","enabled"],["sandbox","enabled"]]' '[]' '[]' >/dev/null 2>&1 \
  && bad "the row writer must refuse a written path listed twice — completeness rejects the duplicate" || ok
adb_claude_settings_leaf_rows "$PAYLOAD" '[]' '' '' >/dev/null 2>&1 \
  && bad "the row writer must refuse an explicitly EMPTY created or satisfied list — only an omitted one defaults to []" || ok

# A satisfied-row read that could not be PERFORMED is 25, never 20: uninstall proceeds past 20 because
# the removal merge refuses an unreadable receipt, and the removal never reads these rows.
_src=0; ( _adb_claude_settings_satisfied_json() { return 20; }; _adb_claude_settings_rows_complete "$work/sat-receipt" "$PAYLOAD" ) || _src=$?
[ "$_src" -eq 25 ] && ok || bad "a satisfied-row read that could not be performed must answer 25 — 20 is what uninstall proceeds past; rc $_src"

# A SATISFIED-ONLY RECORD OUTLIVES A PAYLOAD CHANGE: an install against a payload that shipped only
# the satisfiable key writes no leaf, and a later payload that adds a key must reconcile that record,
# not read it as rows that went missing. A zero-leaf record WITHOUT satisfied rows still refuses.
jq '{sandbox: {excludedCommands: .sandbox.excludedCommands}}' "$PAYLOAD" > "$work/only-ex.json"
printf '{"sandbox":{"excludedCommands":["docker *","gh *","git *"]}}' > "$work/so.json"
r="$(adb_claude_settings_merge "$work/so.json" "$work/only-ex.json" "$work/empty-receipt")"
adb_claude_settings_leaf_rows "$work/only-ex.json" "$(printf '%s' "$r" | jq -c .wrote)" "$(printf '%s' "$r" | jq -c .created)" "$(printf '%s' "$r" | jq -c .satisfied)" \
  | adb_claude_settings_receipt_render installed 9.9.9 "$FLOOR" "$(adb_sha256 "$work/only-ex.json")" > "$work/so-receipt"
grep -q '^leaves 0$' "$work/so-receipt" && grep -q "^satisfied${ADB_TAB}" "$work/so-receipt" && ok \
  || bad "precondition: the satisfied-only record must carry no leaf row and one satisfied row"
_src=0; _adb_claude_settings_rows_complete "$work/so-receipt" "$PAYLOAD" || _src=$?
[ "$_src" -eq 0 ] && ok || bad "a satisfied-only record must stay COMPLETE when the payload changes — the merge reconciles it; rc $_src"
grep -v "^satisfied${ADB_TAB}" "$work/so-receipt" > "$work/so-rowless"
_src=0; _adb_claude_settings_rows_complete "$work/so-rowless" "$PAYLOAD" || _src=$?
[ "$_src" -eq 23 ] && ok || bad "a zero-leaf installed record with NO satisfied rows must still refuse on a changed payload; rc $_src"

# DAMAGE. Completeness subtracts satisfied paths from the payload, so a stray one would excuse a missing
# leaf row, and one recorded as both owned and satisfied would let uninstall delete the operator's list.
# The stray row REPLACES the lost leaf row, count and all — the shape that would pass every count, path
# and pair check while uninstall left `sandbox.enabled` behind with nothing recording it.
{ grep -v "^leaf${ADB_TAB}\\[\"sandbox\",\"enabled\"\\]" "$work/sat-receipt" | sed 's/^leaves 4$/leaves 3/'
  printf 'satisfied%s["sandbox","enabled"]\n' "$ADB_TAB"; } > "$work/sat-stray"
grep -q '^leaves 3$' "$work/sat-stray" && ! grep -qF "leaf${ADB_TAB}[\"sandbox\",\"enabled\"]" "$work/sat-stray" && ok \
  || bad "precondition: the stray fixture must replace the leaf row, count included"
_src=0; _adb_claude_settings_rows_complete "$work/sat-stray" "$PAYLOAD" || _src=$?
[ "$_src" -eq 21 ] && ok || bad "a satisfied row for a key that cannot be satisfied must be refused as DAMAGED (21); rc $_src"
# ...recorded against ANOTHER payload, so the pair comparison — which would also catch it — is not asked,
# exactly as after any `git pull` that changed the fragment.
{ sed 's/^payload .*/payload 0000000000000000000000000000000000000000000000000000000000000000/' "$work/installed-receipt"
  printf 'satisfied%s["sandbox","excludedCommands"]\n' "$ADB_TAB"; } > "$work/sat-both"
_src=0; _adb_claude_settings_rows_complete "$work/sat-both" "$PAYLOAD" || _src=$?
[ "$_src" -eq 21 ] && ok || bad "a key recorded as both owned and satisfied must be refused as DAMAGED (21); rc $_src"
grep -v "^satisfied${ADB_TAB}" "$work/sat-receipt" > "$work/sat-lost"
_src=0; _adb_claude_settings_rows_complete "$work/sat-lost" "$PAYLOAD" || _src=$?
[ "$_src" -eq 23 ] && ok || bad "a receipt that lost its satisfied row records that key nowhere and must be INCOMPLETE (23); rc $_src"
{ grep -v "^satisfied${ADB_TAB}" "$work/sat-receipt"; printf 'satisfied%s["sandbox","excludedCommands"]%sgarbage\n' "$ADB_TAB" "$ADB_TAB"; } > "$work/sat-extra"
_src=0; _adb_claude_settings_rows_complete "$work/sat-extra" "$PAYLOAD" || _src=$?
[ "$_src" -eq 21 ] && ok || bad "a satisfied row carrying a field after its path must be DAMAGED (21) — the row is validated whole; rc $_src"
{ cat "$work/sat-receipt"; printf 'satisfied%s["sandbox","excludedCommands"]\n' "$ADB_TAB"; } > "$work/sat-dup"
_src=0; _adb_claude_settings_rows_complete "$work/sat-dup" "$PAYLOAD" || _src=$?
[ "$_src" -eq 21 ] && ok || bad "a satisfied path recorded twice must be DAMAGED (21), not folded into one; rc $_src"
{ cat "$work/sat-receipt"; printf 'satisfied%s["sandbox",\n' "$ADB_TAB"; } > "$work/sat-badjson"
_src=0; _adb_claude_settings_rows_complete "$work/sat-badjson" "$PAYLOAD" || _src=$?
[ "$_src" -eq 21 ] && ok || bad "a satisfied row whose path is not JSON must be DAMAGED (21), never skipped; rc $_src"

# THE CARRY ASKS THE SAME QUESTION. A satisfied key that lapses before an opt-out or a version skip must
# be relinquished, not carried: currency reads a carried row as diverged, and a self-heal that only
# carried it again would re-run the installer on every update.
sc_home="$work/sat-carry"; rm -rf "$sc_home"; mkdir -p "$sc_home/.claude"
echo '{"sandbox":{"excludedCommands":["docker *","gh *","git *"]}}' > "$sc_home/.claude/settings.json"
stub "2.1.259 (Claude Code)"
HOME="$sc_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
grep -q "^satisfied${ADB_TAB}" "$sc_home/.claude/.adb-settings-owned" && ok || bad "precondition: the install should record the satisfied key"
jq '.sandbox.excludedCommands = ["docker *","git *"]' "$sc_home/.claude/settings.json" > "$work/sc.tmp" && mv "$work/sc.tmp" "$sc_home/.claude/settings.json"
HOME="$sc_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >"$work/sat-carry.log" 2>&1
grep -q "^satisfied${ADB_TAB}" "$sc_home/.claude/.adb-settings-owned" \
  && { bad "a satisfied key that has lapsed must not be CARRIED by the opt-out — currency reads it as diverged, and every update would re-run the installer to carry it again"; sat_evidence "$work/sat-carry.log" "$sc_home"; } || ok
_src=0; adb_claude_settings_leaves_intact "$sc_home/.claude/.adb-settings-owned" "$sc_home/.claude/settings.json" "$PAYLOAD" || _src=$?
[ "$_src" -eq 0 ] && ok || bad "after the opt-out relinquished a lapsed satisfied key, currency must read the record as intact — anything else loops; rc $_src"

# ...AND HANDS OVER AN EXTENDED ONE, exactly as the write path does: our array, extended, still
# satisfies, so the opt-out carries the other four leaves and records that key as the operator's.
xo_home="$work/sat-handover"; rm -rf "$xo_home"; mkdir -p "$xo_home/.claude"
echo '{}' > "$xo_home/.claude/settings.json"
HOME="$xo_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
jq '.sandbox.excludedCommands += ["docker *"]' "$xo_home/.claude/settings.json" > "$work/xo.tmp" && mv "$work/xo.tmp" "$xo_home/.claude/settings.json"
HOME="$xo_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >"$work/sat-handover.log" 2>&1
[ "$(grep -c "^leaf$ADB_TAB" "$xo_home/.claude/.adb-settings-owned" || true)" -eq 4 ] \
  && grep -qxF "satisfied${ADB_TAB}[\"sandbox\",\"excludedCommands\"]" "$xo_home/.claude/.adb-settings-owned" && ok \
  || { bad "the opt-out must HAND OVER an excludedCommands the operator extended, keeping the other four leaves — relinquishing all five is the takeover the write path does not do"; sat_evidence "$work/sat-handover.log" "$xo_home"; }
_src=0; adb_claude_settings_leaves_intact "$xo_home/.claude/.adb-settings-owned" "$xo_home/.claude/settings.json" "$PAYLOAD" || _src=$?
[ "$_src" -eq 0 ] && ok || bad "after the hand-over the record must read as intact; rc $_src"
# ...and the updater, which tells a relinquishment from a downgrade by the rows a record carries before
# and after a self-heal, must still count FIVE: a hand-over moves a row, it gives nothing up.
xo_rows="$(HOME="$xo_home" "$BASH" -c '. "$1/scripts/lib/common.sh"
  eval "$(sed -n "/^adb_settings_row_count() {/,/^}/p" "$1/bin/baseline")"
  adb_settings_row_count' _ "$ROOT")"
[ "$xo_rows" = 5 ] && ok \
  || bad "after a hand-over the record still accounts for five keys — the updater read ${xo_rows:-nothing}, and fewer reports a relinquishment that never happened"
# ...but only when that is the WHOLE divergence: an extended array beside a real edit still relinquishes.
xe_home="$work/sat-handover-edit"; rm -rf "$xe_home"; mkdir -p "$xe_home/.claude"
echo '{}' > "$xe_home/.claude/settings.json"
HOME="$xe_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
jq '.sandbox.excludedCommands += ["docker *"] | .sandbox.enabled = false' "$xe_home/.claude/settings.json" > "$work/xe.tmp" && mv "$work/xe.tmp" "$xe_home/.claude/settings.json"
HOME="$xe_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks --no-sandbox >"$work/sat-handover-edit.log" 2>&1
[ "$(grep -c "^leaf$ADB_TAB" "$xe_home/.claude/.adb-settings-owned" || true)" -eq 0 ] && ok \
  || { bad "an extended array beside a real edit is a takeover and must still relinquish every row"; sat_evidence "$work/sat-handover-edit.log" "$xe_home"; }
# ...and when the hand-over CANNOT BE CHECKED — the clone's fragment is damaged — the record is KEPT,
# never relinquished: four unchanged owned keys would otherwise stay installed with nothing owning them.
xu_home="$work/sat-handover-unchecked"; rm -rf "$xu_home"; mkdir -p "$xu_home/.claude"
echo '{}' > "$xu_home/.claude/settings.json"
HOME="$xu_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
jq '.sandbox.excludedCommands += ["docker *"]' "$xu_home/.claude/settings.json" > "$work/xu.tmp" && mv "$work/xu.tmp" "$xu_home/.claude/settings.json"
cp "$xu_home/.claude/.adb-settings-owned" "$work/xu-before"
xu_clone="$work/xu-clone"; rm -rf "$xu_clone"
check_copy_worktree "$ROOT" "$xu_clone" >/dev/null 2>&1 && ok || bad "precondition: the clone copy for the unchecked hand-over must succeed"
printf '{"sandbox":' > "$xu_clone/agents/claude/settings.fragment.json"
HOME="$xu_home" PATH="$work/bin:$PATH" bash "$xu_clone/install.sh" --agent claude --no-hooks --no-sandbox >"$work/xu.log" 2>&1
grep -v '^source' "$work/xu-before" > "$work/xu-a"; grep -v '^source' "$xu_home/.claude/.adb-settings-owned" > "$work/xu-b"
cmp -s "$work/xu-a" "$work/xu-b" && ok \
  || { bad "a hand-over that could not be checked must KEEP the existing record — relinquishing strands four unchanged owned keys"; sat_evidence "$work/xu.log" "$xu_home"; }
# ...and a SATISFIED row the same damaged fragment cannot recheck is carried, but SAID to be unverified.
sv_home="$work/sat-carry-unverified"; rm -rf "$sv_home"; mkdir -p "$sv_home/.claude"
echo '{"sandbox":{"excludedCommands":["docker *","gh *","git *"]}}' > "$sv_home/.claude/settings.json"
HOME="$sv_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >/dev/null 2>&1
HOME="$sv_home" PATH="$work/bin:$PATH" bash "$xu_clone/install.sh" --agent claude --no-hooks --no-sandbox >"$work/sat-unverified.log" 2>&1
grep -q "^satisfied${ADB_TAB}" "$sv_home/.claude/.adb-settings-owned" && ok \
  || bad "precondition: a satisfied row the fragment cannot recheck is still carried"
grep -q "carried UNVERIFIED" "$work/sat-unverified.log" && ok \
  || { bad "a satisfied row carried without a recheck must be SAID to be unverified — silence reads as a verified carry"; sat_evidence "$work/sat-unverified.log" "$sv_home"; }

# AN UNSATISFIED excludedCommands REFUSES — and the refusal names the other way out, which for this key
# is the one an operator wants: keep their list and add what the policy ships to it.
sr_home="$work/sat-refuse"; rm -rf "$sr_home"; mkdir -p "$sr_home/.claude"
echo '{"sandbox":{"excludedCommands":["docker *"]}}' > "$sr_home/.claude/settings.json"
HOME="$sr_home" PATH="$work/bin:$PATH" bash "$ROOT/install.sh" --agent claude --no-hooks >"$work/sat-refuse.log" 2>&1
[ "$(adb_claude_settings_disposition "$sr_home/.claude/.adb-settings-owned")" = skipped-blocked ] && ok \
  || bad "precondition: an excludedCommands short of the shipped entries must still refuse the lot"
grep -qF 'sandbox.excludedCommands needs "git *" and "gh *"' "$work/sat-refuse.log" && ok \
  || { bad "a refusal over excludedCommands must name the entries to add — removing the operator's own list is not the only way out"; sat_evidence "$work/sat-refuse.log" "$sr_home"; }
fi

if check_block the-withdrawal; then
# --- the withdrawal: nothing is shipped any more (D163) ------------------------------------------
#
# Each home below is brought to its state by the REAL installer carrying v3's fragment, then visited
# twice by the same clone once its fragment is empty — as a self-heal, which is how an adopter gets it.
# The first visit must take out what was ours and the second must have nothing to do.
wsrc="$work/wd-src"; wbin="$work/wd-bin"; mkdir -p "$wbin"
check_copy_worktree "$ROOT" "$wsrc" >/dev/null 2>&1 && ok || bad "precondition: the clone copy for the withdrawal must succeed"
wcli() { printf '#!/bin/sh\necho "%s"\n' "$1" > "$wbin/claude"; chmod +x "$wbin/claude"; }
wnote() { adb_claude_settings_withdrawn_note "$1"; }
wrcpt() { adb_claude_settings_receipt "$1"; }
winst() { local h="$1"; shift; HOME="$h" PATH="$wbin:$PATH" bash "$wsrc/install.sh" --agent claude --no-hooks --no-permissions "$@" >"$work/wd.log" 2>&1; }
wpend() { "$BASH" -c '. "$1/scripts/lib/common.sh"; eval "$(sed -n "/^adb_settings_pending() {/,/^}/p" "$1/bin/baseline")"
  HOME="$2"; PATH="$3:$PATH"; r=0; adb_settings_pending "$1" >/dev/null 2>&1 || r=$?; printf "%s" "$r"' _ "$wsrc" "$1" "$wbin"; }
wv3() { cp "$PAYLOAD" "$wsrc/agents/claude/settings.fragment.json"; }
wv4() { cp "$SHIPPED" "$wsrc/agents/claude/settings.fragment.json"; }
whome() { rm -rf "$work/wh-$1"; mkdir -p "$work/wh-$1/.claude"; WH="$work/wh-$1"; [ -z "${2:-}" ] || printf '%s\n' "$2" > "$WH/.claude/settings.json"; }

# wtwice <label> <want-settings-json> — visit $WH twice as a self-heal and hold it to the contract.
wtwice() {
  local rc=0
  [ "$(wpend "$WH")" = 0 ] && ok || bad "$1: the withdrawal must be pending (got $(wpend "$WH"))"
  winst "$WH" --optout-if-recorded || rc=$?
  [ "$rc" -eq 0 ] && ok || { bad "$1: the withdrawal must succeed (rc $rc)"; sed 's/^/  /' "$work/wd.log" >&2; }
  [ "$(jq -cS . "$WH/.claude/settings.json" 2>/dev/null)" = "$(printf '%s' "$2" | jq -cS .)" ] && ok \
    || bad "$1: the settings after the withdrawal must be $2; got $(jq -c . "$WH/.claude/settings.json" 2>/dev/null)"
  [ ! -e "$(wrcpt "$WH")" ] && ok || bad "$1: the record must be gone once nothing is owned"
  [ "$(wpend "$WH")" = 1 ] && ok || bad "$1: a second update must read current (got $(wpend "$WH"))"
  cp "$WH/.claude/settings.json" "$work/wd-before.json" 2>/dev/null
  winst "$WH" --optout-if-recorded || bad "$1: a second visit must succeed"
  cmp -s "$WH/.claude/settings.json" "$work/wd-before.json" && ok || bad "$1: a second visit must change nothing"
  grep -qi 'sandbox' "$work/wd.log" && bad "$1: a second visit must say nothing about the sandbox" || ok
}
wplant() { # <disposition> — carry $WH's rows under a disposition, as an earlier skip or opt-out did
  grep -E "^(leaf|container|satisfied|source)$ADB_TAB" "$(wrcpt "$WH")" \
    | adb_claude_settings_receipt_render "$1" - "$FLOOR" "$(adb_sha256 "$PAYLOAD")" > "$work/wd-rcpt" && mv "$work/wd-rcpt" "$(wrcpt "$WH")"; }

# CONVERGES FROM EVERY DISPOSITION THAT OWNS ROWS, on a CLI above the floor, below it, and unprobeable.
for _d in installed skipped-optout skipped-below-floor skipped-unprobeable; do
  for _v in "9.9.9 (Claude Code)" "2.1.100 (Claude Code)" "no version"; do
    wv3; wcli "9.9.9 (Claude Code)"; whome d '{"model":"opus"}'; winst "$WH" || bad "precondition: the v3 install must succeed"
    jq -e '.sandbox.enabled' "$WH/.claude/settings.json" >/dev/null 2>&1 && ok || bad "precondition: v3 must have written the sandbox"
    wplant "$_d"; [ "$(adb_claude_settings_disposition "$(wrcpt "$WH")")" = "$_d" ] && ok || bad "precondition: the record must read '$_d'"
    wcli "$_v"; wv4
    wtwice "withdrawal from '$_d' with a CLI answering '$_v'" '{"model":"opus"}'
  done
done
[ -f "$(wnote "$WH")" ] && ok || bad "an unattended withdrawal must leave the note the next update reports"
wcli "9.9.9 (Claude Code)"

# ...and from the records that own NOTHING, which touch no setting and leave no note.
for _d in skipped-optout skipped-below-floor skipped-unprobeable skipped-blocked; do
  wv4; whome "r-$_d" '{"sandbox":{"enabled":false}}'
  mkdir -p "$WH/.claude"; ln -s "$wsrc/agents/claude/CLAUDE.md" "$WH/.claude/CLAUDE.md"
  : | adb_claude_settings_receipt_render "$_d" - "$FLOOR" "$(adb_sha256 "$PAYLOAD")" > "$(wrcpt "$WH")"
  wtwice "withdrawal from a rowless '$_d'" '{"sandbox":{"enabled":false}}'
  [ ! -e "$(wnote "$WH")" ] && ok || bad "a withdrawal that took nothing out must leave no note ($_d)"
done

# ONLY WHAT IS STILL OURS: an unchanged leaf goes, an edited one stays and is named, and the operator's
# own satisfying excludedCommands and sibling keys stay.
wv3; whome mix '{"sandbox":{"excludedCommands":["docker *","gh *","git *"]}}'; winst "$WH"
jq '.sandbox.network.allowedDomains += ["example.com"] | .sandbox.autoAllowBashIfSandboxed = true' "$WH/.claude/settings.json" > "$work/mix.json" && cp "$work/mix.json" "$WH/.claude/settings.json"
wantmix="$(jq -c 'del(.sandbox.enabled, .sandbox.credentials)' "$work/mix.json")"
wv4; winst "$WH" --optout-if-recorded
grep -q 'KEPT.*sandbox.network.allowedDomains' "$work/wd.log" && ok || bad "a withdrawal must NAME the key it kept because the operator edited it"
{ [ -f "$(wnote "$WH")" ] && [ ! -s "$(wnote "$WH")" ]; } && ok || bad "...and leave the marker, which holds nothing"
[ "$(jq -cS . "$WH/.claude/settings.json")" = "$(printf '%s' "$wantmix" | jq -cS .)" ] && ok \
  || bad "a withdrawal must take out exactly the unchanged leaves; got $(jq -c . "$WH/.claude/settings.json")"
[ ! -e "$(wrcpt "$WH")" ] && ok || bad "...and the record goes with them"
HOME="$WH" bash "$wsrc/uninstall.sh" --agent claude >/dev/null 2>&1
[ ! -e "$(wnote "$WH")" ] && ok || bad "uninstall must take the note with the install that left it"
wv3; whome sat '{"sandbox":{"excludedCommands":["git *","gh *"]}}'; winst "$WH"; wv4
wtwice "withdrawal beside a satisfied key" '{"sandbox":{"excludedCommands":["git *","gh *"]}}'
# A withdrawal the operator RAN says it on the terminal, and leaves no note to repeat it. The flag that
# used to decline the settings neither declines the withdrawal nor is refused.
wv3; whome hand '{"model":"opus"}'; winst "$WH"; wv4
winst "$WH" --no-sandbox && ok || bad "--no-sandbox must still be accepted"
grep -q 'WITHDRAWN from .*sandbox.enabled' "$work/wd.log" && ok || bad "a withdrawal must name what it took out"
jq -e '.sandbox == null' "$WH/.claude/settings.json" >/dev/null && ok || bad "--no-sandbox must not stop the withdrawal"
[ ! -e "$(wnote "$WH")" ] && ok || bad "a withdrawal run by hand must leave no note"

# A FRESH INSTALL WITH NOTHING TO SHIP WRITES NOTHING — no settings.json, no record, no line.
wv4; whome fresh
winst "$WH" && ok || bad "a fresh install must succeed"
[ ! -e "$WH/.claude/settings.json" ] && ok || bad "a fresh install with nothing to ship must not create settings.json"
[ ! -e "$(wrcpt "$WH")" ] && ok || bad "a fresh install with nothing to ship must write no record"
grep -qiE 'sandbox|least-privilege' "$work/wd.log" && bad "a fresh install must say nothing about sandbox settings" || ok
[ "$(wpend "$WH")" = 1 ] && ok || bad "a fresh install must read current"
whome freshopt; winst "$WH" --no-sandbox; [ ! -e "$(wrcpt "$WH")" ] && ok || bad "--no-sandbox must record nothing"

# AN UNCHANGED DOCUMENT IS NOT REWRITTEN: absent stays absent, and a symlink stays one.
wv3; whome gone '{"model":"opus"}'; winst "$WH"; rm -f "$WH/.claude/settings.json"; wv4
winst "$WH" --optout-if-recorded; { [ ! -e "$WH/.claude/settings.json" ] && [ ! -e "$(wrcpt "$WH")" ]; } && ok \
  || bad "a withdrawal over an absent settings.json must drop the record and create nothing"
wv3; whome link '{"model":"opus"}'; winst "$WH"; wplant skipped-optout
printf '{"model":"opus"}\n' > "$WH/real.json"; ln -sf "$WH/real.json" "$WH/.claude/settings.json"; wv4
winst "$WH" --optout-if-recorded; { [ -L "$WH/.claude/settings.json" ] && [ ! -e "$(wrcpt "$WH")" ] && [ "$(cat "$WH/real.json")" = '{"model":"opus"}' ]; } && ok || bad "a withdrawal that changes nothing must leave a symlinked settings.json a symlink"

# NO jq: nothing is withdrawn, the record stays, and the next run with jq finishes it.
wv3; whome nojq '{"model":"opus"}'; winst "$WH"; wv4
wnj="$work/wd-nojq"; check_mirror_without jq "$wnj" && ok || bad "precondition: a PATH without jq"
HOME="$WH" PATH="$wnj" "$BASH" "$wsrc/install.sh" --agent claude --no-hooks --no-permissions >"$work/wd.log" 2>&1 \
  && ok || bad "without jq the install is a degraded success, not a failure"
grep -q 'cannot withdraw the sandbox settings' "$work/wd.log" && ok || bad "without jq the install must say the withdrawal is waiting"
jq -e '.sandbox.enabled' "$WH/.claude/settings.json" >/dev/null && ok || bad "without jq nothing may be withdrawn"
{ printf 'disposition installed\nversion 9.9.9\nfloor %s\n' "$FLOOR"; grep -E "^(leaf|container|source)$ADB_TAB" "$(wrcpt "$WH")"; } > "$work/wd-leg" && cp "$work/wd-leg" "$(wrcpt "$WH")"
HOME="$WH" PATH="$wnj" "$BASH" "$wsrc/install.sh" --agent claude --no-hooks --no-permissions >"$work/wd.log" 2>&1
cmp -s "$work/wd-leg" "$(wrcpt "$WH")" && ok || bad "without jq a record from before the row count must be left as it is, or the next run reads it as damaged"
_wkeep="$WH"; whome freshnj; HOME="$WH" PATH="$wnj" "$BASH" "$wsrc/install.sh" --agent claude --no-hooks --no-permissions >"$work/wd.log" 2>&1
grep -qi sandbox "$work/wd.log" && bad "a fresh install without jq has nothing to say about sandbox settings" || ok
WH="$_wkeep"
wtwice "withdrawal after jq arrives" '{"model":"opus"}'

# FAILURES KEEP THE RECORD. A damaged one is refused by name; a settings
# file that cannot be rewritten changes nothing, and a record that cannot be removed stays to be finished.
wv3; whome dmg '{"model":"opus"}'; winst "$WH"; wv4
grep -v 'sandbox","enabled"' "$(wrcpt "$WH")" > "$work/wd-dmg" && cp "$work/wd-dmg" "$(wrcpt "$WH")"
[ "$("$BASH" -c '. "$1/scripts/lib/common.sh"; eval "$(sed -n "/^adb_settings_pending() {/,/^}/p" "$1/bin/baseline")"; HOME="$2"; PATH="$3"; r=0; adb_settings_pending "$1" >/dev/null 2>&1 || r=$?; printf "%s" "$r"' _ "$wsrc" "$WH" "$wnj")" = 23 ] && ok \
  || bad "a record short of its own count must answer 23 without jq too"
sed 's/^payload .*/payload -/' "$(wrcpt "$WH")" | sed "/^leaves /s/[0-9][0-9]*/$(grep -c "^leaf$ADB_TAB" "$work/wd-dmg")/" > "$work/wd-nodig" && cp "$work/wd-nodig" "$(wrcpt "$WH")"
[ "$(wpend "$WH")" = 21 ] && ok || bad "an installed record with no digest must answer 21, not a withdrawal (got $(wpend "$WH"))"
cp "$work/wd-dmg" "$(wrcpt "$WH")"
[ "$(wpend "$WH")" = 23 ] && ok || bad "a record short of its own count must answer 23, not a withdrawal (got $(wpend "$WH"))"
winst "$WH" --optout-if-recorded && bad "a damaged record must fail the install" || ok
jq -e '.sandbox.enabled' "$WH/.claude/settings.json" >/dev/null && cmp -s "$work/wd-dmg" "$(wrcpt "$WH")" && ok \
  || bad "a damaged record must withdraw nothing and be kept as it is"
wv3; whome badjson '{"model":"opus"}'; winst "$WH"; wv4; printf '{"sandbox":' > "$WH/.claude/settings.json"
winst "$WH" --optout-if-recorded && bad "an unparseable settings.json must fail the withdrawal" || ok
[ -e "$(wrcpt "$WH")" ] && ok || bad "...and keep the record"
[ "$(wpend "$WH")" = 22 ] && ok || bad "a settings.json that does not parse must answer 22 (got $(wpend "$WH"))"
# A PAYLOAD WITH NO KEY THAT IS NOT THE EMPTY OBJECT is a damaged clone, and takes nothing out.
for _pn in '{"sandbox":{}}' '{}{}' '[]'; do
  wv3; whome leafless '{"model":"opus"}'; winst "$WH"; cp "$WH/.claude/settings.json" "$work/wd-before.json"
  printf '%s' "$_pn" > "$wsrc/agents/claude/settings.fragment.json"
  winst "$WH" && bad "a leafless payload '$_pn' must refuse the install" || ok
  cmp -s "$work/wd-before.json" "$WH/.claude/settings.json" && [ -e "$(wrcpt "$WH")" ] && ok || bad "a leafless payload '$_pn' must remove nothing"
done
wv3; whome fifo '{"model":"opus"}'; winst "$WH"; wv4; mkfifo "$(wnote "$WH")"
adb_run_bounded 60 5 env HOME="$WH" PATH="$wbin:$PATH" bash "$wsrc/install.sh" --agent claude --no-hooks --no-permissions --optout-if-recorded >"$work/wd.log" 2>&1 \
  && grep -q 'will not be told' "$work/wd.log" && ok || bad "a FIFO at the marker path must not block the withdrawal"
wv3; whome mode '{"model":"opus"}'; chmod 600 "$WH/.claude/settings.json"; winst "$WH" || bad "precondition: the v3 install must succeed"
wv4; winst "$WH" && [ ! -e "$(wrcpt "$WH")" ] && jq -e 'has("sandbox") | not' "$WH/.claude/settings.json" >/dev/null && ok || bad "precondition: the withdrawal must succeed"
[ "$(adb_file_mode "$WH/.claude/settings.json")" = 600 ] && ok || bad "a withdrawal must keep the mode of settings.json"
wv3; whome dang '{"model":"opus"}'; winst "$WH"; wv4; rm -f "$WH/.claude/settings.json"; ln -s "$WH/nowhere.json" "$WH/.claude/settings.json"
[ "$(wpend "$WH")" = 22 ] && ok || bad "a settings.json that does not resolve must answer 22 (got $(wpend "$WH"))"
_pub() { # <publish-fails|rm-fails> — the publication half with one operation stubbed to fail
  "$BASH" -c '. "$1/scripts/lib/common.sh"; OPTOUT_IF_RECORDED=1; HOME="$(dirname "$2")/pubhome"; rm -rf "$HOME"; mkdir -p "$HOME/.claude"
    for f in _adb_result_field _adb_publish_withdrawal; do eval "$(sed -n "/^${f}() {/,/^}/p" "$1/install.sh")"; done
    case "$4" in publish-fails) adb_publish_json() { return 1; } ;;
      rm-fails) rm() { case "$*" in *.rcpt) return 1 ;; *) command rm "$@" ;; esac; } ;; esac
    r=0; _adb_publish_withdrawal "{\"settings\":{},\"pruned\":[[\"a\"]],\"kept\":[]}" "$2" "$3" 0 || r=$?; printf "%s" "$r"' \
    _ "$REAL" "$work/pub.json" "$work/pub.rcpt" "$1" 2>/dev/null | tail -n 1; }
for _f in publish-fails rm-fails; do
  printf '{"a":1}' > "$work/pub.json"; printf 'r\n' > "$work/pub.rcpt"
  _pr="$(_pub "$_f")"
  [ "${_pr##*$'\n'}" = 1 ] && [ -e "$work/pub.rcpt" ] && ok || bad "a withdrawal whose $_f must fail and keep the record (got '$_pr')"
  [ ! -e "$work/pubhome/.claude/.adb-settings-withdrawn" ] && ok || bad "a withdrawal whose $_f must leave no marker: it did not finish"
  [ "$_f" = rm-fails ] || { [ "$(cat "$work/pub.json")" = '{"a":1}' ] && ok || bad "a withdrawal whose $_f must leave the settings as they were"; }
done
printf '{"a":1}' > "$work/pub.json"; printf 'r\n' > "$work/pub.rcpt"
[ "$(_pub none)" = 0 ] && [ "$(jq -c . "$work/pub.json")" = '{}' ] && [ ! -e "$work/pub.rcpt" ] && ok || bad "precondition: the unstubbed publication must succeed"
fi

check_blocks_done

# --- mutation: every rule above, broken in a copy, required RED on its own witness ---------------

if [ "$MUTATION" -eq 1 ]; then
  ROOT="$REAL"   # the rows rewrite, and are validated against, the tree under test
  prepare_root() { check_copy_worktree "$REAL" "$1/repo" >/dev/null 2>&1 || return 1; printf '%s' "$1/repo"; }
  runner() { bash "$1/scripts/check-settings-fragment.sh" 2>&1; }

  # Each row breaks ONE rule of the all-or-nothing contract, and its witness is the assertion that
  # claims to cover it. A row that goes red elsewhere is scored as caught by accident.
  check_row 'a leaf already present no longer blocks the install' 'scripts/lib/common.sh' 'the-merge-s-verdicts-under-the-all-or-no' \
      '          | map(. as $p | select( ( $settings | anc_ok($p) | not ) or ( $settings | present($p) ) )) ) as $blocked' \
      '          | map(. as $p | select( false )) ) as $blocked' \
      'must refuse the whole fragment'
  check_row 'a diverged owned leaf is rewritten instead of refused' 'scripts/lib/common.sh' 'the-merge-s-verdicts-under-the-all-or-no' \
      '                        or ( ($settings | getpath($r.p)) != $r.v ) ))' \
      '                        or false ))' \
      'an edited owned leaf must refuse the update'
  check_row 'removal deletes a leaf the operator edited' 'scripts/lib/common.sh' 'the-merge-s-verdicts-under-the-all-or-no' \
      '            elif ( .settings | getpath($p) ) == $rec.v then   # remove-pass-value-match' \
      '            elif true then   # remove-pass-value-match' \
      'must be KEPT on removal'
  check_row 'removal prunes containers it never created' 'scripts/lib/common.sh' 'the-merge-s-verdicts-under-the-all-or-no' \
      '      | ( $created   # remove-pass candidates' \
      '      | ( [ .settings | paths(type == "object") ]   # remove-pass candidates' \
      "pre-existing empty container must survive"
  check_row 'a transient skip stops owning the LEAVES it carried' 'scripts/lib/common.sh' 'the-receipt-four-dispositions-and-only-o' \
      '    installed|skipped-optout|skipped-below-floor|skipped-unprobeable) ;;   # leaf ownership' \
      '    installed|skipped-optout) ;;   # leaf ownership' \
      'must still OWN the rows it carried forward'
  check_row 'a transient skip stops owning the CONTAINERS it carried' 'scripts/lib/common.sh' 'the-merge-s-verdicts-under-the-all-or-no,the-receipt-four-dispositions-and-only-o' \
      '    installed|skipped-optout|skipped-below-floor|skipped-unprobeable) ;;   # container ownership' \
      '    installed|skipped-optout) ;;   # container ownership' \
      'must take the containers it created'
  check_row 'absence is decided by comparing to null again' 'scripts/lib/common.sh' 'an-explicit-null-and-a-non-object-ancest' \
      '    def present($p): (getpath($p[0:-1]) | type) == "object" and (getpath($p[0:-1]) | has($p[-1]));' \
      '    def present($p): (getpath($p) != null);' \
      'must block the install'
  check_row 'a non-object ancestor is treated as traversable' 'scripts/lib/common.sh' 'an-explicit-null-and-a-non-object-ancest' \
      '                elif ($doc | getpath($a) | type) == "object" then "cont"' \
      '                elif true then "cont"' \
      'must not fail the merge'
  check_row 'a blocked receipt is treated as ownership-bearing' 'scripts/lib/common.sh' 'a-refusal-relinquishes-the-surface-a-blo' \
      '    installed|skipped-optout|skipped-below-floor|skipped-unprobeable) ;;   # leaf ownership' \
      '    installed|skipped-optout|skipped-below-floor|skipped-unprobeable|skipped-blocked) ;;   # leaf ownership' \
      'a blocked receipt must own NOTHING'
  check_row 'a refusal over only a newly shipped leaf orphans what it owned' 'scripts/lib/common.sh' 'a-refusal-over-only-a-newly-shipped-leaf' \
      '          | if ($diverged | length) == 0 then' \
      '          | if false then' \
      'must WITHDRAW every leaf this install owns'
  check_row 'a refusal with a divergence withdraws instead of relinquishing' 'scripts/lib/common.sh' 'a-refusal-over-only-a-newly-shipped-leaf' \
      '          | if ($diverged | length) == 0 then' \
      '          | if true then' \
      'must relinquish, not withdraw'
  check_row 'the withdrawal removes a value the operator changed' 'scripts/lib/common.sh' 'a-refusal-over-only-a-newly-shipped-leaf' \
      '                    elif ( .settings | getpath($r.p) ) == $r.v then   # withdraw-value-match' \
      '                    elif true then   # withdraw-value-match' \
      'must survive the withdrawal'
  check_row 'the withdrawal leaves the containers it emptied' 'scripts/lib/common.sh' 'a-refusal-over-only-a-newly-shipped-leaf' \
      '                             then .settings = (.settings | delpaths([$a])) else . end   # withdraw-container' \
      '                             then . else . end   # withdraw-container' \
      'the containers we created must go with ours'
  check_row 'the withdrawal deletes containers it did not empty' 'scripts/lib/common.sh' 'a-refusal-over-only-a-newly-shipped-leaf' \
      '                  | map(. as $a | select( $wd | any( (length > ($a | length)) and (.[0:($a | length)] == $a) ) ))   # withdraw-anchored' \
      '                  | map(.)   # withdraw-anchored' \
      'must delete only the containers it emptied'
  check_row 'the remove-pass container cleanup skips its ancestor walk' 'scripts/lib/common.sh' 'the-created-container-cleanup-is-guarded' \
      '            ( .settings | anc_ok($a) ) as $ok   # remove-pass container' \
      '            true as $ok   # remove-pass container' \
      'must not fail when a recorded container is DEEPER than the scalar'
  check_row 'the source guard captures its newline instead of quoting it' 'scripts/lib/common.sh' 'provenance-survives-the-root-doc-unlink' \
      "  local _nl=\$'\\n'" \
      '  local _nl; _nl="$(printf '"'"'\\n'"'"')"' \
      'NEWLINE must be refused'
  check_row 'a damaged fragment is read as shipping nothing' 'scripts/lib/common.sh' 'a-damaged-fragment-is-refused-not-read-a' \
      '  | ( if ($frag | length) != 1 then error("the fragment must hold exactly one JSON value") else . end )' \
      '  | ( . )' \
      'must be REFUSED, never read as shipping nothing'
  check_row 'a non-object fragment coerces to an empty one' 'scripts/lib/common.sh' 'a-damaged-fragment-is-refused-not-read-a' \
      '  | ( if ($frag[0] | type) != "object" then error("the fragment must hold a JSON object") else . end )' \
      '  | ( . )' \
      'must be REFUSED, never read as shipping nothing'
  check_row 'a refusal discards the retirement it already made' 'scripts/lib/common.sh' 'the-merge-s-verdicts-under-the-all-or-no' \
      '          | .wrote = [] | .created = []' \
      '          | .settings = ($cur[0]) | .pruned = [] | .kept = [] | .wrote = [] | .created = []' \
      'must still PRUNE a retired key'
  check_row 'a prior container is carried without an owned descendant' 'scripts/lib/common.sh' 'a-container-retirement-deletes-is-no-lon' \
      '                               | select($owns) ) )' \
      '                               | select(true) ) )' \
      'container retirement emptied must be dropped from ownership'
  check_row 'the release is a no-op, on every path at once' 'scripts/lib/common.sh' 'one-run-at-a-time-per-home-across-the-wh' \
    '  adb_update_unlock "$_lk" || _urc=$?' \
    '  :' \
    'lock must be released on the success path'
  check_row 'the lock token is cleared before the lock is actually gone' 'scripts/lib/common.sh' 'a-release-that-did-not-release-is-report' \
    '  if [ -e "$lock" ]; then' \
    '  if false; then' \
    'must NOT report a clean release'
  check_row 'a failed release is not reported to the operator' 'scripts/lib/common.sh' 'a-release-that-did-not-release-is-report' \
    '  if [ "$_urc" -ne 0 ]; then' \
    '  if false; then' \
    'must say so, naming the path'
  check_row 'a refused removal leaks its synthetic payload' 'scripts/lib/common.sh' 'a-refused-removal-leaves-no-temp-file-be' \
    '  owned="$(_adb_claude_settings_owned_json "$receipt")" || { rc=$?; _adb_merge_cleanup "$work_empty"; return "$rc"; }' \
    '  owned="$(_adb_claude_settings_owned_json "$receipt")" || return $?' \
    'must not leak its synthetic payload'
  check_row 'retirement prunes every recorded container, not the ones it emptied' 'scripts/lib/common.sh' 'a-container-the-operator-recreated-survi' \
    '          | map(. as $a | select( $justpruned' \
    '          | map(. as $a | select( true or $justpruned' \
    'must SURVIVE'
  check_row 'a failed chmod still publishes' 'scripts/lib/common.sh' 'a-mode-we-read-and-could-not-set-is-a-pu' \
    '  if [ -n "$mode" ] && ! chmod "$mode" "$tmp" 2>/dev/null; then' \
    '  if false; then' \
    'must fail the publication'
  check_row 'an absent settings file reads as unanswerable' 'scripts/lib/common.sh' 'currency-asks-the-live-file-too-not-only' \
    '    absent|empty) return 1 ;;' \
    '    absent|empty) return 2 ;;' \
    'must read as DIVERGED'
  check_row 'a leaf row predicate treats a jq error as a rejected row' 'scripts/lib/common.sh' 'an-operational-failure-is-never-a-semant' \
    '  [ "$_jrc" -eq 0 ] || return 20   # row-predicate-status' \
    '  [ "$_jrc" -eq 0 ] || return 0   # row-predicate-status' \
    'must refuse the whole read (20), not read as a rejected row'
  check_row 'the leaf reader evaluates per line, so jq reports only its LAST input' 'scripts/lib/common.sh' 'an-operational-failure-is-never-a-semant' \
    "| jq -R -n -r '[inputs][]   # leaf-one-evaluation" \
    "| jq -R -r '.   # leaf-one-evaluation" \
    'must refuse the whole read (20), not read as a rejected row'
  check_row 'the container reader evaluates per line, so jq reports only its LAST input' 'scripts/lib/common.sh' 'an-operational-failure-is-never-a-semant' \
    "| jq -R -n -r '[inputs][]   # container-one-evaluation" \
    "| jq -R -r '.   # container-one-evaluation" \
    'must refuse the whole read (20) — the same masking'
  check_row 'the leaf reader drops -n, so its first line never reaches inputs' 'scripts/lib/common.sh' 'an-operational-failure-is-never-a-semant' \
    "| jq -R -n -r '[inputs][]   # leaf-one-evaluation" \
    "| jq -R -r '[inputs][]   # leaf-one-evaluation" \
    'must be read, not lost because it is the first line'
  check_row 'the container reader drops -n, so its first line never reaches inputs' 'scripts/lib/common.sh' 'an-operational-failure-is-never-a-semant' \
    "| jq -R -n -r '[inputs][]   # container-one-evaluation" \
    "| jq -R -r '[inputs][]   # container-one-evaluation" \
    'must be read even as the first line'
  check_row 'a container row predicate treats a jq error as a rejected row' 'scripts/lib/common.sh' 'an-operational-failure-is-never-a-semant' \
    '  [ "$_jrc" -eq 0 ] || return 20   # container-predicate-status' \
    '  [ "$_jrc" -eq 0 ] || return 0   # container-predicate-status' \
    'must refuse the whole read (20) — the same masking'
  check_row 'the leaf path predicate loses its non-empty test' 'scripts/lib/common.sh' 'the-receipt-four-dispositions-and-only-o' \
    '($pj | length) > 0 and ($pj | all(.[]; type == "string")))   # leaf-path-predicate' \
    '($pj | length) >= 0 and ($pj | all(.[]; type == "string")))   # leaf-path-predicate' \
    'must be refused — it reads as ownership of the document root'
  check_row 'the container path predicate loses its non-empty test' 'scripts/lib/common.sh' 'an-operational-failure-is-never-a-semant' \
    '($pj | length) > 0 and ($pj | all(.[]; type == "string")))   # container-path-predicate' \
    '($pj | length) >= 0 and ($pj | all(.[]; type == "string")))   # container-path-predicate' \
    'must be skipped while its neighbours survive'
  check_row 'the path enumerations are not checked' 'scripts/lib/common.sh' 'the-merge-result-is-read-through-one-che' \
    '  wrote_paths="$(printf '"'"'%s'"'"' "$written" | jq -n -c "$_pathsprog" 2>/dev/null)" || return 1' \
    '  wrote_paths="$(printf '"'"'%s'"'"' "$written" | jq -n -c "$_pathsprog" 2>/dev/null)"' \
    'must be captured AND checked before any row is printed'
  check_row 'a per-leaf extraction failure becomes an empty value' 'scripts/lib/common.sh' 'and-so-is-each-leaf-value-one-level-down' \
    '    if ! v="$(jq -c --argjson path "$p" '"'"'getpath($path)'"'"' "$payload" 2>/dev/null)" || [ -z "$v" ]; then' \
    '    v="$(jq -c --argjson path "$p" '"'"'getpath($path)'"'"' "$payload" 2>/dev/null)"; if false; then' \
    'empty extraction must fail the writer'
  check_row 'a damaged disposition reads as an absent receipt' 'scripts/lib/common.sh' 'an-unreadable-receipt-is-not-an-absent-o,a-damaged-disposition-is-not-none-either' \
    '  [ "$grc" -eq 0 ] || return 21' \
    '  [ "$grc" -eq 0 ] || { printf '"'"'none'"'"'; return 0; }' \
    'must FAIL, not report success'
  check_row 'an unrecognised disposition word is answered instead of refused' 'scripts/lib/common.sh' 'the-receipt-four-dispositions-and-only-o' \
    '    *) return 21 ;;' \
    '    *) printf '"'"'none'"'"' ;;' \
    'must be REFUSED, not answered'
  check_row 'the lock owner write is unchecked again' 'scripts/lib/common.sh' 'the-lock-is-the-owner-file-so-a-write-th,round-41-identity-when-the-count-holds-a' \
    '  if ! _adb_publish_owner "$lock" "$token"; then' \
    '  if false; then' \
    'the token is the lock'
  check_row 'a signal is not deferred across the two publications' 'scripts/lib/common.sh' 'a-signal-may-not-land-between-the-two-pu' \
    "  trap '_ADB_SIGNAL_PENDING=143' TERM" \
    '  :' \
    'must be DEFERRED'
  check_row 'a deferred signal is swallowed rather than honoured' 'scripts/lib/common.sh' 'a-signal-may-not-land-between-the-two-pu' \
    '  [ -n "$pending" ] || return 0' \
    '  return 0' \
    'must then be honoured, not swallowed'
  check_row 'an unreadable receipt is reported as a damaged one' 'scripts/lib/common.sh' 'the-reader-still-tells-unreadable-from-d' \
    '  [ "$grc" -le 1 ] || return 20   # receipt-read-status' \
    '  :   # receipt-read-status' \
    'must still answer 20 for a receipt it could not READ'
  check_row 'the merge cannot tell an unreadable receipt from unparseable settings' 'scripts/lib/common.sh' 'a-damaged-disposition-is-not-none-either' \
    '{ rc=$?; _adb_merge_cleanup "$work_empty"; return "$rc"; }   # merge-owned-rows' \
    '{ _adb_merge_cleanup "$work_empty"; return 1; }   # merge-owned-rows' \
    'must answer an unreadable RECEIPT 20'
  check_row 'the live-leaf predicate answers intact for a divergence' 'scripts/lib/common.sh' 'currency-asks-the-live-file-too-not-only' \
    '        | all( . as $r' \
    '        | any( . as $r' \
    'must read as DIVERGED'
  check_row 'a signal is not trapped, so the lock outlives the run' 'scripts/lib/common.sh' 'arming-is-what-makes-an-un-deferred-sign' \
    '  _adb_arm_lock_traps   # lock-traps-armed' \
    '  :   # lock-traps-armed' \
    'must release the lock on its way out'
  check_row 'the leaves reader status is discarded again' 'scripts/lib/common.sh' 'and-a-caller-that-ignores-the-status-is' \
    '  [ "$_rrc" -eq 0 ] || return "$_rrc"   # leaves-reader-status' \
    '  :   # leaves-reader-status' \
    "the leaves reader's status must be captured and checked"
  check_row 'the containers reader status is discarded again' 'scripts/lib/common.sh' 'and-a-caller-that-ignores-the-status-is' \
    '  [ "$_crrc" -eq 0 ] || return "$_crrc"   # containers-reader-status' \
    '  :   # containers-reader-status' \
    "the containers reader's status must be captured and checked"
  check_row 'the leaves reader is substituted straight into the heredoc' 'scripts/lib/common.sh' 'and-a-caller-that-ignores-the-status-is' \
    '$_rows' \
    '$(adb_claude_settings_receipt_leaves "$receipt")' \
    'no receipt reader may be substituted directly inside a heredoc'
  check_row 'the containers reader is substituted straight into the heredoc' 'scripts/lib/common.sh' 'and-a-caller-that-ignores-the-status-is' \
    '$_crows' \
    '$(adb_claude_settings_receipt_containers "$receipt")' \
    'no receipt reader may be substituted directly inside a heredoc'
  check_row 'the recorded-value check tests truthiness again' 'scripts/lib/common.sh' 'a-predicate-whose-own-output-is-the-answ' \
    '      | (try ($v | fromjson) catch error("receipt: leaf value is not JSON"))' \
    '      | (try ($v | fromjson | select(.)) catch error("receipt: leaf value is not JSON"))' \
    'must validate PARSEABILITY, not truthiness'
  check_row 'the deferred-signal global is not defined at load' 'scripts/lib/common.sh' 'a-guard-that-kills-the-shell-and-a-reade' \
    '_ADB_SIGNAL_PENDING="${_ADB_SIGNAL_PENDING:-}"' \
    ':' \
    'must RETURN, not terminate the shell'
  check_row 'the lock global is not defined at load' 'scripts/lib/common.sh' 'a-guard-that-kills-the-shell-and-a-reade' \
    '_ADB_SETTINGS_LOCK="${_ADB_SETTINGS_LOCK:-}"' \
    ':' \
    'must RETURN, not terminate the shell'
  check_row 'the source reader collapses a failed search into an absent row' 'scripts/lib/common.sh' 'a-guard-that-kills-the-shell-and-a-reade' \
    '  [ "$grc" -le 1 ] || return 20   # source-search-failed' \
    '  :' \
    'must tell a failed search from an absent row'
  check_row 'the leaf reader masks a failed open again' 'scripts/lib/common.sh' 'round-34-an-open-that-failed-a-publisher' \
    '  _rbody="$(cat "$receipt" 2>/dev/null)" || return 20   # receipt-open-failed-leaves' \
    '  _rbody="$(cat "$receipt" 2>/dev/null)" || true' \
    'must make the leaf reader refuse (20)'
  check_row 'the container reader masks a failed open again' 'scripts/lib/common.sh' 'round-34-an-open-that-failed-a-publisher' \
    '  _rbody="$(cat "$receipt" 2>/dev/null)" || return 20   # receipt-open-failed-containers' \
    '  _rbody="$(cat "$receipt" 2>/dev/null)" || true' \
    'the container reader with it'
  check_row 'the empty-publish opt-in is ignored' 'scripts/lib/common.sh' 'round-34-an-open-that-failed-a-publisher' \
    '  if [ -z "$allow_empty" ]; then' \
    '  if true; then' \
    'must publish a zero-byte pre-image'
  check_row 'a failed owner read counts as somebody else holding the lock' 'scripts/lib/common.sh' 'round-35-a-release-that-lied-a-signal-dr' \
    '  [ "$_orc" -eq 0 ] || return 1   # lock-owner-unreadable' \
    '  :' \
    'must FAIL (1), not report success'
  # SINGLE LINE: a row's literal is matched within one record, so a two-line literal tests nothing.
  check_row 'the handlers are not re-armed before the pending read' 'scripts/lib/common.sh' 'round-35-a-release-that-lied-a-signal-dr' \
    '  _adb_arm_lock_traps   # armed-before-read' \
    '  :   # armed-before-read' \
    'must re-arm the handlers BEFORE it reads the pending signal'
  check_row 'the merge stops asking whether the record is complete' 'scripts/lib/common.sh' 'round-36-the-completeness-question-every' \
    '  if [ "$mode" != "--remove" ]; then' \
    '  if false; then' \
    'the merge itself must refuse an incomplete installed receipt'
  check_row 'a missing shipped leaf is not noticed' 'scripts/lib/common.sh' 'round-36-the-completeness-question-every' \
    '    || return 23   # installed-rows-incomplete' \
    '    || :' \
    'the merge itself must refuse an incomplete installed receipt'
  check_row 'the stale-lock breaker reads an unreadable owner as none' 'scripts/lib/common.sh' 'round-36-the-completeness-question-every' \
    '    [ "$_hrc" -eq 0 ] || return 1   # lock-owner-unreadable-break' \
    '    :' \
    'must distinguish a missing owner record from an unreadable one'
  # TWO copies of this line exist — the completeness helper's and leaves_intact's — so each row
  # names its marker. Unmarked, the row mutated the first and the assertion was satisfied by the
  # second, and it stayed GREEN. (PR review)
  check_row 'a receipt fault is folded into a settings-file fault (intactness)' 'scripts/lib/common.sh' 'round-36-the-completeness-question-every' \
    '  case "$_orc" in 0) ;; 20|21) return "$_orc" ;; *) return 2 ;; esac   # orc-intact' \
    '  case "$_orc" in 0) ;; *) return 2 ;; esac   # orc-intact' \
    'must keep its own code out of leaves_intact'
  check_row 'a receipt fault is folded into a settings-file fault (completeness)' 'scripts/lib/common.sh' 'round-36-the-completeness-question-every' \
    '  case "$_orc" in 0) ;; 20|21) return "$_orc" ;; *) return 25 ;; esac   # orc-complete' \
    '  case "$_orc" in 0) ;; *) return 25 ;; esac   # orc-complete' \
    'must keep its own code out of leaves_intact'
  check_row 'ownership-bearing skips are exempt from completeness' 'scripts/lib/common.sh' 'round-37-skips-own-rows-too-hup-is-termi' \
    '    skipped-optout|skipped-below-floor|skipped-unprobeable) _needs_rows=0 ;;' \
    '    skipped-optout|skipped-below-floor|skipped-unprobeable) return 0 ;;' \
    'an ownership-bearing skip that lost a leaf row must answer 23'
  check_row 'a rowless first-time skip is called incomplete' 'scripts/lib/common.sh' 'round-37-skips-own-rows-too-hup-is-termi' \
    '  [ "$_needs_rows" -eq 1 ] || [ "$recorded" != "[]" ] || return 0   # rowless-skip-ok' \
    '  :' \
    'a ROWLESS skip must stay valid'
  check_row 'HUP is not armed with the other terminating signals' 'scripts/lib/common.sh' 'round-37-skips-own-rows-too-hup-is-termi' \
    "  trap 'adb_settings_lock_drop; exit 129' HUP" \
    '  :' \
    'HUP must be armed alongside TERM and INT'
  check_row 'HUP is not deferred across the transaction' 'scripts/lib/common.sh' 'round-37-skips-own-rows-too-hup-is-termi' \
    "  trap '_ADB_SIGNAL_PENDING=129' HUP" \
    '  :' \
    'and DEFERRED with them'
  check_row 'a traversal-denied link is called dangling' 'scripts/lib/common.sh' 'round-38-a-document-the-run-cannot-see-i' \
    "    if [ -d \"\$par\" ] && [ -x \"\$par\" ] && [ ! -L \"\$t\" ]; then printf 'dangling'; else printf 'inaccessible'; fi" \
    "    printf 'dangling'" \
    'must be INACCESSIBLE, not dangling'
  check_row 'an unreadable document is called present' 'scripts/lib/common.sh' 'round-38-a-document-the-run-cannot-see-i' \
    "  if [ ! -f \"\$f\" ] || [ ! -r \"\$f\" ]; then printf 'inaccessible'; return 0; fi" \
    "  if [ ! -f \"\$f\" ]; then printf 'inaccessible'; return 0; fi" \
    'an unreadable regular file must be INACCESSIBLE'
  check_row 'an unseeable document is read as provably gone' 'scripts/lib/common.sh' 'round-38-a-document-the-run-cannot-see-i' \
    '    *) return 2 ;;   # settings-inaccessible-intact' \
    '    *) return 1 ;;' \
    'is UNANSWERABLE, not provably gone'
  check_row 'a receipt that lost a row passes once the payload changes' 'scripts/lib/common.sh' 'round-39-completeness-judged-against-the' \
    '      [ "$_have" -ge "$_want" ] || return 23   # rows-short-of-count' \
    '      :' \
    'EVEN WHEN THE PAYLOAD HAS SINCE CHANGED'
  check_row 'an installed receipt recording zero leaves is accepted' 'scripts/lib/common.sh' 'round-39-completeness-judged-against-the' \
    '      if [ "$_want" -eq 0 ]; then   # zero-count-branch' \
    '      if false; then   # zero-count-branch' \
    'recording '"'"'leaves 0'"'"' must answer 23'
  check_row 'the renderer stops counting the leaf rows it writes' 'scripts/lib/common.sh' 'round-39-completeness-judged-against-the' \
    '"; count=$((count + 1)) ;;' \
    '" ;;' \
    'must record in its header exactly how many leaf rows it wrote'
  check_row 'an unreadable receipt reads as having no count' 'scripts/lib/common.sh' 'round-39-completeness-judged-against-the' \
    '  [ "$grc" -le 1 ] || return 20   # leaf-count-unreadable' \
    '  :' \
    'must make the count reader refuse (20)'
  check_row 'a malformed count reads as a legacy receipt' 'scripts/lib/common.sh' 'round-39-completeness-judged-against-the' \
    '  case "$line" in '"'"''"'"'|*[!0-9]*) return 21 ;; esac   # leaf-count-malformed' \
    '  case "$line" in '"'"''"'"'|*[!0-9]*) return 1 ;; esac' \
    'a malformed leaf count is DAMAGE (21)'
  check_row 'a legacy payload that cannot be hashed reads as complete' 'scripts/lib/common.sh' 'round-39-completeness-judged-against-the' \
    '  _pdig="$(adb_sha256 "$payload" 2>/dev/null)" || return 2   # legacy-hash-unanswerable' \
    '  _pdig="$(adb_sha256 "$payload" 2>/dev/null)" || return 0' \
    'is UNANSWERABLE, not complete'
  check_row 'the receipt precheck is dropped, so the run writes then undoes' 'scripts/lib/common.sh' 'the-ownership-receipt-is-a-precondition' \
    '    *) return 20 ;;   # receipt-unresolvable' \
    '    *) printf '"'"'none'"'"'; return 0 ;;' \
    'must refuse BEFORE writing'
  check_row 'an inaccessible receipt link reads as no receipt' 'scripts/lib/common.sh' 'round-39-completeness-judged-against-the' \
    '    *) return 20 ;;   # receipt-unresolvable' \
    '    *) printf '"'"'none'"'"'; return 0 ;;   # absent-by-mistake' \
    'must answer 20, not '"'"'none'"'"''
  check_row 'completeness counts rows instead of distinct paths' 'scripts/lib/common.sh' 'round-40-distinct-paths-a-row-count-that' \
    '      _have="$(printf '"'"'%s'"'"' "$owned" | jq '"'"'[.[].p] | unique | length'"'"' 2>/dev/null)" || return 25   # distinct-leaf-paths' \
    '      _have="$(printf '"'"'%s'"'"' "$owned" | jq '"'"'length'"'"' 2>/dev/null)" || return 25' \
    'a missing row replaced by a duplicate of another must answer 23'
  check_row 'a stale-lock claim does not check what it caught' 'scripts/lib/common.sh' 'round-41-identity-when-the-count-holds-a' \
    '  if [ "$_now" != "$_seen" ]; then' \
    '  if false; then' \
    'must stand down when its claim finds another record'
  check_row 'the stale-lock breaker writes without the claim' 'scripts/lib/common.sh' 'round-41-identity-when-the-count-holds-a' \
    '  adb_mkdir_excl "$lock/.claim" || return 1   # break-claim-held' \
    '  :   # break-claim-held' \
    'must be left to it'
  check_row 'a fresh take writes without the claim' 'scripts/lib/common.sh' 'round-41-identity-when-the-count-holds-a' \
    '  if ! adb_mkdir_excl "$lock/.claim"; then' \
    '  if false; then' \
    'must not write an owner while a breaker holds the claim'
  check_row 'a fresh take overwrites an owner a breaker published' 'scripts/lib/common.sh' 'round-41-identity-when-the-count-holds-a' \
    '  if [ -e "$lock/owner" ]; then   # take-owner-present: a breaker claimed and published first' \
    '  if false; then' \
    'must stand down when a breaker has already published'
  check_row 'a substituted path passes while the digest is current' 'scripts/lib/common.sh' 'round-41-identity-when-the-count-holds-a' \
    '            || return 23   # identity-short-of-payload' \
    '            || :   # identity-short-of-payload' \
    'records a path the payload does not ship in place of one it does'
  check_row 'the jq-free count check accepts a shortfall' 'scripts/lib/common.sh' 'round-42-unresolved-receipt-links-counts' \
    '  [ "$have" -ge "$want" ] || return 23   # count-agrees-short' \
    '  [ "$have" -ge "$want" ] || :   # count-agrees-short' \
    'must answer 23 for a receipt short of its own count'
  check_row 'the jq-free count check accepts a surplus' 'scripts/lib/common.sh' 'round-42-unresolved-receipt-links-counts' \
    '  [ "$have" -le "$want" ] || return 21   # count-agrees-surplus' \
    '  [ "$have" -le "$want" ] || :   # count-agrees-surplus' \
    'must answer 21 for rows beyond the recorded count'
  check_row 'completeness accepts rows beyond the count' 'scripts/lib/common.sh' 'round-43-rows-counted-both-ways-exact-pa' \
    '      [ "$_nrow" -le "$_want" ] || return 21   # rows-beyond-count' \
    '      :   # rows-beyond-count' \
    'a duplicate leaf row under an unchanged header is DAMAGE (21)'
  check_row 'the recorded pairs are not compared with the payload' 'scripts/lib/common.sh' 'round-43-rows-counted-both-ways-exact-pa' \
    '    || return 21   # identity-pairs-differ' \
    '    || :   # identity-pairs-differ' \
    'an extra path under a raised header must answer 21'
  check_row 'removal trusts a container with no recorded leaf beneath it' 'scripts/lib/common.sh' 'round-43-rows-counted-both-ways-exact-pa' \
    '          | map(. as $a | select( $ownedp | any( (length > ($a | length)) and (.[0:($a | length)] == $a) ) ))   # remove-pass anchored' \
    '          | map(.)   # remove-pass anchored' \
    'a container row with no recorded leaf beneath it must not authorize'
  check_row 'the counted branch stops asking for exact pairs' 'scripts/lib/common.sh' 'round-43-rows-counted-both-ways-exact-pa' \
    '          _adb_claude_settings_pairs_match "$owned" "$payload" "$sat" || return $?   # pairs-counted' \
    '          :   # pairs-counted' \
    'an extra path under a raised header must answer 21'
  check_row 'the legacy branch stops asking for exact pairs' 'scripts/lib/common.sh' 'round-44-exact-pairs-on-the-legacy-branc' \
    '  _adb_claude_settings_pairs_match "$owned" "$payload" "$sat" || return $?   # pairs-legacy' \
    '  :   # pairs-legacy' \
    'a legacy receipt under a matching digest must carry exactly the shipped pairs'
  check_row 'a legacy receipt with a duplicate path is accepted' 'scripts/lib/common.sh' 'round-45-legacy-duplicate-paths-whatever' \
    '  [ "$_ldup" = "true" ] || return 21   # legacy-duplicate-paths' \
    '  :   # legacy-duplicate-paths' \
    'a legacy receipt with a duplicate path must answer 21 whatever its digest'
  check_row 'a rowless legacy installed record is called complete' 'scripts/lib/common.sh' 'round-46-one-generation-per-run-a-dangli' \
    '  [ "$_needs_rows" -ne 1 ] || [ "$owned" != "[]" ] || return 23   # legacy-installed-rowless' \
    '  :   # legacy-installed-rowless' \
    'must answer 23 — read as complete, uninstall removed nothing'
  check_row 'a receipt-side check failure is reported as payload uncertainty' 'scripts/lib/common.sh' 'round-46-one-generation-per-run-a-dangli' \
    '      _have="$(printf '"'"'%s'"'"' "$owned" | jq '"'"'[.[].p] | unique | length'"'"' 2>/dev/null)" || return 25   # distinct-leaf-paths' \
    '      _have="$(printf '"'"'%s'"'"' "$owned" | jq '"'"'[.[].p] | unique | length'"'"' 2>/dev/null)" || return 2   # distinct-leaf-paths' \
    'must answer 25, not the 2 that means payload-only uncertainty'
  check_row 'the currency check reads a dangling link as divergence again' 'scripts/lib/common.sh' 'round-48-a-dangling-link-is-unanswerable' \
    '    absent|empty) return 1 ;;' \
    '    absent|empty|dangling) return 1 ;;' \
    'a dangling settings link must be unanswerable (2) to the currency check'
  check_row 'an installed counted receipt may record no digest' 'scripts/lib/common.sh' 'round-48-a-dangling-link-is-unanswerable' \
    '        -) [ "$disp" != installed ] || return 21 ;;   # counted-installed-no-digest' \
    '        -) : ;;   # counted-installed-no-digest' \
    'an installed counted receipt recording payload - must answer 21'
  check_row 'a counted receipt with a missing or malformed digest is accepted' 'scripts/lib/common.sh' 'round-48-a-dangling-link-is-unanswerable' \
    '        *) adb_claude_settings_payload_digest "$receipt" >/dev/null 2>&1 || return 21 ;;   # counted-digest-malformed' \
    '        *) : ;;   # counted-digest-malformed' \
    'a counted receipt with no payload line must answer 21'
  check_row 'the installer stops writing the fragment at all' 'install.sh' 'end-to-end-against-the-real-installer-an' \
    'wire_settings || src=$?' \
    'src=0' \
    'must write sandbox.enabled into the user settings'
  check_row 'a below-floor CLI is written to anyway' 'install.sh' 'end-to-end-against-the-real-installer-an,the-ownership-receipt-is-a-precondition' \
    'elif ! adb_version_ge "$version" "$floor"; then' \
    'elif false; then' \
    'must write NO sandbox key'
  check_row '--no-sandbox stops recording the choice' 'install.sh' 'end-to-end-against-the-real-installer-an' \
    'if [ "$withdraw" -eq 0 ] && [ "$WIRE_SETTINGS" -eq 0 ]; then' \
    'if false; then' \
    "must record disposition 'skipped-optout'"
  check_row 'a blocked refusal records the prior digest instead of the refused one' 'install.sh' 'a-blocked-refusal-records-the-payload-it' \
    '    if ! refused_digest="$(adb_sha256 "$payload" 2>/dev/null)" || [ -z "$refused_digest" ]; then' \
    '    refused_digest="-"; if false; then' \
    'must record the digest of the payload it REFUSED'
  check_row 'a refusal is reported as an install' 'install.sh' 'the-headline-cannot-overstate-because-th' \
    '  if [ "$verdict" = refuse ]; then' \
    '  if false; then' \
    'must be reported as NOT written and named'
  check_row 'a skip discards the ownership it inherited' 'install.sh' 'end-to-end-against-the-real-installer-an,a-skip-must-never-discard-ownership-of-k' \
    '  carried="$(_adb_carry_rows "$receipt" "$HOME/.claude/settings.json" "$(adb_claude_settings_payload "$REPO")")"' \
    '  carried=""' \
    "must carry the previous receipt's leaf rows forward"
  check_row 'the settings temp file is world-readable while it is written' 'install.sh' 'the-settings-temp-file-is-never-world-re' \
    '  ( umask 077; : > "$tmp" ) ||' \
    '  ( : > "$tmp" ) ||' \
    'must be created restricted BEFORE it is populated'
  check_row 'a receipt that cannot be published only warns' 'install.sh' 'a-receipt-that-cannot-be-published-rolls' \
    '    had_settings=1' \
    '    had_settings=0' \
    'must ROLL BACK the settings'
  check_row 'the source row is carried forward instead of refreshed' 'install.sh' 'provenance-names-the-clone-that-last-wro' \
    '"^(leaf|container|satisfied)$(printf' \
    '"^(leaf|container|satisfied|source)$(printf' \
    'must carry exactly one source row'
  check_row 'the refusal returns success with the stale record standing' 'install.sh' 'a-refusal-that-cannot-be-recorded-must-n' \
    '  if rm -f "$receipt"; then' \
    '  if false; then' \
    'must remove the previous ownership record through the ONE shared invalidator'
  check_row 'the no-jq path stops refreshing provenance' 'install.sh' 'provenance-names-the-clone-that-last-wro' \
    '    # PROVENANCE IS STILL REFRESHED, because none of it needs jq — the render, the ownership rows' \
    '    # provenance is not refreshed here' \
    'no-jq path must refresh the receipt source'
  check_row 'the opt-out carries its rows without rechecking them' 'install.sh' 'the-opt-out-rechecks-what-it-carries' \
    '    optout_rows="$(_adb_carry_rows "$receipt" "$settings" "$payload")"' \
    '    optout_rows="$(_adb_owned_rows "$receipt")"' \
    'must relinquish ownership'
  check_row 'the settings file is initialised in place again' 'install.sh' 'an-empty-or-absent-settings-json-is-subs' \
    '    synth="$(mktemp)" || { adb_info "  WARN   could not stage the settings input — sandbox settings NOT written"; return 1; }' \
    '    echo "{}" > "$settings"; synth=""' \
    'must not be written in place'
  check_row 'a failed prune still replaces the receipt' 'install.sh' 'a-failed-retirement-prune-must-not-be-fo' \
    '        return 1   # prune-abort' \
    '        :   # prune-abort' \
    'must abort before replacing the receipt'
  check_row 'the settings window is not serialized' 'install.sh' 'the-lock-covers-every-writer-of-settings' \
    '  if ! adb_settings_lock_take; then' \
    '  if false; then' \
    'must block the HOOK writer too'
  check_row 'the rollback writes bytes over a symlink destination' 'install.sh' 'a-rollback-restores-the-symlink-not-the' \
    '      if rm -f "$settings" && ln -s "$link_target" "$settings"; then' \
    '      if false; then' \
    'must restore a symlink destination as a symlink'
  # NO ROW for the empty-probe branch: since ownership is proved by COUNTING the rows that came
  # back `pruned`, an unparseable probe yields zero and relinquishes anyway. That branch exists for
  # its message, not for the outcome, and a row that cannot fail is worse than no row.
  check_row 'ownership is proved against the fragment again' 'install.sh' 'end-to-end-against-the-real-installer-an,a-skip-must-never-discard-ownership-of-k' \
    '  probe="$(adb_claude_settings_merge "$live" "$frag" "$receipt" --remove 2>/dev/null)"; mrc=$?' \
    '  probe="$(adb_claude_settings_merge "$live" "$frag" "$receipt" 2>/dev/null)"; mrc=$?' \
    'must carry the previous receipt'"'"'s leaf rows forward'
  check_row 'the lock is never released' 'install.sh' 'the-lock-is-released-when-the-phase-ends' \
    '  adb_settings_lock_drop' \
    '  :' \
    'must release the settings lock explicitly when the Claude phase ends'
  check_row 'the merge decision is rendered without being read back' 'install.sh' 'the-merge-s-decision-is-read-back-and-ch' \
    '     || ! printf '"'"'%s'"'"' "$wrote_json" | jq -e '"'"'type == "array"'"'"' >/dev/null 2>&1 \' \
    '     || false \' \
    'must be VALIDATED as arrays'
  check_row 'a rowless opt-out record is discarded when the replacement fails' 'install.sh' 'an-accurate-ownership-record-is-never-de' \
    '      if [ -n "$optout_rows" ] || [ "$_keep_disp" = skipped-optout ] \' \
    '      if [ -n "$optout_rows" ] \' \
    'must keep an existing opt-out record even when it carries no rows'
  check_row 'a still-accurate record is invalidated when its replacement fails' 'install.sh' 'an-accurate-ownership-record-is-never-de' \
    '  if [ -n "$carried" ]; then' \
    '  if false; then' \
    'must KEEP a still-accurate record'
  check_row 'the opt-out sibling invalidates a still-accurate record' 'install.sh' 'an-accurate-ownership-record-is-never-de' \
    '      if [ -n "$optout_rows" ] || [ "$_keep_disp" = skipped-optout ] \' \
    '      if false \' \
    'sibling must do the same'
  check_row 'the retirement prunes before proving the receipt replaceable' 'install.sh' 'nothing-is-pruned-until-the-receipt-is-k' \
    '      if ! mv "$receipt" "$_bprobe" 2>/dev/null; then' \
    '      if false; then' \
    'must prove the receipt is replaceable BEFORE it rewrites'
  check_row 'a blocked refusal hands back the invalidator benign status' 'install.sh' 'a-record-that-was-not-written-is-not-a-s' \
    '    return 1   # blocked-not-recorded' \
    '    return 0' \
    'must return non-zero — the invalidator'"'"'s 0 means only that no stale claim survives'
  check_row 'a skip hands back the invalidator benign status' 'install.sh' 'a-record-that-was-not-written-is-not-a-s' \
    '  return 1   # skip-relinquished' \
    '  return 0' \
    'skip whose receipt was not published must do the same'
  check_row 'a kept-record skip reports success' 'install.sh' 'an-accurate-ownership-record-is-never-de' \
    '    return 1   # skip-not-recorded-kept' \
    '    return 0' \
    'kept-record branch must still FAIL the run'
  check_row 'an unknown verdict falls through to the write path' 'install.sh' 'the-merge-result-is-read-through-one-che' \
    '    write|refuse|remove) ;;' \
    '    write|refuse|remove|"") ;;' \
    'verdict must be one of the KNOWN values'
  check_row 'the no-jq path persists the none sentinel' 'install.sh' 'none-is-a-sentinel-and-is-never-persiste' \
    '      if [ -z "$njdisp" ] || [ "$njdisp" = none ]; then' \
    '      if false; then' \
    'must refuse specifically when it reads'
  check_row 'a refusal returns without naming what it kept' 'install.sh' 'a-refusal-names-what-it-is-about-to-stop' \
    '    if ! _adb_report_settings "$result" kept "kept (no longer shipped, and you edited it since we wrote it)"; then' \
    '    if false; then' \
    'must NAME the retired leaf it kept'
  check_row 'a refusal compares against the real path it never read' 'install.sh' 'a-refusal-over-a-synthetic-pre-image-wri' \
    '    if [ "$used_synth" -eq 1 ]; then' \
    '    if false; then' \
    'must compare against the synthetic {} it actually read'
  check_row 'the retirement-and-refusal pair publishes outside the deferral' 'install.sh' 'the-other-transactions-defer-too' \
    '    adb_settings_lock_defer_signals   # transaction: retirement prune + refusal receipt' \
    '    :' \
    'must defer signals BEFORE it publishes the pruned settings'
  check_row 'the hook wiring publishes outside the deferral' 'install.sh' 'the-other-transactions-defer-too' \
    '  adb_settings_lock_defer_signals   # transaction: hook entries + wiring receipt' \
    '  :' \
    'must defer signals BEFORE it publishes settings.json'
  check_row 'a broken provenance refresh reports the tolerated no-jq skip' 'install.sh' 'a-no-jq-provenance-refresh-that-could-no' \
    '        return 1   # provenance-broken' \
    '        :' \
    'must FAIL, not return the tolerated no-jq skip'
  check_row 'an unreadable live file is treated as a relinquishment' 'install.sh' 'the-opt-out-rechecks-what-it-carries' \
    '  if [ "$mrc" -ne 0 ]; then' \
    '  if false; then' \
    'must keep every carried row'
  check_row 'a receipt that could not be classified is read as unparseable settings' 'install.sh' 'round-41-identity-when-the-count-holds-a' \
    '  if [ "$mrc" -ne 0 ]; then' \
    '  if false; then' \
    'carrying against live settings that do not parse must refuse'
  check_row 'the wrapper discards a failed lock release' 'install.sh' 'the-wrapper-s-result-carries-a-failed-re' \
    '  adb_settings_lock_drop || icrc=1' \
    '  adb_settings_lock_drop' \
    'must fold a failed lock release into its own status'
  check_row 'the pruned count is normalised before it is checked' 'install.sh' 'an-operational-failure-is-never-a-semant' \
    '  if ! proved="$(printf '"'"'%s'"'"' "$probe" | jq -r '"'"'.pruned | length'"'"' 2>/dev/null)"; then' \
    '  proved="$(printf '"'"'%s'"'"' "$probe" | jq -r '"'"'.pruned | length'"'"' 2>/dev/null)"; if false; then' \
    'must be checked before it is normalised'
  check_row 'the bucket reporter masks a failed read' 'install.sh' 'an-operational-failure-is-never-a-semant' \
    '  if ! names="$(printf '"'"'%s'"'"' "$result" | jq -r --arg b "$bucket" '"'"'.[$b] | map(join(".")) | join(", ")'"'"' 2>/dev/null)"; then' \
    '  names="$(printf '"'"'%s'"'"' "$result" | jq -r --arg b "$bucket" '"'"'.[$b] | map(join(".")) | join(", ")'"'"' 2>/dev/null)"; if false; then' \
    'must distinguish an empty bucket from a failed read'
  check_row 'the row reader answers zero rows for a receipt it could not read' 'install.sh' 'an-unreadable-receipt-is-refused-by-the,a-receipt-that-could-not-be-classified-i' \
    '  [ "$grc" -le 1 ] || return 20' \
    '  :' \
    'must fail, not publish an ownership-free replacement'
  check_row 'the opt-out publishes over a receipt it could not read' 'install.sh' 'an-unreadable-receipt-is-refused-by-the,a-receipt-that-could-not-be-classified-i' \
    '    if [ "$ocrc" -ne 0 ]; then' \
    '    if false; then' \
    'must fail, not publish an ownership-free replacement'
  check_row 'a version skip publishes over a receipt it could not read' 'install.sh' 'an-unreadable-receipt-is-refused-by-the' \
    '  if [ "$crc" -ne 0 ]; then' \
    '  if false; then' \
    'version skip over an unreadable receipt must fail'
  check_row 'an unrecorded opt-out still reports a successful install' 'install.sh' 'an-opt-out-that-could-not-be-recorded-is' \
    '      _adb_invalidate_stale_receipt "$receipt" "--no-sandbox was honoured" || true' \
    '      return 0' \
    'must FAIL — an unrecorded opt-out is silently overridden'
  check_row 'a version skip discards the record status' 'install.sh' 'a-version-skip-returns-the-record-s-stat' \
    '    skiprc=0; _adb_record_skip skipped-below-floor "$version" "$floor" "$receipt" || skiprc=$?' \
    '    skiprc=0; _adb_record_skip skipped-below-floor "$version" "$floor" "$receipt"' \
    'must capture _adb_record_skip'"'"'s status'
  check_row 'a version skip captures the record status and never returns it' 'install.sh' 'a-version-skip-returns-the-record-s-stat' \
    '    return "$skiprc"   # version-skip-return' \
    '    return 0   # version-skip-return' \
    'must RETURN it'
  check_row 'the links are replaced before the settings lock is taken' 'install.sh' 'the-lock-precedes-the-relink-and-is-rele' \
    '    adb_info "  WARN   another install or uninstall is writing ~/.claude — nothing was changed."' \
    '    adb_info "  WARN   another install or uninstall is writing ~/.claude — nothing was changed."; adb_link_manifest "$BACKUP_DIR" <<< "$(adb_agent_manifest claude "$REPO" "$HOME")" >/dev/null 2>&1' \
    'must be taken BEFORE the links are replaced'
  check_row 'the carry diagnostics are captured into the row list instead of reaching the operator' 'install.sh' 'the-carry-diagnostics-reach-the-operator' \
    '    adb_info "  sandbox  ownership relinquished — $((recorded - proved)) of $recorded recorded key(s)" >&2' \
    '    adb_info "  sandbox  ownership relinquished — $((recorded - proved)) of $recorded recorded key(s)"' \
    'must be TOLD that ownership was relinquished'
  check_row 'a carry diagnostic the fixtures do not reach loses its redirect' 'install.sh' 'the-carry-diagnostics-reach-the-operator' \
    '    adb_info "  sandbox  the live settings could not be read, so ownership was neither proved nor" >&2' \
    '    adb_info "  sandbox  the live settings could not be read, so ownership was neither proved nor"' \
    'must redirect to stderr'
  check_row 'a skip whose record could not be published stays silent' 'install.sh' 'a-skip-whose-record-could-not-be-written' \
    '  _adb_invalidate_stale_receipt "$receipt" "the skip stands, but its REASON is not recorded"' \
    '  :' \
    'must say the reason did not reach disk'
  check_row 'the opt-out leaves its unpublished record unmentioned' 'install.sh' 'a-skip-whose-record-could-not-be-written' \
    '      _adb_invalidate_stale_receipt "$receipt" "--no-sandbox was honoured"' \
    '      :' \
    'opt-out path must say the same'
  check_row 'a version skip carries its rows unchecked' 'install.sh' 'the-opt-out-rechecks-what-it-carries' \
    '  carried="$(_adb_carry_rows "$receipt" "$HOME/.claude/settings.json" "$(adb_claude_settings_payload "$REPO")")"' \
    '  carried="$(_adb_owned_rows "$receipt")"' \
    'below-floor skip over a DIVERGED install must relinquish ownership'
  check_row 'the merge classification is collapsed again' 'install.sh' 'and-a-caller-that-ignores-the-status-is' \
    '    return 1   # merge-unreadable-receipt' \
    '    :' \
    'must report an unreadable receipt (20) and a damaged one (21) as themselves'
  check_row 'a refusal proceeds past a kept-list it could not read' 'install.sh' 'and-a-caller-that-ignores-the-status-is' \
    '      return 1   # refusal-kept-unreadable' \
    '      :' \
    'must stop with the existing record untouched'
  check_row 'the carried-row reader status is discarded again' 'install.sh' 'a-predicate-whose-own-output-is-the-answ' \
    '    return "$_rrrc"   # carry-rows-reader-status' \
    '    :' \
    'must check the reader before counting it'
  check_row 'the blocked comparison counts an execution error as a difference' 'install.sh' 'a-predicate-whose-own-output-is-the-answ,a-guard-that-kills-the-shell-and-a-reade' \
    '      return 1   # blocked-compare-unanswerable' \
    '      :' \
    "must tell an execution error from a difference"
  check_row 'the rollback restores its pre-image through the nonempty guard' 'install.sh' 'round-34-an-open-that-failed-a-publisher' \
    '    if { [ "$had_settings" -eq 1 ] && adb_publish_json "$pre" "$settings" --allow-empty; } \' \
    '    if { [ "$had_settings" -eq 1 ] && adb_publish_json "$pre" "$settings"; } \' \
    'must restore its pre-image with the empty-capable publish'
  check_row 'the bucket lists are read after the receipt is published' 'install.sh' 'round-36-the-completeness-question-every' \
    '    return 1   # buckets-unreadable' \
    '    :' \
    'must be read BEFORE the receipt is published'
  check_row 'an inaccessible settings.json is merged against {}' 'install.sh' 'round-38-a-document-the-run-cannot-see-i' \
    '      return 1 ;;   # settings-inaccessible-install' \
    '    :' \
    'must refuse an inaccessible settings.json'
  check_row 'ownership is relinquished on an inaccessible document' 'install.sh' 'round-38-a-document-the-run-cannot-see-i' \
    '      return 22 ;;   # carry-settings-inaccessible' \
    '      return 0 ;;' \
    'must not relinquish on an inaccessible document'
  check_row 'the install proceeds without a payload digest' 'install.sh' 'round-38-a-document-the-run-cannot-see-i' \
    '    return 1   # digest-unavailable-install' \
    '    :' \
    'must stop when the payload digest cannot be computed'
  check_row 'the refusal proceeds without a payload digest' 'install.sh' 'round-38-a-document-the-run-cannot-see-i' \
    '      return 1   # digest-unavailable-refusal' \
    '      :' \
    'must stop when the payload digest cannot be computed'
  check_row 'a settings link with an unreadable target is published anyway' 'install.sh' 'round-39-completeness-judged-against-the' \
    '      return 1   # link-target-unreadable' \
    '      :' \
    'must be refused before anything is published'
  check_row 'the carry path reads an unresolved receipt link as zero rows' 'install.sh' 'round-40-distinct-paths-a-row-count-that' \
    '    return 20   # owned-rows-unresolvable' \
    '    return 0' \
    'an unresolved receipt link must refuse (20) on the carry path'
  check_row 'the carry path refuses a directory instead of reaching the publish' 'install.sh' 'round-40-distinct-paths-a-row-count-that' \
    '  if [ -L "$1" ] && [ ! -e "$1" ]; then' \
    '  if [ -L "$1" ] || [ ! -f "$1" ]; then' \
    'a directory at the receipt path must stay ZERO ROWS'
  check_row 'an incomplete record is carried anyway' 'install.sh' 'round-41-identity-when-the-count-holds-a' \
    '    return "$_comp"   # carry-rows-incomplete' \
    '    :   # carry-rows-incomplete' \
    'must refuse a record that has lost a leaf row'
  check_row 'the no-jq refresh reads an unresolved receipt link as absent' 'install.sh' 'round-42-unresolved-receipt-links-counts' \
    '    if [ -L "$receipt" ] && [ ! -f "$receipt" ]; then' \
    '    if false; then' \
    'over a receipt link that does not resolve must fail'
  check_row 'the no-jq refresh re-renders a record short of its count' 'install.sh' 'round-42-unresolved-receipt-links-counts' \
    '        return 1   # provenance-count-disagrees' \
    '        :   # provenance-count-disagrees' \
    'must refuse a receipt short of its own count and leave it untouched'
  check_row 'the no-jq carry ignores its own count' 'install.sh' 'round-42-unresolved-receipt-links-counts' \
    '      return "$_ncc"   # carry-nojq-count' \
    '      :   # carry-nojq-count' \
    'without jq, carrying ownership must refuse a record short of its own count'
  check_row 'the no-jq carry ignores an unreadable disposition' 'install.sh' 'round-44-exact-pairs-on-the-legacy-branc' \
    '    [ "$_ndrc" -eq 0 ] || return "$_ndrc"   # carry-nojq-disposition' \
    '    :   # carry-nojq-disposition' \
    'whose disposition cannot be read must refuse and keep it unchanged'
  check_row 'the no-jq carry carries rows a record does not own' 'install.sh' 'round-44-exact-pairs-on-the-legacy-branc' \
    '      *) return 0 ;;   # carry-nojq-owns-nothing' \
    '      *) ;;   # carry-nojq-owns-nothing' \
    'an opt-out over a record that owns nothing must carry nothing'
  check_row 'the install reads its payload more than once' 'install.sh' 'round-44-exact-pairs-on-the-legacy-branc' \
    '  _adb_wire_settings_locked "$settings" "$receipt" "${snap:-$payload}" "$floor" || rc=$?   # payload-snapshot' \
    '  _adb_wire_settings_locked "$settings" "$receipt" "$payload" "$floor" || rc=$?   # payload-snapshot' \
    'an install must read its payload once'
  check_row 'the payload and the floor may come from different generations' 'install.sh' 'round-46-one-generation-per-run-a-dangli' \
    '  if [ -z "$_cfloor" ] || [ "$_cfloor" != "$floor" ]; then' \
    '  if false; then' \
    'must apply a payload only against the floor of its own generation'
  check_row 'a dangling settings link is read as a deletion again' 'install.sh' 'round-46-one-generation-per-run-a-dangli' \
    '    absent|empty)' \
    '    absent|empty|dangling)' \
    'must keep the ownership record'
  check_row 'the installer ignores a recorded opt-out it was asked to honour' 'install.sh' 'round-47-25-travels-out-of-the-currency' \
    '      0) [ "$_odisp" != skipped-optout ] || WIRE_SETTINGS=0 ;;   # optout-revalidated' \
    '      0) :   # optout-revalidated' \
    'must honour a recorded opt-out read under the lock'
  check_row 'the pinned allowlist omission moves inside the jq branch' 'scripts/lib/pinned-install.sh' 'the-pinned-model-says-what-it-omitted-on' \
    '    _pi_say "  allowlist  NOT written — the command allowlist is user-scope and belongs to the global install."' \
    '      _pi_say "  allowlist  NOT written — the command allowlist is user-scope and belongs to the global install."' \
    'must sit at the loop body level'
  check_row "uninstall's settings temp file is world-readable while it is written" 'uninstall.sh' 'the-settings-temp-file-is-never-world-re' \
    '  ( umask 077; : > "$tmp" ) || {' \
    '  ( : > "$tmp" ) || {' \
    "uninstall's settings temp file must be created restricted"
  check_row 'uninstall consumes a receipt belonging to another clone' 'uninstall.sh' 'a-present-source-row-decides-and-the-lin' \
    '  if [ -n "$recorded" ]; then' \
    '  if false; then' \
    'must be left alone even when the root-doc link says this one'
  check_row 'a legacy receipt with no source row skips the link fallback' 'uninstall.sh' 'an-uninstall-from-another-clone-must-not' \
    '  elif [ "$ours" != "1" ]; then' \
    '  elif false; then' \
    'must fall back to the link'
  check_row 'uninstall rewrites settings.json when nothing of ours was pruned' 'uninstall.sh' 'nothing-of-ours-in-the-file-means-the-fi' \
    '  if [ "$_nochange" -eq 0 ]; then' \
    '  if false; then' \
    'must leave settings.json alone'
  check_row 'a zero leaf count is taken as proof that nothing of ours is left' 'uninstall.sh' 'an-owned-container-is-still-something-of' \
    '  if [ "$_nochange" -eq 0 ]; then' \
    "  if [ \"\$(printf '%s' \"\$result\" | jq -r '.pruned | length')\" -eq 0 ]; then" \
    'empty container this install created must still be removed'
  check_row 'an execution error counts as a document difference' 'uninstall.sh' 'an-operational-failure-is-never-a-semant' \
    '  if [ "$_nochange" -gt 1 ]; then' \
    '  if false; then' \
    'must tell an execution error from an inequality'
  check_row 'the legacy filter status is discarded again' 'uninstall.sh' 'an-operational-failure-is-never-a-semant' \
    '      if [ "$_grc" -gt 1 ]; then' \
    '      if false; then' \
    'must be run and checked on its own'
  check_row 'an unreadable legacy receipt is unlinked anyway' 'uninstall.sh' 'an-unreadable-receipt-is-not-an-absent-o' \
    '    if [ -f "$_lr" ] && ! cat "$_lr" >/dev/null 2>&1; then' \
    '    if false; then' \
    'must unlink NOTHING'
  check_row 'a failed stamp warns and carries on' 'uninstall.sh' 'an-unstamped-legacy-install-is-not-unlin' \
    '        return 1   # stamp-failed' \
    '        return 0' \
    'must FAIL rather than unlink the proof it depends on'
  # DETERMINISTIC, and renamed to match what it injects. The replacement used to be a raw
  # `grep -q "^source<TAB>"`, which is the defect in spirit but depends on grep and on how the
  # harness splices a `\t` into the file: it fired its witness on macOS and went GREEN on the ubuntu
  # leg (run 34665741508), where an unrelated load-sensitive failure then made it look red by
  # accident. Taking the decision without asking the reader at all is the same defect with no
  # platform in it — broader, since the stamp is then skipped for every receipt, so the two
  # neighbouring stamp assertions fail with the witness. (PR review)
  check_row 'the source decision is taken without asking the reader' 'uninstall.sh' 'a-malformed-source-row-is-not-provenance' \
    '      adb_claude_settings_receipt_source "$_lr" >/dev/null 2>&1; _srcrc=$?' \
    '      _srcrc=0' \
    'must be stamped like one that has none'
  check_row 'the legacy provenance stamp is skipped' 'uninstall.sh' 'a-legacy-receipt-gains-durable-provenanc' \
    '    if [ "$_srcrc" -eq 1 ]; then' \
    '    if false; then' \
    'must be stamped with this clone as its source'
  check_row 'the hook removal republishes a document it did not change' 'uninstall.sh' 'nothing-of-ours-in-the-file-means-the-fi' \
    '        if [ "$_hkrc" -eq 0 ]; then' \
    '        if false; then' \
    'must leave settings.json alone'
  check_row 'uninstall discards a failed lock release' 'uninstall.sh' 'the-wrapper-s-result-carries-a-failed-re' \
    '  adb_settings_lock_drop || ucrc=1' \
    '  adb_settings_lock_drop' \
    'uninstall_claude must do the same'
  check_row 'the probe renames run outside the deferral' 'uninstall.sh' 'the-receipt-must-be-proved-removable-bef' \
    '  adb_settings_lock_defer_signals   # transaction: settings rewrite + receipt removal' \
    '  :' \
    'signals must already be deferred when the first one runs'
  check_row 'the link outranks a source row that names another clone' 'uninstall.sh' 'a-present-source-row-decides-and-the-lin' \
    '    if [ "$recorded" != "$REPO" ]; then' \
    '    if false; then' \
    'must be left alone even when the root-doc link says this one'
  check_row 'uninstall rewrites the settings before proving the receipt removable' 'uninstall.sh' 'the-receipt-must-be-proved-removable-bef' \
    '  if ! mv "$receipt" "$_rprobe" 2>/dev/null; then' \
    '  if false; then' \
    'must prove the receipt can be removed BEFORE it rewrites'
  check_row 'a no-op uninstall leaves its staged temp behind' 'uninstall.sh' 'a-no-op-uninstall-stages-nothing-it-leav' \
    '    rm -f "$tmp"   # no-op-stage' \
    '    :' \
    'must not leave its staged temp behind'
  check_row 'the uninstall pair publishes outside the deferral' 'uninstall.sh' 'the-other-transactions-defer-too' \
    '  adb_settings_lock_defer_signals   # transaction: settings rewrite + receipt removal' \
    '  :' \
    'must defer signals BEFORE it publishes the rewritten settings'
  check_row 'uninstall locks a home that has no Claude directory' 'uninstall.sh' 'an-uninstall-with-no-claude-state-is-don' \
    '  if [ ! -d "$HOME/.claude" ]; then' \
    '  if false; then' \
    'must succeed — there is nothing to remove'
  check_row 'uninstall never releases the settings lock' 'uninstall.sh' 'the-lock-is-released-when-the-phase-ends' \
    '  adb_settings_lock_drop' \
    '  :' \
    'must release the settings lock explicitly when the Claude phase ends, for the same reason'
  check_row 'uninstall drops the ownership record when the payload is missing' 'uninstall.sh' 'an-uninstall-must-never-trade-the-owners' \
    '  case "$(adb_settings_doc_state "$settings")" in' \
    '  case "$( [ -s "$payload" ] && adb_settings_doc_state "$settings" || printf absent)" in' \
    'must not delete the ownership receipt while leaving the sandbox keys installed'
  check_row 'the no-op branch deletes the receipt after an unreadable kept-list' 'uninstall.sh' 'and-a-caller-that-ignores-the-status-is' \
    '      return 1   # noop-kept-unreadable' \
    '      :' \
    'an unreadable kept-list must keep the receipt'
  check_row 'the published branch drops the receipt after an unreadable kept-list' 'uninstall.sh' 'and-a-caller-that-ignores-the-status-is' \
    '      return 1   # published-kept-unreadable' \
    '      :' \
    'must still keep the receipt'
  check_row 'a zero-byte receipt is stamped as a legacy record' 'uninstall.sh' 'a-guard-that-kills-the-shell-and-a-reade' \
    '    if [ -s "$_lr" ] && _lrbody="$(cat "$_lr" 2>/dev/null)"; then' \
    '    if [ -f "$_lr" ] && _lrbody="$(cat "$_lr" 2>/dev/null)"; then' \
    'must be treated as absent, not stamped'
  check_row 'the stamp proceeds over a receipt it could not search' 'uninstall.sh' 'a-guard-that-kills-the-shell-and-a-reade' \
    '      return 1   # stamp-source-unreadable' \
    '      :' \
    'must stop when the receipt could not be searched'
  check_row 'cleanup proceeds over a receipt it could not search' 'uninstall.sh' 'a-guard-that-kills-the-shell-and-a-reade' \
    '    return 1   # cleanup-source-unreadable' \
    '    :' \
    'must stop when the receipt could not be searched, rather than falling back'
  check_row 'the hook comparison counts an execution error as a difference' 'uninstall.sh' 'a-predicate-whose-own-output-is-the-answ,a-guard-that-kills-the-shell-and-a-reade' \
    '        elif [ "$_hkrc" -gt 1 ]; then' \
    '        elif false; then' \
    "must tell an execution error from a difference"
  check_row 'a resume is placed before the deferral it belongs to' 'uninstall.sh' 'the-receipt-must-be-proved-removable-bef' \
    '      return 1   # noop-kept-unreadable' \
    '      adb_settings_lock_resume_signals; return 1   # noop-kept-unreadable' \
    'must come after the deferral'
  check_row 'the uninstaller removes by an incomplete record' 'uninstall.sh' 'round-36-the-completeness-question-every' \
    '    return 1   # remove-rows-incomplete' \
    '    :' \
    'must ask it before removing'
  check_row 'a failed hook rewrite leaves the status clean' 'uninstall.sh' 'round-36-the-completeness-question-every' \
    '          rc=1   # hook-publish-failed' \
    '          :' \
    'must set the accumulated status'
  check_row 'a non-regular receipt path reads as an absent receipt' 'uninstall.sh' 'round-37-skips-own-rows-too-hup-is-termi' \
    '    return 1   # receipt-not-regular' \
    '    :' \
    'must fail the uninstall'
  check_row 'uninstall drops the receipt over an unseeable document' 'uninstall.sh' 'round-38-a-document-the-run-cannot-see-i' \
    '      return 1 ;;   # settings-inaccessible-remove' \
    '      return 0 ;;' \
    'must keep the receipt when the document cannot be inspected'
  check_row 'uninstall unlinks before refusing an unresolved receipt link' 'uninstall.sh' 'round-42-unresolved-receipt-links-counts' \
    '      return 1   # stamp-receipt-unresolved' \
    '      :   # stamp-receipt-unresolved' \
    'must refuse a receipt link that does not resolve BEFORE unlinking'
  check_row 'uninstall removes by a receipt with a malformed count' 'uninstall.sh' 'round-42-unresolved-receipt-links-counts' \
    '    return 1   # remove-rows-damaged' \
    '    :   # remove-rows-damaged' \
    'whose leaf count is malformed, and keep it'
  check_row 'uninstall reads an unusable ~/.claude as absent' 'uninstall.sh' 'round-43-rows-counted-both-ways-exact-pa' \
    '    return 1   # claude-root-unusable' \
    '    return 0   # claude-root-unusable' \
    'an occupied ~/.claude that is not an enterable directory must fail'
  check_row 'removal proceeds on a receipt it could not check' 'uninstall.sh' 'round-46-one-generation-per-run-a-dangli' \
    '    return 1   # remove-rows-uncheckable' \
    '    :   # remove-rows-uncheckable' \
    'and uninstall must refuse it and keep the record'
  check_row 'removal reads a dangling link as a deleted document again' 'uninstall.sh' 'round-47-25-travels-out-of-the-currency' \
    '    absent|empty)' \
    '    absent|empty|dangling)' \
    'must keep the receipt when settings.json is a link that does not resolve'
  check_row 'a blocked sandbox install is reported as a repair' 'bin/baseline' 'a-refused-sandbox-install-is-not-a-repai' \
    '    if adb_settings_refused_now "$(adb_settings_heal_touched "$SETTINGS_PENDING" "$SETTINGS_SIG_BEFORE")"; then' \
    '    if false; then' \
    'same-HEAD repair path must ask'
  check_row 'an installed surface stays current after a CLI downgrade' 'bin/baseline' 'baseline-update-must-notice-a-pending-su' \
    '      if [ "$disp" = installed ]; then' \
    '      if false; then' \
    'downgraded BELOW the floor must be pending once'
  check_row 'the downgrade waits behind the LINKS_OK gate' 'bin/baseline' 'a-downgrade-outranks-a-link-repair' \
    '    adb_settings_downgraded_now "$(adb_settings_heal_touched "$SETTINGS_PENDING" "$SETTINGS_SIG_BEFORE")" "$SETTINGS_ROWS_BEFORE" && {' \
    '    false && {' \
    'must run BEFORE the LINKS_OK gate'
  check_row 'the post-pull path never asks about a downgrade' 'bin/baseline' 'the-post-pull-path-asks-both-questions' \
    '      if adb_settings_downgraded_now "$(adb_settings_heal_touched "$BEHIND_SETTINGS_PENDING" "$BEHIND_SIG_BEFORE")" "$BEHIND_ROWS_BEFORE"; then' \
    '      if false; then' \
    'post-pull path must ask whether the protections were downgraded'
  check_row 'the downgrade predicate requires the row count unchanged again' 'bin/baseline' 'a-downgrade-is-not-a-reconciliation-eith' \
    '  [ "${1:-0}" -eq 1 ] || return 1   # downgrade-count-free' \
    '  [ "${1:-0}" -eq 1 ] || return 1; [ "$(adb_settings_row_count)" -eq "$2" ] || return 1   # downgrade-count-free' \
    'must NOT require the row count unchanged'
  check_row 'the downgrade claims ownership is unchanged after relinquishing it' 'bin/baseline' 'the-downgrade-message-does-not-contradic' \
    '  if [ "${2:-0}" -gt 0 ] && [ "$_nowrows" -lt "$2" ]; then' \
    '  if false; then' \
    'Stale ownership was ALSO relinquished'
  check_row 'a downgrade is reported as a relinquishment' 'bin/baseline' 'a-downgrade-is-not-a-reconciliation-eith' \
    '    skipped-below-floor|skipped-unprobeable) ;;' \
    '    no-such-disposition) ;;' \
    'must decide on the DISPOSITION left behind by the heal'
  check_row 'a receipt naming another clone is treated as current' 'bin/baseline' 'baseline-update-must-notice-a-pending-su,a-receipt-naming-another-clone-is-never' \
    '  [ -n "$rsource" ] && [ "$rsource" != "$src" ] && return 0' \
    '  :' \
    'must be PENDING'
  check_row 'a reconciliation is reported as a repair' 'bin/baseline' 'a-reconciliation-is-not-a-repair' \
    '        skipped-optout|skipped-below-floor|skipped-unprobeable)' \
    '        no-such-disposition)' \
    'must not report a repair'
  check_row 'only an installed receipt is asked the live question' 'bin/baseline' 'and-every-disposition-that-carries-rows' \
    '    installed|skipped-optout|skipped-below-floor|skipped-unprobeable)' \
    '    installed)' \
    'must be pending even though the CLI is STILL below the floor'
  check_row 'the post-pull path never asks whether the policy was refused' 'bin/baseline' 'a-refused-sandbox-install-is-not-a-repai' \
    '      if adb_settings_refused_now "$(adb_settings_heal_touched "$BEHIND_SETTINGS_PENDING" "$BEHIND_SIG_BEFORE")"; then' \
    '      if false; then' \
    'post-pull path must ask before it reports the update complete'
  check_row 'currency stops asking the live file once the digest matches' 'bin/baseline' 'baseline-update-must-notice-a-pending-su' \
    '        1) return 0 ;;' \
    '        99) return 0 ;;' \
    'must be pending once, so the installer can observe the divergence'
  check_row 'the updater overrules an explicit --no-sandbox opt-out' 'bin/baseline' 'baseline-update-must-notice-a-pending-su' \
    'none|skipped-below-floor|skipped-unprobeable) ;;' \
    'none|skipped-below-floor|skipped-unprobeable|skipped-optout) ;;' \
    'must NEVER be pending'
  check_row 'the updater stops noticing a below-floor skip once the CLI is upgraded' 'bin/baseline' 'baseline-update-must-notice-a-pending-su' \
    'none|skipped-below-floor|skipped-unprobeable) ;;' \
    'none) ;;' \
    'must become PENDING once the CLI clears the floor'
  check_row 'the updater treats a still-below-floor CLI as pending' 'bin/baseline' 'a-receipt-naming-another-clone-is-never' \
    'adb_version_ge "$version" "$(adb_claude_settings_floor)"' \
    'true' \
    'must stay put while the CLI is STILL below the floor'
  check_row 'an installed receipt is trusted without comparing payloads' 'bin/baseline' 'baseline-update-must-notice-a-pending-su,a-receipt-naming-another-clone-is-never' \
    '      [ "$have" = "$want" ] || return 0' \
    '      :' \
    'must be PENDING'
  check_row 'currency is decided by the owned leaf PATHS again' 'bin/baseline' 'baseline-update-must-notice-a-pending-su,a-receipt-naming-another-clone-is-never' \
    '      have="$(adb_claude_settings_payload_digest "$receipt")" || return 0   # unknown -> pending once' \
    '      have="$(adb_claude_settings_receipt_leaves "$receipt" | cut -f1 | LC_ALL=C sort)"; want="$(adb_claude_settings_leaves "$payload" | LC_ALL=C sort)"; [ "$have" = "$want" ] && return 1; return 0' \
    'must be PENDING'
  check_row 'an uninterpretable receipt collapses into not-pending' 'bin/baseline' 'a-predicate-whose-own-output-is-the-answ' \
    '    20|21) return "$_disprc" ;;   # pending-unanswerable' \
    '    20|21) return 1 ;;' \
    'must travel out of adb_settings_pending'
  check_row 'an unanswerable intactness check falls through to the digest' 'bin/baseline' 'a-predicate-whose-own-output-is-the-answ' \
    '        2) return 22 ;;   # settings-unanswerable' \
    '        2) : ;;' \
    'must not fall through to be decided on the payload digest'
  check_row 'a pending call site reads an uninterpretable record as healthy' 'bin/baseline' 'a-predicate-whose-own-output-is-the-answ' \
    '      2[0-9]) adb_settings_unreadable_record "$SPRC"; exit 1 ;;   # pending-unanswerable-current' \
    '      2[0-9]) : ;;' \
    'must fail loud on 20/21'
  check_row 'a failed source search reads as no source at all' 'bin/baseline' 'a-guard-that-kills-the-shell-and-a-reade' \
    '  [ "$_rsrc" -eq 20 ] && return 20   # source-unanswerable' \
    '  :' \
    "must not read a failed source search as 'no source'"
  check_row 'a settings-file error is reported as a receipt error' 'bin/baseline' 'round-34-an-open-that-failed-a-publisher' \
    '        2) return 22 ;;   # settings-unanswerable' \
    '        2) return 20 ;;' \
    'must not be reported as a receipt error'
  check_row 'the incomplete-receipt code is downgraded to not-pending' 'bin/baseline' 'a-receipt-naming-another-clone-is-never' \
    '        23) return 23 ;;  # receipt-incomplete' \
    '        23) return 1 ;;' \
    'must answer 23 (report and preserve)'
  check_row 'an unread receipt is reported as not downgraded' 'bin/baseline' 'round-38-a-document-the-run-cannot-see-i' \
    '    20|21) adb_settings_unreadable_record "$_ddrc"; exit 1 ;;   # downgrade-read-failed' \
    '    20|21) return 1 ;;' \
    'must end the update loud'
  check_row 'an unread receipt is reported as not refused' 'bin/baseline' 'round-38-a-document-the-run-cannot-see-i' \
    '    20|21) adb_settings_unreadable_record "$_rdrc"; exit 1 ;;   # refusal-read-failed' \
    '    20|21) return 1 ;;' \
    'must end the update loud'
  check_row 'an unhashable payload reads as not pending' 'bin/baseline' 'round-39-completeness-judged-against-the' \
    '      want="$(adb_sha256 "$payload")" || return 24   # payload-unhashable' \
    '      want="$(adb_sha256 "$payload")" || return 1' \
    'must be 24 with its own remedy'
  check_row 'the behind branch reads an uninterpretable record as healthy' 'bin/baseline' 'a-predicate-whose-own-output-is-the-answ' \
    '      2[0-9]) adb_settings_unreadable_record "$BSPRC"; exit 1 ;;   # pending-unanswerable-behind' \
    '      2[0-9]) : ;;' \
    'must fail loud on 20/21'
  check_row 'the row count fabricates a number from a failed read' 'bin/baseline' 'round-41-identity-when-the-count-holds-a' \
    '  [ "$grc" -le 1 ] || return 20   # row-count-read-failed' \
    '  :' \
    'a grep that fails on a readable receipt'
  check_row 'the row count reads an unresolvable receipt link as zero' 'bin/baseline' 'round-40-distinct-paths-a-row-count-that' \
    '    *) return 20 ;;   # row-count-unresolvable' \
    '    *) printf '"'"'0'"'"'; return 0 ;;' \
    'an unresolvable receipt link must make the row count refuse'
  check_row 'the post-heal row count loses its refusal' 'bin/baseline' 'round-40-distinct-paths-a-row-count-that' \
    '  _nowrows="$(adb_settings_row_count)" || { adb_settings_unreadable_record 20; exit 1; }   # row-count-after-failed' \
    '  _nowrows="$(adb_settings_row_count)"' \
    'every caller of the row count must fail loud'
  check_row 'the current-branch pre-heal row count loses its refusal' 'bin/baseline' 'round-40-distinct-paths-a-row-count-that' \
    '    SETTINGS_ROWS_BEFORE="$(adb_settings_row_count)" || { adb_settings_unreadable_record 20; exit 1; }   # row-count-before-current' \
    '    SETTINGS_ROWS_BEFORE="$(adb_settings_row_count)"' \
    'every caller of the row count must fail loud'
  check_row 'the behind-branch pre-heal row count loses its refusal' 'bin/baseline' 'round-40-distinct-paths-a-row-count-that' \
    '    BEHIND_ROWS_BEFORE="$(adb_settings_row_count)" || { adb_settings_unreadable_record 20; exit 1; }   # row-count-before-behind' \
    '    BEHIND_ROWS_BEFORE="$(adb_settings_row_count)"' \
    'every caller of the row count must fail loud'
  check_row 'the currency check gives up for want of jq before the jq-free questions' 'bin/baseline' 'round-45-legacy-duplicate-paths-whatever' \
    '  adb_agent_ours claude "$src" || return 1' \
    '  command -v jq >/dev/null 2>&1 || return 1; adb_agent_ours claude "$src" || return 1' \
    'without jq, the currency check must still refuse a receipt whose disposition cannot be read'
  check_row 'the post-heal classification trusts the pre-heal snapshot' 'bin/baseline' 'round-46-one-generation-per-run-a-dangli' \
    '  [ "$(adb_settings_receipt_sig)" = "${2:-none}" ] && { printf '"'"'0'"'"'; return 0; }' \
    '  [ "${2:-none}" = "${2:-none}" ] && { printf '"'"'0'"'"'; return 0; }' \
    'must be classified whatever the pre-heal snapshot said'
  check_row 'a receipt-check failure is swallowed by the currency check' 'bin/baseline' 'round-47-25-travels-out-of-the-currency' \
    '        25) return 25 ;;  # receipt-check-failed: the check of the RECORD could not be performed' \
    '        25) : ;;  # receipt-check-failed' \
    'must travel out of the currency check (25)'
  check_row 'the updater decides the opt-out before the child holds the lock' 'bin/baseline' 'round-47-25-travels-out-of-the-currency' \
    '    args+=(--optout-if-recorded)   # optout-revalidated-by-child' \
    '    :   # optout-revalidated-by-child' \
    'must pass --optout-if-recorded so the installer decides under the lock'
  check_row 'a zero-count receipt keeps the rows it cannot own' 'scripts/lib/common.sh' 'round-49-zero-owns-nothing-and-the-firs' \
    '        [ "$_nrow" -eq 0 ] || return 23   # zero-count-has-rows' \
    '        :   # zero-count-has-rows' \
    'must answer 23 — accepted, uninstall deletes the live value that row names'
  check_row 'an installed zero is accepted whatever the payload ships' 'scripts/lib/common.sh' 'round-49-zero-owns-nothing-and-the-firs' \
    '          [ -z "$(printf '"'"'%s'"'"' "$_zship" | tr -d '"'"'[:space:]'"'"')" ] || return 23   # installed-zero-ships-leaves' \
    '          :   # installed-zero-ships-leaves' \
    'whose own payload DOES ship leaves must answer 23'
  check_row 'a zero-count record is damaged whatever the payload' 'scripts/lib/common.sh' 'round-49-zero-owns-nothing-and-the-firs' \
    '        return 0   # zero-count-complete' \
    '        return 23   # zero-count-complete' \
    'must pass against a payload that ships no leaves'
  check_row 'an unreadable leaf count escapes as payload uncertainty' 'scripts/lib/common.sh' 'round-49-zero-owns-nothing-and-the-firs' \
    '    20) return 25 ;;   # leaf-count-unreadable' \
    '    20) return 20 ;;   # leaf-count-unreadable' \
    'must answer 25'
  check_row 'the CLI search runs past an unprobeable candidate' 'scripts/lib/common.sh' 'round-49-zero-owns-nothing-and-the-firs' \
    '    return 1   # first-candidate-decides' \
    '    :   # first-candidate-decides' \
    'must end the search'
  check_row 'the skip arm names a relinquishment it did not check' 'bin/baseline' 'round-49-zero-owns-nothing-and-the-firs' \
    '          SETTINGS_ROWS_AFTER="$(adb_settings_row_count)" || { adb_settings_unreadable_record 20; exit 1; }   # row-count-after-heal' \
    '          SETTINGS_ROWS_AFTER=0   # row-count-after-heal' \
    'must compare ownership rows before claiming a relinquishment'
  check_row 'an unclassifiable opt-out receipt is applied over in silence' 'install.sh' 'round-50-an-unreadable-opt-out-refuses' \
    '      *) adb_info "  WARN   the recorded settings disposition could not be read — sandbox settings NOT written."' \
    '      *) :' \
    'must SAY it stopped --optout-if-recorded'
  check_row 'an unclassifiable opt-out receipt is read as no opt-out' 'install.sh' 'round-50-an-unreadable-opt-out-refuses' \
    '         return 1 ;;   # optout-unreadable' \
    '         : ;;   # optout-unreadable' \
    'must stop --optout-if-recorded, not fall through'
  check_row 'a dangling link reaches the install merge' 'install.sh' 'round-50-an-unreadable-opt-out-refuses' \
    '    inaccessible|dangling)' \
    '    inaccessible)' \
    'must refuse the install rather than merge against'
  check_row 'the recorded-path read reports payload uncertainty' 'scripts/lib/common.sh' 'round-50-an-unreadable-opt-out-refuses' \
    '          _crec="$(printf '"'"'%s'"'"' "$owned" | jq -c '"'"'[.[].p] | unique | sort'"'"' 2>/dev/null)" || return 25   # recorded-paths-unreadable' \
    '          _crec="$(printf '"'"'%s'"'"' "$owned" | jq -c '"'"'[.[].p] | unique | sort'"'"' 2>/dev/null)" || return 2' \
    'must answer 25, which uninstall refuses on'
  check_row 'the identity comparison swallows its own failure' 'scripts/lib/common.sh' 'round-50-an-unreadable-opt-out-refuses' \
    '          [ "$_cdrc" -eq 0 ] || return 25   # identity-diff-unreadable' \
    '          :   # identity-diff-unreadable' \
    "the identity comparison's own failure must answer 25"
  check_row 'a damaged count is removed past when the diagnostic read fails' 'uninstall.sh' 'round-51-a-second-read-that-fails-refu' \
    '  if [ "$_crc" -eq 21 ]; then' \
    '  if [ "$_crc" -eq 21 ] && adb_claude_settings_disposition "$receipt" >/dev/null 2>&1; then' \
    'removal must say it kept the record rather than reporting a clean removal'
  check_row 'an unclassifiable opt-out record is invalidated anyway' 'install.sh' 'round-51-a-second-read-that-fails-refu' \
    '         || { [ -z "$_keep_disp" ] && [ "$(adb_settings_doc_state "$receipt")" = present ]; }; then' \
    '         || false; then' \
    'a present receipt whose disposition read failed must be KEPT'
  check_row 'the counted digest re-read falls back to empty' 'scripts/lib/common.sh' 'round-51-a-second-read-that-fails-refu' \
    '          [ "$_crdrc" -eq 0 ] || return 25   # counted-digest-reread-failed' \
    '          :   # counted-digest-reread-failed' \
    "digest re-read must refuse on failure"
  check_row 'the zero-branch digest re-read falls back to empty' 'scripts/lib/common.sh' 'round-51-a-second-read-that-fails-refu' \
    '          [ "$_zrdrc" -eq 0 ] || return 25   # zero-digest-reread-failed' \
    '          :   # zero-digest-reread-failed' \
    "zero branch's digest re-read must refuse on failure too"
  check_row 'an incomplete record is blamed on settings.json' 'install.sh' 'round-52-the-record-is-named-a-recreat' \
    '  elif [ "$_mrc" -eq 23 ] || [ "$_mrc" -eq 25 ]; then' \
    '  elif false; then' \
    'must be named as the thing to repair'
  check_row 'a skip that dropped ownership still promises re-application' 'install.sh' 'round-52-the-record-is-named-a-recreat' \
    '    _ADB_SKIP_DROPPED=1   # skip-dropped-ownership' \
    '    :   # skip-dropped-ownership' \
    'must say an upgrade will NOT re-apply the keys'
  check_row 'the unprobeable skip promises re-application after dropping ownership' 'install.sh' 'round-52-the-record-is-named-a-recreat' \
    '      adb_info "           refuse them: remove them by hand, then put \`claude\` on PATH and re-run."   # unprobeable-dropped' \
    '      :   # unprobeable-dropped' \
    'must say a re-run will refuse the keys'
  # #462, D129: an operator's own excludedCommands can SATISFY the shipped one. Each rule of it, broken.
  check_row 'a satisfied excludedCommands blocks the install again' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '      | ( [ $leaves[] | select( member($ownedp; .) | not ) | select( member($satisfied; .) | not ) ]   # blocked-excludes-satisfied' \
    '      | ( [ $leaves[] | select( member($ownedp; .) | not ) ]   # blocked-excludes-satisfied' \
    'holding every shipped entry must not refuse the install'
  check_row 'satisfaction is tested with jq contains, which matches strings by substring' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '  and all($ship[]; . as $e | $have | any(. == $e));   # satisfies-elementwise' \
    '  and ($have | contains($ship));   # satisfies-elementwise' \
    'does not hold every shipped entry and must still refuse the lot'
  check_row 'our own untouched excludedCommands is handed to the operator' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '                      | ($rec == null) or (($settings | getpath($p)) != $rec.v) ) ] ) as $satisfied   # satisfied-moves-only-on-change' \
    '                      | true ) ] ) as $satisfied   # satisfied-moves-only-on-change' \
    'must stay OURS, not satisfied'
  check_row 'the write path overwrites a satisfied value' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '          | reduce ($leaves[] | select( member($satisfied; .) | not )) as $p   # write-skips-satisfied' \
    '          | reduce ($leaves[]) as $p   # write-skips-satisfied' \
    'must be left exactly as the operator has it'
  check_row 'an extended excludedCommands of ours reads as a takeover' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '      | ( [ $owned[] | select( member($leaves; .p) ) | select( member($satisfied; .p) | not ) ]   # diverged-excludes-satisfied' \
    '      | ( [ $owned[] | select( member($leaves; .p) ) ]   # diverged-excludes-satisfied' \
    'must not be read as a takeover'
  check_row 'currency stops asking whether a satisfied key still satisfies' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '    | all( . as $s | ( try satisfies_value($doc | getpath($s.p); $s.v) catch false ) )   # satisfied-hold' \
    '    | all( . as $s | true )   # satisfied-hold' \
    'has lost a shipped entry must read as DIVERGED'
  check_row 'a satisfied row for an unsatisfiable key is accepted' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '      | if member($sat; $pj) then $pj' \
    '      | if true then $pj' \
    'cannot be satisfied must be refused as DAMAGED'
  check_row 'a non-string element beside the shipped entries satisfies' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '  and all($have[]; type == "string")   # satisfies-strings' \
    '  and true   # satisfies-strings' \
    'does not hold every shipped entry and must still refuse the lot'
  check_row 'a satisfied row with a field after its path is accepted' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '      | if ($rest | index("\t")) == null then $rest' \
    '      | if true then ($rest | split("\t") | first)' \
    'carrying a field after its path must be DAMAGED'
  check_row 'a satisfied path recorded twice is folded into one' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '      | if length == (unique | length) then . else error("receipt: a satisfied path is recorded twice") end   # satisfied-no-duplicate' \
    '      | unique   # satisfied-no-duplicate' \
    'recorded twice must be DAMAGED'
  check_row 'the carry relinquishes an extended satisfiable leaf' 'install.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '    _xfer="$(_adb_carry_handover "$probe" "$_rrows" "$live" "$frag")" || _xrc=$?' \
    '    _xfer=""; _xrc=1' \
    'must HAND OVER an excludedCommands the operator extended'
  check_row 'the carry hands over when another leaf diverged too' 'install.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '         and ($unproved | all(. as $p' \
    '         and ($unproved | any(. as $p' \
    'beside a real edit is a takeover and must still relinquish'
  check_row 'an unperformed satisfied-row read answers 20, which uninstall proceeds past' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '  case "$_src" in 0) ;; 21) return 21 ;; *) return 25 ;; esac   # satisfied-complete' \
    '  case "$_src" in 0) ;; *) return "$_src" ;; esac   # satisfied-complete' \
    'could not be performed must answer 25'
  check_row 'the row writer emits a satisfied list its reader rejects' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '      | if (length == (unique | length)) and all(.[]; member($s; .) and (member($w; .) | not)) then .[]   # leaf-rows-satisfied-contract' \
    '      | if true then .[]   # leaf-rows-satisfied-contract' \
    'must refuse a satisfied path the reader would reject'
  check_row 'an unchecked hand-over relinquishes instead of keeping the record' 'install.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '        return 25 ;;   # handover-unchecked' \
    '        return 0 ;;   # handover-unchecked' \
    'a hand-over that could not be checked must KEEP'
  check_row 'a satisfied-only record reads as lost rows after a payload change' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '            if [ "$sat" != "[]" ]; then return 0; fi   # zero-satisfied-outlives-payload' \
    '            :   # zero-satisfied-outlives-payload' \
    'must stay COMPLETE when the payload changes'
  check_row 'the row writer emits a written path twice' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '      and (.[0] | length) == (.[0] | unique | length)' \
    '      and true' \
    'must refuse a written path listed twice'
  check_row 'an explicitly empty created list defaults to []' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '  local payload="$1" written="$2" createdj="${3-[]}" satisfiedj="${4-[]}" p' \
    '  local payload="$1" written="$2" createdj="${3:-[]}" satisfiedj="${4:-[]}" p' \
    'only an omitted one defaults to []'
  check_row 'an unverified satisfied carry is silent' 'install.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '      adb_info "  sandbox  your sandbox.excludedCommands is carried UNVERIFIED — the policy fragment could not be" >&2' \
    '      :' \
    'must be SAID to be unverified'
  check_row 'the updater reads a hand-over as a relinquishment' 'bin/baseline' 'an-operator-s-own-excludedcommands-can-s' \
    "  n=\"\$(grep -c -E \"^(leaf|satisfied)\$(printf '\\t')\" \"\$r\" 2>/dev/null)\"; grc=\$?" \
    "  n=\"\$(grep -c -E \"^(leaf)\$(printf '\\t')\" \"\$r\" 2>/dev/null)\"; grc=\$?" \
    'still accounts for five keys'
  check_row 'a key recorded both owned and satisfied is accepted' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '  [ "$_both" = "0" ] || return 21   # satisfied-and-owned' \
    '  :   # satisfied-and-owned' \
    'both owned and satisfied must be refused as DAMAGED'
  check_row 'completeness stops counting a satisfied row as accounting for its key' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    "'(\$s - \$r - \$sat) | length' 2>/dev/null)\"; _cdrc=\$?" \
    "'(\$s - \$r) | length' 2>/dev/null)\"; _cdrc=\$?" \
    'must be COMPLETE'
  check_row 'a satisfied path is not JSON and is skipped' 'scripts/lib/common.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '      | (try fromjson catch error("receipt: satisfied path is not JSON")) as $pj' \
    '      | (try fromjson catch empty) as $pj' \
    'whose path is not JSON must be DAMAGED'
  check_row 'the carry re-records a satisfied row that has lapsed' 'install.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '  _adb_claude_settings_satisfied_hold "$receipt" "$live" "$frag" || _sh=$?' \
    '  :' \
    'must not be CARRIED by the opt-out'
  check_row 'the refusal stops naming the entries to add' 'install.sh' 'an-operator-s-own-excludedcommands-can-s' \
    '      [ -n "$_sat_hint" ] && adb_info' \
    '      false && adb_info' \
    'must name the entries to add'
  check_row 'the opt-out stops carrying the satisfied row' 'install.sh' 'end-to-end-against-the-real-installer-an' \
    '"^(leaf|container|satisfied)$(printf' \
    '"^(leaf|container)$(printf' \
    'must carry the satisfied row too'
  check_row 'the installer drops the satisfied list from the receipt' 'install.sh' 'end-to-end-against-the-real-installer-an' \
    '         adb_claude_settings_leaf_rows "$payload" "$wrote_json" "$created_json" "$satisfied_json"; } \' \
    '         adb_claude_settings_leaf_rows "$payload" "$wrote_json" "$created_json"; } \' \
    'must record the satisfied key as such'
  check_row 'the installer leaves a satisfied key in silence' 'install.sh' 'end-to-end-against-the-real-installer-an' \
    '  [ -n "$_b_sat" ]    && [ "$_b_sat" != null ]    && adb_info' \
    '  false && adb_info' \
    'must NAME the key it left as the operator'
  # THE WITHDRAWAL (D163).
  check_row 'the fragment ships a key again' 'agents/claude/settings.fragment.json' 'the-payload-itself' \
    '{}' '{"sandbox":{"enabled":true}}' \
    'must be exactly one empty object'
  check_row 'a blank or doubled payload authorizes a withdrawal' 'scripts/lib/common.sh' 'the-payload-itself' \
    '  [ "$body" = 7b7d ]   # ships-nothing-exact' \
    '  case "$body" in 7b7d*|"") ;; *) return 1 ;; esac   # ships-nothing-exact' \
    'must NOT read as shipping nothing'
  check_row 'a fresh install records an empty policy' 'install.sh' 'the-withdrawal' \
    '      empty|absent) return 0 ;;   # nothing-shipped-nothing-recorded' \
    '      empty) return 0 ;;   # nothing-shipped-nothing-recorded' \
    'has nothing to say about sandbox settings'
  check_row 'a recorded --no-sandbox stops the withdrawal' 'install.sh' 'the-withdrawal' \
    '  if [ "$withdraw" -eq 0 ] && [ "$WIRE_SETTINGS" -eq 0 ]; then' \
    '  if [ "$WIRE_SETTINGS" -eq 0 ]; then' \
    '--no-sandbox must not stop the withdrawal'
  check_row 'the version probe decides a withdrawal' 'install.sh' 'the-withdrawal' \
    '  if [ "$withdraw" -eq 1 ]; then :   # withdraw-past-probe' \
    '  if false; then :   # withdraw-past-probe' \
    'the settings after the withdrawal must be'
  check_row 'a withdrawal rewrites a document it did not change' 'install.sh' 'the-withdrawal' \
    '  cmprc=$?' '  cmprc=1' \
    'leave a symlinked settings.json a symlink'
  check_row 'a withdrawal leaves no note' 'install.sh' 'the-withdrawal' \
    '  if [ "${OPTOUT_IF_RECORDED:-0}" -eq 1 ] && { [ "$changed" -eq 1 ] || [ -n "$kept" ]; }; then   # withdraw-note' \
    '  if false; then   # withdraw-note' \
    'must leave the note the next update reports'
  check_row 'a withdrawal run by hand leaves a note' 'install.sh' 'the-withdrawal' \
    '  if [ "${OPTOUT_IF_RECORDED:-0}" -eq 1 ] && { [ "$changed" -eq 1 ] || [ -n "$kept" ]; }; then   # withdraw-note' \
    '  if [ "$changed" -eq 1 ] || [ -n "$kept" ]; then   # withdraw-note' \
    'a withdrawal run by hand must leave no note'
  check_row 'a failed publication still drops the record' 'install.sh' 'the-withdrawal' \
    '      return 1   # withdraw-not-published' \
    '      :   # withdraw-not-published' \
    'must fail and keep the record'
  check_row 'a withdrawal is pending forever with no record' 'bin/baseline' 'the-withdrawal' \
    '      absent|empty) return 1 ;;   # withdrawn-is-current' \
    '      empty) return 1 ;;   # withdrawn-is-current' \
    'a second update must read current'
  check_row 'a recorded row is never pending for withdrawal' 'bin/baseline' 'the-withdrawal' \
    '    return 0   # withdraw-pending' \
    '    :   # withdraw-pending' \
    'the withdrawal must be pending'
  check_row 'a legacy record is recounted while a withdrawal waits for jq' 'install.sh' 'the-withdrawal' \
    '|| return 3   # withdraw-legacy-waits' '|| :   # withdraw-legacy-waits' \
    'must be left as it is, or the next run reads it as damaged'
  check_row 'a short record reads as current without jq' 'bin/baseline' 'the-withdrawal' \
    '    [ "$_wcnt" -eq 0 ] || return "$_wcnt"   # withdraw-count-disagrees' '    :   # withdraw-count-disagrees' \
    'must answer 23 without jq too'
  check_row 'the marker is opened by a redirect' 'install.sh' 'the-withdrawal' \
    '    { adb_mark_present "$note" && adb_claude_settings_withdrawn_marker "$note"; } \' \
    '    ( set -C; : > "$note" ) 2>/dev/null \' \
    'must not block the withdrawal'
  check_row 'a leafless damaged payload reaches the merge' 'install.sh' 'the-withdrawal' \
    '    return 1   # leafless-payload' '    :   # leafless-payload' \
    'must remove nothing'
  check_row 'an unparseable settings file is scheduled for withdrawal' 'bin/baseline' 'the-withdrawal' \
    '>/dev/null 2>&1 || return 22 ;;   # withdraw-settings-unparseable' '>/dev/null 2>&1 || : ;;   # withdraw-settings-unparseable' \
    'a settings.json that does not parse must answer 22'
  check_row 'a damaged record is scheduled for withdrawal' 'bin/baseline' 'the-withdrawal' \
    '    case "$_wrc" in 2[0-9]) return "$_wrc" ;; esac   # withdraw-record-unanswerable' \
    '    :   # withdraw-record-unanswerable' \
    'an installed record with no digest must answer 21'
  check_row 'an unresolvable settings file is scheduled for withdrawal' 'bin/baseline' 'the-withdrawal' \
    '      dangling|inaccessible) return 22 ;;   # withdraw-settings-unanswerable' \
    '      __never__) return 22 ;;   # withdraw-settings-unanswerable' \
    'that does not resolve must answer 22'
  check_mutation_rows "check-settings-fragment" "$work/mut" "scripts/check-settings-fragment.sh" prepare_root runner 6
fi

check_summary "settings-fragment"
