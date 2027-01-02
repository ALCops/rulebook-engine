# Contributing to the Rulebook engine

How the engine repository is laid out, how to run its checks, and what a pull request needs. Status, size and order of the work live on the [Rulebook v1 project board](https://github.com/orgs/ALCops/projects/1) only; the [definition of done](README.md#definition-of-done) is in the README.

---

## Contents

1. [Repository layout](#1-repository-layout)
2. [Conventions](#2-conventions)
3. [Running the checks locally](#3-running-the-checks-locally)
4. [CI](#4-ci)
5. [Branches and releases](#5-branches-and-releases)
6. [Repository settings](#6-repository-settings)
7. [Pull requests](#7-pull-requests)

---

## 1. Repository layout

What exists today, and the work package that adds the rest. A folder is created by the work package that fills it; there are no empty placeholder folders.

| Path | Content | Added by |
|---|---|---|
| `.github/workflows/ci.yml` | PSScriptAnalyzer, the matrix checks V1 to V15 and Pester with line coverage of `modules/`, `actions/` and `scripts/` on every pull request and every push to `main` and to a release branch (`v*`), Pester in four parallel jobs, the `test` job with the summary of all of them (Pester and coverage tables, one annotation per failed test) and the `testResults` artifact with the results and the coverage of each ([D51](docs/adr/0051-test-coverage-is-a-report-not-a-gate.md)); the Validate action on two fixtures and on `template/`; the Publish action on a copy of `template/` without deploying, with the site built by the pinned Hugo, the page sizes in the job summary, the cart tests (`node --test tests/site/*.test.mjs`) and the init script against the staged site served over HTTP, and on a copy with `site.enabled` false; the CheckForUpdates action on `tests/fixtures/repos/update-org` against the local templates; the ScanDiagnostics action in dry runs against nuget.org; the ChangeRule action on a copy of `tests/fixtures/repos/valid-minimal` without a token; the ApplyChangeSet action on a copy of the same fixture with issue files and without a token; the real AL compiler on `tests/fixtures/al/compile` against the endpoints the Publish action staged ([#92](https://github.com/ALCops/rulebook-engine/issues/92)). | WP00, WP03, WP04, WP05, WP06, WP07, WP08, WP09, WP12, WP15 |
| `.github/workflows/Deploy.yaml` | Manual (input `dryRun`): the release of the version in the top heading of `RELEASENOTES.md`: `template/` to `ALCops/rulebook@main` with the engine references rewritten to `v1`, tags on both repositories, the engine's `v1` moved, the GitHub Release ([docs/releasing.md](docs/releasing.md)). | WP13 ([#15](https://github.com/ALCops/rulebook-engine/issues/15)) |
| `.github/workflows/RefreshTemplate.yaml` | On every push to `main` that touches `template/` or `RELEASENOTES.md`, and by hand: `template/` to `ALCops/rulebook@preview` with the template references rewritten to `preview`, for the canary rulebook. | WP13, #104 |
| `RELEASENOTES.md` | The hand-written release notes: the top `## vX.Y.Z` heading is the version the next deploy releases, every pull request adds its line under it ([D52](docs/adr/0052-releases-are-a-floating-major-branch-cut-from-hand-written-release-notes.md)). The deploy copies the file into the template as `.github/RELEASENOTES.copy.md`. | WP13 ([#15](https://github.com/ALCops/rulebook-engine/issues/15)) |
| `.github/dependabot.yml` | Weekly, grouped updates of the GitHub Actions used by the engine's workflows, the template's and the composite actions (section 4). | WP00, #50, #172 |
| `.github/ISSUE_TEMPLATE/` | Issue forms: work package, task or spin-off. | written |
| `PSScriptAnalyzerSettings.psd1` | Analyzer settings: errors and warnings, default rules, justified exclusions only. | WP00 |
| `schemas/` | JSON schemas for every file in an organization rulebook repository, draft 2020-12, no `$id`; names and URLs in [docs/reference/naming.md](docs/reference/naming.md). | WP02 ([#4](https://github.com/ALCops/rulebook-engine/issues/4)) |
| `tests/` | `Smoke.Tests.ps1`, `Schemas.Tests.ps1`, `Rulebook.Generate.Tests.ps1`, `Rulebook.Validate.Tests.ps1`, `Validate.Action.Tests.ps1`, `Rulebook.Template.Tests.ps1`, `Rulebook.Publish.Tests.ps1`, `Publish.Action.Tests.ps1`, `Get-RulebookSkeletons.Tests.ps1`, `Rulebook.GitHub.Tests.ps1`, `Rulebook.Update.Tests.ps1`, `CheckForUpdates.Action.Tests.ps1`, `Rulebook.NuGet.Tests.ps1`, `Rulebook.Extract.Tests.ps1`, `Rulebook.Catalog.Tests.ps1`, `Rulebook.Quarantine.Tests.ps1`, `Rulebook.Scan.Tests.ps1`, `ScanDiagnostics.Action.Tests.ps1`, `Rulebook.Action.Tests.ps1`, `Rulebook.Edit.Tests.ps1`, `ChangeRule.Action.Tests.ps1`, `ApplyChangeSet.Action.Tests.ps1`, `Rulebook.Levels.Tests.ps1`, `Rulebook.Site.Tests.ps1`, `New-RulebookOffLevel.Tests.ps1`, `Rulebook.Common.Tests.ps1`, `Rulebook.Deploy.Tests.ps1`, `Fixtures.Tests.ps1` (what every fixture is and proves, and that every fixture folder is used), `Write-TestSummary.Tests.ps1`, `Get-TestGroup.Tests.ps1` (every suite is in one CI group), `Invoke-TemplateSmoke.Tests.ps1`, `Build-Matrix.Tests.ps1` and `Test-Rulebook.Tests.ps1` (the scripts of `tools/rulebook/` refuse the cases their checks are for), `Extract-Inventory.Tests.ps1` (the ALCops side of the inventory comes from the release tag) and `Docs.Tests.ps1` (links and fenced JSON of the engine docs and of the user documentation in `template/`, section 3) now; later one suite per module and action, with fixtures under `tests/fixtures/`. | WP00, WP02, WP03, WP04, WP05, WP06, WP07, WP08, WP09, WP10, WP11, #78; WP12 ([#14](https://github.com/ALCops/rulebook-engine/issues/14)), WP14, WP15 and every module work package |
| `tests/fixtures/schemas/` | One file per case: `<valid\|invalid>/<schema-basename>/<reason>.json`, each invalid file a one-change mutation of a valid one. | WP02 |
| `tests/fixtures/repos/` | Organization rulebook repositories for the module suites. `valid-minimal` (30-id catalog, four levels, three stages), `stale-endpoints` and `update-org` (WP07) are complete on disk, their `rulesets/` written by `Update-RulebookEndpoints`; every other folder is an overlay holding only the files it changes, copied over `valid-minimal` by `New-FixtureRepo`. | WP03 |
| `tests/fixtures/templates/` | `v1` and `v2`: two versions of a mini template for the update suites, with the exact difference list and the derivation of `repos/update-org` in its README. | WP07 |
| `tests/fixtures/stub-analyzers/` | C# stubs of the compiler and the twelve cop assemblies and `Build-StubPackage.ps1`, which compiles them with the Roslyn of pwsh into fixture nupkgs (variants tools 18.0.43.1464 and 30.0.42.60748-beta, ALCops 1.3.1, 1.4.0-beta.1 and 1.4.0) for the scan suites; `tests/Helpers/StubFeed.ps1` builds them once per source hash. | WP08 |
| `tests/fixtures/matrix/` | `tiny`: a six-id level content in the layout of `docs/rulebook/` (inventory, matrix, resolved cells, levels, stages, twins) for the unit cases of the Template suite and the cases of `Build-Matrix.Tests.ps1`. | WP04 |
| `tests/fixtures/deploy/` | `template-main`: a mini template with every form of engine and template reference the deploy rewrites (and the ones it must leave alone) and a binary PNG; `keep.txt`, a keep list with a nested entry, for `tests/Rulebook.Deploy.Tests.ps1`. | WP13 |
| `tests/fixtures/al/` | `compile`: a one-codeunit AL project (an unused variable, AA0137) for the `compile-fixture` job. | [#92](https://github.com/ALCops/rulebook-engine/issues/92) |
| `tests/site/` | `cart-core.test.mjs`: the cart functions of `template/site/assets/js/cart-core.mjs` against `tests/fixtures/site-data/rulebook.json`; `drawer-core.test.mjs`: the state machine and Tab trap of the cart drawer in `drawer-core.mjs` (WP16, [#140](https://github.com/ALCops/rulebook-engine/issues/140)); run with `node --test tests/site/*.test.mjs` (Node 20 or later, no npm) in the `publish-action` job. | WP14 ([#16](https://github.com/ALCops/rulebook-engine/issues/16)) |
| `tests/fixtures/site-data/` | `rulebook.json`: the site data export of `repos/valid-minimal` (`Export-RulebookSiteData`), kept byte for byte by the drift test of `tests/Rulebook.Site.Tests.ps1`; the regeneration command is in its README. | WP14 ([#16](https://github.com/ALCops/rulebook-engine/issues/16)) |
| `tests/fixtures/issues/` | Bodies of `rulebook-change` issues as GitHub renders the issue form, for the issue body parser of `tests/Rulebook.Edit.Tests.ps1`; `rulebook-change-opened.md` is a placeholder until the body of the WP15 live run is captured. Its README describes every file. | WP15 ([#17](https://github.com/ALCops/rulebook-engine/issues/17)) |
| `tests/fixtures/ci/` | `testResults.xml` (NUnit 2.5) and `coverage.xml` (JaCoCo): trimmed captures of what Pester 6 writes in CI, for `tests/Write-TestSummary.Tests.ps1`. | WP12 |
| `tests/Helpers/` | Helpers the suites dot-source in `BeforeAll`: `RepoFixture.ps1` copies a fixture into `TestDrive`, edits its JSON, creates git repositories, bare origins with a push-refusing hook, the synthetic performance rulebook and the repository built from the tiny matrix (`New-TinyFixtureRepo`); `StubFeed.ps1` builds NuGet flat containers of the stub analyzer packages; `MarkdownCheck.ps1` holds the link, anchor, JSON and page-shape checks of `Docs.Tests.ps1`; `EngineRef.ps1` clears and restores `GITHUB_ACTION_REF` and `GITHUB_ACTION_PATH` for the suites that assert URLs built from the engine ref. `HugoStub.ps1` stands in for `hugo` (`-HugoPath`) in the Site and Publish action suites. | WP03, WP08, WP11, WP13 |
| `modules/` | PowerShell modules shared by the actions, each a `.psm1` with a `.psd1` manifest: `Rulebook.Generate`, `Rulebook.Validate`, `Rulebook.Template`, `Rulebook.Publish`, `Rulebook.GitHub`, `Rulebook.Update`, `Rulebook.NuGet`, `Rulebook.Extract`, `Rulebook.Catalog`, `Rulebook.Quarantine`, `Rulebook.Scan`, `Rulebook.Action`, `Rulebook.Edit`, `Rulebook.Levels`, `Rulebook.Site` (the site data `rulebook.json` of the dashboard, WP14), `Rulebook.Deploy` (the release and the refresh of the template, WP13) and `Rulebook.Common` (the git runner and the ordinal collections the others share, #78, the JSON file reader, #121, the JSON schema evaluator, D56, and the engine ref with the schema, script and docs URL builders, D52) (written). | WP03 to WP10, #78, WP13, WP14 |
| `actions/` | Composite actions, one folder each with `action.yaml` and its entry script. | WP03 to WP09 |
| `actions/Validate/` | `action.yaml` and `Validate.ps1`: checks C1 to C16, annotations, the job summary with the effective diff ([ARCHITECTURE.md](docs/ARCHITECTURE.md) section 5.5). | WP03 |
| `actions/Publish/` | `action.yaml` and `Publish.ps1`: install the pinned Hugo, stage the endpoints, the rendered skeletons, `rulebook.json`, the catalog and `index.html`, build the dashboard site, the Pages preflight, deploy to GitHub Pages or push to a dist repository (`dist-repo`, #55), the reachability check ([ARCHITECTURE.md](docs/ARCHITECTURE.md) section 7.2, [docs/reference/publish-targets.md](docs/reference/publish-targets.md)). | WP05 |
| `actions/CheckForUpdates/` | `action.yaml` and `CheckForUpdates.ps1`: the template update check (`update` other than `'Y'`) and the update pull request or direct commit (`update: 'Y'`), with the token from `GHTOKENWORKFLOW` ([docs/reference/update-mechanics.md](docs/reference/update-mechanics.md)). | WP07 |
| `actions/ScanDiagnostics/` | `action.yaml` and `ScanDiagnostics.ps1`: the diagnostic scan, its living pull request on `scan-diagnostics/<branch>` or a direct commit, and the dry run ([docs/reference/scan-mechanics.md](docs/reference/scan-mechanics.md)). | WP08 |
| `actions/ChangeRule/` | `action.yaml` and `ChangeRule.ps1`: set or remove one override entry for a level and stage selection, regenerate and validate, and open the pull request on `change-rule/<ruleId>/<yyMMddHHmmss>` or push a direct commit ([docs/reference/change-mechanics.md](docs/reference/change-mechanics.md)). | WP09 |
| `actions/ApplyChangeSet/` | `action.yaml` and `ApplyChangeSet.ps1`: the change set of a `rulebook-change` issue: the push-permission gate (author and editor), the duplicate guard, the body parser, the label, the plan, and the pull request on `rulebook-change/<issue>/<yyMMddHHmmss>` or a direct commit, with every outcome commented on the issue ([docs/reference/change-mechanics.md](docs/reference/change-mechanics.md) sections 13 to 15). | WP15 |
| `scripts/` | User-facing scripts downloaded and run outside the engine, self-contained (no engine module, PowerShell 7): `Get-RulebookSkeletons.ps1` downloads the published skeletons of a level into `.rulebook/` of an AL project, one per stage ([ARCHITECTURE.md](docs/ARCHITECTURE.md) section 6.3); `New-RulebookOffLevel.ps1` writes the everything-off root level `base/off.ruleset.json` in a clone of an organization rulebook repository ([docs/authoring-levels.md](docs/authoring-levels.md)). | WP06 ([#8](https://github.com/ALCops/rulebook-engine/issues/8)), WP10 ([#12](https://github.com/ALCops/rulebook-engine/issues/12)) |
| `template/` | Source of the template content deployed to `ALCops/rulebook`, 102 files: 16 hand-written files (`.gitattributes`, `.editorconfig`, settings, `Validate.yaml`, `Publish.yaml`, `UpdateRulebookSystemFiles.yaml`, `ScanDiagnostics.yaml`, `ChangeRule.yaml`, `ApplyRulebookChange.yaml`, the issue form `rulebook-change.yml`, `README.md`, `skeletons/README.md`, `overrides.json`, three quarantine files), the user documentation in `docs/` (19 pages and 2 images, moved from ALCops/rulebook with WP13), the dashboard site in `site/` (33 files, WP14, WP16) and 32 files generated by `tools/rulebook/Build-Template.ps1` (`base/`, `stages/`, `catalog/`, `skeletons/`, `rulesets/`), see [docs/reference/template-content.md](docs/reference/template-content.md). | WP03, WP04, WP05, WP06, WP07, WP08, WP09, WP13, WP14, WP15 |
| `docs/`, `tools/rulebook/` | Architecture, decision records, level content and the scripts that build it and the template content (`Build-Template.ps1`, WP04). `docs/levels/` holds the pages of the shipped levels, generated by `Build-Template.ps1` (WP10, D49). | written |
| `tools/deploy/` | `Invoke-Deploy.ps1 -Mode release\|refresh [-DryRun]`, the entry script of the two deploy workflows (reads `DEPLOY_APP_ID`, `DEPLOY_APP_PRIVATE_KEY`, `GITHUB_SHA`, `GITHUB_STEP_SUMMARY`), and `keep.txt`, the files of `ALCops/rulebook` the deploy keeps (`LICENSE`). | WP13 |
| `tools/ci/` | `Write-TestSummary.ps1`: the Pester and coverage tables of the `test` job summary and one error annotation per failed test, from the results and coverage files of every `pester` job; never fails the step. `Get-TestGroup.ps1`: the groups of suites the `pester` jobs run in parallel ([#234](https://github.com/ALCops/rulebook-engine/issues/234)). | WP12 |
| `tools/compat/` | `Compare-RulebookContract.ps1`: compares the engine with the last release and fails on a change that breaks [docs/releasing.md](docs/releasing.md) section 4, run by the `compat` job; `RulebookContract.psm1` with the rules, and `allowed.json`, the breaking changes the maintainer allowed without a deprecation. | [#106](https://github.com/ALCops/rulebook-engine/issues/106) |
| `tools/smoke/` | `Invoke-TemplateSmoke.ps1`: the smoke test of the released template, run by hand: creates a repository from it under a personal account, runs its workflows, checks their outcomes and writes a Markdown record; never deletes the repository ([docs/reference/testing.md](docs/reference/testing.md) section 7.3). | [#93](https://github.com/ALCops/rulebook-engine/issues/93) |

## 2. Conventions

- **Line endings and encoding:** UTF-8, LF, a final newline, no trailing whitespace (except in Markdown). `.gitattributes` enforces LF in the index; `.editorconfig` tells the editor.
- **Indentation:** 4 spaces; 2 spaces in `.yml`, `.yaml` and `.json`.
- **Workflow files:** lowercase kebab-case with the `.yml` extension (`ci.yml`), as in the other ALCops repositories. Files under `template/` follow AL-Go naming instead, because an organization repository sits next to AL-Go: PascalCase with the `.yaml` extension (`template/.github/workflows/Validate.yaml`).
- **Check names:** a job has an id and no `name:`, so the check run is named after the id (`test`). The ruleset requires checks by that name; renaming a job id means updating the ruleset in the same pull request.
- **PowerShell:** PowerShell 7.4 or later, runs on Linux, no Windows-only dependency ([D9](docs/adr/0009-tooling-powershell-7-and-pester-on-ubuntu-runners.md)). Tests are Pester 6 with `Should-*` assertions ([D39](docs/adr/0039-test-framework-is-pester-6.md)).
- **Analyzer exclusions:** a rule is excluded in `PSScriptAnalyzerSettings.psd1` only with its reason on the same line, and a non-trivial finding left unfixed gets a spin-off issue.

## 3. Running the checks locally

Requirements: PowerShell 7.4 or later, Pester 6, PSScriptAnalyzer.

```powershell
Install-Module Pester -MinimumVersion 6.0 -Scope CurrentUser
Install-Module PSScriptAnalyzer -Scope CurrentUser
Invoke-ScriptAnalyzer -Path . -Recurse -Settings ./PSScriptAnalyzerSettings.psd1
Invoke-Pester -Path ./tests -Output Normal
```

The CI run with coverage, into a scratch folder outside the repository, and its job summary as Markdown on the console (with coverage the local run took about 1.4 times as long on one Windows machine: 25 instead of 18 minutes):

```powershell
$scratch = Join-Path ([System.IO.Path]::GetTempPath()) 'rulebook-tests'
$config = New-PesterConfiguration
$config.Run.Path = 'tests'
$config.TestResult.Enabled = $true
$config.TestResult.OutputPath = Join-Path $scratch 'testResults.xml'
$config.CodeCoverage.Enabled = $true
$config.CodeCoverage.Path = @('modules', 'actions', 'scripts')
$config.CodeCoverage.OutputPath = Join-Path $scratch 'coverage.xml'
$config.CodeCoverage.UseBreakpoints = $false
$config.CodeCoverage.CoveragePercentTarget = 0
Invoke-Pester -Configuration $config
$null = ./tools/ci/Write-TestSummary.ps1 -TestResultsPath (Join-Path $scratch 'testResults.xml') -CoveragePath (Join-Path $scratch 'coverage.xml') -SummaryPath '' -NoAnnotations
```

The analyzer must print nothing. The conventions of the suites, the fixtures, the helpers and the no-network rule are in [docs/reference/testing.md](docs/reference/testing.md). Outside GitHub Actions the Linux smoke case is skipped (it runs only when `$env:GITHUB_ACTIONS` is set). The effective-diff tests of the Generate suite and the diff tests of the Validate action suite need `git` on the path and are skipped without it.

When a change touches `tools/rulebook/` or `docs/rulebook/`, also run `pwsh ./tools/rulebook/Test-Rulebook.ps1` (checks V1 to V15 of [docs/rulebook/verification.md](docs/rulebook/verification.md); CI runs it too). The three scripts in `tools/rulebook/` import `modules/Rulebook.Generate.psd1` for the diagnostic sort key (`Get-DiagnosticSortKey`) and build paths with `Join-Path` segments, never a Windows separator. Regenerating the level content with `Extract-Inventory.ps1` needs the sibling clones `../Analyzers` (read at the release tag `-AnalyzersTag`, whatever is checked out) and `../nav-sdk-source`.

`tests/Docs.Tests.ps1` checks the user documentation in `template/` too (`template/README.md` and `template/docs/`, the pages the deploy carries to ALCops/rulebook): links that stay inside `template/`, fenced JSON, and the Status line, Contents and troubleshooting table of every user page.

When a change touches `template/site/`, run the cart tests with `node --test tests/site/*.test.mjs` (Node 20 or later, no npm) and build the site against the committed fixture with Hugo 0.156.0 or later, extended (CI pins 0.167.0); the Site suite builds it too when `hugo` is on the path. `site/data/` and the build output are gitignored, so build into a folder outside the repository:

```powershell
New-Item -ItemType Directory -Force template/site/data | Out-Null
Copy-Item tests/fixtures/site-data/rulebook.json template/site/data/
hugo --source template/site --destination (Join-Path ([System.IO.Path]::GetTempPath()) 'rulebook-site') --baseURL https://contoso.github.io/rulebook/ --noBuildLock
```

Every file under `template/` is LF without BOM (the Template suite checks it); on a clone with `core.autocrlf` true, write site files with LF explicitly. The site files name no ALCops URL and no branch (the Deploy suite checks it).

`template/site/static/favicon.png` is a committed 180 px rendering of `favicon.svg`; there is no build step for it. After a change to `favicon.svg`, render it again once with a throwaway Playwright in a scratch folder outside the repository (`npm install playwright`, `npx playwright install chromium`) and this script, `node favicon.mjs <favicon.svg> <favicon.png>`, then commit the PNG:

```javascript
import { chromium } from 'playwright';
import fs from 'node:fs';
const [svgPath, pngPath] = process.argv.slice(2);
const svg = fs.readFileSync(svgPath, 'utf8').replace('<svg ', '<svg width="180" height="180" ');
const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 400, height: 400 }, deviceScaleFactor: 1 });
await page.setContent(`<div style="width:180px;height:180px">${svg}</div>`);
await page.locator('div').screenshot({ path: pngPath, omitBackground: true });
await browser.close();
```

After any change to `docs/rulebook/`, `modules/Rulebook.Template.psm1`, `modules/Rulebook.Levels.psm1` or `template/.github/Rulebook-Settings.json`, run `pwsh ./tools/rulebook/Build-Template.ps1` and commit `template/` and `docs/levels/` with the change; the drift test in `tests/Rulebook.Template.Tests.ps1` fails otherwise. `Build-Template.ps1 -WhatIf` lists what is out of date without writing. The maintainer workflow for a placement change is [docs/authoring-levels.md](docs/authoring-levels.md).

## 4. CI

`.github/workflows/ci.yml` runs on every pull request and on every push to `main` or a release branch (`v*`), on `ubuntu-latest`:

| Job | Timeout | Took | What |
|---|---|---|---|
| `analyze` | 10 minutes | 77 s | PSScriptAnalyzer over the whole repository (fails on any finding, after printing the findings table) and the matrix checks V1 to V15 (`tools/rulebook/Test-Rulebook.ps1`, which exits 1 on a failed check). |
| `pester (publish)`, `pester (scan)`, `pester (change)`, `pester (rest)` | 10 minutes each | 187, 166, 129 and 155 s (Pester 166, 147, 109 and 134 s) | One group of suites each, in parallel. |
| `test` | 5 minutes | 11 s | Waits for `analyze` and every `pester` job, writes the job summary of all groups and fails unless all of them succeeded. The required check (section 6). |
| `scan-action` | 20 minutes | | Below. |
| `compat`, `validate-action`, `publish-action`, `update-action`, `changerule-action`, `applychangeset-action`, `compile-fixture` | 15 minutes each | | Below. |

The column *Took* is CI run [53293881644](https://github.com/ALCops/rulebook-engine/actions/runs/53293881644), the first with this layout; the whole workflow took 4 min 49 s. The slowest `pester` job uses a third of its timeout.

Until [#234](https://github.com/ALCops/rulebook-engine/issues/234) one `test` job did all of the first three rows: 14 min 54 s, of which Pester 807 s. Its 15-minute timeout cancelled one run on `main` four times in a row on 2027-01-02, and was 25 minutes from then until the split ([#233](https://github.com/ALCops/rulebook-engine/pull/233), [#187](https://github.com/ALCops/rulebook-engine/issues/187), [#152](https://github.com/ALCops/rulebook-engine/issues/152)). The slow suites are faster now and the rest runs in parallel; the durations per suite, and how they were measured, are in [docs/reference/testing.md](docs/reference/testing.md) section 4.2. A `pester` job that comes near its timeout means a slow suite: read the Seconds column of the job summary and fix the suite, or move one to another group, before raising the timeout.

`tools/ci/Get-TestGroup.ps1` holds the groups; the group `rest` is every suite the other three do not list, so a new suite runs without an edit, and `tests/Get-TestGroup.Tests.ps1` fails when a suite is in no group or the matrix misses a group. A `pester` job installs Pester 6 and runs its suites with `Normal` verbosity and JaCoCo line coverage of `modules/`, `actions/` and `scripts/` (profiler tracer, no target: coverage is a report, not a gate, [D51](docs/adr/0051-test-coverage-is-a-report-not-a-gate.md)); the documentation suite reads the user documentation from `template/` of the checkout. `test` writes the summary with `tools/ci/Write-TestSummary.ps1`: a Pester table per test file, a coverage table per source file, merged over the groups, and one error annotation per failed test. Read it on the run's Summary tab, `gh` does not show it; the tables and the accepted untested paths are described in [docs/reference/testing.md](docs/reference/testing.md) sections 4 and 6. Its `testResults` artifact holds `testResults-<group>.xml` (NUnit) and `coverage-<group>.xml` (JaCoCo) of every group, also after a failure. `test` runs with `if: always()`, because GitHub counts a skipped job as a passed required check. The workflow token is read-only, and a new push to a pull request cancels its running job; pushes to `main` and release branches always finish.

`validate-action` runs the composite action from the checkout (`uses: ./actions/Validate`) the way an organization workflow does: it must pass on `tests/fixtures/repos/valid-minimal`, pass on `template/` with `failOnWarning` (no warning either), and fail on `tests/fixtures/repos/stale-endpoints`, and the job fails otherwise. Its three steps pass `checkForUpdates: 'false'`, so the fixtures are not compared with `ALCops/rulebook`. On a pull request its `template/` step shows the effective diff of the template endpoints against the base branch. Its step on `stale-endpoints` prints one expected C12 error annotation.

`publish-action` copies `template/` to `.ci-org` and `.ci-org-plain` (with `site.enabled` false) in the workspace, because Publish writes `site/data/rulebook.json` into the repository it stages, and runs `uses: ./actions/Publish` on `.ci-org` with `baseUrl: https://example.github.io/rulebook` and `deploy: 'false'` (staging only: no Pages preflight, no deploy, no reachability check). The action's own Install Hugo step installs the pinned Hugo with `sudo dpkg -i`. The job asserts the exact top level of the staging folder (`catalog`, `css`, `index.html`, `js`, `levels`, `rulebook.json`, `rules`, `rulesets`, `setup`, `skeletons`, `stages`), the 12 endpoints and 12 skeletons, `rulebook.json` with its base URL, repository, level and stage slugs, 634 rules of 12 cells, the issue form, the `preview` user page and no override justification, the catalog byte for byte, `index.html` with the matrix marker of the first stage and 634 rows, 3 stage, 4 level and 634 rule pages, the setup page with the init command of the first level, the six assets and no list page, `404.html` or build lock, the rendered URL in `skeletons/strict.ci.ruleset.json` and that `skeletons/README.md` is not staged; a Page sizes step writes the size of every stage and level page, the largest and the smallest rule page and the totals to the job summary, and `node --test tests/site/*.test.mjs` runs the cart tests. It then serves the staging folder with `python3 -m http.server` on `127.0.0.1`, runs `scripts/Get-RulebookSkeletons.ps1 -Level strict` against it over real HTTP (with three expected warnings, because the site was staged for another base URL) and compares the SHA-256 of the three written files with the staged skeletons and with `curl` downloads of the same URLs, then gives the downloaded `ci.ruleset.json` a rule and the include of another level, runs the script with `-RefreshInclude` and fails when any byte but the value of `includedRuleSets` changed or when one of the other two files, right already, was rewritten (its write time moved). An `if: always()` step stops the server. The job then uploads the staging folder as the `publish-staging` artifact, stages `.ci-org-plain` and checks the plain `index.html` with the "Set up an AL project" section and the data files, and requires the action to fail on `template/` without the `baseUrl` input with its `failure` output `baseUrl-empty`, so a crash or another error does not pass (the step prints one expected error annotation with the proposed URL). A real deploy needs a Pages site and runs in an organization repository; the live run is in [docs/reference/publish-targets.md](docs/reference/publish-targets.md) section 6.

`update-action` runs `uses: ./actions/CheckForUpdates` in check mode on `tests/fixtures/repos/update-org` with the local templates of `tests/fixtures/templates/` (no download, no token): against `v1` it must report `updatesAvailable` `false`, against `v2` `true`, and in update mode without a token it must fail with the `failure` output `token`; a guard step fails the job on any other outcome (it prints one expected error annotation, the missing secret).

`changerule-action` runs `uses: ./actions/ChangeRule` on a copy of `tests/fixtures/repos/valid-minimal` in `RUNNER_TEMP` (no token, nothing pushed): `AA0001` `None` for every level and stage must fail with the `failure` output `token` (the change is valid and changes nine endpoints, so the token guard, which runs after the local plan, fires); `AA0072` `Info` for every level and stage without a justification must succeed with `noop` `true` (the fixture has exactly that entry, and an empty justification keeps its text); `LC9999` must fail with `validation`. A guard step fails the job on any other outcome (the run prints two expected error annotations).

`applychangeset-action` runs `uses: ./actions/ApplyChangeSet` five times on a copy of `tests/fixtures/repos/valid-minimal` in `RUNNER_TEMP`, each with an issue file written by the first step (`issuePath`: the issue from the file, nothing read from or posted to GitHub, no token, nothing pushed): `AA0001` `None` for every level and stage must fail with `failure` `token`; a `release` of `LC0099` for `ci` must fail with `token` and `changedEndpoints` `essential.ci,recommended.ci,strict.ci,complete.ci`; `AA0072` `Info` for every level and stage must succeed with `noop` `true` and `issueState` `closed-completed`; `LC9999` must fail with `validation` and `issueState` `open`; an author with `read` permission must give `result` `refused` and `issueState` `closed-not-planned`. A last step fails the job on any other outcome (the run prints three expected error annotations).

`scan-action` runs `uses: ./actions/ScanDiagnostics` with `dryRun: 'true'` against the real packages on nuget.org (no token, nothing pushed; the unit suites use stub packages): on `template/` without a policy it must fail with the `failure` output `policy` (one expected error annotation); on a copy of `template/` with a policy it must scan both stable versions, give at least 600 catalog entries a package, write a valid `catalog/scan-state.json` and leave a candidate without validation errors, and it prints the new ids, the refreshed titles and docs links and the ids without a package; on `tests/fixtures/repos/scan-org` (30 catalog ids) it must quarantine at least 500 new ids in `default` and `ci` and leave `quarantine.vnext.json` alone; a second dry run on the scanned template must give `nothing-new` in under 60 s. nuget.org moves, so the checks are lower bounds.

`compile-fixture` runs after `publish-action`, downloads its `publish-staging` artifact and compiles `tests/fixtures/al/compile` with the real AL compiler once per level and stage, each with the staged skeleton and its include pointed at the staged endpoint file (the compiler refuses a URL on `127.0.0.1`). It fails on an unexpected exit code or error, on AL1003 in a log, and when AA0137 does not come out at the action `rulebook.json` gives that level and stage; the job summary holds the versions and the result table. It needs nuget.org and the MSSymbols feed, and it is not a required check. Details: [docs/reference/testing.md](docs/reference/testing.md) section 7.1.

`compat` compares the schemas, the settings keys, the severities of the Validate checks, the action inputs and outputs and the file classes with the newest `v1.*` tag and fails on a change that breaks [docs/releasing.md](docs/releasing.md) section 4, unless an expired deprecation or `tools/compat/allowed.json` covers it. It is not a required check. Details: [docs/reference/testing.md](docs/reference/testing.md) section 4.1.

The ruleset requires the checks of section 6; `compile-fixture` and `compat` are not among them.

The module versions are pinned in `ci.yml` (PSScriptAnalyzer 1.25.0, Pester 6.2.0) and bumped by hand, because Dependabot does not cover the PowerShell Gallery; it only updates the action tags. So are the AL compiler and the platform major of `compile-fixture` (`AL_TOOLS_VERSION` 18.1.43.24897, `AL_PLATFORM_MAJOR` 28).

The action tags of the template's workflows (`template/.github/workflows/`) ship to every organization repository through the deploy and the update, so they are kept current the same way ([#50](https://github.com/ALCops/rulebook-engine/issues/50)): the one `github-actions` entry of `.github/dependabot.yml` lists three `directories`: `/` (Dependabot reads `.github/workflows/` and a root `action.yml`), `/template/.github/workflows` (outside the root Dependabot reads every `*.yml` and `*.yaml` file of the directory itself, which is why the entry names the workflow folder and not `/template`) and `/actions/*` (the composite actions, next paragraph), in the one `github-actions` group, so one pull request bumps an action everywhere (with `directories`, dependabot-core compiles the changes of every directory into one change per group). It ignores `ALCops/rulebook-engine*`: the template's `ALCops/rulebook-engine/actions/<Name>@main` references are the engine's own and are rewritten by the deploy ([D53](docs/adr/0053-template-main-is-the-release-preview-the-bleeding-edge-and-deprecations-replace-majors.md)). The `Template workflow action tags (#50)` cases of `tests/Rulebook.Template.Tests.ps1` are the guard: every third-party action a template workflow uses must have exactly one ref in `.github/workflows/` and the same one there, so a template tag that lags behind, an action without a counterpart in the engine's workflows or a Dependabot pull request that bumps only one of the two folders fails `test`; a new action in a template workflow needs a use in an engine workflow at the same tag. The tests that compare a template workflow with a pattern or with a copy in the docs ignore the tags of third-party actions, so such a pull request passes untouched; the copy in the docs (`docs/dashboard.md` section 8) may lag on those tags. A Dependabot pull request that changes a file under `template/` reaches every organization through the update pull request but brings no `RELEASENOTES.md` line: the maintainer adds one (section 7) to its branch before merging.

The third-party actions inside the composite actions under `actions/` (today `actions/upload-pages-artifact` and `actions/deploy-pages` in `actions/Publish/action.yaml`) are covered by the `/actions/*` entry ([#172](https://github.com/ALCops/rulebook-engine/issues/172)). It is a glob and not a list of folders, so a new action folder is covered without an edit here; `directories` supports globs, `directory` does not, and `*` matches one level, so every action stays directly under `actions/`. The `Composite action tags (#172)` cases of `tests/Rulebook.Template.Tests.ps1` are the guard: every third-party action in `actions/*/action.yaml` is pinned to a version tag or a full commit sha, and has one ref across the composite actions and `.github/workflows/`. An action that only a composite action uses, as the two Pages actions are, needs no counterpart in a workflow. `tests/Publish.Action.Tests.ps1` accepts any ref of the two and [docs/reference/publish-targets.md](docs/reference/publish-targets.md) names none, so a Dependabot pull request passes untouched. A green CI does not prove a bump of the two Pages actions: `publish-action` stages with `deploy: 'false'` and never runs them, so read their release notes before merging. The bump reaches every organization with the next deploy of `v1`, so the maintainer adds the `RELEASENOTES.md` line here too.

## 5. Branches and releases

`main` is the development branch. Organization workflows run the engine's floating release branch `v1`, which every deploy (the Deploy workflow) moves to a commit of `main` and tags `v1.x.y`; the deploy copies `template/` to `ALCops/rulebook@main`, the template's default branch and release, with every engine reference rewritten to `v1` and the template references left at `main`, and tags it too ([D53](docs/adr/0053-template-main-is-the-release-preview-the-bleeding-edge-and-deprecations-replace-majors.md); WP13, [#15](https://github.com/ALCops/rulebook-engine/issues/15); [#104](https://github.com/ALCops/rulebook-engine/issues/104)). Fixes reach `v1` without touching any organization repository. Only the canary rulebook runs engine `main`: the Refresh Template workflow keeps `ALCops/rulebook@preview` equal to `template/` with the template references rewritten to `preview`, and the canary follows `@preview`. There are no majors: a breaking change ships as a deprecation with a published removal date. How a release is cut, the hotfix route, what a release promises, the deprecation procedure and the repository settings the deploy needs: [docs/releasing.md](docs/releasing.md). Code in the engine names no release branch: the modules and actions build every schema, script and docs URL from the ref they were called with (`Get-RulebookEngineRef`, `Get-RulebookSchemaUrl`, `Get-RulebookScriptUrl` and `Get-RulebookDocsUrl` of `Rulebook.Common`; the docs URL maps the engine ref to the template ref that holds the page, `v1` to `main` and `main` to `preview`), and `template/` says `main`.

Release notes are written by hand in [RELEASENOTES.md](RELEASENOTES.md). Its top `## vX.Y.Z` heading (with an optional prerelease suffix such as `-beta.1`) is the version the next deploy releases. Every pull request adds one line at the end of that section, in the words of its title; the first pull request after a release adds the next heading. The deploy refuses a version whose tag exists, writes the section into the GitHub Release and copies the whole file into the template as `.github/RELEASENOTES.copy.md`, which an organization's update pull request quotes. A release that starts a deprecation lists it under a "Deprecations" line with the replacement and the removal date. D52 superseded the generated notes of D38; D53 superseded D52 and keeps these notes.

## 6. Repository settings

Applied on 2026-10-03 by the WP00 pull request ([#2](https://github.com/ALCops/rulebook-engine/issues/2)) with the commands below. Changing a setting means changing this section in the same pull request.

| Setting | Value | Command |
|---|---|---|
| Ruleset `protect-main` on the default branch | Pull request required, 0 approvals, deletion and force-push blocked, checks `test`, `validate-action`, `publish-action`, `update-action`, `scan-action`, `changerule-action` and `applychangeset-action` from GitHub Actions required, no bypass actors. `validate-action` was added on 2026-10-06 with the WP03 pull request ([#46](https://github.com/ALCops/rulebook-engine/pull/46)) through a PUT of the same JSON. `publish-action` was added the same way on 2026-10-06, after the first CI run of the WP05 pull request ([#59](https://github.com/ALCops/rulebook-engine/pull/59)) had reported the check; the PUT kept the other rules as the GET returned them. `update-action` is added the same way after the first CI run of the WP07 pull request ([#9](https://github.com/ALCops/rulebook-engine/issues/9)) has reported the check, and `scan-action` after the first CI run of the WP08 pull request ([#10](https://github.com/ALCops/rulebook-engine/issues/10)), `changerule-action` after the first CI run of the WP09 pull request ([#11](https://github.com/ALCops/rulebook-engine/issues/11)), `applychangeset-action` after the first CI run of the WP15 pull request that adds the job ([#17](https://github.com/ALCops/rulebook-engine/issues/17)). | `gh api --method POST ... rulesets --input ruleset-engine.json`, later `gh api --method PUT ... rulesets/24420852 --input ruleset-engine.json` |
| Workflow permissions | Read-only `GITHUB_TOKEN` (applied). "Actions may create and approve pull requests" is not applied yet: the repository-level PUT is refused (409) while the organization policy "Allow GitHub Actions to create and approve pull requests" is off. An org admin enables it under Org Settings > Actions > General; then the PUT below applies. | `gh api --method PUT ... actions/permissions/workflow` |
| Labels | `dependencies` and `skip-changelog`, next to the defaults (`enhancement`, `bug`, `documentation`). Optional since D52: they sort pull requests, nothing reads them. | `gh label create` |

The ruleset, saved as `ruleset-engine.json` outside the repository (`integration_id` 15368 is the GitHub Actions app, so a commit status of the same name from another source does not count):

```json
{
  "name": "protect-main",
  "target": "branch",
  "enforcement": "active",
  "bypass_actors": [],
  "conditions": { "ref_name": { "include": ["~DEFAULT_BRANCH"], "exclude": [] } },
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    { "type": "pull_request", "parameters": {
        "required_approving_review_count": 0,
        "dismiss_stale_reviews_on_push": false,
        "require_code_owner_review": false,
        "require_last_push_approval": false,
        "required_review_thread_resolution": false } },
    { "type": "required_status_checks", "parameters": {
        "strict_required_status_checks_policy": false,
        "do_not_enforce_on_create": false,
        "required_status_checks": [
          { "context": "test", "integration_id": 15368 },
          { "context": "validate-action", "integration_id": 15368 },
          { "context": "publish-action", "integration_id": 15368 },
          { "context": "update-action", "integration_id": 15368 },
          { "context": "scan-action", "integration_id": 15368 },
          { "context": "changerule-action", "integration_id": 15368 },
          { "context": "applychangeset-action", "integration_id": 15368 } ] } }
  ]
}
```

The commands:

```sh
gh api --method POST -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" \
  repos/ALCops/rulebook-engine/rulesets --input ruleset-engine.json
gh api repos/ALCops/rulebook-engine/rulesets --jq '.[] | {id,name,enforcement}'

gh api --method PUT repos/ALCops/rulebook-engine/actions/permissions/workflow \
  -f default_workflow_permissions=read -F can_approve_pull_request_reviews=true

gh label create dependencies -R ALCops/rulebook-engine --color 0366d6 --description "Dependency updates (Dependabot)"
gh label create skip-changelog -R ALCops/rulebook-engine --color cfd3d7 --description "Exclude from release notes"
```

`ALCops/rulebook` gets the same ruleset without the `required_status_checks` rule (it has no CI) and the same workflow permissions. The deploy (WP13) adds settings on both repositories: the ALCops deploy App, its variable and secret on the engine, the App as bypass actor of `protect-main` on `ALCops/rulebook`, the engine's release-branch ruleset and the tag rulesets on both, and Actions off on `ALCops/rulebook`. The switch of #104 (D53) is applied with its live run after the merge, on 2026-10-11: the default branch of `ALCops/rulebook` becomes `main`, which `protect-main` then protects and the release pushes as the App; the template's release-branch ruleset `protect-release` is deleted, `preview` stays unprotected and the canary rulebook moves to `@preview`. The settings and the commands of the switch are in [docs/releasing.md](docs/releasing.md) section 7.

## 7. Pull requests

- One line under the top heading of `RELEASENOTES.md`, and a title that reads as a release line: the line repeats the title, so a change to level content names the diagnostic ids and the file in both. The line names no template URL in the `ALCops/rulebook@main` or `/rulebook/blob/main/` form: the refresh rewrites `.github/RELEASENOTES.copy.md` on `preview` and would turn it into `preview`. An engine URL (`rulebook-engine/...main`) is rewritten on purpose (to `v1` on a release).
- `Closes #n` for the issue it finishes, and only when the acceptance section below has no unticked box that is not deferred.
- An `## Acceptance` section in the body of a pull request that closes or advances an issue: every acceptance criterion of the issue, copied as a checkbox. A box is ticked only with its evidence on the same line: a test name, a CI job, a log excerpt, a screenshot (a headless browser against a local build is enough for the site; a scratch repository when the criterion needs GitHub itself: Pages, Actions, issue forms), or a live-run link. An issue without criteria gets the line `none in the issue`. Two prefixes defer a box, each with the reason on its line: `After release:` for a criterion that only a deploy can show, and `In <owner/repo>:` for one whose deliverable is a pull request in another repository. A deferred box does not block the merge; any other unticked box does: the pull request stays open until the criterion is verified, by hand when nothing here can verify it. A *Not exercised* item blocks only when a criterion depends on it. While such a box waits, the pull request says `Part of #n (held on acceptance)` instead of `Closes`. With `After release:` boxes the pull request says `Part of #n (after release)` (with `; after release` next to a `follows` reason) and the issue stays open; after the deploy the maintainer ticks them in the issue and closes it ([docs/releasing.md](docs/releasing.md) section 2).
- Reviewed before merge: by another maintainer, or by an automated code review whose outcome is recorded in the PR body. The ruleset requires no approval, so this rule is kept by convention.
- Work found on the way becomes its own issue through the *Task or spin-off* form, linked from the originating issue; it is not added to the current pull request.
- The [definition of done](README.md#definition-of-done) in the README applies.
- An unattended run of the board (`/board-loop`, [.claude/skills/board-loop/SKILL.md](.claude/skills/board-loop/SKILL.md)) follows the same rules: it opens the pull request, records the automated review in the body and squash-merges it once the checks are green and no box of its acceptance section that is not deferred is unticked; the executor ticks with evidence and the reviewer audits the ticks. A pull request with an unticked box stays open and ready with `Part of #n (held on acceptance)`, and a *needs-input* issue names the criteria for the maintainer to check; once the maintainer has ticked them in the pull request body and removed `needs-input` from the issue, the next run merges it (a box the maintainer ticked stands; its line keeps the `not verified:` reason). The maintainer reviews the merged pull requests.
