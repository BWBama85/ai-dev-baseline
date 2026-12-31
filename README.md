# ai-dev-baseline

One development workflow for every project on your machine: **Claude builds, Codex decides
whether it passes, and what the review teaches is kept.** You start the work. It runs to
the end without asking you anything.

It is deliberately small: one page of rules, seven skills, two scripts, three reviewer adapters and
two hooks, with one more on a Mac. Another hook, which records how long Claude worked, is installed
only where you ask for it.

## The loop

```
you ──▶ Claude: ready ▶ understand ▶ build ▶ check ──▶ Codex ──┐
                                 ▲                             │
                                 │                             ▼
                                 └── fix, or dispute ◀── findings ── PASS ▶ merge ▶ learn
```

1. **Ready.** Before any work, the install moves to the newest release and the reviewer is
   proven to answer, to be unable to write, and to be unable to read outside the copy it is given.
2. **Claude** reads the task and the code, makes the smallest change that meets the goal, and
   runs the project's check once before review, giving the reviewers the last lines it printed. A
   fix made during the review runs the tests of what it touched and the project's lint; the full
   check runs again on the commit that ships, in the pull request's CI where the project's CI
   runs it. In a stack that is the top layer's, which holds every layer below it.
3. **Codex** is the quality gate. It reviews the change independently and read-only, working
   from a copy of the tracked files, and replies in a fixed JSON shape: `PASS`, or a list of
   findings. Each finding is **blocking** (a wrong result, a crash or lost data in normal use, a
   security hole, a part of the task not done, a broken project rule) or a **note** (anything
   else that is real), and only a blocking one stops a pass. A blocking finding names its case,
   the input, state or steps in which the change goes wrong, in a field of its own: one that
   leaves it empty is recorded as a note. Another reviewer takes part, beside Codex or in its
   place, only where you name it (see "Who reviews").
4. **Claude fixes or disputes.** A blocking finding Claude agrees with is fixed. One Claude
   believes is wrong is disputed, and then every reviewer rules on it, including one who did not
   raise it. It is dropped only when a majority of all agents says it is not an issue: with Codex
   alone that takes Codex's agreement, and with two reviewers, two of three. Otherwise it becomes
   a note when a majority says it does not block: the votes for a note and for not an issue
   together, Claude's among them. Otherwise Claude fixes it.
5. **Until every reviewer passes.** Nothing ships with a blocking finding open. A change of the
   right size passes in one to three rounds. A review that has gone five without a pass stops, and
   so does one whose third or later round leaves no fewer blocking findings to fix than the round
   before it, since its fixes are making as many problems as they close: no reviewer is asked again, the findings still open go on the change's issue, and the change is
   made smaller and reviewed anew. When the review of the smaller change stops as well, or that of a
   piece the change was split into, it goes to you, with the record of each stop. The owner can set
   another number of rounds for the machine with
   `git config --global baseline.maxRounds <n>`. Each note gets an outcome before the change ships: fixed when that is cheap and
   plainly right, filed as an issue when it is real work, or left with its reason. The notes and
   their outcomes go in the pull request's body, and `baseline approved` refuses while one has
   none. Round 1 shows the reviewers the whole change. A later round shows them only what changed
   since the round before, and they may raise only an earlier finding that is not fixed or a
   defect in what changed or caused by it elsewhere. A pass is for one exact tree, and `baseline approved` confirms the
   commit being shipped is that tree, or, on a layer of a stack whose layer below has moved, that
   it adds to the layer below exactly the patch that passed.
6. **The pull request's own reviewer decides too.** Where Codex reviews a repository's pull
   requests on GitHub, `baseline pr` waits for its verdict on the exact commit that was pushed:
   a thumbs-up, or findings to fix or answer. A verdict on an earlier commit never counts, and
   nothing merges before it passes. A review that Codex could not complete is asked for once more
   by itself. When that one fails too, the command ends without a verdict and prints the line that
   asks for another.
7. **Claude learns**, and so do the reviewers (see "Learning").

The outcome of a review is `PASS` or `FAIL`. A reviewer that gives an unusable reply is asked
again, three times. If it still cannot answer, that is a `FAIL` with its cause named, to be fixed
like any other failure. Where Codex's or Gemini's CLI says its quota is used up, that reviewer
is not asked again: that is a `FAIL` at once, and it goes to you with what the CLI said. It is never counted as a pass.

**What reviews use.** Every reviewer asked in a round adds one line to a record kept on your
machine, outside every project: `.git/baseline-usage.jsonl` in the clone your install points at.
The line holds the time, the project, the branch, the round, the size of the prompt, the tokens
the reviewer's CLI reported, how long it took, its verdict, the number of findings and the
attempts, and where the CLI says how its tokens divide (Codex does), the input, cached input,
output and reasoning tokens as well. It holds no code and no finding text. Each round ends with
what its review has used so far, and `baseline usage` prints the rounds and tokens by day and by
project, over the last seven days or `--days <n>`. Once the reviews on your machine have used
2,000,000 tokens in a local day, counted from that record, a round asks no reviewer: it says what
the day used and by which projects, and that goes to you. A run that keeps going (see
"Issues and stacked pull requests") waits instead. The cap lifts at midnight, local time.
Only you set another cap, for every day or for one day:
`git config --global baseline.dailyTokens 3000000`, or
`git config --global baseline.2026-12-16.dailyTokens 3000000`.
A review's own files, the prompts, replies and logs of its rounds, are kept after the branch's
next review passes, or the review stops or starts over: in `baseline-review.kept` in the
project's git directory, until a later review there finds them kept more than 14 days ago and
removes them.

**A question instead of a change.** `baseline research` puts questions to the same reviewers, each
with the answers to choose from and the findings gathered for it. Claude's own answers are handed
to the command first, and no reviewer is shown them or another reviewer's. A question comes out
`agreed` where Claude and every reviewer chose the same answer, `cannot tell` where every one of
them said so, and `split` where they differ in any way. There is no majority and no second round.
A split is a result and not a failure: it comes with each side's choice and reason. A finding can
name where its source's text is: a file that holds the page as it was fetched, or a tracked file of
the project. The command looks there for the words the finding quotes before it asks anyone. Found,
the finding is sent with the lines around them. Not found, it is not sent, and the output names it.
With nowhere to look, it is sent as unconfirmed, and counts as opinion at most. What a reviewer is
sent is the questions with those findings, and a copy of the tracked files as in a review. A call is
recorded like a round, marked as research, and counts against the same daily cap. Its own files are
kept in `baseline-research` in the project's git directory, until a later call finds them more than
14 days old and removes them.

**What sessions take on a Mac.** `baseline load` prints, for each project with an open Claude
session, how much memory its sessions hold, in how many processes, and which of their commands
holds the most, with how long ago it started. After that come the rest of the machine and the share
of memory the kernel counts as left. macOS itself counts all of it against the app the sessions run
in, so there the projects cannot be told apart. Memory is the physical footprint, as in Activity
Monitor: the resident size that `ps` shows leaves out compressed and graphics memory. A process
that no open session started counts to the rest of the machine, and a reading that fails is named.

**The guard.** On a Mac a guard runs by itself while sessions work: each shell command of a session
sees to it that one is there, and it ends once no session has run a command for half an hour. To
turn it off, set `git config --global baseline.memoryFloor 0`. It watches the share of memory
the kernel counts as left. When that falls to the floor, 25 percent, it pauses every command of the open Claude
sessions, sees what each of them holds, and stops the one that holds the most with everything it
started: it asks first, and kills what is left after three seconds. The others go on, and so they
do when the guard itself is killed in between. It never stops a command that holds less than 1 GB,
nor anything that is not a session's command: not Claude itself, its MCP servers or its hooks, not
the app the sessions run in, not your browser, and not what a command left running in a session that
has ended since. It cannot promise that the machine never goes down: memory can go faster than any
guard looks, and what is not a session's command can use it up as well. The session whose command it
stopped is told, because Claude Code itself says only that the command failed: a hook answers the
next shell command of the agent that had started it with when that one, or what is left of it, started, its largest process,
how much it held and what the Mac had left, and never with its text, which can hold secrets. That one
command is not run, and can be run again. Every agent of the session that ran the same command is
told, and where none is known to have, every one that has run a command. Only you set another floor,
for the machine: `git config --global baseline.memoryFloor 20`. A project's own setting is not read.
`baseline load` says whether a guard is running, and `baseline load --days <n>` prints what it recorded over the last days: by project the most one
command held, each command it stopped, and the lowest level the machine reached. The record is kept
on your machine, outside every project, and holds no command's text: `.git/baseline-memory.jsonl` in
the clone your install points at.

## What gets installed

| Piece | Where | What it is |
|---|---|---|
| Rules | `~/.claude/rules/baseline.md` | The page Claude follows in every project |
| Shared lessons | `~/.claude/rules/baseline-lessons.md` | Lessons that hold in every project |
| `/plan` | `~/.claude/skills/plan` | Splits a request into issues, one per reviewable layer, and sizes existing ones |
| `/research` | `~/.claude/skills/research` | Finds the best-supported way to build a request, and judges existing issues against the project's goal |
| `/implement` | `~/.claude/skills/implement` | An issue, or a stack of them, from request to merged change |
| `/peer-review` | `~/.claude/skills/peer-review` | The review loop and the learning step, usable alone |
| `/adopt` | `~/.claude/skills/adopt` | Sets a project up |
| `/release` | `~/.claude/skills/release` | Cuts a release of a project that has them |
| `/next` | `~/.claude/skills/next` | Says what to do next: the issue to build, a release, or nothing |
| `baseline` | `~/.claude/baseline/bin/baseline` | `ready`, `review`, `research`, `approved`, `pr`, `usage`, `load`, `guard`, `answer`, `next`, `update`, `doctor`, `version` |
| Settings | `~/.claude/settings.json` | One update hook, the hook that hides keys from sessions, on a Mac the hook that starts the memory guard and tells a session what it stopped, the entries that let `baseline` run with no prompt, and the hooks that record Claude's time where you turned that on |

The files are symlinks into one clone of this repository. Nothing is installed for Codex or
Gemini: they are handed a prompt when a review runs.

Where Pi is installed, work can start in a Pi session too. The installer links the same files into
Pi's agent directory (`~/.pi/agent`, or `$PI_CODING_AGENT_DIR`), once that directory exists: the
rules as its `AGENTS.md`, the shared lessons as its `APPEND_SYSTEM.md`, and each skill under
`skills/`, where Pi offers it as `/skill:implement` and so on. A file of yours already at one of
those paths is reported and left alone, and so is any other instructions file of yours there
(`AGENTS.override.md`, `CLAUDE.md`): Pi reads only one. Pi reviewing, where it is named, reads
none of them.

The installer removes only the links it makes, each known by its name and exact target, and those
baseline v3 made. Any other link is yours, wherever it points, and is left alone.

**No prompts.** The reviewers' CLIs cannot start inside Claude Code's Bash sandbox. The installer
therefore adds `baseline ready|review|research|approved|pr|answer|next|usage|load|doctor` to
`sandbox.excludedCommands` and to `permissions.allow`, so those commands run outside the sandbox
without asking, in default and in auto mode. Nothing else is opened up.

The baseline cannot pre-approve a project's own commands (its check, `git push`, the host's CLI),
because it does not know them. A run with no prompts at all therefore needs Claude Code's auto
mode as the default permission mode, and `baseline ready` refuses to start work without it.

**Keys are hidden from sessions.** When a command prints a key or a file shows one, a hook puts a
mark in its place, such as `[key hidden: ACME_TOKEN]`, before Claude sees it. The copy Claude Code
stores of a long output is cleaned as well, up to 8 MB. A key is known by its beginning (`sk-`, `AIza`, `ghp_`,
`xoxb-` and others, and the first line of a private key) or by the name before it, one with key,
token, secret, password or the like in it. In a file or a diff only what looks like a key drawn by
chance is hidden, because Claude edits files with what it saw there. A command with `cat`, `grep`,
`head` or the like in it counts as showing a file, `printenv | grep ACME` too.
`git config --global baseline.hideKeys false` turns this off at once for every project on this
machine, and `~/.claude/baseline/install.sh` then takes the hook out. A project's own setting is not
read.

It catches most keys and not every one, so a key does not belong where a session can read it.
"Keys", below, says how to close a file. What stays visible:

- a key that has neither such a beginning nor such a name, in a file a password made of words, and a
  private key that is cut off within its first line;
- a password that reads as something else, such as digits alone, a path or the name of a variable
  (`$ecret`);
- a password shorter than eight characters, except where a command that shows no file prints it as
  `printenv` does, on a line that starts with its name and an equals sign (`ACME_PASSWORD=...`);
- the output of a command that failed: Claude Code lets no hook change it, and the session gets a
  note that a key was shown and under which name;
- a command you type with `!`, and a file you attach with `@`;
- the text of a command itself, and what a command watched with `Monitor` prints;
- the results of MCP servers, and of every tool but `Bash`, `Read` and `Grep`;
- telemetry you turned on, which takes the output before the hook runs;
- what other agents see, a reviewer's CLI and Pi among them;
- what is in logs already;
- an output for which the hook could not do its work, and the stored copy of one over 8 MB: a line in
  `~/.local/state/baseline/hide-keys.log` then says why.

Where another hook, of a project or a plugin, replaces the output of the same call, Claude Code
keeps only one of the two, and a key can show again.

What a reviewer is sent is the patch and a copy of the tracked files, placed outside the project.
Untracked and ignored files are never sent. A file nobody writes by hand is in the copy but not in
the patch, where it is named with its line counts: a binary file, a lockfile of a well-known name,
and a file marked `linguist-generated` in `.gitattributes`, which `/adopt` does for the generated
files it finds. A change to `.gitattributes` itself is always in the patch. A change larger than
`/plan` allows a layer, over 1,000 changed lines with those files not counted, is refused before
any reviewer is asked, unless the owner's request lets that review through (`--large`). Codex runs in
its own read-only sandbox, without your apps, plugins or MCP servers, and without your Codex rules
files, whose allow rules run a command outside that sandbox. Gemini runs with its shell, file-writing
and MCP tools denied, and Pi runs with its four read tools and nothing else. None of them can change
anything, here or in a connected service.

A reviewer can read the copy it is given and, of the rest of your disk, only the system's own
programs, libraries and settings (on macOS also `/Applications`) and its own program: not your home
folder, your other projects or the temporary folder. Codex's sandbox is that fence, for all three.
Gemini's program also reads and writes its own state and settings (`~/.gemini/antigravity-cli` and
`~/.gemini/config`), and on macOS reads the login keychain, which holds its sign-in, encrypted; the
tool its model reads files with is denied both. Pi's program is given its key and a folder made for
the run, and none of yours. The fence is tried for real before work starts and by `doctor --probe`:
the reviewer is asked to read a file beside the copy and one in your home folder, the same is tried
without it, and it is a fault when either can. What Pi is sent goes to the host that serves its
model for your OpenRouter account.

## Install

You need Claude Code, `git` 2.34 or later with OpenSSH's `ssh-keygen` 8.2 or later, `jq`, `perl` at
`/usr/bin/perl`, and the `codex` CLI 0.180.0 or later, signed in where Codex reviews, which it does unless you name
others. Two more reviewers are there for
when you name them, and each needs its CLI only then: `agy` (the Antigravity CLI, which is how Gemini is reached), and `pi`
signed in to OpenRouter, which reviews with Kimi K3.1 Pro and is billed per token on your OpenRouter
key. Works on macOS and Linux (WSL included), with any bash from 3.2.

```bash
git clone https://github.com/BWBama85/ai-dev-baseline ~/Code/ai-dev-baseline
cd ~/Code/ai-dev-baseline
./install.sh
~/.claude/baseline/bin/baseline doctor --probe
```

`doctor` also checks that Claude Code is configured to start in auto mode
(`"permissions": {"defaultMode": "auto"}` in `~/.claude/settings.json`). The installer does not
change that setting for you: how much Claude may do unasked is your decision.

Where `CLAUDE_CODE_TMPDIR` in that file moves Claude Code's temp folder, list the folder in
`sandbox.filesystem.allowWrite` as well. Otherwise a session that is running when you set it may be
unable to write there, and its sandboxed commands fail. With the sandbox on, `baseline ready` prints a
note while neither the folder nor one above it is listed.

A file of yours at a path the installer wants is reported and left alone. `./uninstall.sh` removes
exactly what was added.

## Projects

**A new project.** Open it in Claude Code and run `/implement <what to build>`. Its first step
sees the project is not set up and runs `/adopt`, which adds one block to `AGENTS.md`:

```markdown
<!-- baseline:start -->
## Baseline

- Check: `npm test`
- Versions: latest stable
- Merge: auto
- PR review: codex
- Release: none
- Issues: planned
- Setup: 5

### Lessons

<!-- baseline:end -->
```

That block, plus an `@AGENTS.md` line in `CLAUDE.md`, a `linguist-generated` mark in
`.gitattributes` for each generated file it finds, and the CI changes below, is the whole
footprint. `AGENTS.md` is the one instruction file Claude, Codex and Gemini all read. No config
file, state directory, per-project hook or CI is added. Where the project already has CI on
GitHub Actions, a workflow of a plain shape is changed so that its jobs have a time limit, a newer
push to a pull request stops the run on the older head, and a merge is not run in full again where
GitHub's records show that the same workflow passed the merged pull request's head and that what
that run tested had the exact tree that landed; a push those records do not cover runs in full. For
that, the workflow's first checkout step is named after the commit it checks out. In a stack of pull
requests only the top one runs the suites, which hold for every layer below it. A lower one's run
reports success without them and names the pull request that runs them. One whose place in a stack
GitHub's records do not show runs them itself. In a workflow with a matrix, or with a job that calls
another workflow, every pull request of a stack runs them where the default branch requires a check
that such a job would not report when skipped, or where `/adopt` cannot read what is required, and
`/adopt` files that as an issue. Any other workflow is left as it is and named
in `/adopt`'s report. Removing the block, the `@AGENTS.md` line and any `linguist-generated` lines it added, and reverting those workflow
changes, undoes it.
What `/adopt` and `/plan` put in the project's tracker, below, stays there.

On an adoption and on every refresh, `/adopt` also times the project's check and, where the host
keeps them, its recent CI runs on pull requests, and compares the project with each standard in the
"CI" section of `rules/baseline.md`. Each one that the project misses, and that `/adopt` does not
fix itself, is filed in the project's tracker as a planned issue, with what was measured and what
must still be checked afterwards. A gap is not filed where an open issue covers it, or where the
project's own instructions settle it with a reason. With no tracker, the report lists the gaps.

A project with a command that runs only the tests of what changed can add
`- Check changed: <command>` after `Check`: a fix made during a review then runs that, and the
full check runs before the first round and on the commit that ships.
A block can also start with a `- Goal: <text>` line: what the project is for, who it is for, and
how it earns or saves money where it does, in a sentence or two and never a description of the
code. It is optional: `/adopt` writes it only where your request says what the project is for, in
your words, and keeps it exactly as it is on a refresh.

Once the adoption has merged, `/adopt` runs `/plan` over the project's open issues, so that each is sized
for a stacked pull request before anything builds it, and then adds the `Issues: planned` line
as a second small change. A project with no tracker gets `Issues: none` straight away.

`Setup` records which version of the setup `/adopt` wrote. When a release changes what `/adopt`
puts in a project, `baseline ready` and `/next` tell every project set up before it to run
`/adopt` again, which brings it up to date. `/implement` runs that refresh before new work, as a
change of its own. Work already started is finished first, and where you merge the refresh
yourself (`Merge: manual`), new work goes on while it waits for you.

**Who reviews.** Codex, unless one of two things names the reviewers. Each is a full list:
`codex,gemini` is Gemini beside Codex, and `gemini` alone is Gemini in its place.

| For | How | Example |
|---|---|---|
| Every review in a project | a setting, made once in the project | `git config baseline.reviewers "codex,gemini"` |
| One piece of work | on the request that starts it | `/implement 123 --reviewers codex,gemini` |

The request wins over the setting for that work. The setting lives in the project's git
configuration on your machine, shared by all its worktrees, and not in its files: no change can
choose its own reviewers, and neither can an issue, a comment or a pull request.
`git config --unset baseline.reviewers` goes back to Codex. `baseline ready` prints who reviews
and which of the two said so.

**An existing project.** The same thing happens the first time work starts there. A project that
used baseline v3 also has its v3 files removed in that change (`agents.toml`,
`.ai-dev-baseline/`, `.claude/scripts/`), with the check command carried over.

**Every project, every time work starts.** `/implement` begins with `baseline ready`. In a few
seconds it fetches the newest release of the baseline and installs it where it is signed (see
"Signed releases"), re-proves the reviewer if anything about it has changed or twelve hours have
passed, and reports whether the project's setup is current. When a release changes what `/adopt` puts in a project, this is where
a project set up before that release is told to run `/adopt` again, as `Setup` above says. Work
in progress is not interrupted: the check happens when new work begins, and while a review is
between rounds anywhere on the machine, a new release waits.

`Check` is whatever tells you a change did not break this project:

| Project | Check |
|---|---|
| Rust game | `cargo test && cargo clippy -- -D warnings` |
| PHP website | `composer test` |
| Android app | `./gradlew testDebugUnitTest lint` |
| iOS app | `xcodebuild test -scheme App -destination 'platform=iOS Simulator,name=iPhone 16'` |
| Servers with Ansible | `ansible-lint && ansible-playbook --check site.yml` |
| A server managed by hand | `none: state the change, dry-run it, verify the service afterwards` |

## Keys

The best place to stop a key is the file it stands in. In a project, `baseline doctor` names each
file that by its name usually holds keys (`.env`, `*.pem`, `credentials.json`, `wp-config.php` and
others), there and in the folders above it, up to your home folder, and says whether a Claude Code
session started in the project's folder can read it. It opens none of them. Folders of installed
packages (`node_modules`, `vendor`) and files named as an example (`.env.example`) are left out. It
knows the rules in your own settings and the project's, not managed ones, and calls a file open
where it is not sure of a rule.

**Closing a file.** Two rules close a `.env` in the project's folder. They go in the project's
`.claude/settings.json`, or in its `.claude/settings.local.json` for you alone:

```json
{
  "permissions": { "deny": ["Read(./.env)"] },
  "sandbox": {
    "enabled": true,
    "allowUnsandboxedCommands": false,
    "credentials": { "files": [{ "path": "./.env", "mode": "deny" }] }
  }
}
```

The first closes the file to Claude's file tools, the second to the commands in its sandbox and to
every program they start. With both, `cat`, `Read` and a script that opens the file by itself all
fail. Some things to know:

- Without `"allowUnsandboxedCommands": false`, Claude may run a command that failed once more
  outside the sandbox, and a script then reads the file. With it, a command that cannot work in the
  sandbox needs an entry in `sandbox.excludedCommands`, and what is excluded there can read the file.
- To commands, `./.env` is that one file. `./**/.env` is every `.env` in the project.
- For a file above the project, write `Read(~/code/.env)` and `~/code/.env`, in
  `~/.claude/settings.json`. Outside your home folder the first takes two slashes and the second
  one: `Read(//srv/.env)` and `/srv/.env`.

**Where every command of the project loads the file,** closing it stops them all. Move the keys into
a file of their own, such as `.env.keys`, close that one, and have the program load it only where it
can read it: `if [ -r .env.keys ]; then . ./.env.keys; fi` in a shell script. In another language, go
on without the file where opening it fails as missing or as not permitted. Claude's commands then
run without the keys, and yours with them.

**Using a key without seeing it.** Where a session has to call a service, put the key in a variable
of the shell you start Claude Code from, and this in `~/.claude/settings.json`, the only one of the
three files in which Claude Code honors it:

```json
{
  "sandbox": {
    "enabled": true,
    "credentials": {
      "envVars": [{ "name": "ACME_TOKEN", "mode": "mask", "injectHosts": ["api.acme.example"] }]
    },
    "network": { "tlsTerminate": {}, "allowedDomains": ["api.acme.example"] }
  }
}
```

A command in the sandbox that prints `ACME_TOKEN` shows a stand-in, and the sandbox puts the real key
into HTTPS requests to the hosts named in `injectHosts`. Name them: without that list the key can go
to every host the sandbox allows. Claude Code calls `tlsTerminate`, which this needs, experimental. A
command that runs outside the sandbox gets the real key.

## Issues and stacked pull requests

Work is tracked as issues, and one issue is one layer: one branch, one pull request, one review.
A reviewer shown one small change finds what is wrong with it. Shown a large one, it finds
something different every round and the review does not settle. So larger work is split first.

- **`/plan`** turns a request into issues sized for review: one concern each, under about 300
  changed lines, each leaving the project's check passing, ordered by what depends on what. A
  layer that must touch six or more files is split too, or, where it cannot be, its issue says
  what done means for each part of it. More than one layer gets a parent issue with the layers as its sub-issues, each blocked by the one
  before. Every issue it files carries its mark, the label `planned`, and, where the project
  cuts releases, goes in a release goal: an open milestone named for a version. Asked for the project's existing issues, it goes through
  every open one and sizes it, splits it, closes it or lists it. `/implement` runs it for you when
  you give it plain text, or an issue that does not carry the mark: it builds nothing else.
- **`/implement <issue>`** builds one layer per issue. Several layers become a stack of pull
  requests, GitHub's own (`gh stack`): each pull request is based on the one below it and shows
  only its own layer. Each layer is reviewed against the layer below, locally and by the pull
  request's reviewer, and CI and branch rules apply to every layer as if it targeted the default
  branch. The pull requests are opened together, once every layer has passed its local review, so
  that a workflow `/adopt` has set up runs its suites once for the whole stack, on the top layer,
  apart from the cases that "Projects" above names.
- **The stack merges whole**, bottom first, in one step, once every layer has passed its review,
  its pull request's reviewer and CI, and Claude has seen that the suites ran on the top one. Squashed, each layer lands as its own commit, and its issue
  is closed.
- A fix to a lower layer is made on that layer. `gh stack` then rebases the layers above it and
  force-pushes them with a lease, which is the one force push the rules allow. A layer above that
  still adds exactly the patch that passed keeps its pass; one whose own patch changed, as
  resolving a conflict can change it, is reviewed again.

On a host without stacked pull requests the layers land one at a time.

**A run that keeps going.** `/implement <issue> --continue <n>` builds the issue, then up to `n`
more pieces of work, each the one `/next` offers, and cuts a release when one comes up.
`/implement --continue <n>`, with no issue, takes up to `n` pieces of work, from the first.
`/implement milestone <name>` builds every open issue in that release goal. Once the goal has no
open issue left it cuts the goal's release, whatever is started outside the goal. It ends without
the release only where another session has started that release, a step of it needs you, the
project cuts no releases, nothing has merged since the last release, or an earlier goal still has
an open issue, and then says why and what `/next` offered instead. Only your request starts a run. It stops at its bound, when nothing is left, or at
anything that needs you, and says how to carry on. Where the daily cap on review tokens is
reached, it tells you so, waits for the cap to lift at midnight and goes on by itself, as long as
its session stays open. If the session ends first, the same request, run again, takes the work up
where it stands. If you raise the cap meanwhile, tell the session to go on. In T3 Code each piece after the first starts
in a thread of its own, and the finished thread is settled once the next one is running.

A run does not touch the checkout you started it in while a piece is being built. Before it cuts
a release, and when it ends, it brings that checkout up to the host's default branch, by
fast-forward only. Where the checkout is on another branch, has uncommitted or untracked files, or
cannot be fast-forwarded, it is left exactly as it is, and the report says which of these it was
and gives the command that updates it. A release procedure of the project's own that needs the
default branch checked out is run there, once the checkout is up to date. Beyond that, a run
changes nothing in it.

## Research

Most requests need no research: the request and the code are enough, and `/plan` settles the rest.
Use `/research <what is wanted>`, or ask `/plan` to research as well, when they are not: when the
answer depends on what the official documentation says today, or on what others have measured.

Claude reads the project first and looks outside it only for what the project cannot answer. It
writes down each finding with its source and the words it rests on, and lists the ways the request could be built, with what speaks
for and against each. It and every reviewer then choose one, none seeing another's choice. Where
all chose the same, that way goes to `/plan`. Where they differ, or cannot tell, the work is
planned on Claude's choice, and the issue says what each of the others chose and why. What was found is in the issue, under
`## Research`.

Research answers how to build what you asked for, not whether to: where the evidence says a
request should not be built, the report and the issue say so, and it is planned all the same. Only
your request starts it.

**Existing issues.** `/research all issues`, or `/research` with issue numbers, asks of each one
whether it is worth building, for whom and how soon. The first goes through every open issue that
carries none of research's labels, so run again it takes only what is not yet judged. The second
goes through the issues you name, labelled or not. Either way a parent and its layers are judged
once, on the parent, and some issues are not judged: a closed one, one of another repository, one
whose work is already on the default branch, one that is not work to build, and one that research
closed and you reopened.

Each is judged against the `Goal` line of the project's block. Where the block has none, Claude
writes the line, from your request's words where they say what the project is for and otherwise from
what the project says about itself, and lands it as a reviewed change before it judges anything.
With `Merge: manual` it stops there: merge that pull request, then run `/research` again.

Claude and every reviewer each choose to build it now, to build it later or to set it aside, none
seeing another's choice. Each issue judged gets a comment with the reasons and the sources, and one
label, or, on a host without labels, the same words in the comment's first line:

| Label | Meaning |
|---|---|
| `research: now` | Every agent would build it now. Where the project has release goals, it goes in the current one, unless it is in a later one already. |
| `research: later` | Every agent would build it, and not all of them now. It is taken out of the current release goal. While work on it has not started, `/next` offers it after the rest of its release goal, or of the issues in none, and no later than an issue it blocks. |
| `research: set aside` | Every agent set it aside, and research closed it. |
| `research: undecided` | The agents differ or cannot tell, or the issue is not research's to close. It is yours to decide, and the report puts it first. |

Research closes an issue that every agent set aside, as not planned, unless work on it has started
or an open issue waits on it. Expect some of these to be wrong: the report lists each with its
reason and the command that reopens it. A parent's open layers in the same repository are closed
with it, and the report has the command for each of those as well. Reopening the issue overrules the close: nothing else on
it was changed, and research leaves it alone until you take the label off. Any other label you
overrule by changing it.

## Releases

Merging and releasing are separate. `/implement` merges reviewed work into the default branch;
a project that cuts releases ships when you say `/release`, or when a run you asked for reaches
one. The `Release:` line of its block says how:

| Line | Meaning |
|---|---|
| `Release: none` | A merge is how the project ships. |
| `Release: tag` | A version tag on the default branch is the release. |
| `Release: see <file>` | The project has its own release procedure, and `/release` follows it. |

With `tag` and with `see <file>`, `/release` needs a green default branch. Where it is red, the fix
lands first, through `/implement` and as a change of its own.

With `tag`, `/release` checks that something has merged since the last tag, and chooses the version
from what changed. It reads the project's README, and
the documentation the README links to inside the repository, against what the release holds, and
lands the version, the changelog entry and the corrections the README needs through the same
review as any change. Then it tags the exact merge commit, or, where that commit fails CI (or the
project's check, where no CI runs for it), the first one after it on the default branch that
passes. Where none has passed once their CI has finished, it lands the fix first. It tags only a
commit the README describes, and waits for whatever the tag starts (a build, a deploy): a failure
there is fixed in a new patch release. Where the host has releases and the tag has none yet, it
publishes the release, with the changelog entry as its notes, or the pull requests merged since the
last release where the project keeps no changelog. A tag is never moved or deleted: a release that
turns out wrong is followed by a patch.

A project whose release needs more than that (a build script, an artifact, a migration step)
keeps its own procedure in its own repository. `/adopt` records it as `see <file>` and leaves it
exactly as it is.

The baseline is released the same way. "A new release" of it is a `v*` tag with no hyphen on
this repository, and each install moves to the newest one when work next starts on its machine
(`baseline ready`), after any review in flight there has finished.

### Signed releases

An install moves only to a release whose tag is signed, under its own name, by a key it trusts:
one in the `allowed_signers` file of the release it is on now. So someone who takes over the GitHub
account, or gets a token that can push a tag, cannot run code on your machine through an update.
The first clone is trusted as it arrives. The update names the release it installed and the
fingerprint of the key that signed it.

Any other release is refused: one with no signature, one signed by another key, one whose
signature is not an SSH one, and one published under another release's name. Nothing of it is run,
the install stays on the release it has, and work goes on there. The refusal is shown when a
session starts and by `baseline ready`, with the reason, until a newer release that is signed
takes its place. No setting turns the check off. It needs `git` 2.34 or later and OpenSSH's
`ssh-keygen` 8.2 or later: with an older one, every release is refused.

**When a release is refused,** find out whether the baseline's owner made it. If they did not, the
account or a token is in other hands: that comes first. Then the tag is deleted on GitHub, and in
each clone that has fetched it (`git tag -d vX.Y.Z`), because a fetch does not take it away. If
they did, because the signing was forgotten, the next release, signed, is taken as usual, or this
one is installed by hand, in the clone `~/.claude/baseline` points at:

```bash
git fetch --tags
git checkout --detach vX.Y.Z
./install.sh
```

**Replacing a key** is an ordinary release. Add the new key's line to `allowed_signers` and sign
that release with the old key. From the next release on, sign with the new one, and take the old
line out. An install trusts the new key only once it is on the release that brought it, so a
machine that missed that release refuses the later ones: install the newest there by hand.

**When the key is lost,** no release can be signed that an install will take. Make a new key, put
it in `allowed_signers` in place of the old one, cut a release, and install that release by hand, as
above, on every machine. Later ones are taken as usual. A key someone else may have is replaced
the same way, by hand on every machine, since a release signed with it is still accepted until
then.

A fork that makes its own releases puts its own key in `allowed_signers`.

## Recording Claude's time

Off unless you turn it on. Where you do, the start and the end of each of Claude's turns, and the
moments it had to wait for you, are written to a file on your machine, which a time tracker can
read. The baseline sends it nowhere itself.

Turn it on once for the machine, and then name each project that is to be recorded. A project with
no `timeClient` or no `timeProject` is not recorded, and neither is a session started outside a
git repository.

```bash
git config --global baseline.timeRecording true
~/.claude/baseline/install.sh                    # adds the hooks

cd ~/Code/some-project                           # then, in each project to record
git config baseline.timeClient "Example Ltd"
git config baseline.timeProject "website"
git config baseline.timeGapMinutes 15            # optional: 10 unless set
```

These settings live in git's configuration on your machine and not in the project's files. All the
worktrees of a project share them. The project is the one the session was started in, wherever
Claude goes from there.

To stop recording one project, run `git config --unset baseline.timeClient` in it. To stop
everywhere, run `git config --global --unset baseline.timeRecording`, which takes effect at once,
and then `~/.claude/baseline/install.sh`, which takes the hooks out. `./uninstall.sh` takes them
out too. What was recorded stays until you delete it.

Each event is one line of JSON in `~/.local/state/ai-time/events.jsonl`:

| Key | Value |
|---|---|
| `v` | `1` |
| `id` | Unique to the line |
| `ts` | When, in milliseconds since 1970 |
| `kind` | `turn_start`, `turn_end` (finished, failed or interrupted), `session_end`, or one of the kinds below |
| `agent` | `claude` |
| `session`, `turn` | Claude Code's ids for the session and the prompt, the second empty where there was none |
| `interactive` | `false` for `claude -p`, otherwise `true`, an app built on the Agent SDK included |
| `client`, `project`, `gap_minutes` | Your settings |
| `transcript_path` | Where Claude Code keeps the session's transcript |

A turn can have more than one `turn_end`, where a hook of yours sent Claude back to work, and has
none where Claude Code was closed in the middle of it. A `claude -p` that an app's own session
starts counts as that app's, because Claude Code reports it so. An interrupted turn is recorded
from Claude Code 2.1.335 on.

These show where Claude was waiting for you and not working:

| `kind` | When | Also holds, where Claude Code gives it |
|---|---|---|
| `tool_start` | Claude calls a tool | `tool`, the call's id, and `"asks_user": true` where the tool is a question to you or a plan to approve |
| `tool_end` | The tool finished or failed | `tool`, and `duration_ms`, how long it ran without the wait for your permission |
| `permission_request` | Claude Code asks for your permission, or refuses a call because nobody is there to ask | |
| `elicitation_start`, `elicitation_end` | An MCP server asks you for something, and the answer | `elicitation`, the question's id |

They are written in the background, so that no tool waits for them, and two that happen close
together can land out of order. A tool call you refuse, or cancel, has no `tool_end`.

Never recorded: your prompts, Claude's replies, the text of an error, and a tool's name, input or
output, or the name of an MCP server, its question or your answer. `transcript_path` is for use on
this machine only: it holds your user name and the project's directory, and the file it
points to holds the whole conversation, so a tracker that sends events anywhere leaves it out. What
could not be recorded is noted, without any of that text, in `errors.log` beside the events.

**Starting your tracker.** Where you name a command for the machine, the baseline starts it after
a turn's start or end or a session's end is recorded, and knows nothing about what it does:

```bash
git config --global baseline.timeSink "/path/to/tracker sync"
```

It runs in the background, with `sh`, from your home directory, and Claude never waits for it. It
is started when it has not been started in the last 15 minutes, and at the end of every session
whenever that was. Events of two sessions in the same instant can each start it, so it has to bear
running twice at once. It can outlive the session that started it. What it prints is dropped, and what it writes to its error
output goes to `errors.log`, with a line that says so where it fails. Only the machine's setting
counts: a command in a project's own git config is never run. Anything that leaves your machine is
sent by that command and not by the baseline. `git config --global --unset baseline.timeSink` stops
it, and events are still recorded.

Only Claude's turns are recorded. The reviewers work inside them, so their time is already counted.

## Current by default

Every language, runtime, framework and package is the latest stable release unless the project's
block says `Versions: LTS` or pins something. Claude looks a version up when it adds or upgrades
one (the package registry, endoflife.date, the ecosystem's own outdated command) and never takes
it from memory. Every review prompt carries today's date, and the reviewers check the change for
anything outdated, deprecated or superseded.

## Learning

- **From Claude's mistakes.** Claude makes a mistake it fixes hard to repeat as `/peer-review`
  step 3 says, with a test, a check or a line under `Lessons` in the project's block, and writes
  nothing for a one-off slip. A lint rule or any other check of a whole class of mistake waits
  until that class comes up in the project a second time, since every check is code to test and
  keep up. Then a rule the project's linter already has is turned on before one is written, and
  a rule written by hand says what to do instead.
- **From the reviewers' mistakes.** A finding the majority dropped was a reviewer's error. When
  the same kind comes back, it becomes a lesson that starts with `Review:`.
- **Shared with every agent.** The lessons sit in `AGENTS.md`, and every review prompt includes
  them, so the reviewers work from the same list Claude does.
- **Shared with every project.** A lesson that holds everywhere is filed as an issue on this
  repository, lands in `rules/lessons.md`, and reaches every project with the next release.
- **Kept short and specific.** Twenty lines per list, changed one line at a time: a lesson is
  added, changed or deleted, never merged with another, and a full list loses its least specific
  line. A lesson is also deleted once a check enforces it, or once the code it was about is gone.
  A new one says when it applies and where it came from.
- **From the tools moving on.** Claude Code, Codex, Antigravity and Pi ship new versions most weeks.
  Once a day a scheduled workflow in this repository (`.github/workflows/watch.yml`) reads each
  one's newest stable release and lists the new ones in a single GitHub issue, "Agent CLI
  releases to review", saying what in the baseline depends on each. `/implement <that issue>`
  reads the release notes, changes what needs changing, and puts each release in one of four
  classes: Break, Default shift, Candidate or Noise. A Break and a Default shift are handled
  before the issue is closed, and one Candidate at a time is tried out in an issue of its own. A
  day with no release does nothing, and nothing is stored in the repository. On each machine,
  `baseline ready` already proves a reviewer again whenever its CLI's version changes.

## Testing, on purpose light

- The project's own check runs once before review, and once more on the commit that ships: that
  is the pull request's CI where the project's CI runs the check, or a local run where it does
  not. In a stack it is the CI of the top layer's pull request, which holds every layer below it. A fix made during the review runs only the tests of what it touched and the project's
  lint. No check runs at the end of every turn.
- Before Claude starts several heavy processes at once (browsers, test runs, builds, mutants), on any
  machine, it starts one and reads what that takes of the free memory. Then it starts no more than
  fit, and counts what runs. A run that was stopped for memory is not started again as it was.
- The baseline adds no CI to your projects. Whatever CI a project has, Claude waits for it and
  diagnoses a failure.
- A project's check and its CI are held to one short set of standards, the "CI" section of
  `rules/baseline.md`: among them, ten minutes at most for the check run locally and for CI on a
  pull request, no tree run in full twice, and no check dropped to be fast. A project's own instructions can set another limit, or settle a point another way with
  the reason. Every review prompt includes the standards.
- `/implement` times the check and the pull request's CI. One that takes longer than the budget is
  filed in that project as a planned issue, unless an open issue covers it already, and the work in
  hand goes on. With no tracker, it is written to a plan file instead. One slow run on a busy machine
  or host does not count.
- Review is done by other models, not by more test machinery. They are asked for concrete defects
  only: no style notes and no wording debates.

## Upgrading from v3

v4 replaces v3 entirely. In the clone your install points at:

```bash
git switch main && git pull --ff-only
./install.sh
```

The v4 installer removes v3's symlinks under `~/.claude`, `~/.codex` and `~/.gemini`, and v3's
five hook entries in `~/.claude/settings.json`, saving the previous settings beside the file as
`settings.json.baseline-backup`. It does not remove anything else v3 wrote. If you applied v3's
command allowlist or sandbox settings and want them taken out as well, run v3's own
`./uninstall.sh` before you pull.

## Working on the baseline itself

See [AGENTS.md](AGENTS.md). `./test.sh` is the whole test suite and takes about three minutes.
