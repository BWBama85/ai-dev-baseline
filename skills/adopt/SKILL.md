---
name: adopt
description: Set a project up for the baseline workflow, or refresh its setup. New or existing project, any stack. Adds one marked block to AGENTS.md and one import line to CLAUDE.md, and marks generated files in .gitattributes.
argument-hint: [path]
---

# /adopt

Adoption is one block in the project's `AGENTS.md`. Claude, Codex and Gemini all read that file,
so the check and the lessons are shared by every agent. The rules, the skills and
the reviewers themselves are installed once per machine and update themselves, so a project
carries nothing else but the `linguist-generated` marks that keep its generated files out of a
review's patch, and what its CI workflows need to meet the CI standards (step 3). Each of those
standards that it misses and that adoption does not fix becomes an issue in its tracker (step 5).
Do this without asking; it lands as a pull request like any change.

## 1. Look (read-only)

- What the project is: language and tooling, or the system it manages.
- How a change is verified today: test and lint commands, build scripts, CI, or by hand.
- Whether it is a git repository with a remote. If it is not a repository, run `git init`. If it
  has no commit yet, whoever initialised it, give its default branch an empty first commit that
  leaves anything already staged exactly as it is:
  `git update-ref HEAD "$(git commit-tree "$(git mktree < /dev/null)" -m Start)"`.
  Then work on a branch from there, so that a review has a base to compare against.
- Whether the working tree holds staged or uncommitted work. If it does, that work is not yours:
  leave the tree exactly as it is and do the whole adoption in a separate git worktree, so that
  none of it is committed or sent to a reviewer.
- Whether a baseline block already exists (in `AGENTS.md`, or `CLAUDE.md` from an older setup).
  If it does, this is a refresh: change only what is out of date, and keep its lessons.
- Tracked files that a tool writes and nobody edits by hand: snapshots, compiled or minified
  output, generated code, vendored copies. A header saying the file is generated, and what the
  build or a script writes, are the usual signs. Binary files need nothing, and neither do
  lockfiles with these names, which a review leaves out already: `package-lock.json`,
  `pnpm-lock.yaml`, `yarn.lock`, `composer.lock`, `Cargo.lock`, `Gemfile.lock`, `poetry.lock`,
  `uv.lock`, `go.sum`. Any other lockfile is a generated file like the rest.
- Leftovers from baseline v3: `agents.toml`, `.ai-dev-baseline/`,
  `.claude/scripts/precommit-gate.sh`, `.claude/scripts/implement-issue-gate.sh`,
  `.claude/state/`, and hooks in `.claude/settings.json` that call baseline scripts, those two
  gates among them. `baseline ready` refuses to start work while the checkout tracks
  `agents.toml`, `.ai-dev-baseline/` or either gate script.

## 2. Choose the check

The check is the one command that says "this change did not break the project", cheap enough to
run once per task. Take it from what the project already has (`npm test`, `cargo test`,
`composer test`, `make check`, `ansible-playbook --check site.yml`, and so on). A v3 `agents.toml`
names it under `[gates]`.

If the project has no automated check, write `Check: none` followed by how a change is verified by
hand. Do not invent a test suite as part of adoption. Say in your report that it has none.

A project can also have a `Check changed` line, after the `Check` line:
`- Check changed: <command>`. It is optional, and is written only where the project already has a
command that runs the tests of what changed since a commit, given that commit as its last
argument. A fix made during a review then runs it, rather than tests Claude picks
(`/peer-review` step 3). Keep the line as it is on a refresh, and do not write such a command as
part of adoption.

## 3. Write the block

```markdown
<!-- baseline:start -->
## Baseline

- Check: `<command>`
- Versions: latest stable
- Merge: auto
- PR review: codex
- Release: none
- Setup: 5

### Lessons

<!-- One line per lesson, twenty at most, changed one line at a time and never merged; at twenty the least specific goes. A new line says when it applies and ends with where it came from, in brackets. "Review:" lines are for the reviewers. -->
<!-- baseline:end -->
```

- A block can hold a `Goal` line, written `- Goal: <text>` as the first line of the block, before
  `Check`. Its text says what the project is for, who it is for, and how it earns or saves money
  where it does. It is a sentence or two, and never a description of the code. The line is
  optional. `/adopt` writes it only where the request that started it says what the project is
  for, in the owner's words, and otherwise leaves it out. On a refresh, keep the line exactly as
  it is.
- A block from an earlier release may hold a `Reviewers:` line. Nothing reads it any more.
  Remove the line on a refresh.
- Who reviews is no part of the block. It is a setting the owner makes for the project on their
  machine (`git config baseline.reviewers`), and Codex without one. Adoption leaves it alone.
- `Versions` is `latest stable` unless the project has to hold back: write `LTS`, or name the pin
  and why, when its own files or the request say so.
- `Merge: auto` lets `/implement` merge once the reviewers and CI have passed. Write `manual` if
  the project's own instructions reserve merging for a person.
- `PR review` names the reviewer that reviews each pull request on the host; `/implement` waits
  for it before a merge. The one there is today is Codex on GitHub. For a project on GitHub,
  write `codex` when its recent pull requests show Codex reviewing them
  (`chatgpt-codex-connector` among the logins from
  `gh pr list --state all --limit 10 --json comments --jq '[.[].comments[].author.login] | unique'`)
  and `none` when that command ran and shows no such login. If the command fails there, that is
  fixed first (`gh auth status`): a lookup that failed says nothing about who reviews. Write
  `none` for a project with no remote or on another host.
- `Release` says how the project ships a version, which `/release` follows. Write `see <file>`
  when the project has its own release procedure (a release skill under `.claude/skills/`, a
  documented release script): name that file and leave it exactly as it is. Write `tag` when
  it has version tags (`git tag --list 'v[0-9]*' '[0-9]*.[0-9]*'`) and no procedure of its own. Write `none`
  when a merge is how it ships.
- `Setup` records which setup `/adopt` last wrote: write the number the template above shows,
  on an adoption and on every refresh. A release that changes what `/adopt` puts in a project
  raises that number, and `baseline ready` and `/next` then tell every project with a lower one,
  or none, to run `/adopt` again. A refresh of a project that is current in everything else
  changes only this line.
- The `Issues` line says whether the project's issues have been planned, and step 6 sets it.
  A project with no tracker (no remote, or a host without issues) has none to plan: write
  `- Issues: none` after the `Release` line here, in place of any other value, and leave step 6
  out. With a tracker, leave the line as it is here, or absent on a first adoption.
- Append the block to `AGENTS.md`, creating the file if needed. On a refresh, edit the existing
  block in place and never add a second one. A block that sits in `CLAUDE.md` moves to
  `AGENTS.md` with its lessons.
- `CLAUDE.md` must import it. Add the line `@AGENTS.md` to an existing `CLAUDE.md` that lacks it,
  or create `CLAUDE.md` holding only that line. Where `CLAUDE.md` and `AGENTS.md` are already one
  file (one is a link to the other), leave that as it is: they share their instructions already.
  Touch nothing else in either file.
- Mark the generated files step 1 found in `.gitattributes` with `linguist-generated`, creating
  the file if needed: one pattern for a directory or an extension that holds only generated files,
  one line per file otherwise. Keep what the file already says; a file the project marks
  `linguist-generated=false` stays as it is. A review then names those files with their line
  counts instead of sending their text, and a reviewer can still read them.

### CI

The rules hold a project's check and its CI to one set of standards ("CI" in
`rules/baseline.md`). This part makes the changes that a workflow's file alone shows to be safe,
and step 5 holds the project to every standard. Do not add CI to a project that has none.

Where the CI is GitHub Actions, look at each workflow under `.github/workflows/` that runs on
`pull_request`. `/adopt` changes one only where the file has this shape, leaving out what this
page adds (the `concurrency`, the name of the checkout step and the job `tested` below, and the
`needs` and condition that `tested` gives other jobs):

- Its triggers are `pull_request` with no settings, and `push` with `branches: [<the default
  branch>]` alone, or no `push` at all.
- Every job checks the change (tests, lint, a build): none deploys, publishes or otherwise acts
  on a push, and none has `needs`, an `if`, an `environment` or a `concurrency`, or is called
  `tested`. (A job that
  needs another is skipped when any job above it is, so it could not run on a pull request
  once the first job needs `tested`.)
- Nothing in it refers to the event or the ref that started it, or to what a pull request from a
  fork is not given: no `github.` in an expression but `github.token`, `github.repository` and
  `github.workspace`, no `secrets.` or `vars.`, no step with an `if`, and no `GITHUB_` variable
  in a step but `GITHUB_TOKEN`, `GITHUB_OUTPUT`, `GITHUB_ENV`, `GITHUB_PATH`,
  `GITHUB_STEP_SUMMARY` and `GITHUB_WORKSPACE`.

As far as its file shows, such a workflow does the same on a push to the default branch as on a
pull request, and a pull request's passed run covers all of it. Make these changes to it, on an
adoption and on every refresh, in the adoption's pull request. On a refresh, what an earlier
`/adopt` added is brought in line with this page.

- Every job has a time limit. `tested` below has its own. Give every other job that has none a
  `timeout-minutes` of twice the longest of its recent runs that passed, and never less than 10,
  or 60 where the host shows no such run. A limit a job already has stays. A job that calls
  another workflow (`uses:`) cannot hold one: where a job of the workflow it calls has none, that
  is a gap for step 5.
- Its top-level `concurrency` is exactly this, in place of any it had. A newer push to a pull
  request stops the run on its older head, and a run of any other event, a push to the default
  branch among them, has a group of its own, so nothing stops it. For a pull request,
  `github.workflow_ref` names the workflow's file and the pull request
  (`<repository>/.github/workflows/ci.yml@refs/pull/42/merge`), so two workflows never share a
  group, whatever their names.

  ```yaml
  concurrency:
    group: ${{ github.event_name == 'pull_request' && github.workflow_ref || github.run_id }}
    cancel-in-progress: ${{ github.event_name == 'pull_request' }}
  ```

- The first step in it that uses `actions/checkout` with no `ref` and no `repository` is named
  `Check out ${{ github.sha }}`, in place of any name it had. GitHub's record of a pull request's
  run holds the head and not the merge commit the run tested, so this name says it, for `tested`
  below to read. In a workflow without such a step, `tested` finds nothing and every push runs in
  full: say so in the report.
- It runs on a push to the default branch too: add that trigger where it lacks one, so that a
  tree no pull request's run covered is tested where it lands. Add the job `tested` below,
  exactly as written, and give every other job `needs: tested` and the condition
  `if: ${{ !cancelled() && needs.tested.outputs.skip != 'true' }}`.
- One exception to "exactly as written": GitHub reports a skipped job that has a `strategy`, or
  that calls another workflow (`uses:`), under the job's own name, and not under the names its
  parts have when they run (`test (22)`, `test / unit`). Where the default branch requires a check
  by such a name, a lower layer of a stack would wait for it for good. So where the workflow has
  such a job, look at what is required: `gh api "repos/{owner}/{repo}/rules/branches/<default>"`, and
  `gh api "repos/{owner}/{repo}/branches/<default>" --jq .protection.required_status_checks.contexts`.
  Where one of these names is required, or either call fails, leave the step `place` out of `tested`,
  and nothing else: every layer of a stack then runs in full, which is a gap for step 5.

  ```yaml
    tested:
      # May this run leave the suites out? On a pull request: does another one stand above it in its
      # stack, whose run covers both? On a push to the default branch: has this workflow already
      # passed this exact tree, for the pull request that merged it? Only a proven yes skips them.
      if: github.event_name == 'pull_request' || (github.event_name == 'push' && github.ref_name == github.event.repository.default_branch)
      runs-on: ubuntu-latest
      timeout-minutes: 5
      permissions:
        actions: read
        contents: read
        pull-requests: read
      outputs:
        skip: ${{ steps.place.outputs.skip || steps.find.outputs.skip }}
      steps:
        - id: place
          if: github.event_name == 'pull_request'
          continue-on-error: true
          shell: bash
          working-directory: ${{ github.workspace }}
          env:
            GH_TOKEN: ${{ github.token }}
            REPO: ${{ github.repository }}
            PR: ${{ github.event.pull_request.number }}
          run: |
            skip=false
            # A stack's pull requests are opened one after the other, and joined or added to it afterwards.
            # So wait before each look, and where another one is already based on this one's branch, look
            # again for two minutes in all.
            for try in {1..12}; do
              sleep 10
              # The open pull request at the top of this one's stack, and nothing where it is in none.
              top=$(gh api "repos/$REPO/stacks?pull_request=$PR" \
                --jq '[.[] | select(.open) | .pull_requests[] | select(.state == "open")] | last | .number // empty') || break
              if [ -n "$top" ] && [ "$top" != "$PR" ]; then
                echo "The suites are left out here. They run on #$top, the top of this pull request's stack, which holds this change too." | tee -a "$GITHUB_STEP_SUMMARY"
                skip=true
                break
              fi
              head=$(gh api "repos/$REPO/pulls/$PR" --jq 'select(.head.repo.id == .base.repo.id) | .head.ref') && [ -n "$head" ] || break
              above=$(gh api --method GET "repos/$REPO/pulls" -f state=open -f base="$head" --jq length) && [ "$above" -gt 0 ] || break
            done
            [ "$skip" = true ] || echo "No open pull request stands above #$PR in a stack: the suites run in full."
            echo "skip=$skip" >> "$GITHUB_OUTPUT"
        - id: find
          if: github.event_name == 'push'
          continue-on-error: true
          shell: bash
          working-directory: ${{ github.workspace }}
          env:
            GH_TOKEN: ${{ github.token }}
            REPO: ${{ github.repository }}
            SHA: ${{ github.sha }}
            RUN: ${{ github.run_id }}
          run: |
            skip=false
            if tree=$(gh api "repos/$REPO/commits/$SHA" --jq .commit.tree.sha) && [ -n "$tree" ] &&
               wf=$(gh api "repos/$REPO/actions/runs/$RUN" --jq .workflow_id) && [ -n "$wf" ] &&
               heads=$(gh api "repos/$REPO/commits/$SHA/pulls" --jq '.[] | select(.merged_at != null) | .head.sha'); then
              for head in $heads; do
                runs=$(gh api "repos/$REPO/actions/workflows/$wf/runs?event=pull_request&status=success&head_sha=$head" --jq '.workflow_runs[].id') || continue
                for run in $runs; do
                  # A run tests its head merged into a base, and its record holds only the head. The
                  # name of its checkout step says which merge commit that was.
                  commit=$(gh api "repos/$REPO/actions/runs/$run/jobs?per_page=100" \
                    --jq 'first(.jobs[].steps[]?.name | select(test("^Check out [0-9a-f]{40}$")) | .[10:])') || continue
                  [ -n "$commit" ] && [ "$(gh api "repos/$REPO/commits/$commit" --jq .commit.tree.sha)" = "$tree" ] || continue
                  echo "The tree of $SHA is the tree of $commit, which this workflow passed in run $run. The suites do not run again."
                  skip=true
                  break 2
                done
              done
            fi
            [ "$skip" = true ] || echo "No passed run of this workflow covers the tree of $SHA: the suites run in full."
            echo "skip=$skip" >> "$GITHUB_OUTPUT"
  ```

  On a pull request, `tested` lets the suites be skipped only where GitHub's record of its stack
  shows another open pull request at the top. A stack merges whole, so the run on that one covers
  every layer, and the log and the summary of the run that leaves the suites out name it. The jobs
  it skips report success, so a required check is met. The top of a stack, a pull request in no
  stack, one from a fork, and one whose stack cannot be read run in full. It looks at the stack as
  it is when the job runs, so a run started again looks again. While a stack is being opened its
  pull requests appear one after the other and are not joined yet. So `tested` waits ten seconds
  before it looks, and where another open pull request is based on this one's branch, it looks again
  for up to two minutes in all, and then runs the suites. That lookup reads
  the pull request's branch name, and nothing else its author writes. A lower layer keeps its
  result until its workflow runs again, also where the layers above it are closed meanwhile or it is
  merged without them. The push to the default branch then runs in full.

  On a push to the default branch, `tested` lets the suites be skipped only where GitHub's own
  records of the pull request, the runs and the commits prove it: the pushed commit came from a merged pull request, this workflow
  passed that pull request's head on `pull_request`, and the merge commit that run tested, which
  its checkout step names, has the tree of the pushed commit. The tree decides, and not the branch
  or the pull request the run was for: a run that merged the same head into a branch with other
  contents does not count, whether the pull request changed its base since or another pull request
  shared its head. Neither does a run that left the suites
  out, since its checkout step never ran: where only the lower part of a stack has merged, the
  push runs in full. Its log names the run and the commit it found, and the jobs it skips report
  success. Every other push runs in full: one whose lookup fails, and one whose pull request last
  ran before its checkout step had that name, among them. Nothing a pull request's author writes
  (its title, body, branch name or commit messages) is read there.

Any other workflow stays exactly as it is, whatever it misses: say in the report which part of
the shape it lacks. So does CI that runs somewhere other than GitHub Actions. What either misses
is filed in step 5.

## 4. v3 leftovers

Nothing in v4 reads them. Before removing `.ai-dev-baseline/`, carry over what is still worth
having: a rule in `patterns.md` that still applies becomes a lesson. Then remove, with `git rm`,
the leftover files that are tracked and unmodified; those stay in git history. Leave anything
untracked, ignored or locally modified where it is (`.claude/state/` usually is), and list it in
your report. A skill the project wrote for itself under `.claude/skills/` (its own `/release`, for one) is
the project's, not a leftover: keep it. `.claude/settings.json` is the project's own file: never remove it. Edit it in place,
taking out only the hook entries that call a baseline v3 script, and keep every other hook,
permission and setting.

One exception: if a tracked `.ai-dev-baseline/upstream.toml` says `mode = "pinned"` (as the
index holds it: `git show :.ai-dev-baseline/upstream.toml`), the project carries a
vendored v3 install with its own uninstaller (`.claude/adb/lib/pinned-install.sh`). That
uninstaller is the owner's to run, and `baseline ready` refuses work until it has. So look for it
in step 1, and if it is there, stop before changing anything: tell the owner to run it, and do
this adoption once they have.

## 5. Verify and land

- Run the check once, and time it. If it fails before you changed any code, report that; it is
  not yours to fix here.
- Hold the project to the CI standards, as "The CI standards" below says. Do it before the change
  lands, so that it is done where the change then waits for the owner to merge it.
- Commit on a branch and take it through `/peer-review`, which starts with `baseline ready`.
  Where `ready` says the block has no line for `Issues`, that is step 6's to write, after this
  change has landed: go on with the review.
- Land it before any other work starts from the default branch. With a remote: open a pull
  request, and with `Merge: auto` merge it exactly as `/implement` step 6 does: only the commit
  `baseline approved` named, at once and conditional on that commit. With `Merge: manual`, stop
  there and say that the adoption is waiting for the owner to merge it. With no
  remote: fast-forward the default branch to the reviewed adoption commit, unless the default
  branch is checked out with work in progress, in which case leave it and say which branch holds
  the adoption.

### The CI standards

On an adoption and on every refresh, one that changes nothing else included, compare the project
with each standard in `rules/baseline.md` ("CI"). That holds for CI on any host, and for a project
without CI, where the standards apply to its check.

1. **Measure before you judge.** The check's time is that of the run above, where it passed. Note
   it where other work slowed the machine meanwhile. Where the host keeps them, look at the recent
   CI runs on pull requests as well: what passed runs usually take is held to the budget, not one
   slow run. On GitHub `gh run list --event pull_request` lists them with the time each took, and
   `gh run list --event schedule` shows how the scheduled ones end.
2. **Compare** the project with each standard in turn, as it stands with step 3's changes made.
3. **File what is left.** Each standard that the project misses, and that `/adopt` does not fix
   itself, is filed in that project as an issue of its own, sized and written as `/plan` steps 2
   and 3 say and carrying its mark. The issue names the standard, what was measured, and what must
   still be checked afterwards. Where a workflow does on purpose what a standard rules out, and
   its file gives the reason (runs that queue instead of stopping the older one), the issue quotes
   that reason, so that whoever builds it answers it. It says nothing about any other project. A
   gap that an open issue covers is not filed again, and neither is one that the project's own
   instructions settle with a reason. Without a tracker, the report lists the gaps.

## 6. Plan the existing issues

Once the adoption has landed on the default branch, or at once on a refresh that changed nothing,
follow `/plan` step 5 for the project's existing issues (read `~/.claude/skills/plan/SKILL.md` if
it is not loaded). Then set the block's `Issues` line to `- Issues: planned`, adding it after
the `Release` line where it is missing, and where that changed the block, land it as a second
change, as step 5 lands the first. Where the adoption waits for the owner to merge it
(`Merge: manual`), stop before this step, and say in the report that `/adopt`, run again once
the adoption has merged, plans the issues. A refresh that changed only the `Setup` line, in a
block that already says `Issues: planned`, leaves this step out: `/next` offers any issue still
to plan.

## 7. Report

What was added, what was removed, anything left for a person, and `/plan`'s report: every issue
and its outcome. The check's time and the time of CI on a pull request, each against the budget,
and each CI standard the project misses, with the issue that covers it or the reason that settles
it.
