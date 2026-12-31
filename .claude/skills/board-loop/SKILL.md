---
name: board-loop
description: One tick of the unattended board loop - picks the next Todo issue of the project board in config.json, builds it on a branch with an executor subagent, reviews it, opens and squash-merges the pull request, and files what it cannot settle as issues for the maintainer. Use only when the user runs /board-loop, or when a /loop tick asks for it; never on your own initiative.
argument-hint: "[--dry-run] [--issue <n>]"
---

# Board loop: one tick

One tick works one issue from start to finish, then schedules the next tick or ends the run. The state of a run lives on GitHub (the run issue), never in this context: after a compaction or a restart, step 1 recovers everything.

Read `config.json` next to this file first; every name below in `config.*` comes from it. Mechanics (exact `gh` commands with the ids from the config) are in [references/gh-recipes.md](references/gh-recipes.md), the subagent briefs in [references/executor-brief.md](references/executor-brief.md) and [references/reviewer-brief.md](references/reviewer-brief.md), the texts to post in [references/templates.md](references/templates.md). Read the recipes before the first `gh` call of a session and the briefs before spawning.

Arguments (`$ARGUMENTS`): `--dry-run` runs steps 1 and 2, prints the run state and the next ten pickable items, changes nothing and stops. `--issue <n>` picks that issue instead of the first pickable one; it must be pickable.

## Hard rules (also in the briefs)

- Never do anything in `config.never`. A refused permission is not retried through another tool, a script or a subagent: record it and park or stop.
- Two tiers of decisions. **Tier 1** (decide, list under *Assumptions* in the pull request body): naming, file placement, test shape, one of two equivalent implementations, wording, and any option the issue or its *Clarifications* comment already names. **Tier 2** (park, step 7): a change an organization sees (settings keys, workflow inputs, file classes, published files, site behaviour) that the issue or its clarifications do not name; a scope change; a new ADR beyond what the issue asks; a deletion; anything that needs a secret, a human account action, a resource or an external service the loop cannot create.
- Work found on the way becomes a spin-off issue (step 6 and recipe R5), never extra scope of the current pull request.
- One issue, one pull request per repository it changes; the primary repository first. An issue whose deliverables name a repository that is not in `config.repositories` is parked.
- Sibling checkouts of `config.repoMap` are read-only inputs. A missing one is shallow-cloned into the session scratch folder (`git clone --depth 1 <url> <scratch>/<name>`) and that is noted in the run issue; an existing one is never pulled, reset or checked out.
- Secrets are never printed; a child process that loads downloaded code gets `INPUT_*`, `*TOKEN*` and the runner command files scrubbed, as the scan action does.

## 1. The run

The current run is the newest open issue with label `config.labels.runSummary` whose body has no `Ended:` line (recipe R0).

- None: create one from the *Run summary* template with `Started:` now in UTC. It is not placed on the board.
- One whose `Started:` is more than `config.caps.runHours` ago: finish it (step 8) and stop.
- Otherwise it is the current run; its `Started:` time is the run start used by step 2.

Resume rule: if the *Items* section has a line without an outcome, that item was interrupted. Look at its branch (`git ls-remote --heads origin loop/<n>-*`) and pull request (`gh pr list --head <branch> --state all`): no branch, start the item over; branch without a pull request, continue at step 4 with a fresh executor told what exists; pull request open with a *Review* section in its body, continue at step 6; anything unclear, park it (step 7) with the note "interrupted" and continue.

## 2. Pick

List the board items (recipe R1) and keep those where: status is in `config.selection.statuses`; the content is an open issue of `config.issues.repository`; no label of the issue is in `config.labels.skip`; and the issue was created before the run start (`config.selection.excludeCreatedAfterRunStart`). Sort by the board `Order` ascending with a missing Order last, then by issue number. Take the first (or the `--issue` one). None left: step 8.

Then read the issue in full: body, every comment (a comment headed *Clarifications* is binding and overrides the body where they differ; a `Parked` or `needs-input` note means the issue should not have been picked, skip it), its parent and sub-issues, and the pull requests and commits it links. Decide which repositories of `config.repositories` its deliverables change (default: the primary one).

With `--dry-run`: print the run state, the ten first pickable items as `order size #n title`, and stop here.

## 3. Prepare

1. Pre-flight per repository: `git -C <path> fetch origin`; the last run of `ciWorkflow` on the default branch is green (recipe R2), otherwise stop the run with the reason "CI on <repo> <branch> red" (step 8). The main checkout is left alone whatever its state: all work happens in a worktree.
2. Worktree and branch: `git -C <path> worktree add <worktreeRoot>/<repo-name>-loop-<n>-<slug> -b loop/<n>-<slug> origin/<defaultBranch>` (`config.branches`); `<slug>` is up to five lowercase words of the title joined by `-`.
3. Board: status In Progress (recipe R3). Run issue: add the item line `| #n | title | in progress | | started hh:mm |` (recipe R4).
4. Sibling checkouts the issue needs: resolve each through `config.repoMap` (clone to scratch when missing, see the hard rules).

## 4. Execute

Spawn one executor: the Agent tool, `subagent_type` general-purpose, `model` = `config.models.executor`, `run_in_background` true, with the executor brief filled in (issue number, title, URL, the full issue text with its comments, repository, worktree path, branch, the conventions and checks of the repository from the config, the repo map with the resolved paths, the scratch folder, the live-run rule, the tier rule). The executor implements, tests, runs the checks, commits with its trailer, pushes the branch, writes the pull request body draft to the scratch file named in the brief, and hands back one report with the headings the brief fixes.

On the report:

- It parks (a tier-2 question, a missing human input): step 7.
- It lists spin-offs: file them now (recipe R5) and link them from the originating issue.
- Otherwise create the pull request as a draft from the body draft (recipe R6) and go to step 5.

## 5. Review

For round 1 to `config.caps.reviewRounds`:

1. Spawn a reviewer: the Agent tool, `subagent_type` general-purpose, `model` = `config.models.reviewer`, with the reviewer brief (repository path, worktree, pull request number, effort `config.models.reviewEffort`, the wait limit `config.caps.reviewerWaitMinutes`). It runs the `code-review` skill on the pull request number from the repository checkout, waits for the skill's result and relays it once. After its report send it "report received, stop"; end it with TaskStop if it reports again. For a documentation-only delta the reviewer does a manual pass without the skill.
2. No must-fix finding: the rounds end. Otherwise send the findings (must-fix and should-fix, with file and line) to the executor with SendMessage; it fixes, re-runs the checks, commits, pushes and reports; a finding it disputes with evidence stays open and is listed as such.
3. After the last round, if commits landed after it and `config.caps.targetedPass` is on: one targeted pass by a reviewer on those commits only.

Must-fix findings remain after the cap: step 7 (the draft pull request stays). Keep the review note for the body: rounds, findings per round, what was fixed, what stays open with the reason.

## 6. Merge

1. Write the final body from the *Pull request* template (summary, assumptions, review note, not exercised, filed on the way, `Closes #n` only when every acceptance criterion holds, otherwise `Part of #n`) and PATCH it (recipe R7; `gh pr edit` is broken on this organization's repositories).
2. `gh pr ready <n>`, then wait for the checks with `gh pr checks <n> --watch --fail-fast` in the background. Red: send the failing job and log excerpt to the executor as a round (it counts toward the cap) and wait again. Red after the cap: step 7.
3. Squash-merge (recipe R8): subject = the pull request title + ` (#<pr>)`, body = the pull request body plus the commit trailer of the model that merges. A merge that is refused or fails ends the run after the summary (step 8, reason "merge refused: <pr url>"), because the next item would conflict on the release-notes line; it is not retried another way.
4. After the merge: `git -C <path> worktree remove <worktree>` (the remote branch is deleted by the repository setting, otherwise `git push origin --delete <branch>`); `git -C <path> fetch origin`; the *Close-out* comment on the issue (template); board status Done (recipe R3) when `Closes` was used, otherwise the issue stays open and goes to step 7's parking without a new question issue; the run issue line becomes `merged <pr url>`.
5. The issue was written by someone outside the organization and `config.externalReplies.allowed`: one short factual comment from the *External reply* template with the signature.

If the issue changes a second repository, repeat steps 3 to 6 for it, with `Part of #n` on all but the last pull request.

## 7. Park

Triggers: a tier-2 question, the review or CI cap, a missing human input (secret, resource, permission), an unmerged pull request after an interruption, a deliverable outside the writable repositories.

1. Pull request, if any: back to draft (`gh pr ready --undo <n>`); the branch stays on origin; the worktree is removed.
2. A new Task issue from the *Needs input* template (recipe R5 with label `config.labels.needsInput`): the question, the options with a recommendation, what exists (branch, pull request, what passed), what is left; board status Todo, Order `config.filed.order`, Size `config.filed.size`.
3. The originating issue: label `config.labels.needsInput` and the *Parked* comment linking the question issue; board status Todo.
4. Run issue line: `parked -> #q`.
5. Continue with step 2, unless the trigger ends the run (merge refused, CI on the default branch red).

## 8. End of run

Reasons: no pickable item, the run cap, CI on a default branch red, a refused or failed merge, a `--dry-run`. Fill the run issue (recipe R4): `Ended:` now in UTC, the reason, counts (merged, parked, filed), the scratch repositories created, the siblings cloned to scratch, the pull requests that wait for the maintainer. The issue stays open for the maintainer.

Then stop. Under `/loop`: call ScheduleWakeup with `stop: true`. Otherwise just finish with a two-line summary.

## Next tick

When the item is done (merged or parked) and the run goes on: under `/loop` call ScheduleWakeup with `delaySeconds` 60, `noop` false, `prompt` exactly as the loop reminder gives it (`/board-loop`), `reason` "next board item"; otherwise finish with a two-line summary and say that `/board-loop` picks the next item.

## Live runs

Allowed when `config.liveRuns.allowed` and the issue's acceptance needs one. The executor creates `<owner>/<repoPattern>` from `config.liveRuns.template` (`gh repo create <owner>/<name> --template <template> --public --clone`, then Pages through `POST repos/{r}/pages -f build_type=workflow`), runs the cards it can with `gh` and the clone, and lists every card that needs a secret or a human action for the maintainer. The repository is never deleted; the run issue lists it. A live acceptance criterion that was not exercised keeps the pull request at `Part of #n` and the issue goes to step 7.

## Setup for another repository

Copy `.claude/skills/board-loop/` and edit `config.json` only: organization, project number and field ids (`gh project field-list <n> --owner <org> --format json`), the repositories with their conventions and checks, the labels (create `needs-input` and `loop-run` when they do not exist), the repo map, the caps and the live-run owner.
