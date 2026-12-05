# Baseline lessons

Lessons that hold in every project. Each one is here because a mistake was actually made and
caught. One line each, written as a rule, twenty at most. A line that starts with "Review:" is
addressed to the reviewing agents.

- A tool's read-only or safe mode is proven by trying a write, not taken from its name or its help text.
- Nothing is sent to an outside service unless the owner has put it under version control: never untracked files.
- Parse another program's reply as structured data with a fixed shape, never by searching its prose for a keyword.
- A command that must run without a permission prompt is called bare: no `cd`, no pipe, no redirect, no `$(...)` around it.
- When a third review round raises the same kind of finding, stop patching: simplify or remove the part the findings keep landing on, then review again.
