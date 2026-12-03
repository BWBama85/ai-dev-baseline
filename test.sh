#!/usr/bin/env bash
# The whole test suite: install, update and review, driven end to end in a throwaway HOME with
# stub reviewer CLIs. Needs git and jq. Takes seconds. Exit 0 when every line says ok.

set -u

SRC=$(cd "$(dirname "$0")" && pwd -P) || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/baseline-test.XXXXXX") || exit 1
[ -n "$T" ] && [ -d "$T" ] || exit 1
T=$(cd "$T" && pwd -P) || exit 1
trap 'rm -rf "$T"' EXIT
cd "$T" || exit 1

export HOME="$T/home dir" TMPDIR="$T/tmp"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
export GIT_CONFIG_NOSYSTEM=1
# A caller's GIT_DIR or GIT_INDEX_FILE would aim the fixture commands at the caller's repository.
# shellcheck disable=SC2046
unset $(git rev-parse --local-env-vars)
unset BASELINE_REVIEW_TIMEOUT
mkdir -p "$HOME" "$TMPDIR"

FAIL=0
t() { # t <name> <command...>: ok when the command succeeds
  local name=$1; shift
  if "$@" >/dev/null 2>&1; then printf 'ok    %s\n' "$name"; else printf 'FAIL  %s\n' "$name"; FAIL=1; fi
}
not() { ! "$@"; }
has() { grep -qF -- "$2" "$1"; }          # has <file> <text>
rc_is() { local want=$1; shift; "$@" >/dev/null 2>&1; [ $? -eq "$want" ]; }

# --- a release history to install from --------------------------------------------------------

WORK="$T/work"; ORIGIN="$T/origin.git"; CLONE="$T/clone"
mkdir -p "$WORK"
cp -R "$SRC/bin" "$SRC/hooks" "$SRC/prompts" "$SRC/rules" "$SRC/skills" \
      "$SRC/install.sh" "$SRC/uninstall.sh" "$SRC/VERSION" "$WORK/"
git -C "$WORK" init -q -b main
git -C "$WORK" add -A
git -C "$WORK" commit -q -m "release one"
git -C "$WORK" tag v4.0.0
git init -q --bare -b main "$ORIGIN"
git -C "$WORK" remote add origin "$ORIGIN"
git -C "$WORK" push -q origin main --tags
git clone -q "$ORIGIN" "$CLONE"
CLONE=$(cd "$CLONE" && pwd -P)
BASELINE="$HOME/.claude/baseline/bin/baseline"

# --- install over a v3 footprint --------------------------------------------------------------

mkdir -p "$HOME/.claude/skills/mine" "$HOME/.claude/scripts" "$HOME/.claude/rules" \
         "$HOME/.claude/ai-dev-baseline" "$HOME/.codex/skills" "$T/elsewhere"
echo mine > "$HOME/.claude/skills/mine/SKILL.md"
echo mine > "$HOME/.claude/rules/context7.md"
ln -s "$CLONE/agents/claude/CLAUDE.md"                 "$HOME/.claude/CLAUDE.md"
ln -s "$CLONE/agents/claude/scripts/precommit-gate.sh" "$HOME/.claude/scripts/precommit-gate.sh"
ln -s "$CLONE/scripts/lib"                             "$HOME/.claude/scripts/lib"
ln -s "$CLONE/agents/claude/reference"                 "$HOME/.claude/ai-dev-baseline/reference"
ln -s "$CLONE/agents/claude/skills/adopt"              "$HOME/.claude/skills/adopt"
ln -s "$CLONE/agents/claude/skills/implement-issue"    "$HOME/.claude/skills/implement-issue"
ln -s "$CLONE/agents/codex/AGENTS.md"                  "$HOME/.codex/AGENTS.md"
ln -s "$CLONE/agents/codex/skills/debug"               "$HOME/.codex/skills/debug"
ln -s "$T/elsewhere"                                   "$HOME/.claude/skills/foreign"
cat > "$HOME/.claude/settings.json" <<EOF
{
  "model": "opus",
  "permissions": {"allow": ["Bash(git status)"]},
  "hooks": {
    "Stop": [
      {"hooks": [
        {"type": "command", "command": "$HOME/.claude/scripts/precommit-gate.sh", "timeout": 240},
        {"type": "command", "command": "$HOME/.claude/scripts/implement-issue-gate.sh"},
        {"type": "command", "command": "$HOME/.claude/scripts/state-claim-gate.sh"}]},
      {"hooks": [{"type": "command", "command": "echo mine"},
                 {"type": "command", "command": "echo $HOME/.claude/scripts/precommit-gate.sh"}]}
    ],
    "SessionStart": [
      {"matcher": "startup", "hooks": [{"type": "command", "command": "$HOME/.claude/scripts/session-currency.sh"}]},
      {"matcher": "compact|resume", "hooks": [{"type": "command", "command": "$HOME/.claude/scripts/session-context.sh"}]}
    ]
  }
}
EOF
S="$HOME/.claude/settings.json"
HOOK="$HOME/.claude/baseline/hooks/session-start.sh"
# shellcheck disable=SC2016
HOOK_CMD='"$HOME/.claude/baseline/hooks/session-start.sh"'

t "install accepts v3's options and exits 0" "$CLONE/install.sh" --agent claude --agent codex --optout-if-recorded
t "links the clone"            test "$HOME/.claude/baseline" -ef "$CLONE"
t "links the rules"            test "$HOME/.claude/rules/baseline.md" -ef "$CLONE/rules/baseline.md"
t "links each skill"           test "$HOME/.claude/skills/implement" -ef "$CLONE/skills/implement"
t "replaces a v3 skill link of the same name" test "$HOME/.claude/skills/adopt" -ef "$CLONE/skills/adopt"
t "removes the v3 root doc link"      not test -L "$HOME/.claude/CLAUDE.md"
t "removes the v3 skill link"         not test -L "$HOME/.claude/skills/implement-issue"
t "removes the v3 scripts directory"  not test -e "$HOME/.claude/scripts"
t "removes v3 links under ~/.codex"   not test -L "$HOME/.codex/skills/debug"
t "keeps the owner's skill"           has "$HOME/.claude/skills/mine/SKILL.md" mine
t "keeps the owner's rule"            has "$HOME/.claude/rules/context7.md" mine
t "keeps a link that points elsewhere" test -L "$HOME/.claude/skills/foreign"
t "wires exactly one update hook" test "$(jq --arg c "$HOOK_CMD" '[.hooks.SessionStart[].hooks[] | select(.command == $c)] | length' "$S")" = 1
t "the hook command runs from a home with a space in it" sh -c "$HOOK_CMD"
t "removes every v3 hook"       not grep -q 'implement-issue-gate\|state-claim-gate\|session-currency\|session-context' "$S"
t "the v3 Stop gate among them" test "$(grep -c 'precommit-gate' "$S")" = 1
t "keeps an owner's hook that only mentions a v3 path" test "$(jq -r '.hooks.Stop[0].hooks[1].command' "$S")" = "echo $HOME/.claude/scripts/precommit-gate.sh"
t "keeps the owner's hook"      test "$(jq -r '.hooks.Stop[0].hooks[0].command' "$S")" = "echo mine"
t "keeps the other settings"    test "$(jq -c '[.model, .permissions.allow[0]]' "$S")" = '["opus","Bash(git status)"]'
t "leaves a backup of the settings" has "$S.baseline-backup" session-currency.sh
cp "$S" "$T/settings.after-first"
t "a second install exits 0"    "$CLONE/install.sh"
t "a second install changes nothing" cmp -s "$S" "$T/settings.after-first"
t "--check passes"              "$CLONE/install.sh" --check
t "doctor passes"               "$BASELINE" doctor
t "an unknown option is refused" rc_is 2 "$CLONE/install.sh" --unistall

# --- a path the install wants but does not own ------------------------------------------------

rm "$HOME/.claude/skills/implement"
mkdir "$HOME/.claude/skills/implement"
echo theirs > "$HOME/.claude/skills/implement/SKILL.md"
t "install reports a path it does not own" rc_is 1 "$CLONE/install.sh"
t "and leaves that path alone"   has "$HOME/.claude/skills/implement/SKILL.md" theirs
t "--check then fails"           rc_is 1 "$CLONE/install.sh" --check
rm -r "$HOME/.claude/skills/implement"
t "install recovers once it is moved" "$CLONE/install.sh"

"$CLONE/uninstall.sh" > /dev/null
mkdir -p "$HOME/.claude/baseline/hooks"
t "install fails when ~/.claude/baseline is someone else's" rc_is 1 "$CLONE/install.sh"
t "and then wires no hook into it" not grep -q session-start.sh "$S"
rm -r "$HOME/.claude/baseline"
t "install recovers once that is moved" "$CLONE/install.sh"

git clone -q "$ORIGIN" "$T/second"
t "uninstalling from another clone exits 0" "$T/second/uninstall.sh"
t "and leaves this clone's install whole" "$CLONE/install.sh" --check

# --- update -----------------------------------------------------------------------------------

release() { # release <tag>: publish one more commit on origin and tag it
  mkdir -p "$WORK/skills/$1"
  printf -- '---\nname: %s\n---\n' "$1" > "$WORK/skills/$1/SKILL.md"
  git -C "$WORK" add -A
  git -C "$WORK" commit -q -m "release $1"
  git -C "$WORK" tag "$1"
  git -C "$WORK" push -q origin main --tags
}
at() { [ "$(git -C "$CLONE" rev-parse HEAD)" = "$(git -C "$CLONE" rev-parse "$1^{commit}")" ]; }

t "update with nothing new says current" sh -c '"$1" update | grep -q "current"' _ "$BASELINE"
release v4.0.1
"$BASELINE" update > "$T/update.out" 2>&1
t "update moves to the new tag"        at v4.0.1
t "update says so"                     has "$T/update.out" "updated to v4.0.1"
t "update links a skill the release added" test "$HOME/.claude/skills/v4.0.1" -ef "$CLONE/skills/v4.0.1"
mkdir "$HOME/.claude/skills/v4.0.2"
release v4.0.2
t "update fails when the new release cannot be installed (exit 4)" rc_is 4 "$BASELINE" update
rmdir "$HOME/.claude/skills/v4.0.2"
t "the next update finishes that install" "$BASELINE" update
t "and links what was missing"         test "$HOME/.claude/skills/v4.0.2" -ef "$CLONE/skills/v4.0.2"
release v4.0.3
echo dirty >> "$CLONE/VERSION"
t "update skips a dirty clone (exit 3)" rc_is 3 "$BASELINE" update
t "and does not move it"               at v4.0.2
git -C "$CLONE" checkout -q -- VERSION
git -C "$CLONE" switch -q -c feature
t "update skips a clone on a branch (exit 3)" rc_is 3 "$BASELINE" update
t "and does not move it"               at v4.0.2
git -C "$CLONE" checkout -q --detach v4.0.2
rm -f "$CLONE/.git/baseline-checked"   # the hook already ran once above, which started its interval
"$HOOK" > "$T/hook.out" 2>&1
t "the hook updates the install"       at v4.0.3
t "the hook reports it as JSON"        test "$(jq -r .systemMessage "$T/hook.out")" = "baseline: updated to v4.0.3"
release v4.0.4
"$HOOK" > "$T/hook.out" 2>&1
t "the hook checks at most once per interval" at v4.0.3
t "and is silent then"                 not test -s "$T/hook.out"
git -C "$CLONE" commit -q --allow-empty -m "a local commit"
t "update skips a clone that diverged from the newest tag (exit 3)" rc_is 3 "$BASELINE" update
git -C "$CLONE" checkout -q --detach v4.0.4
git -C "$CLONE" commit -q --allow-empty -m "ahead of the tag"
t "a clone ahead of the newest tag is current" sh -c '"$1" update | grep -q "current"' _ "$BASELINE"

# --- review -----------------------------------------------------------------------------------

STUB="$T/stub"; BIN="$T/bin"; PROJ="$T/proj"
mkdir -p "$STUB" "$BIN" "$T/bin-codex"
export STUB
cat > "$BIN/codex" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" > "$STUB/codex.args"
out=""
while [ $# -gt 0 ]; do [ "$1" = "--output-last-message" ] && out=$2; shift; done
cat > "$STUB/codex.prompt"
[ ! -f "$STUB/codex.sleep" ] || exec sleep "$(cat "$STUB/codex.sleep")"
[ ! -f "$STUB/codex.deaf" ] || { trap "" TERM; sleep "$(cat "$STUB/codex.deaf")"; }
[ ! -f "$STUB/codex.edit" ] || echo edited >> "$(cat "$STUB/codex.edit")"
[ ! -f "$STUB/codex.reply" ] || cat "$STUB/codex.reply" > "$out"
exit "$(cat "$STUB/codex.rc" 2>/dev/null || echo 0)"
EOF
cat > "$BIN/agy" <<'EOF'
#!/bin/bash
while [ $# -gt 1 ]; do
  [ "$1" != "-p" ] || { printf '%s' "$2" > "$STUB/agy.prompt"; break; }
  printf '%s\n' "$1" >> "$STUB/agy.args"
  shift
done
cat "$STUB/agy.reply" 2>/dev/null
exit "$(cat "$STUB/agy.rc" 2>/dev/null || echo 0)"
EOF
chmod +x "$BIN/codex" "$BIN/agy"
cp "$BIN/codex" "$T/bin-codex/codex"
# The system tools without any real reviewer CLI, so "not installed" cannot find one and no test
# can start a live review.
SYS="$T/sys"
mkdir "$SYS"
for d in /bin /usr/bin "$(dirname "$(command -v git)")" "$(dirname "$(command -v jq)")"; do
  ln -s "$d"/* "$SYS/" 2>/dev/null
done
rm -f "$SYS/codex" "$SYS/agy" "$SYS/gemini"

mkdir -p "$PROJ"
git -C "$PROJ" init -q -b main
echo one > "$PROJ/app.txt"
git -C "$PROJ" add -A
git -C "$PROJ" commit -q -m first
git -C "$PROJ" switch -q -c work
echo two >> "$PROJ/app.txt"
git -C "$PROJ" commit -q -am second
echo three >> "$PROJ/app.txt"
echo brand-new-file > "$PROJ/new.txt"
echo accented-name > "$PROJ/café.txt"
git -C "$PROJ" add new.txt café.txt
echo not-added-secret > "$PROJ/stray.env"
echo "make it count to three" > "$T/task"
echo "finding 1 was answered" > "$T/notes"

stubs() { rm -f "$STUB"/*; echo "VERDICT: PASS" > "$STUB/codex.reply"; echo "VERDICT: PASS" > "$STUB/agy.reply"; }
review() { ( cd "$PROJ" && PATH="${REVIEW_PATH:-$BIN:$SYS}" "$BASELINE" review "$@" ) > "$T/review.out" 2>&1; }

stubs
t "both reviewers pass: exit 0"        review --task "$T/task" --notes "$T/notes"
t "the result line says PASS"          has "$T/review.out" "== result: PASS"
t "codex runs read-only"               has "$STUB/codex.args" "--sandbox read-only"
t "gemini runs read-only"              test "$(head -n 2 "$STUB/agy.args" | tr '\n' ' ')" = "--mode plan "
t "the prompt carries the task"        has "$STUB/codex.prompt" "make it count to three"
t "the prompt carries the notes"       has "$STUB/agy.prompt" "finding 1 was answered"
t "the prompt carries committed work"  has "$STUB/codex.prompt" "+two"
t "the prompt carries uncommitted work" has "$STUB/codex.prompt" "+three"
t "the prompt carries newly added files" has "$STUB/agy.prompt" "+brand-new-file"
t "and one with a non-ASCII name"      has "$STUB/agy.prompt" "+accented-name"
t "an untracked file is never sent"    not has "$STUB/codex.prompt" "not-added-secret"
t "and is listed as not reviewed"      has "$T/review.out" "stray.env"

stubs; printf '1. `app.txt:2` - counts wrong\n\nVERDICT: FINDINGS\n' > "$STUB/codex.reply"
t "one reviewer has findings: exit 1"  rc_is 1 review
t "the findings are printed"           has "$T/review.out" "counts wrong"

stubs; echo "looks fine to me" > "$STUB/agy.reply"
t "a reply with no verdict: exit 2"    rc_is 2 review
t "and is called incomplete"           has "$T/review.out" "INCOMPLETE (not a pass)"

stubs; echo "I cannot give VERDICT: PASS because the patch is cut off" > "$STUB/codex.reply"
t "a verdict quoted inside a sentence is not a verdict: exit 2" rc_is 2 review
t "and the reply is shown"             has "$T/review.out" "the patch is cut off"

stubs; printf 'Nothing to change.\n\n**VERDICT: PASS**\n\n' > "$STUB/codex.reply"
t "a verdict line in bold still counts" review

stubs; echo 7 > "$STUB/codex.rc"
t "a reviewer CLI that fails: exit 2"  rc_is 2 review
t "and the exit code is named"         has "$T/review.out" "codex: ERROR its CLI exited 7"

stubs; echo 7 > "$STUB/agy.rc"; printf '1. bad\nVERDICT: FINDINGS\n' > "$STUB/codex.reply"
t "findings outrank an incomplete reviewer: exit 1" rc_is 1 review

stubs
REVIEW_PATH="$T/bin-codex:$SYS" t "a reviewer that is not installed: exit 2" rc_is 2 review
t "and the missing CLI is named"       has "$T/review.out" "gemini: ERROR the agy CLI is not on PATH"

stubs
t "one named reviewer runs alone"      review codex
t "and the other is not started"       not test -e "$STUB/agy.prompt"

stubs; echo 5 > "$STUB/codex.sleep"
BASELINE_REVIEW_TIMEOUT=1 t "a reviewer that hangs: exit 2" rc_is 2 review
t "and the timeout is named"           has "$T/review.out" "codex: ERROR timed out after 1s"

stubs; echo 30 > "$STUB/codex.deaf"
BASELINE_REVIEW_TIMEOUT=1 t "a reviewer that ignores TERM is killed: exit 2" rc_is 2 review
t "and that is a timeout too"          has "$T/review.out" "codex: ERROR timed out after 1s"

stubs; echo "$PROJ/new.txt" > "$STUB/codex.edit"
t "a reviewer that edits a newly added file: exit 2" rc_is 2 review
t "and the change is reported"         has "$T/review.out" "working tree changed"

stubs; echo "$PROJ/app.txt" > "$STUB/codex.edit"
t "a reviewer that edits a tracked file: exit 2" rc_is 2 review

stubs; head -c 150000 /dev/zero | tr '\0' 'x' > "$PROJ/big.txt"
git -C "$PROJ" add big.txt
t "a change too large for one argument is still reviewed" review
t "codex still gets the whole patch"   has "$STUB/codex.prompt" "+brand-new-file"
t "gemini is pointed at the prompt file" has "$STUB/agy.prompt" "/prompt.md"
t "and is not handed the patch as an argument" not has "$STUB/agy.prompt" "+brand-new-file"
t "and is given the directory that holds it" has "$STUB/agy.args" "--add-dir"
git -C "$PROJ" rm -q -f big.txt

stubs
git -C "$PROJ" reset -q --hard
git -C "$PROJ" switch -q main
t "nothing to review: exit 2"          rc_is 2 review
t "and no reviewer is started"         not test -e "$STUB/codex.prompt"

mkdir -p "$T/fresh"
git -C "$T/fresh" init -q -b main
echo hello > "$T/fresh/first.txt"
PROJ="$T/fresh"
stubs
t "only untracked files: nothing to review (exit 2)" rc_is 2 review
git -C "$T/fresh" add -A
t "a repository with no commits is reviewed whole" review
t "its files are in the prompt"        has "$STUB/codex.prompt" "+hello"

git -C "$T/fresh" commit -q -m first
git -C "$T/fresh" branch -q -m trunk
echo more >> "$T/fresh/first.txt"
t "no main or master to compare with: exit 2" rc_is 2 review
t "and --base is asked for"            has "$T/review.out" "Pass --base"
t "--base HEAD then reviews the uncommitted work" review --base HEAD

PROJ="$T/elsewhere"
t "outside a repository: exit 2"       rc_is 2 review
t "an unknown reviewer is refused"     rc_is 2 "$BASELINE" review claude

# --- uninstall --------------------------------------------------------------------------------

t "uninstall exits 0"                  "$CLONE/uninstall.sh"
t "uninstall removes the links"        not test -e "$HOME/.claude/baseline"
t "uninstall removes the skills"       not test -e "$HOME/.claude/skills/adopt"
t "uninstall removes the hook"         not grep -q session-start.sh "$S"
t "uninstall keeps the owner's hook"   test "$(jq -r '.hooks.Stop[0].hooks[0].command' "$S")" = "echo mine"
t "uninstall keeps the owner's skill"  has "$HOME/.claude/skills/mine/SKILL.md" mine
t "--check fails after uninstall"      rc_is 1 "$CLONE/install.sh" --check

# --- ~/.claude that is itself a symlink -------------------------------------------------------

mv "$HOME/.claude" "$T/dotfiles-claude"
ln -s "$T/dotfiles-claude" "$HOME/.claude"
t "install works through a symlinked ~/.claude" "$CLONE/install.sh"
t "and uninstall finds its links there" sh -c '"$1/uninstall.sh" && ! test -e "$2/.claude/skills/adopt"' _ "$CLONE" "$HOME"

if [ "$FAIL" -eq 0 ]; then echo "all passed"; else echo "FAILED"; fi
exit "$FAIL"
