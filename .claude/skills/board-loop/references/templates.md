# Templates

Texts the loop posts. `<...>` is filled in; a line in square brackets is a note and is not posted. Every issue body and comment the loop posts ends with `config.signature` (shown as `<signature>`), which marks it as the loop's record rather than a maintainer instruction.

## Run summary (issue, label `loop-run`, title `Loop run <yyyy-mm-dd>`, with ` (second)` and so on when the day already has one)

```markdown
Started: <yyyy-mm-ddThh:mm:ssZ>
Cap: <hours> h, <reviewRounds> review rounds per item
Repositories: <owner/repo, ...>

[`<hours>` is `--hours` of the command that started the run, otherwise `config.caps.runHours`, written with a dot and a leading digit (`0.5`, `12.5`); every tick reads the window from this line.]

## Items

| Issue | Title | Outcome | Pull request | Notes |
|---|---|---|---|---|
| #<n> | <title> | in progress | | started <hh:mm>; repos: <engine, alcops.dev> |

[Outcome becomes `merged`, `parked -> #<q>`, `waiting <pr url>` (the pull request is left for the maintainer) or `skipped (<reason>)`; an item that still says `in progress` when a tick starts is resumed by the resume rule of SKILL.md step 1.]

## Filed

- #<n> <title> (<spin-off | needs-input>, from #<origin>)

## Scratch repositories

- <owner/name> (for #<n>; delete when done with it)

## Siblings cloned to scratch

- <url> -> <path>

## For the maintainer

- none

[The section is created as `- none`; the first task line replaces that line, and the section gets one task line per thing that only this issue records, as it happens (SKILL.md steps 2, 4, 6.3 and 8):
`- [ ] <owner/name>: scratch repository for #<n>, keep or delete`
`- [ ] <card from the executor, for #<n>>`
`- [ ] #<n>: skipped, untrusted author and no trusted comment; accept it with a comment or close it`
`- [ ] <pull request url>: ready, waiting for the merge`
`- [ ] <repo> <branch>: CI red, the run stopped on it`
`- [ ] merge refused: <pull request url>`
A parked item or a spin-off is not listed: its own issue carries it. At the end of the run the issue is closed when no unticked line is left; otherwise it stays open until every line is ticked and the maintainer closes it.]

<signature>
```

At the end, two lines are inserted above the signature:

```markdown
Ended: <yyyy-mm-ddThh:mm:ssZ>
Reason: <no pickable item | run cap | CI on <repo> red | merge refused: <url> | waiting for the maintainer>; merged <a>, parked <b>, filed <c>
```

Then, in this order: the title gets `: <a> merged, <b> parked, <c> filed` appended, the unticked lines of *For the maintainer* are counted, the *Run ended* comment is posted with that result, and the issue is closed when the count is 0 (recipe R4).

## Run ended (comment on the run issue)

```markdown
Ended <yyyy-mm-ddThh:mm:ssZ>: <reason>; merged <a>, parked <b>, filed <c>. <Nothing waits for the maintainer: this issue is closed. | <k> line(s) wait for the maintainer (the task list in the body): this issue stays open until they are done.>

<signature>
```

## Pull request body

```markdown
## Summary

- <one bullet per deliverable>

## Assumptions

- <tier-1 choices, or "none">

## Review

Automated code review (<reviewer model>, `code-review` at effort <effort>).

Round 1: <m> must-fix, <s> should-fix.
- must-fix `<file:line>` <finding> - fixed | open (<evidence>)
- should-fix `<file:line>` <finding> - fixed | open (<reason>)

Round 2: ...

Targeted pass: pending | <result>

Open: none | <finding and the evidence it is not a defect>

[Written before the fixes of every round (recipe R7) and updated after them, so a resumed tick reads where the review stands; `Open: none` closes the rounds.]

## Not exercised

- <criteria not run and why, or "none">

## Filed on the way

- #<n> <title>

Closes #<issue> | Part of #<issue>

🤖 Generated with [Claude Code](https://claude.com/claude-code)
```

## Needs input (issue, type Task, label `needs-input`, Order and Size from `config.filed`)

```markdown
### Found while working on

#<origin> (<title>), board loop run of <yyyy-mm-dd>.

### Question

<the question in one paragraph: what the loop had to decide and why it is not its call>

### Options

1. <option> - <consequence>
2. <option> - <consequence>

Recommendation: <number> because <reason>.

### State

- Branch `<branch>`, pull request <url or none> (draft), checks <green | red: job>, review <rounds, open findings>
- Done: <what is implemented>
- Left: <what waits for the answer>

### Acceptance

- [ ] The maintainer answers here (a comment on this issue), removes `needs-input` from #<origin> and closes this issue; the next tick that picks #<origin> reads the answer here and resumes from the branch and the draft pull request.

<signature>
```

## Parked (comment on the originating issue)

```markdown
Parked by the board loop on <yyyy-mm-dd>: <one line, the question or the cap>. Details and options in #<q>. Branch `<branch>`<, pull request <url> as a draft>. Remove the `needs-input` label once #<q> is answered; the loop then reads the answer on #<q> and resumes from the branch.

<signature>
```

## Spin-off (issue, type Task, label `spin-off`, Order and Size from `config.filed`; plus `needs-input` when the origin has untrusted content)

```markdown
### Found while working on

#<origin> (<title>), board loop run of <yyyy-mm-dd>.

### What

<what needs to be done and why it was not done in #<origin>>

### Acceptance

- [ ] <...>

<signature>
```

## Spin-off filed (comment on the originating issue)

```markdown
Filed on the way: #<n> <title>.

<signature>
```

## Close-out (comment on the issue after the merge)

```markdown
Done by the board loop in <pull request url> (merged as <sha>). <One line per deviation from the issue text and its reason, or "No deviation from the issue text."> Not exercised: <criteria or none>. Filed on the way: <#n, ... or none>.

<signature>
```

## External reply (comment on an issue written outside the organization)

```markdown
<What was done, in two or three sentences: the pull request, what shipped, what was left out and where it is tracked.>

<signature>
```

## Commit and merge trailer

Every commit of the executor ends with its model's `Co-Authored-By: <model> <noreply@anthropic.com>` line; the squash-merge body ends with the trailer of the model that merges. Pull request bodies end with the `🤖 Generated with [Claude Code](https://claude.com/claude-code)` line.
