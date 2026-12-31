# Baseline lessons

Lessons that hold in every project. Each one is here because a mistake was actually made and
caught. One line each, written as a rule, twenty at most. A line that starts with "Review:" is
addressed to the reviewing agents. The list changes one line at a time: a line is added, changed
or deleted, never merged with another, and at twenty the least specific line goes. A new line
says when it applies and ends with where it came from, in brackets.

- A tool's read-only or safe mode is proven by trying a write, not taken from its name or its help text.
- Nothing is sent to an outside service unless the owner has put it under version control: never untracked files.
- Parse another program's reply as structured data with a fixed shape, never by searching its prose for a keyword.
- A command that must run without a permission prompt is called bare: no `cd`, no pipe, no redirect, no `$(...)` around it.
- When a third review round raises the same kind of finding, stop patching: simplify or remove the part the findings keep landing on, then review again.
- A path rule (stay inside a base directory, refuse symbolic links) is enforced on every path supplied, the base's own spelling included, and on every component in traversal order, so a trailing `/.`, a later `..` or a link into the base cannot slip past it; containment is decided on resolved paths, and links above the base (macOS's `/tmp`, `/var`) are left alone.
- A shell test helper that updates the suite's pass and fail counters is never fed through a pipe (`printf ... | helper`): a pipe can run it in a subshell (bash does), so its failures are lost and the suite still exits 0. Feed it from a file or a redirect.
- Review: where the task file records that part of the issue moved to another named issue (a split) or was settled by an owner decision, that record supersedes the issue's original text; do not flag the moved or decided behaviour as a dropped requirement.
- A check that depends on what code means (operator precedence, assignment targets, name resolution) uses the language's own parser or compiler, never a hand-written token scan or precedence table.
- When code relies on an outside service's records, probe them in the state the code will meet them in, a merged pull request and not an open one: a service can empty a record once its subject changes state (#796).
- When a script limits how many jobs run at once, the limit is seen to hold, by counting what runs, before anything heavy is started behind it: in a `zsh` script `$(jobs -r | wc -l)` is always 0, so a limit built on it never applies (#897).
- When a command reads a place that can hold a key (a config file, stored settings, the environment), it prints names or lengths and never values: a filter by name (`grep -v KEY`) lets a key through that stands under another name or inside an array, and a mask that matches nothing prints it. A key that was printed all the same is named to the owner in the same turn (#915).
- When a test's teardown deletes files, it deletes only what its setup is known to have made: it can also run after a setup that failed, when a path variable is still empty, and a pattern built from it (`"$dir/*"`) then starts at the root of the disk. The setup records a path only once it has made it, and without a recorded path the teardown deletes nothing (#905).
- When work is built as a stack of layers, each layer corrects, in the project's documents, every sentence and every command that it makes false (the README's `python3 -m <old name>` after a package was renamed), also where a later layer rewrites those documents. A layer for "the docs" at the end of the stack holds what is new to tell, not what the layers below it broke (#923).
