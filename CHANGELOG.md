# Changelog

Installs follow the newest `v*` tag, so each entry here reaches every project the next time work
starts there.

## 4.15.1

A stack of pull requests costs one full CI run and not one for each layer, and more of the keys that
a command prints are hidden. Every project is told to run `/adopt` once more, which brings its
workflows in line.

### Changed

- **A stack's CI runs in full once, on its top layer.** The top layer holds every layer below it, and
  a stack merges whole. So in a workflow `/adopt` has changed, the job `tested` now runs on pull
  requests too, and leaves the suites out where GitHub's record of the stack shows another open pull
  request at the top. The run then reports success and names the pull request that runs them. The top
  layer, a pull request in no stack, one from a fork, and one whose stack cannot be read run in full.
  `/implement` opens a stack's pull requests together, once every layer has passed its review, and
  before it merges it sees that the suites ran and passed on the top one. In a workflow with a matrix,
  or with a job that calls another workflow, every layer still runs in full where the default branch
  requires a check that such a job would not report when skipped, or where `/adopt` cannot read what
  is required. `/adopt` files that as an issue.
- **In a workflow `/adopt` has changed, the suites start a little later on a pull request.** They wait
  for the job `tested`, which waits ten seconds before it looks at the stack, and on a private
  repository GitHub bills it as a minute. Where another open pull request is based on this one's branch and GitHub has
  no stack of the two yet, it looks again for up to two minutes, and is billed for that time. Where
  every layer runs in full, as above, `tested` does not look at the stack and does not wait.
- **`Setup` is 5.** `baseline ready` and `/next` tell each project set up before this release to run
  `/adopt` again, and `/implement` does it before new work. A project whose workflows `/adopt` does not
  change has only the `Setup` line to bring up to date for this release.
- **Two lessons for every project:** a test's teardown deletes only what its setup is known to have
  made, and in a stack each layer corrects the documents that it makes false.

### Fixed

- **More keys are hidden from sessions.** Four forms that a session could still see. The first three
  hold for a command that shows no file. One with `cat`, `grep`, `head` or the like in it counts as
  showing one, `printenv | grep ACME` too, and there only what looks drawn by chance is hidden:
  - a key in a variable as `printenv` prints it is hidden to the end of its line, also where its value
    holds quotes, or starts with a quote or a space;
  - a password shorter than eight characters is hidden where a command prints it as `printenv` does
    (`ACME_PASSWORD=...`). A number, a switch, a path, the name of a variable and the like stay;
  - where two names stand in a row before a key (`secret: token = ...`), the key is hidden as well;
  - a key in a text that PHP has stored (`s:32:"..."`) is read to the length written before it, where
    that is 128 bytes at most. One with a quote in it is then hidden whole, and one that ends in a
    backslash no longer takes the next setting with it. A longer one is read to its next quote, as
    before.
- **`baseline pr` asks again when Codex could not complete its review.** It took a review that had
  broken down for one under way, waited for its whole limit of 30 minutes, and then named a command
  that did the same. It now asks once more by itself. When that review fails too, it ends at once and
  prints the command that asks for another.
- **A layer closed as not planned, or as a duplicate, does not make its stack count as started.**
  `/next` offered a parent of which nothing had been built ahead of the current release goal once one
  of its layers was closed that way.

## 4.15.0

Most keys that a command prints or a file shows are hidden from Claude, a Mac that is about to run
out of memory loses one command and not the whole machine, and a reviewer can read only the copy it
is given.

### Added

- **Keys are hidden from sessions.** When a command prints a key or a file shows one, a hook puts a
  mark such as `[key hidden: ACME_TOKEN]` in its place before Claude sees it. Every install gets it,
  and it runs on `/usr/bin/perl`. It catches most keys and not every one: the output of a command that
  failed stays visible, for one, and the session is then told that a key was shown. The README lists
  what else does. `git config --global baseline.hideKeys false` turns it off for the machine.
- **`baseline doctor` names the files with keys that a session can read.** Run in a project, it goes
  by the names of the files there and in the folders above, up to your home folder, and opens none
  of them. The README's new section "Keys" says how to close such a file, and how a session uses a
  key without seeing it.
- **A guard for a Mac's memory.** It runs by itself while Claude sessions run commands. When the
  memory left falls to 25 percent, it stops the session command that holds the most, with everything
  that command started, and the session is told why. It leaves alone a command that holds less than
  1 GB, and anything that is not a session's command. It cannot promise that the machine never goes
  down. `git config --global baseline.memoryFloor <percent>` sets another floor, and 0 turns it off.
- **`baseline load`** prints what the open Claude sessions hold in a Mac's memory, by project, and
  with `--days <n>` what the guard recorded and stopped.
- **`baseline ready` notes a temp folder that the sandbox's list leaves out.** Where
  `CLAUDE_CODE_TMPDIR` in `~/.claude/settings.json` moves Claude Code's temp folder, a session that
  was running at the time may be unable to write there, and its sandboxed commands fail without
  naming the cause. The note gives the entry to add. It does not stop work.

### Changed

- **A reviewer can read only the copy it is given,** its own program and the system's programs,
  libraries and settings. Until now each could read whatever your account can. Codex's sandbox is the
  fence for all three, so a project that only Gemini or Pi reviews now needs the `codex` CLI, 0.180.0
  or later, as well; it need not be signed in for that. Gemini's program also reaches its own state and
  settings and, on macOS, the login keychain; the tool its model reads files with is denied all of
  them. `baseline ready` tries the fence for real before work starts. It was tried by hand on macOS
  and not on Linux.
- **The rules say how a run of several heavy processes is started.** One is measured first, no more
  are started than the machine's free memory holds, and what runs is counted. A run that was stopped
  for memory is not started again as it was.
- **Two lessons for every project:** a limit on how many jobs run at once is seen to hold before
  anything heavy is started behind it, and a command that reads a place that can hold a key prints
  names or lengths and never values.

## 4.14.6

A merge skips CI only where a passed run is known to have tested the very tree that landed. Every
project is told to run `/adopt` once more, which brings its workflows in line.

### Fixed

- **A merge is no longer taken as tested because of a run against another branch.** In a workflow
  `/adopt` has changed, the job `tested` skips the suites on the default branch where the tree that
  landed has passed already. It took any passed run of the pull request's head as proof, where the
  head held the base it was merged into. GitHub's record of a run names the head and not the merge
  commit the run tested, so a head that had passed only while merged into another branch counted
  too: for a pull request whose base was changed after its run, or for a second pull request with
  the same head. `/adopt` now names the workflow's first plain checkout step after the commit it
  checks out, and `tested` skips the suites only where that commit has the tree that landed. A
  push it cannot prove this for runs in full. A merge whose head was behind the default branch is
  now skipped too, where the run tested the tree that landed.

### Changed

- **`Setup` is 4.** `baseline ready` and `/next` tell each project set up before this release to run
  `/adopt` again, and `/implement` does it before new work. A project whose workflows
  `/adopt` does not change has only the `Setup` line to bring up to date for this release. A pull
  request whose last run came before the refresh has no such name in its record, so its merge runs
  in full.

## 4.14.5

A fix at the bottom of a stack keeps the pass it has just had, and a release whose own merge fails CI
still gets its tag. Codex has to be 0.180.0 or later.

### Changed

- **The `codex` CLI has to be 0.180.0 or later.** Where your Codex `config.toml` sets a reasoning
  effort, a review now passes it on with `--effort`, which 0.180.0 brought. That release also
  deprecated the way it was passed until now, so each such review logged a warning. An older Codex
  does not know the option, and no review runs there with an effort set until Codex is updated.

### Fixed

- **A fix to the lowest layer of a stack keeps its pass when the default branch has moved.**
  `/implement` brings the layers above onto a fixed layer with `gh stack rebase --upstack`. Run from
  the lowest layer, that also moved the layer itself onto the default branch. Where anything had
  merged since the stack was started, the layer lost the pass it had just had, and its review was
  paid for again. The command now has `--no-trunk`, which leaves the fixed layer where it is, and so
  do the messages of `baseline` that give it.
- **A release whose own merge is red is tagged at the first green commit after it.** `/release`
  named the merge of its `Release <version>` pull request as the commit to tag, also where CI had
  failed on it, and then waited for a pass that could not come. It now tags the first commit after it
  on the default branch that passes, which holds the fix. Where none has passed once their CI has
  finished, the fix lands first, as a change of its own. A release whose merge is green is tagged at
  that merge, as before.

## 4.14.4

Splitting a branch no longer undoes what merged meanwhile, and a release that finds the default
branch red has it fixed and goes on.

### Fixed

- **Splitting a branch keeps what has merged since.** `/plan` takes whole files over from the old
  branch. Where the default branch had changed such a file in the meantime, the new layer took the
  merged lines out again, and nothing reported a conflict. The same went for what a review had put
  into the layer below. What a new layer will stand on is now merged into the old branch before
  anything is taken from it, which adds to that branch and rewrites nothing.
- **A layer of a started stack can be split where it stands.** Its parts take its place in the
  stack, and the layers that stood above it follow them on new branches. Until now `gh stack add`
  was refused there, or put the parts on top of the work they were split from.
- **A planned issue is closed once it is split into parts that could land in any order.** Each part
  is an issue of its own, and together they take over its release goal and its blocking links. The
  original used to stay open: `/next` went on offering it as work to build, ahead of its own parts,
  and its release goal did not empty. An issue whose parts depend on each other, or that is itself a
  layer of a stack, still becomes the parent of its parts.
- **A piece of a change whose review stopped goes to you when its own review stops as well.** Stops
  are counted by branch, and the pieces are built on new ones. So this one read as a first stop: the
  piece was split again, and more rounds were paid for. The first stop of any other change is still
  handled without you.
- **A release that finds the default branch red has it fixed first, and goes on.** `/release` used
  to stop there, which left the fix to you. The fix lands as a change of its own, through
  `/implement`, and counts towards no bound of a run. With `Merge: manual` the fix waits for you to
  merge it, and the release, asked for again, then goes on.
- **`/implement` splits an issue that turns out to touch six or more files**, however few its lines.
  `/plan` has done so since 4.8.0, and neither counts generated files, lockfiles or pure moves. But
  an issue found to need that many only after it was planned was built as one layer. Where such a
  change cannot be split, it is built whole, and its issue has at least one line under `Done means`
  for each part of it.
- **`/research` gives the command that closes an issue whose work is already done.** It said that
  `/plan` closes such an issue. `/plan` leaves one it has planned as it is, so that one stayed open,
  and `/next` went on offering it.

## 4.14.3

`/plan` splits an issue it has planned before, where the work turned out too large for one review or
its review stopped without a pass.

### Fixed

- **A planned issue is split where it turned out too large, or its review stopped.** `/implement`
  sends the first kind to `/plan`, and `/peer-review` may send the second. But `/plan` was told to
  leave an issue it had already planned as it was, unless a review had refused the change or the
  branch was larger than a layer may be. An issue found too large before it was built, or one whose
  review stopped on a change within the limits, could come back unsplit. A planned issue that nobody
  asks to split is still left as it is.
- **The split takes along what a stopped review left open.** Each blocking finding still open is
  quoted in the issue of the layer that takes the code it is about. The layers are built on new
  branches, whose reviewers would otherwise not be told what was open on the old one.

## 4.14.2

`baseline review` no longer takes a folder it cannot write for a review that is running, nor, in
Claude Code's sandbox on macOS, a running review for one that is gone.

### Fixed

- **A review that cannot write its lock says so.** It used to say that a review was already running,
  with no process ID, and asked for two files to be removed that did not exist. A run met this when
  its session was restarted in the middle of a piece of work: the session is then back in the
  checkout it started in, and Claude Code's sandbox refuses writes to the git directory of the
  worktree the piece is built in. The review now names the folder it cannot write and stops before
  it asks a reviewer, so that a round is not paid for and then lost. `baseline approved --notes`
  stops with the same message at once, where it used to wait about ten seconds for a holder that was
  not there. `/peer-review` says how to call the review in such a worktree.
- **On macOS, a review started inside Claude Code's sandbox leaves the lock of a running review
  alone.** A call there cannot signal a process it did not start, and the review took that for a
  process that was gone: it took the lock over and went on as if it were alone, which could cost the
  running review a round its reviewers had already been asked for. It now says that a review is
  already running, with its process ID, and stops. `baseline update` judged a review's first round
  the same way, and could move the install while one ran. It now waits. A lock left by a review that
  was killed is still taken over, unless another process has its process ID by now: the message then
  names the two files to remove. Nothing changes on Linux, where the sandbox hides such a process
  altogether: a review started inside it still takes over the lock of one that runs outside.

### For working on the baseline itself

- **A new default model in Claude Code calls for the prompt audit** of the rules, the skills and the
  review prompt, as Claude Opus 5.6 did, whether or not they have changed since the last release.

## 4.14.1

A run over a release goal now reaches its release where it used to stop short, and leaves the
checkout you started it in up to date.

### Changed

- **A run brings the checkout it was started in up to date**, before it cuts a release and when it
  ends, by fast-forward only. Until now it never touched that checkout, which ended the run behind,
  and a project whose own release procedure needs the default branch checked out could not be
  released by a run. Where the checkout is on another branch, has uncommitted or untracked files, or
  cannot be fast-forwarded, it is left exactly as it is, and the report says which of these it was
  and gives the command that updates it.

### Fixed

- **`/implement milestone <name>` cuts the goal's release once the goal has no open issue left**,
  whatever is started outside the goal. Work started for a later release used to stop it. The run
  still ends without the release where another session has started it, a step of it needs you, the
  project cuts no releases, nothing has merged since the last release, or an earlier goal has an
  open issue, and it says why.
- **`/next` offers a release that is due before work started for a later one.** Started work that is
  in no goal still comes first, and a started stack in no goal still holds the release back.

### For working on the baseline itself

- **`./test.sh` takes about three minutes instead of ten or more.** Its parts run side by side, each
  in a home directory of its own, and `./test.sh <part>` runs one alone. No test was taken out.

## 4.14.0

Every project's check and its CI are held to one short set of standards: fast, cheap, and still
complete. `/adopt` compares each project with them and files what it misses, and `/implement`
brings an older setup up to date by itself.

### Added

- **Standards for a project's check and its CI**, in the "CI" section of `rules/baseline.md`. The
  check run locally, and CI on a pull request, each take ten minutes at most. Every tree that lands
  has passed the full CI, and none is run in full twice. Slow proofs run when what they read has
  changed, nothing runs that nobody reads, and every job has a time limit where the host has one.
  The required result always reports, and no check is dropped to be fast. A project's own
  instructions can set another limit, or settle a point another way with the reason. A project
  without CI gets none added: the standards apply to its check. Every review prompt includes them.
- **`/adopt` holds a project to those standards**, on an adoption and on every refresh. It times the
  check and, where the host keeps them, looks at recent CI runs on pull requests. Each standard the
  project misses, and that `/adopt` does not fix itself, becomes a planned issue in that project,
  with what was measured. A gap is not filed where an open issue covers it, or where the project's
  own instructions settle it with a reason. With no tracker, the report lists the gaps.
- **A run that has outgrown the budget is filed when it is seen.** `/implement` times the check and
  the pull request's CI, and files one that takes longer than the budget as a planned issue, once,
  with its slowest parts. With no tracker, it is written to a plan file instead. One slow run on a
  busy machine or host does not count, and the work in hand is not held up.

### Changed

- **Every project set up before this release is told to run `/adopt` again**, and **`/implement` now
  does that refresh by itself**, before new work and as a change of its own. Work already started is
  finished first. Where you merge the refresh yourself (`Merge: manual`), its pull request waits for
  you and new work goes on.
- **`/adopt` gives a time limit to every job that has none**, in the GitHub Actions workflows it
  changes: twice the longest of the job's recent runs that passed and at least 10 minutes, or 60
  where there is no such run. A limit a job already has stays, and a job that calls another workflow
  cannot hold one.

## 4.13.0

An update is taken only where its release is signed by a key your install trusts, a run waits for the
daily cap on review tokens and goes on, and Claude's working time can be recorded for a time tracker.

### Added

- **Claude's time, recorded where you turn it on.** With
  `git config --global baseline.timeRecording true` and `~/.claude/baseline/install.sh` run once, and
  a client and a project named in a project's own git config, the start and end of each of Claude's
  turns and the end of each session there are written to `~/.local/state/ai-time/events.jsonl`. So
  are each tool call, each permission prompt and each question of an MCP server, so that a tracker
  can tell Claude working from Claude waiting for you. No prompt, reply, error text, or tool's name,
  input or output is written. A project without those names is not recorded, and a
  machine where recording is not turned on gets no hook.
- **Your tracker, started for you.** A command named with `git config --global baseline.timeSink` is
  started in the background after a turn's start or end, where it has not been started in the last 15
  minutes, and at the end of every session. Only the machine's setting counts, never a project's.
  The baseline itself sends the events nowhere. The README's "Recording Claude's time" has the
  settings and the shape of an event.

### Changed

- **An update is taken only from a signed release.** `baseline update` installs a release only where
  its tag is signed, under its own name and with an SSH signature, by a key in the `allowed_signers`
  file of the release the install is on. Anything else is refused: nothing of it runs, the install
  stays where it is and work goes on, and the session's start and `baseline ready` say which tag and
  why. A release that is taken is named with the fingerprint of the key that signed it. No setting
  turns the check off. The README's "Signed releases" says what to do when a release is refused, and
  how a key is replaced. The check is in the install and not in the release: one on 4.12.0
  or earlier takes its next update without it, whichever release that is, and checks every one after
  that.
- **`git` 2.34 or later and OpenSSH's `ssh-keygen` 8.2 or later are needed to update.** An install on
  4.13.0 or later refuses every release where either is older.
- **A run that reaches the daily cap on review tokens waits for it to lift.** `/implement` with
  `--continue <n>` or `milestone <name>` used to end there. It now commits what it has, tells you until
  when it waits and how to raise the cap, and goes on by itself after midnight, as long as its session
  stays open. If the session ends first, the same request, run again, takes the work up where it stands.
  Other runs leave that work alone meanwhile. Outside such a run, reaching the cap still goes to you.
  Claude never raises it, and a reviewer's own used-up quota still stops a run.

## 4.12.0

Research, when you ask for it: how a request is best built, or whether the issues a project already
has are worth building. Claude and every reviewer answer apart, from sources that can be checked.

### Added

- **`/research <what is wanted>`**, a seventh skill, finds the best-supported way to build a
  request. Claude reads the project first and looks outside it only for what the project cannot
  answer, writes down each finding with its source and the words it quotes, and lists the ways the
  request could be built. It and every reviewer then choose one, none seeing another's choice, and
  `/plan` files the work with what was found under `## Research`. Where they differ or cannot tell,
  the work is planned on Claude's choice, with the others' choices and reasons in the issue. `/plan`
  asked to research as well does the same. Only your request starts research.
- **`/research all issues`**, or `/research` with issue numbers, judges existing issues against what
  the project is for. The first goes through the open issues with none of research's labels, the
  second through the ones you name, labelled or not; the README says which of them are not judged.
  Each issue judged gets a comment with the reasons and the sources, and one
  label: `research: now`, `research: later`, `research: set aside` or `research: undecided`. On a
  host without labels, the comment's first line says it.
  **An issue that every agent set aside is closed** as not planned, unless work on it has started or
  an open issue waits on it. The report lists each close with the command that reopens it, and
  reopening an issue overrules the close.
- **`baseline research`** is the command behind both. It puts questions to the reviewers the
  project's reviews use and says of each whether the answer is `agreed`, `cannot tell` or `split`,
  with no majority and no second round. A finding that says where its source's text is has its quoted
  words looked for there before anyone is asked: one whose words are not there is not sent, and one
  with nowhere to look is sent as unconfirmed. A call counts against the daily cap on review tokens.
  The installer lets the command run without a permission prompt, as it does the others.
- **A `Goal` line in a project's block**, `- Goal: <text>`: what the project is for, who it is for,
  and how it earns or saves money where it does. It is optional. `/adopt` writes it only from your
  own words and keeps it as it is on a refresh. `/research` judges issues by it and, where the block
  has none, writes one and lands it first; with `Merge: manual` it stops until you have merged it
  and run `/research` again. No project has to run `/adopt` again for this release.

### Changed

- **`/next` offers an issue labelled `research: later` after the rest** of its release goal, or of
  the issues in no goal, while work on it has not started. An issue that blocks another still comes
  no later than the one it blocks.

## 4.11.0

A pass is kept where nothing it covered has changed: on a stack layer the layer below has moved
under, and on the next round of a review given `--base`.

### Changed

- **A stack layer keeps its pass across a rebase that did not change its own patch.** A pass now
  records what the layer adds to its base: each file's header and the lines it removes and adds,
  in order, with no context or line numbers. When the layer below moves and `gh stack rebase
  --upstack` carries a layer onto it, `baseline approved` passes that layer where it adds exactly
  the patch that passed, and says so. Where resolving a conflict or an edit changed its patch, it
  is reviewed again; where it is not yet on top of the layer below,
  `approved` says to rebase it first. `/implement` reviews again only the layers `approved` no
  longer passes. The lowest layer, a branch in no stack, and a pass recorded before this release
  are reviewed again as before.
- **A review given `--base` is carried on after it passes.** The next `baseline review` called
  without `--base` continues that review as its next round, against the base it passed on, so a
  fix after the pass is reviewed as a change since that round rather than in full. It does so
  while the branch still holds that base, is not a layer of a stack, and has not brought in the
  default branch since the pass; otherwise a new review starts at round 1. `/peer-review` step 4
  says what to pass when the base no longer holds.

## 4.10.0

A review's own files stay for two weeks after the review ends, so what a reviewer was sent and
what it answered can still be read.

### Changed

- **A review's files are kept for 14 days.** When a branch's next review passes, or a review
  stops or starts over, `baseline review` used to delete that review's prompts, replies and logs.
  It now moves them into `baseline-review.kept` in the project's git directory, shared by every
  worktree, and each later review there removes those kept more than 14 days ago. A session that
  never reached a reviewer holds nothing to read and is still deleted, and where a session cannot
  be kept it is deleted as before, so a review never fails because of this.

## 4.9.0

A stack whose layer was split is built again, and two skills no longer contradict themselves.

### Changed

- **A split stack layer no longer holds its stack.** A layer of a stack that `/plan` split into
  sub-issues of its own, open or closed, is replaced by them, bottom first, and so is any of
  them that was split in turn. `/next` offers the stack with them in its place, by their own
  marks, blocking links and progress, where it used to hold the whole stack back. `/implement`
  builds the open ones in this repository as layers of the same stack. The split layer itself is
  not built: it is closed, as the parent is, once all its own sub-issues are closed.

### Fixed

- **`/release` step 0** runs `baseline ready` with `--reviewers` where the request named
  reviewers, as its own later line already asked, and as `/implement` step 0 does.
- **`/implement` step 2** no longer tells Claude to pass `--yes` to `gh stack merge`, a command
  step 6 of the same skill forbids. A stack still merges through GitHub's `merge-async` call.

## 4.8.0

A run can carry a whole release goal to its release, reviews cost what they need and no more, and
each project's CI does the same.

### Added

- **Runs that keep going.** `/implement <issue> --continue <n>` builds the issue, then up to `n`
  more pieces of work, each the one `/next` offers, and `/implement --continue <n>` with no issue
  takes up to `n` pieces from the first. `/implement milestone <name>` builds every open issue in
  that release goal, then cuts its release where `/next` offers it, and otherwise ends and says
  what `/next` offered instead. Only the owner's request starts a run or
  sets its bound. A run stops at its bound, when nothing is left, or at anything that needs the
  owner, and the same request run again carries on where it stopped. In T3 Code each piece after
  the first starts in a thread of its own.
- **A record of what reviews use.** Every reviewer asked in a round adds a line to
  `.git/baseline-usage.jsonl` in the install's clone: the project, branch, round, prompt size,
  tokens, time, verdict and finding count, and for Codex how its tokens divide into input, cached
  input, output and reasoning. It holds no code and no finding text. Each round ends with what its
  review has used so far, and `baseline usage` prints the rounds and tokens by day and by project.
- **A daily cap on review tokens.** Once the machine's reviews have used 2,000,000 tokens in a
  local day, a round asks no reviewer and the matter goes to the owner. It lifts at midnight. The
  owner can set another cap with `git config --global baseline.dailyTokens <n>`, or for one day
  with `baseline.<date>.dailyTokens`. Where Codex's or Gemini's CLI says its quota is used up,
  that reviewer is no longer asked three times: the round fails at once, and that goes to the
  owner with what the CLI said.
- **`Check changed`.** A project's block can name a command that runs only the tests of what
  changed. A fix made during a review runs that; without it, the tests that cover the files
  changed and the project's lint.
- **`Setup`.** The block records which setup `/adopt` wrote. When a release changes what `/adopt`
  puts in a project, `baseline ready` and `/next` tell each project set up before it to run
  `/adopt` again. Work can go on meanwhile.
- **CI that runs what is read.** Where a project has GitHub Actions workflows of a plain shape,
  `/adopt` changes them so that a newer push to a pull request stops the run on the older head,
  and a merge whose tree is that of a merged pull request's head is not run in full again, where
  GitHub's records show that the head held the base it was merged into and that the same workflow
  passed that head. A push those records do not cover runs in full.
  `rules/baseline.md` gains a CI section that asks this of every project. A workflow of another
  shape is left as it is and named.
- **`/adopt` plans a project's existing issues** once the adoption has merged, then adds
  `Issues: planned` to the block; `baseline ready` names a project that has not had it.

### Changed

- **The full check gates the merge, not every round.** It runs before the first round and on the
  commit that ships, which is the pull request's CI where the project's CI runs it. The reviewers
  are given the last lines the check printed, not only word that it passed.
- **A review stops sooner when it is not converging:** from its third round, at one that leaves no
  fewer blocking findings to fix than the round before it, as well as at five rounds without a
  pass. The change is then made smaller.
- **A blocking finding names its case**, the input, state or steps in which the change goes wrong.
  One that does not is recorded as a note.
- **`/plan` sizes by files too.** A layer that must touch six or more files is split, or its issue
  says what done means for each part. Each Done-means line names what to run or open and what it
  shows. `/plan` also says how a branch that has grown too large becomes a stack.
- **Lessons** are changed one line at a time, never merged with another, and a new one says when
  it applies and where it came from. A lint rule or other check of a whole class of mistake waits
  until that class comes up a second time.
- **`/release` reads the README**, and the documentation it links to inside the repository,
  against what the release holds, corrects it in the `Release <version>` pull request, and tags
  only a commit the README describes.
- **The rolling issue of CLI releases** asks for each release to be classed as Break, Default
  shift, Candidate or Noise, with one candidate on trial at a time.
- **Shared lessons:** five new ones in `rules/lessons.md`, on path rules, shell test helpers fed
  through a pipe, a recorded split or owner decision, judging code with the language's own parser,
  and probing an outside service's records in the state the code will meet them in.

## 4.7.0

Every project can say what comes next: the issue to build, a release that is due, or nothing.

### Added

- **`/next` and `baseline next`.** On a GitHub repository with issues, one command reads the
  tracker and prints one recommendation, its reason and the command to run
  (`/implement <issue>`, `/plan <issue>` or `/release <version>`), then what else is ready, what
  is blocked and on what, and parents ready to close. The order it follows and when it counts a
  release as due are in the `/next` skill. Elsewhere it prints `next: unknown`, and `/next` reads
  the plan file `/plan` wrote where there is one, or says that nothing is recorded. It changes nothing, and runs without a prompt.
- **Release goals.** A release goal is an open milestone named for a version. `/plan` puts each
  issue it files or sizes in one, and a stack's parent and layers in the same one. Where the
  project's block says `Release: none`, or the tracker has no milestones, it leaves this out.

### Changed

- **`/plan` marks what it has sized**: the label `planned`, or on a host without labels the
  issue body's last line `Planned by /plan.`. It can also go through a project's existing open
  issues: one already marked is left as it is, and each of the others is marked as one layer,
  made a parent with layers, split into separate issues, closed as done, or listed as not work to
  build.
- **`/implement` builds only a planned issue.** One without the mark is planned first, and what
  comes out of `/plan` is what is built. Its report says which issues it planned on the way.
- **`/implement` and `/release` end their reports with what `/next` recommends**, and never start
  that work. Where the work still waits to merge, the report gives the commands that finish it,
  then `/next`.

## 4.6.1

### Fixed

- **The review lock is an ordinary file, which Claude Code's sandbox leaves alone.** The lock that
  keeps one `baseline review` at a time in a worktree, and the one on a branch's record of notes,
  were symlinks in the git directory. The sandbox renames a symlink in a `.git` folder when a
  sandboxed command ends, so under it a lock could vanish while a review still held it, and
  renamed `.claude-sandbox-quarantine-` links piled up in `.git`. The lock is now a file holding
  the process id, created only when nothing is there. A dead holder's lock is still taken over,
  a symlink lock left by an earlier release included. The renamed links an earlier release left
  are not removed: they hold nothing and can be deleted by hand.

## 4.6.0

Baseline v3 is retired from every project: no new work starts in one that still carries it.

### Changed

- **`baseline ready` refuses a project that still carries baseline v3.** A checkout that tracks
  `agents.toml`, anything under `.ai-dev-baseline/`, or v3's `.claude/scripts/precommit-gate.sh`
  or `.claude/scripts/implement-issue-gate.sh` is a `FIX` line and exit 1, naming what it found:
  land the `/adopt` steps, which remove it, on the default branch, then bring the working branch
  up to date. It used to be a note. Only tracked files count, so a leftover `/adopt` leaves in
  place never blocks work, and an adoption that has staged the removal passes. A tracked pinned
  v3 install names its own uninstaller, which is the owner's to run first, and `/adopt` stops
  before changing anything until it has. `/adopt` also lists `implement-issue-gate.sh` among v3's
  leftovers.

## 4.5.0

Reviews settle sooner: a finding says whether it blocks, the author weighs each one before fixing
it, and a review that has not passed after five rounds stops for the change to be made smaller.

### Added

- **A review stops after five rounds without a pass.** The next `baseline review` asks no
  reviewer and exits 4 (`STOPPED`). It prints the rounds, the files the findings kept landing on
  and the blocking findings still open, and writes a comment with them for the change's issue. A
  new review of that branch goes ahead only on a change smaller, in changed lines, than the one
  that stopped, and its first round shows the reviewers the findings open at the stop. Where that
  smaller replacement stops too, before the branch passes, it goes to the owner, with both
  records. From the third round without a
  pass, a failed round says so and repeats the lesson: stop patching, simplify or remove the part
  the findings keep landing on. The count belongs to the branch: neither `--restart` nor another
  branch or worktree starts it over, and only a pass or a stop does. A round a reviewer could not
  answer does not count. The owner can set another number for the machine with
  `git config --global baseline.maxRounds <n>`; nothing in a project can. A review already in
  progress when this release installs counts its rounds from then on.
- **A finding is blocking or a note.** Only a blocking finding (a wrong result, a crash or lost
  data in normal use, a security hole, part of the task not done, a broken project rule) fails a
  round. A note goes on the branch's record under an id of its own (`N1`, `N2`), is shown to later
  rounds so it is not raised again, and needs an outcome before the change ships: `fixed`,
  `filed` or `left`, recorded with `baseline approved --notes <file>`, which prints the "Review
  notes" lines for the pull request. A disputed finding can also be kept as a note where a
  majority says it does not block. `baseline ready` proves each reviewer gives the new field.

### Changed

- **`/peer-review` weighs a blocking finding before fixing it.** Is it part of the task, can the
  change meet it in normal use, and did the change bring it? A no is disputed with that reason,
  unless the finding has already come back upheld. A fix is the smallest change that closes the
  finding, and machinery the task did not ask for is not written: where a fix would need it, the
  finding is disputed, the part it lands on is removed, or the work is filed and the finding
  disputed as outside the task. An upheld finding is fixed the smallest way, or the part it lands
  on is removed. `/implement` keeps a task's "done" to the
  issue's.
- **The rules, the README and `/peer-review` no longer say "there is no round limit"**. They
  still say nothing ships with a blocking finding open. "Run to the end" has a third case for
  stopping for the owner: a review stopped, and the smaller change that replaced it stopped too.

### Fixed

- **Codex reviews without the owner's rules files.** Its `allow` rules run a matching command
  outside the sandbox, and a review loaded them: proven with Codex 0.177.4 writing a file outside
  the reviewers' copy. `reviewers/codex` now passes `--ignore-rules`, and gives the model by
  `--model`, since Codex 0.175.0 deprecated `-c` for it.

## 4.4.0

Reviews cost less: a later round sends only what changed, generated files stay out of the patch,
and a change too large for one review is refused.

### Added

- **A size limit on a review.** A round over 1,000 changed lines is refused before any reviewer
  is asked. The refusal gives the count and the five files that hold most of it, and says to split
  the work with `/plan`. Over 300 lines the round goes ahead and says it is larger than a layer
  should be. Every round is checked, so a review that grows past the limit through its fixes is
  stopped too. A pure move counts as zero, and files left out of the patch (below) do not count.
  `--large` lets one review through, and only the owner's request can supply it: a project's
  instructions cannot. `/plan`, `/implement` and `/peer-review` name the same two numbers, and
  `/plan` says how to split a branch that already exists.
- **Generated files, lockfiles and binary files stay out of the patch.** These are files git
  treats as binary (or marked `-diff`), files marked `linguist-generated` in the reviewed tree's
  tracked `.gitattributes`, and lockfiles with one of nine well-known names. Each one is named to
  the reviewers, a text file with its lines added and removed and a binary file as `binary`. It
  stays in their copy of the tree and is still covered by the pass. A change to a
  `.gitattributes` is always shown in the patch as text, even where the file itself is marked
  generated or `-diff`. `/adopt` now looks for tracked generated files and marks them
  `linguist-generated`.

### Changed

- **A later round sends only what changed since the round before.** Round 1 sends the whole
  change and tells the reviewer that it is the one round in which all of it is open. From round 2
  the prompt holds the task, the rules and lessons, the earlier findings, and only the difference
  since the last round. A later round may raise a finding said to be fixed that is not, or a defect
  in what changed or one that change causes elsewhere. Where the task changed, it may also raise a
  way the change falls short of a line the edit added or changed, or of something the edit dropped
  from the original request. A round of rulings alone sends no patch.
- **A change made after a pass is one more round, not a new review.** The next `baseline review`
  of the branch carries the passed review on, over what changed since the tree that passed. It
  needs no `--task`, and `baseline approved` answers as before. It needs the same reviewers as the
  pass, so a pass by reviewers named with `--reviewers` is carried on with the same names; other
  reviewers are refused, with the `--restart` command to run. A new review, which needs `--task`,
  still starts at round 1 where the review was given `--base`, the base has changed, the pass was
  recorded by an earlier release, or the last review closed in this worktree is not the one that
  passed (another branch was reviewed there since).
- **A changed task file carries the review on** instead of starting it over. The reviewers are
  shown the lines removed and added, and the round's output says the task changed. Only
  `--restart` starts a review of the same branch over.

## 4.3.0

Pi sessions get the baseline too: its rules, its lessons and its five skills.

### Added

- **The baseline in Pi.** Where Pi is installed (its agent directory, `~/.pi/agent` or
  `$PI_CODING_AGENT_DIR`, exists), the installer links the rules as Pi's `AGENTS.md`, the shared
  lessons as its `APPEND_SYSTEM.md`, and each skill under its `skills/`, where Pi offers it as
  `/skill:implement` and so on. Pi lists them in its `get_commands`, which is where T3 finds a Pi
  project's skills. `baseline update` keeps them current with Claude's, and uninstall removes
  them. Where Pi is not installed, nothing is made for it, and Pi reviewing reads none of these
  files.
- Pi reads one instructions file from its directory. Where the one it would read is a file of
  yours (`AGENTS.override.md`, `CLAUDE.md`) and not the baseline's rules, the installer reports
  it and leaves it, and `--check` fails until it is moved.
- A command a skill gives you to run is written in your agent's own spelling of the skill:
  `/skill:implement` in Pi.

### Changed

- The installer takes back only the links it makes, each known by its name and exact target,
  retired skills included, and the links baseline v3 made at v3's own paths. Before, it removed
  any link into its clone under `~/.claude`, `~/.codex` and `~/.gemini`. Any other link into the
  clone is now left alone, and one at a path the installer wants is reported instead of
  replaced. A link at one of the installer's names that holds exactly the target it writes there
  is the installer's, whoever made it.

### Fixed

- The hint for an unknown `baseline` subcommand names help by its full path,
  `~/.claude/baseline/bin/baseline help`, which runs as printed. `baseline` is not on `PATH`.

## 4.2.0

Who reviews is chosen in a structured way, and Pi can be one of the reviewers.

### Added

- **A setting for who reviews a project.** `git config baseline.reviewers "codex,gemini"`, run
  in the project, names the reviewers of every review there. The names are a full list:
  `codex,gemini` is Gemini beside Codex, `gemini` alone is Gemini in its place. It is the
  repository's own git configuration, shared by its worktrees; a setting made for the whole
  machine is not read, and a fresh clone starts without it. With no setting, Codex reviews.
- **`--reviewers <names>` on `/implement` and `/peer-review`,** for one piece of work.
  `baseline review`, `ready` and `doctor` already took the option. A list given this way now
  takes the place of the project's setting for that work.
- **Pi as a reviewer,** named `pi`: the `pi` CLI on Kimi K3.1 Pro through OpenRouter, billed per
  token on your OpenRouter key. It reviews only where it is named, and needs the CLI installed
  and signed in to OpenRouter only then. It is started with its four read tools and nothing
  else, with a system prompt of the baseline's own, and is proven unable to write before it is
  handed a project.
- The daily release watch lists Pi.

### Changed

- `baseline review`, `ready` and `doctor` print who reviews and where that came from: the
  command, the project's setting, or the default.
- Nothing in a project's files names the reviewers that `baseline review` asks. 4.1.0 let "an
  instruction the project wrote for itself" name one; a project that relied on that sets
  `baseline.reviewers` instead. This is the one rule a project's own instructions do not win
  over. The reviewer of a project's pull requests is not part of this: the `PR review:` line of
  its block still names it.
- `baseline ready` proves, and `baseline doctor` judges, the reviewers a review started there
  would use: Codex, or the project's setting, or the ones named with `--reviewers`.
- A setting that names something that is not a reviewer, or names nobody, is a fault wherever
  the setting is what decides: `baseline ready` reports it, and a review stops before anything
  is sent. A command that names its reviewers with `--reviewers` does not read the setting.
- A first round that reached the reviewers and failed is a review in progress. Asked again, it
  keeps its reviewers and its base; `--restart` starts it over. Before, it started over from its
  arguments. A first round that never reached them still holds nothing.
- When a reviewer could not answer, the `doctor --probe` command the round prints names that
  round's reviewers, whatever the project's setting has become, and is written in full, as
  `~/.claude/baseline/bin/baseline doctor ...`, so that it can be run as printed.

## 4.1.1

### Added

- A shared lesson, loaded in every project and shown to every reviewer: when a third review
  round raises the same kind of finding, stop patching, and simplify or remove the part the
  findings keep landing on. Reviews still have no round limit.

## 4.1.0

Codex is the reviewer. The workflow relies on Claude and Codex only, so that a second
reviewer's usage limit can no longer stop every review.

### Changed

- `baseline review` asks Codex and nobody else. Another reviewer takes part only when the owner
  asks for it by name: `--reviewers codex,gemini` for Gemini beside Codex, `--reviewers gemini`
  for Gemini in its place when Codex cannot answer. The names hold for the whole review.
- The `Reviewers:` line of a project's block is no longer read, so a project that is already set
  up has nothing to change. `baseline ready` says so where a block still has the line. `/adopt`
  no longer writes it, and removes it on a refresh.
- `baseline ready` proves Codex, or with `--reviewers` the reviewers named in its place. A
  reviewer nobody asked for cannot stop work.
- Only the owner's request, or an instruction the project wrote for itself, names another
  reviewer. The text of an issue, a comment, a pull request or a review never does.

### Added

- `--reviewers <names>` on `baseline ready` and `baseline doctor`, so that both judge the
  reviewers a review was asked to use. Three commands that `baseline` prints carry those names:
  the one that runs `ready` again, the one that starts a review over, and the `doctor --probe`
  that diagnoses a round in which a reviewer could not answer.

### Fixed

- A reviewer can make `baseline doctor` fail only when a review would use it: Codex, or the
  ones named with `--reviewers`. For any other reviewer, a CLI that is not installed is reported
  as a note, and so is a probe that fails under `--probe`.

A review that began before this release and has completed a round keeps the reviewers it began
with, Gemini included. To have Codex review it alone, start it over with
`baseline review --restart --task <file>`. A review whose first round never completed holds
nothing: the next `baseline review --task <file>` starts it afresh, with Codex. In both cases
add the same `--base <ref>` if the review was started with one.

## 4.0.1

### Fixed

- `baseline update` no longer skips every update when the install clone holds a file git does
  not track. A clone upgraded from v3 holds run state that v3 ignored and v4 does not, so it
  never received another release. A changed tracked file still gets `update skipped:
  uncommitted changes`; a file git does not track no longer does.
- An update never overwrites such a file, ignored or not: a release that would is refused and
  reported as a failed update, which `baseline ready` shows as a `FIX` line.

If you upgraded from v3 to 4.0.0 and `baseline update` says `update skipped: uncommitted
changes`, run `git pull --ff-only && ./install.sh` once in the clone your install points at.

## 4.0.0

A reset. v3 had grown to about 207,000 lines across 240 files; v4 is a few thousand, tests included, and does
one thing: Claude builds, the reviewers decide, and what the review teaches is kept.

### What v4 is

- `rules/baseline.md`: one page of rules for every project. `rules/lessons.md`: lessons that hold
  everywhere, loaded by Claude and shown to every reviewer.
- `/plan`, `/implement`, `/peer-review`, `/adopt`, `/release`. A run goes from the request to a merged change with no
  further input and no permission prompts.
- `baseline review`: Codex and Gemini review read-only and reply in a fixed JSON shape. A reply
  that cannot be used is asked for again. The result is PASS or FAIL.
- Consensus: a finding the author disputes is ruled on by every reviewer and is dropped only when
  a majority of all agents says it is not an issue. Rounds continue until every reviewer passes;
  there is no round limit. A pass names the exact tree it covers, and `baseline approved` checks
  the commit being shipped against it.
- Issues and stacked pull requests. `/plan` splits a request into issues, one per reviewable
  layer. `/implement` builds one layer per issue as a stack of GitHub's stacked pull requests
  (`gh stack`), reviews each layer against the layer below, and merges the stack whole.
  `baseline approved <branch>` answers for any layer.
- `/release`, for a project that cuts releases (`Release:` in its block): the version and
  changelog change is reviewed like any change, and the tag goes on the exact merged commit. A
  project with its own release procedure keeps it.
- `baseline pr`: where Codex reviews a repository's pull requests on GitHub (`PR review: codex`
  in the project's block), a merge waits for its verdict on the exact commit that was pushed.
  `baseline answer` replies to one of its review threads and resolves it.
- `baseline ready`, run before new work: moves the install to the newest release, proves each
  reviewer with a real question (again whenever a reviewer's CLI changes version), and says
  whether the project is set up.
- A daily watch: one scheduled workflow lists new stable releases of Claude Code, Codex and
  Antigravity in a single issue on this repository, so the adapters and rules keep up.
- Latest stable versions by default, looked up and never recalled; `Versions: LTS` per project.
- A project's whole footprint is one block in its AGENTS.md, which Claude, Codex and Gemini all
  read: the check, the reviewers, the version and merge policy, and at most twenty lessons.

### What is gone

- Codex and Gemini as primary agents, their generated skills and root docs, and `scripts/build.sh`.
- `agents.toml`, roles, role dispatch, gate detection, `.ai-dev-baseline/` and the pattern ledger.
- The Stop-hook gates that ran at the end of every turn.
- `/roadmap`, `/cleanup`, `/create-issue`, `/debug`, `/new-release` and `/resolve-pr-threads`.
  `/implement-issue` is now `/implement`, `/create-issue` is `/plan`, and `/release` is one page.
- The pinned install mode, the settings fragment, the command allowlist, repo-settings management.
- `selfcheck.sh`, the mutation harnesses, the nightly workflow and 31 required CI jobs. CI is one
  job that runs shellcheck and `./test.sh`, plus the daily watch.
- The bash 5.3 floor. Any bash from 3.2 works.

### Upgrading

See "Upgrading from v3" in README.md. Everything through v3.1.1 remains in git history.
