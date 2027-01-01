# Release notes

## v1.0.0-beta.11

- Engine: a board loop skill (`.claude/skills/board-loop/`) that works through the Rulebook v1 board unattended, one issue per tick with an executor, an automated review and a squash merge, and files what it cannot settle as issues for the maintainer; a `CLAUDE.md` with the sibling layout and the conventions ([#169](https://github.com/ALCops/rulebook-engine/pull/169))
- Skeletons: no empty rules array, so VS Code shows no AL extension schema warning on a new `.rulebook` file; `skeletons/` changes, so the update pull request regenerates every skeleton, and files already in your AL projects stay valid ([#171](https://github.com/ALCops/rulebook-engine/pull/171))
- Engine: Dependabot keeps the template's workflow action tags current, and the Template suite fails when they differ from the engine's ([#173](https://github.com/ALCops/rulebook-engine/pull/173))
- Template: ship .gitattributes and .editorconfig as files the update owns, and the deploy keeps only LICENSE. An organization's next update adds them where they are missing and replaces a hand-edited copy, including your own lines in the root `.gitattributes` (Git LFS, linguist), with no setting to keep them ([#174](https://github.com/ALCops/rulebook-engine/pull/174))
- Publish target dist-repo: the Publish action pushes the staged folder to a public dist repository in one commit and checks the raw URLs. With `"publish": { "target": "dist-repo", "repository": "<owner>/<dist>", "branch": "main" }` the Publish workflow pushes the endpoints, skeletons, `rulebook.json`, the catalog and the plain index page to a separate public repository in one commit that replaces its content, so a removed endpoint disappears, and checks every `raw.githubusercontent.com` URL; the rulebook repository can stay private on any plan. It pushes with the `GHTOKENWORKFLOW` secret (install its App on the dist repository too), which `Publish.yaml` passes for this target only; there is no dashboard on this target ([#176](https://github.com/ALCops/rulebook-engine/pull/176))
- Deprecations: publish target gist is dropped (D62); `publish.target` `gist` and `publish.gistId` are deprecated, Validate warns about both on every run, and after 2027-06-30 they are errors and leave the settings schema. The target was never implemented, so nothing publishes differently; a repository that sets it switches to `pages` or `dist-repo`. The template gets `docs/deprecations.md`, which lists every deprecation by date ([#57](https://github.com/ALCops/rulebook-engine/issues/57))
- Init script: `-RefreshInclude` rewrites only `includedRuleSets` of the `.rulebook` files of an AL project and keeps the project exceptions in `rules`, for a change of level or `baseUrl`; `-WhatIf` lists what would be written without writing. `Get-RulebookSkeletons.ps1` without the new switches behaves as before, except that the message about existing files now names `-RefreshInclude`; the result objects get an `Action` property (`Written`, `Refreshed` or `Unchanged`) ([#64](https://github.com/ALCops/rulebook-engine/issues/64))
- Engine: the reference for the `dist-repo` publish target records its run in GitHub Actions ([#55](https://github.com/ALCops/rulebook-engine/issues/55))
- Engine: board loop: `--hours` sets the time window of a run, 12 hours by default (was 8); an open run keeps the window in its run issue ([#184](https://github.com/ALCops/rulebook-engine/pull/184))
- Engine: CI compiles a fixture AL project with the real AL compiler against every endpoint the Publish action stages, one compile per level and stage, and fails on a ruleset the compiler rejects, on AL1003 and when AA0137 does not come out at its Rulebook action ([#92](https://github.com/ALCops/rulebook-engine/issues/92))
- Template smoke test: a script creates a repository from the template, runs its four workflows and records the outcomes; `tools/smoke/Invoke-TemplateSmoke.ps1` is run by hand under a personal account ([#93](https://github.com/ALCops/rulebook-engine/issues/93))
- Engine: the change, scan and update modules run git only through `Invoke-Git` ([#95](https://github.com/ALCops/rulebook-engine/issues/95))
- Engine: the Validate job summary renders its effective diff with `Get-EffectiveDiffBlock`, the renderer of the update, scan and change actions ([#97](https://github.com/ALCops/rulebook-engine/issues/97))
- Engine: the Scan suite covers the pull request body and job summary sections for newly advertised ids, released quarantine entries, validation warnings and more new ids than the row limit ([#98](https://github.com/ALCops/rulebook-engine/issues/98))
- Engine: a compat CI job compares the schemas, settings keys, Validate check severities, action inputs and file classes with the last release and fails on a break that no expired deprecation covers ([#106](https://github.com/ALCops/rulebook-engine/issues/106))
- Docs: updating.md describes the release notes section of the update pull request as the deploy writes it today ([#115](https://github.com/ALCops/rulebook-engine/issues/115))
- Apply Rulebook Change: a note with its own ### heading, or a fenced ### Changes, is no longer cut at that line ([#119](https://github.com/ALCops/rulebook-engine/issues/119))
- Engine: the update, scan and change actions read the settings and check the secret name through one helper, `Get-RulebookActionSettings` ([#120](https://github.com/ALCops/rulebook-engine/issues/120))
- Engine: the generator and the quarantine scan read JSON files through one reader, and a date-like justification reaches `rulebook.json` unchanged ([#121](https://github.com/ALCops/rulebook-engine/issues/121))
- Engine: a set and a remove of the same cell in one change set is a no-op, and a finding on a release names its quarantine file ([#122](https://github.com/ALCops/rulebook-engine/issues/122))
- Change Rule, Update Rulebook System Files and Validate: git child processes no longer inherit the workflow tokens; in these three and in Apply Rulebook Change a token in a failure text is replaced with `***` in the annotations and the job summary, as Apply Rulebook Change already did in its issue comments ([#123](https://github.com/ALCops/rulebook-engine/issues/123))
- Engine: Pester suites prove that the placement validation of `Build-Matrix.ps1` and the checks V4, V6, V9 and V15 of `Test-Rulebook.ps1` fail on the cases they are written for ([#156](https://github.com/ALCops/rulebook-engine/issues/156))
- Inventory: the ALCops side is read from the release tag v1.4.1. New in the levels: AC0035 and DC0011 (Info in Recommended, Warning from Strict), FC0008 (Warning from Strict), PC0039 (Warning from Recommended, Info in CI), PC0040 (Warning from Recommended) and PC0041 (opt-in, Info in Complete). AC0033 and AC0034 are opt-in in the catalog, as in the package; their place in the levels stays. The level files, `stages/ci.json`, the endpoints and the seed catalog in `catalog/diagnostics.json` change: an existing repository gets the levels with its next update and keeps its own catalog, and in a new one the first scan refreshes no title or docs link ([#157](https://github.com/ALCops/rulebook-engine/issues/157), [#71](https://github.com/ALCops/rulebook-engine/issues/71))

## v1.0.0-beta.10

- Differences view: every stage grid gets a **Default** column with the analyzer default of each rule (`None` with an `off` badge for a rule the analyzer turns off by default, a dash for an id outside the catalog), and an **Only differences** filter keeps the rows where a level changes the action from the column to its left and dims the actions that repeat it, with `#diff=1` kept by the stage links; the popover of an override or quarantine cell says what the cell would be without it; the comparison is computed when the site is built (D61); `site/` changes, so an organization that edited a site file finds it under "Skipped: local changes" of the update ([#164](https://github.com/ALCops/rulebook-engine/pull/164))

## v1.0.0-beta.9

- Per-rule placements: every one of the 628 diagnostics now has its own place in every level and stage, judged from what it catches and what breaks when it is ignored, with its own one-sentence justification (D60). Recommended is the Rulebook opinion per rule and can sit above or below the author's severity; Error marks only a definite defect, never style, naming, advice or an opt-in rule. 144 diagnostics change in at least one level or stage: Essential gains 23 rules (security exposures, actions and controls the client drops, analyzers and app.json features that silently do not load) and drops 16 PlatformCop rules that are likely bugs or advice; AL0821, AA0211, AA0243, AS0103, PC0012, PC0017, PC0019, PC0020 and PC0036 become Error everywhere, and AA0476 and TA0002 Error from Recommended (only test code is hit); PC0025 moves from Error to Warning; at Recommended 93 rules sit lower and 15 higher; LC0091 joins the CI relaxations. A green pipeline can turn red on a raised rule: the update pull request shows the effective diff per endpoint before you merge ([#155](https://github.com/ALCops/rulebook-engine/pull/155))
- Every `justification` in `base/*.ruleset.json`, `stages/*.json` and on the site changes: the `; D-06` style suffix is gone, and a stage entry says why the stage differs from the level. The template's level and stage descriptions in `.github/Rulebook-Settings.json` are rewritten; your own settings file keeps its descriptions, because the update does not rewrite organization-owned settings ([#155](https://github.com/ALCops/rulebook-engine/pull/155))
- Engine: `docs/rulebook/inventory/placements.json` is the source of every placement, the matrix gains the columns `CIJustification` and `vNextJustification`, `Test-Rulebook.ps1` runs V1 to V15 (V15: every diagnostic is placed), DR-022 and D60 record the decision ([#155](https://github.com/ALCops/rulebook-engine/pull/155))

## v1.0.0-beta.8

- Documentation strategy (D58): alcops.dev is to become the canonical home of the user documentation, the published site will explain itself and link there, and an organization's `docs/` will keep a README and its own text; nothing moves yet: `docs/` ships every page as today, the README says where the pages are going, and every link keeps opening them on GitHub ([#145](https://github.com/ALCops/rulebook-engine/pull/145))
- Site shell decision (D59): the redesigned site will be built on its own CSS and a small script, without a vendored Hugo theme; a spike that built the shell twice, on own CSS and on Hextra, is recorded with its screenshots; nothing changes in `site/` yet ([#146](https://github.com/ALCops/rulebook-engine/pull/146))
- Site shell: the dashboard gets the ALCops logo, a header with labelled Stage and Level links, dark mode that follows the system with a toggle, a menu on narrow screens, a matrix that scrolls with a sticky header row and rule column, action chips, a favicon, a title, description and Open Graph tags on every page, a footer with the publish time, the engine ref and the links, and one Tab stop per grid with arrow-key navigation; `rulebook.json` gains the `docs` map; `site/` changes, so an organization that edited a site file finds it under "Skipped: local changes" of the update ([#147](https://github.com/ALCops/rulebook-engine/pull/147))
- Landing page: `<baseUrl>/` says what the site is (the text of `site/content/_index.md`, which an organization edits), shows the facts of the rulebook, three steps to a ruleset in an AL project and a card per stage and level; the grid of the first stage moves to `<baseUrl>/stages/<slug>/` and every other address stays; an old `<baseUrl>/#...` filter bookmark opens the landing page; Publish checks the matrix marker on the first stage page and its warning names that page ([#148](https://github.com/ALCops/rulebook-engine/pull/148))
- Cart drawer: the cart slides in over the page as a dialog with a close button; Escape, the close button or a click beside it closes it, the **Cart** button opens it again with its changes, and the keyboard focus stays inside while it is open and returns to the **Cart** button; the justification of a change and the note take several lines and grow as you type, and their line breaks arrive in the issue unchanged; full width on a narrow screen; `site/` changes, so an organization that edited a site file finds it under "Skipped: local changes" of the update ([#149](https://github.com/ALCops/rulebook-engine/pull/149))
- Setup page: one block per level, the first open, with the two commands of the init script for that level and the `al.ruleSetPath` and `rulesetFile` lines; a **Copy** button beside every command, path and URL (one for both commands), which says "Copied" for two seconds, and every skeleton a download button that saves it under its skeleton name; without JavaScript the buttons are hidden and the text stays selectable; `site/` changes, so an organization that edited a site file finds it under "Skipped: local changes" of the update ([#150](https://github.com/ALCops/rulebook-engine/pull/150))
- In-context help: a **How this works** page at `<baseUrl>/how-it-works/` explains levels, stages, the cells and their markers and the cart in one screen, each paragraph linking the documentation page that goes deeper; the header **Help** link, the landing page and the legend open it; every page title has a sentence that says what the page shows; the legend markers show a tooltip on hover and keyboard focus; a **?** after the section headings of the stage, level, rule and setup pages opens the matching documentation; every documentation link comes from the `docs` map of `rulebook.json`; `site/` changes, so an organization that edited a site file finds it under "Skipped: local changes" of the update ([#151](https://github.com/ALCops/rulebook-engine/pull/151))

## v1.0.0-beta.7

- Publish: an empty `baseUrl` takes the address of the Pages site when the action deploys (a set `baseUrl` overrides it; a dry run still fails with the proposal), and a private Pages site (Enterprise Managed Users) ends the run green with a warning, the output `private` and no reachability check (D57) ([#135](https://github.com/ALCops/rulebook-engine/pull/135))

## v1.0.0-beta.6

- Validate passes again on pwsh 7.6.7 (`ubuntu-latest` since 2026-10-19): the schema checks run through JsonSchema.Net inside pwsh instead of `Test-Json`, which from 7.6.7 refuses the schemas' sibling `$ref` and names no nested error; a schema finding (C1, C5, C10, C14) now names the first error with its JSON pointer, and a property name repeated in one object is a finding instead of a crash (D56) ([#126](https://github.com/ALCops/rulebook-engine/pull/126))
- Apply Rulebook Change: an invalid change set is answered with one line per schema error and its JSON pointer; the shape hint line is gone ([#126](https://github.com/ALCops/rulebook-engine/pull/126))
- This release changes only the engine: the update pull request of an organization carries only the release notes copy ([#127](https://github.com/ALCops/rulebook-engine/pull/127))

## v1.0.0-beta.5

- Change sets: release from quarantine, change set version 1, the rulebook-change issue body reader with the schema check, and the GitHub issue helpers of the issue path ([#116](https://github.com/ALCops/rulebook-engine/pull/116))
- Quarantine files are read with System.Text.Json: a justification that looks like a date stays text, and keys match case-sensitively, so `"Rules"` or `"Id"` is no longer accepted (the schema is case-sensitive) ([#116](https://github.com/ALCops/rulebook-engine/pull/116))
- Apply Rulebook Change: the new workflow applies the change set of a rulebook-change issue from the dashboard as one pull request or direct commit, when the issue author, and the editor of a body edit, can push to the repository (D55), and answers on the issue ([#117](https://github.com/ALCops/rulebook-engine/pull/117))
- ApplyChangeSet action: the push-permission gate, the label created when missing, the duplicate guard, a red run with one comment line per error, `Nothing to change.` for a no-op, and the title `<change> (#<issue>)` with `Closes #<issue>` ([#117](https://github.com/ALCops/rulebook-engine/pull/117))
- User documentation: the dashboard and changing-a-rule pages describe the Apply Rulebook Change workflow and every answer it gives on the issue, the label is no longer created by hand, and the issue form and the site legend say the workflow applies a change set when its author may push ([#118](https://github.com/ALCops/rulebook-engine/pull/118))
- After the live run of 2026-10-18: a run does not repeat a comment that is already the latest comment of a bot on the issue (a title-only edit through the REST API runs the job), an edit that leaves the body as it was is skipped, the change numbers of the validation messages count from 1 (`change 1` is the first change), and a change set of several changes no longer opens with `No justification given.`; the issue body fixture is the body GitHub wrote in that run ([#125](https://github.com/ALCops/rulebook-engine/pull/125))

## v1.0.0-beta.4

- Dashboard data: rulebook.json gets every rule with its cells, the deciding input and the fallback of override and quarantine cells, the level and stage page models, the change set schema and the issue form ([#110](https://github.com/ALCops/rulebook-engine/pull/110))
- Dashboard site: Publish builds the matrix with one page per stage, level and rule, the cart opens the rulebook-change issue form, and catalog/diagnostics.json is published ([#111](https://github.com/ALCops/rulebook-engine/pull/111))
- Dashboard documentation: docs/dashboard.md, the dashboard route in changing-a-rule.md, and the setup page and published data files on the hosting and consumer pages ([#112](https://github.com/ALCops/rulebook-engine/pull/112))

## v1.0.0-beta.3

- Update: templateUrl accepts a tag, the pin of a release ([#108](https://github.com/ALCops/rulebook-engine/pull/108))
- Release model: template main is the release, preview the bleeding edge, tags the pin, deprecations instead of majors (D53) ([#109](https://github.com/ALCops/rulebook-engine/pull/109))
- A repository created from the template's former `v1` branch: set `templateUrl` in `.github/Rulebook-Settings.json` to end in `@main` and run Update Rulebook System Files; `v1` of the template goes away ([#109](https://github.com/ALCops/rulebook-engine/pull/109))

## v1.0.0-beta.2

- Release notes: the deploy line names its pull request ([#102](https://github.com/ALCops/rulebook-engine/pull/102))
- Release: v1.0.0-beta.2, the second prerelease of the live check ([#103](https://github.com/ALCops/rulebook-engine/pull/103))

## v1.0.0-beta.1

- WP00: Repository bootstrap ([#32](https://github.com/ALCops/rulebook-engine/pull/32))
- Spike (c): alc runs on ubuntu-latest from the stable NuGet tool ([#3](https://github.com/ALCops/rulebook-engine/issues/3))
- Spike (b): analyzer ids are extracted by reflection in pwsh from tools/net10.0/any and lib/net10.0 ([#3](https://github.com/ALCops/rulebook-engine/issues/3))
- Spike (h): Hugo 0.167.0 builds the 628 rule pages from one content adapter in 0.2 s ([#3](https://github.com/ALCops/rulebook-engine/issues/3))
- Spike (d): Pages on GitHub Free serves only public repos, and needs the org's Pages creation privilege and a pre-enabled site ([#3](https://github.com/ALCops/rulebook-engine/issues/3))
- Spike (a): Pages and raw both pass the compiler, one fetch per compile, the skeleton's own rules win, and a failing include aborts alc ([#3](https://github.com/ALCops/rulebook-engine/issues/3))
- Spike (f): suppressWarnings removes analyzer errors a sparse endpoint does not list, and is a no-op for listed ids ([#3](https://github.com/ALCops/rulebook-engine/issues/3))
- Spike (g): GitHub rejects prefilled issue URLs from 8192 bytes; render: json textareas prefill intact ([#3](https://github.com/ALCops/rulebook-engine/issues/3))
- Spike (e): VS Code re-reads a remote ruleset only on an app.json save, an al.* setting change, Reload Window or reopen ([#3](https://github.com/ALCops/rulebook-engine/issues/3))
- WP02: JSON schemas and naming reference for the organization rulebook layout ([#44](https://github.com/ALCops/rulebook-engine/pull/44))
- WP03 part 1: Rulebook.Generate, D41 precedence, sparse endpoints and the effective diff ([#45](https://github.com/ALCops/rulebook-engine/pull/45))
- WP03 part 2: Rulebook.Validate and the Validate action with checks C1 to C15, annotations and the effective diff on every pull request ([#46](https://github.com/ALCops/rulebook-engine/pull/46))
- tools/rulebook: shared sort key from Rulebook.Generate, portable paths, sorted twin pairs and the matrix checks in CI ([#53](https://github.com/ALCops/rulebook-engine/pull/53))
- WP04: template content, Rulebook.Template generators and the organization README ([#54](https://github.com/ALCops/rulebook-engine/pull/54))
- WP05: Publish action for GitHub Pages, reachability check and the template Publish workflow ([#59](https://github.com/ALCops/rulebook-engine/pull/59))
- WP06: AL project skeletons, the init script, rulebook.json and the C11 README exemption ([#60](https://github.com/ALCops/rulebook-engine/pull/60))
- Update Rulebook System Files: CheckForUpdates action, update workflow, GHTOKENWORKFLOW (D44), unusedRulebookFiles as paths ([#66](https://github.com/ALCops/rulebook-engine/pull/66))
- Validate: C16 reports a quarantine file that names no stage of the settings ([#68](https://github.com/ALCops/rulebook-engine/pull/68))
- Scan Diagnostics: daily NuGet scan with quarantine, catalog defaults and one living pull request ([#69](https://github.com/ALCops/rulebook-engine/pull/69))
- Share the action helpers in a Rulebook.Action module ([#73](https://github.com/ALCops/rulebook-engine/pull/73))
- Validate: update.check in the settings turns the template update check off ([#74](https://github.com/ALCops/rulebook-engine/pull/74))
- WP09: ChangeRule workflow, Rulebook.Edit change-set engine and the ChangeRule action ([#76](https://github.com/ALCops/rulebook-engine/pull/76))
- Update: the job summary renders the effective diff tables instead of System.String[] ([#79](https://github.com/ALCops/rulebook-engine/pull/79))
- WP10: Rulebook.Levels, the off-level script, generated level pages and the authoring guide ([#80](https://github.com/ALCops/rulebook-engine/pull/80))
- Update: docs/ is a customizable file class and the installed template commit is recovered from the initial commit ([#85](https://github.com/ALCops/rulebook-engine/pull/85))
- Tests: the user-docs troubleshooting rule is on and only migration.md is pending ([#86](https://github.com/ALCops/rulebook-engine/pull/86))
- Tests: every user page is checked now that the WP11 pages are merged ([#89](https://github.com/ALCops/rulebook-engine/pull/89))
- Modules and actions: one Rulebook.Common, C12 without What if lines, the refused push as a warning annotation, name-only binding ([#90](https://github.com/ALCops/rulebook-engine/pull/90))
- CI: coverage as a report (D51), the test summary step and one fixture guard suite ([#91](https://github.com/ALCops/rulebook-engine/pull/91))
- Tests: the coverage pass, docs/reference/testing.md and the WP12 close-out ([#94](https://github.com/ALCops/rulebook-engine/pull/94))
- Release model: D52, the engine ref helper and RELEASENOTES.md ([#99](https://github.com/ALCops/rulebook-engine/pull/99))
- Docs: the user documentation ships in template/docs/ and Docs.Tests checks it from the checkout ([#100](https://github.com/ALCops/rulebook-engine/pull/100))
- Deploy: the release pipeline, RELEASENOTES.copy.md and the refresh of rulebook@main ([#101](https://github.com/ALCops/rulebook-engine/pull/101))
