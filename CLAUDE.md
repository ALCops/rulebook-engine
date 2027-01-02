# Rulebook engine

The engine behind the Rulebook template: PowerShell modules under `modules/`, the composite actions under `actions/`, the generated template under `template/` (what an organization repository gets) and the level content under `docs/rulebook/`. The architecture is `docs/ARCHITECTURE.md`, the decisions are `docs/adr/`, the conventions and checks are `CONTRIBUTING.md`, the definition of done is in `README.md`.

## Sibling repositories

The ALCops repositories sit next to this one and are read by relative path; the map from GitHub URL to folder is `.claude/skills/board-loop/config.json` (`repoMap`):

- `../Analyzers`: the ALCops cops source (descriptors, ids, resx titles, test fixtures).
- `../nav-sdk-source`: the decompiled Microsoft AL compiler and CodeCops; compiler diagnostics in `ErrorCode.cs`, cop descriptors as `new DiagnosticDescriptor(...)` calls.
- `../alcops.dev`: the documentation site (Hugo, Docsy); one page per rule.
- `../rulebook`: the template repository; the deploy writes it, nobody else.

Before stating what a cop or the compiler does, read its source there and say that the sentence comes from the source. Never pull, reset or check out a sibling from a session that works here.

## Work

Work is GitHub issues on the [Rulebook v1 board](https://github.com/orgs/ALCops/projects/1); status, size and order live on the board only. A work package (label `workpackage`) gets a plan interview before it starts; everything else can run unattended with `/board-loop` (one issue) or `/loop /board-loop` (until the board is empty or the time window is over: `--hours <h>`, 12 by default): see `.claude/skills/board-loop/SKILL.md`. Work found on the way becomes a Task or spin-off issue, never extra scope.

Every pull request: a branch from `main`, a title that reads as a release line, one line under the top heading of `RELEASENOTES.md`, `Closes #n`, an automated code review recorded in the body, a squash merge.

Acceptance: the body of a pull request that closes an issue has an `## Acceptance` section with every criterion of the issue as a checkbox, ticked only with its evidence on the line (test name, CI job, screenshot, live-run link). A criterion that can only hold later is deferred with `After release:` or `In <owner/repo>:` and a reason. No merge and no `Closes` while a box that is not deferred is unticked: a criterion nobody can verify here waits for the maintainer, who checks it by hand. With `After release:` boxes the pull request says `Part of #n (after release)` and the issue stays open until they are ticked. CONTRIBUTING section 7 has the details.

## Gotchas

- `gh pr edit` fails on this repository; PATCH the body with `gh api -X PATCH repos/ALCops/rulebook-engine/pulls/<n> -F body=@file`.
- `gh pr merge` from the Bash tool hangs on a prompt; merge from PowerShell with `$env:GH_PROMPT_DISABLED = '1'`.
- CI runs on pull requests and on pushes to `main` and `v*` only; a pushed branch gets no run until its pull request exists.
- One git worktree per branch (`../worktrees/<name>`); two agents in one checkout collide.
- Windows pwsh 7.6.7 breaks `Test-Json -SchemaFile` with a relative `$ref`; the engine validates with JsonSchema.Net (`Test-RulebookSchema`, D56).
- Every file under `template/` is LF without BOM; on a clone with `core.autocrlf` true write them with LF explicitly.
- The template's site assets keep fixed paths; the Site and Deploy suites pin markup, counts and the absence of ALCops URLs.
