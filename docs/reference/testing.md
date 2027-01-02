# Testing

How the engine is tested: the conventions the Pester suites follow, the fixtures and helpers they share, what CI reports, the no-network rule, the code paths no test reaches and why, and the heavier test layers beyond Pester. The decisions are [D9](../adr/0009-tooling-powershell-7-and-pester-on-ubuntu-runners.md), [D12](../adr/0012-testing-scope-for-v1-is-pester-unit-tests.md), [D39](../adr/0039-test-framework-is-pester-6.md) and [D51](../adr/0051-test-coverage-is-a-report-not-a-gate.md); the commands are in [CONTRIBUTING.md](../../CONTRIBUTING.md) sections 3 and 4.

> **Status:** written by WP12 ([#14](https://github.com/ALCops/rulebook-engine/issues/14)). Code: `tests/`, `tools/ci/`, the jobs `analyze`, `pester` and `test` of `.github/workflows/ci.yml`. Everything below is derived from that code unless it says otherwise.

---

## Contents

1. [Conventions](#1-conventions)
2. [Fixtures](#2-fixtures)
3. [Helpers](#3-helpers)
4. [CI reporting and coverage](#4-ci-reporting-and-coverage)
5. [No network](#5-no-network)
6. [Accepted untested paths](#6-accepted-untested-paths)
7. [Later layers](#7-later-layers)

---

## 1. Conventions

- **Framework.** Pester 6 with the `Should-*` assertions ([D39](../adr/0039-test-framework-is-pester-6.md)): `Should-Be`, `Should-BeCollection`, `Should-MatchString`, `Should-Throw -ExceptionMessage`, `Should-Invoke` (not `Should -Invoke`). A filtered mock has no fall-through: a call that matches no filter runs the real command.
- **One suite per unit.** `tests/<Module>.Tests.ps1` per module (`Rulebook.Generate.Tests.ps1`), `tests/<Action>.Action.Tests.ps1` per action entry script, `tests/<Script>.Tests.ps1` per script under `scripts/`, `tools/ci/`, `tools/compat/` and `tools/smoke/` and for three of `tools/rulebook/` (`Build-Matrix`, `Extract-Inventory`, `Test-Rulebook`), plus `Schemas.Tests.ps1`, `Fixtures.Tests.ps1`, `Docs.Tests.ps1` and `Smoke.Tests.ps1`. Inside a suite there is one `Describe` per function, or per check or topic where that reads better (the Validate suite has one `Describe` per check, `C1` to `C16`).
- **Module lifetime.** `BeforeAll` imports the modules with `Import-Module -Force` and dot-sources the helpers; `AfterAll` removes the modules, `Rulebook.Common` included, so the next suite starts clean.
- **Size of the copy.** What the engine computes per id, level and stage costs seconds on the 634 ids of `template/` ([#234](https://github.com/ALCops/rulebook-engine/issues/234)). A test that proves a mechanism works on a copy of a repository fixture or of `New-SmallTemplate` (built once per suite in `BeforeAll`); only a test of the shipped content or its counts copies `template/` itself. No test waits for the retry delays of a request: a NuGet source that must fail is an empty folder.
- **Files.** A case works on a copy in `TestDrive`, in a folder of its own (`Get-TestFolder`: `Join-Path $TestDrive <12 hex>`), never on the fixtures themselves.
- **Action entry scripts** run in-process: `& $script:entry @Parameters 6>&1` with the console lines collected from the information stream, `GITHUB_OUTPUT`, `GITHUB_STEP_SUMMARY`, `GITHUB_REPOSITORY` and the token variables saved in `BeforeAll` and restored in `AfterAll`. The scripts re-import their modules with `-Force`, so a `Mock` does not reach the commands the modules call: the scripts have seams instead (`-PublishCommand`, `-TemplatePath` and `-InstalledTemplatePath`, `-PackageSource`, `-ApiUrl 'http://127.0.0.1:9'`, `-HugoPath` with the stand-in `tests/Helpers/HugoStub.ps1`). A `Mock` without `-ModuleName` does reach a command the script calls itself (the Publish action suite mocks `Install-Hugo` and `Resolve-RulebookPublishTarget` that way). A seam scriptblock that needs a test value captures it with `.GetNewClosure()`.
- **Time and randomness.** Functions that stamp a date take `-Now`; branch names and justifications in the suites are fixed by it.
- **Skip guards.** Pester evaluates `-Skip:` at discovery, before any `BeforeAll` runs, so a guard is set at discovery too: `$script:gitMissing = $null -eq (Get-Command git -ErrorAction SilentlyContinue)` in the file's `BeforeDiscovery` with `-Skip:$gitMissing`, or the expression inline in `-Skip:(...)`. Never use a `BeforeAll` variable in `-Skip:`: it is still empty at discovery, so the guard decides wrongly: the case runs where it should skip, or with a negated guard is skipped everywhere.
- **git.** Every case that fails without git has such a guard and is skipped without it; a case whose code only uses git when it is there needs none. A module runs git through `Invoke-Git` of `Rulebook.Common`, so `Mock Invoke-Git -ModuleName <module>` is the seam; a mock that runs the real one calls `Rulebook.Common\Invoke-Git`. The path without git mocks `Get-Command` with `-ParameterFilter { $Name -eq 'git' }`. How the runner finds git: section 1.1.
- **Paths.** `Join-Path` with segments, `/` in every comparison of a repository-relative path: the suites run on Linux in CI and on Windows locally.
- **Names.** Test names hold no control characters (they would break the NUnit XML); a `-ForEach` case names its data in the title (`<Name> reports exactly <FindingsText>`).
- **PowerShell versions.** The suites run on pwsh 7.6.7 (Windows 11), 7.6.3 (WSL Ubuntu) and `ubuntu-latest` in CI (7.6.7 since runner image 20261018). Schema checks use the JsonSchema.Net inside pwsh through `Test-RulebookSchema` of `Rulebook.Common` ([D56](../adr/0056-schema-validation-uses-jsonschema-net-directly.md)), not `Test-Json`; the build the module names is checked by the Common suite (in CI only), its API members everywhere.
- **Strict mode.** The modules run with `Set-StrictMode -Version 3.0`; a seam object that may lack a member is read through `PSObject.Properties['Name']`.

### 1.1 How the git runner finds git

`Invoke-Git` starts git by the full path of the first git on `PATH`, resolved with `Get-Command -CommandType Application` on every call, never by the bare name ([#192](https://github.com/ALCops/rulebook-engine/issues/192)).

- **Why, on Linux.** `Process.Start` with `UseShellExecute` false and a bare name looks in the folder of the running program, then in the current directory of the process, and only then in `PATH`. This comes from the .NET source: [`ResolvePath` in `Process.Unix.cs`](https://github.com/dotnet/runtime/blob/cda2c1a4a214859fe1da9e1ceba702b52db30cc2/src/libraries/System.Diagnostics.Process/src/System/Diagnostics/Process.Unix.cs#L688-L730) of .NET 10 (pwsh 7.6) has `// Then check the current directory`, `path = Path.Combine(Directory.GetCurrentDirectory(), filename);` and `if (File.Exists(path))` before `return FindProgramInPath(filename);`. .NET 11 keeps the order ([`ProcessUtils.Unix.cs`](https://github.com/dotnet/runtime/blob/90933ee858194bffda265b3b54bca54bd72ce102/src/libraries/System.Diagnostics.Process/src/System/Diagnostics/ProcessUtils.Unix.cs#L375-L421)).
- **Why, on Windows.** .NET passes the name to `CreateProcess`, which [searches](https://learn.microsoft.com/windows/win32/api/processthreadsapi/nf-processthreadsapi-createprocessw) the current directory of the parent process before `PATH` too.
- **What it prevents.** An action step starts in the workspace, the checkout of the organization repository, so an executable named `git` in the repository root would run with the token environment of a clone or a push. The Common suite plants such a file: one case shows that the bare name runs it, on Linux in CI and on Windows locally, the other that `Invoke-Git` does not. The case sets `[Environment]::CurrentDirectory`, because `Push-Location` does not move the directory of the process.
- **`git.cmd` is not supported.** On Windows the runner looks for `git.exe` only and passes over a `git.cmd` shim; with nothing but a shim on `PATH` it throws `git.exe is not found on PATH`. Started by its full path a shim would run, but through `cmd.exe`, which reads the arguments a second time. Git for Windows installs `git.exe`, and the hosted Windows runners have it.

## 2. Fixtures

Everything under `tests/fixtures/`:

| Folder | Content | Used by |
|---|---|---|
| `repos/` | Organization rulebook repositories. `valid-minimal`, `stale-endpoints` and `update-org` are complete on disk (`$CompleteFixtures` in `RepoFixture.ps1`); every other folder is an overlay holding only the files it changes, laid over `valid-minimal` by `New-FixtureRepo`. | The module and action suites; `scan-org` by the `scan-action` job. |
| `templates/` | `v1` and `v2`, two versions of a mini template, with the exact difference list and the derivation of `repos/update-org` in its [README](../../tests/fixtures/templates/README.md). | The update suites, the `update-action` job. |
| `schemas/` | `<valid\|invalid>/<schema>/<reason>.json`, each invalid file a one-change mutation of a valid one. | `Schemas.Tests.ps1`. |
| `stub-analyzers/` | C# stubs of the compiler and the cop assemblies, compiled with the Roslyn of pwsh into fixture packages once per source hash into the temp folder ([README](../../tests/fixtures/stub-analyzers/README.md)). | The Extract and Scan module suites and the ScanDiagnostics action suite. |
| `matrix/tiny` | A six-id level content in the layout of `docs/rulebook/`; `New-TinyFixtureRepo` builds a repository from it. | The Template, Levels and Site suites; `Build-Matrix.Tests.ps1` (with a `placements.json` written per case). |
| `ci/` | Trimmed captures of the NUnit and JaCoCo files Pester writes. | `Write-TestSummary.Tests.ps1`. |
| `deploy/` | `template-main`, a mini template with every engine and template reference form the deploy rewrites, the forms it leaves alone and a binary PNG; `keep.txt`, a keep list with a nested entry. | `Rulebook.Deploy.Tests.ps1` (with bare template and engine repositories built in `TestDrive`). |
| `site-data/` | `rulebook.json`, the site data export of `repos/valid-minimal` (`Export-RulebookSiteData` with `-GeneratedAt 2026-10-17T00:00:00Z`), and its [README](../../tests/fixtures/site-data/README.md) with the regeneration command. | `Rulebook.Site.Tests.ps1` (the drift test and the site builds), `tests/site/cart-core.test.mjs` (`tests/site/drawer-core.test.mjs`, the cart drawer, needs no fixture). |
| `al/` | `compile`, an AL project with one codeunit whose unused variable raises AA0137 (the fixture of [spike (c)](spikes/c-alc-on-ubuntu.md)). | The `compile-fixture` job (section 7.1). |
| `issues/` | Bodies of `rulebook-change` issues as GitHub renders the issue form: `rulebook-change-opened.md` (the body GitHub wrote for an issue from the form on the WP15 live run of 2026-10-18, byte for byte, without a final line end), a `_No response_` note, prose and two fences, no fence, no Changes section; each described in its [README](../../tests/fixtures/issues/README.md). | `Rulebook.Edit.Tests.ps1` (`ConvertFrom-RulebookIssueBody`, `Read-RulebookChangeSetText`); `ApplyChangeSet.Action.Tests.ps1` (`no-changes-section.md`; its other issues are built per test as JSON files for `-IssuePath`). |

`tests/Fixtures.Tests.ps1` is the one place that says what each repository fixture is and proves: its kind, the exact unique findings of `Test-Rulebook`, and the list `Get-RulebookEndpointChange` would regenerate (or the error the generator throws). It also checks that the template fixtures validate and stay in step with the engine, that every folder under `repos/` has a row in that table and every row a folder, and that every fixture folder is used by a suite, a helper or `ci.yml` (a file of `site-data/` or `issues/` is also named in the README of its group).

## 3. Helpers

The suites dot-source these in `BeforeAll`:

| Helper | Main functions |
|---|---|
| `tests/Helpers/RepoFixture.ps1` | `New-FixtureRepo` (a fixture copied into a folder, an overlay over `valid-minimal`), `Copy-FixtureTree`, `Write-FixtureText`, `Edit-FixtureJson` (edit a JSON file with a scriptblock), `New-FixtureGitRepo` (init, add, commit; returns the sha), `New-BareFixtureRepo`, `Add-RejectPushHook` (a pre-receive hook that refuses `main`, or every push with `-All`: the stand-in for branch protection), `Copy-FixtureTemplate`, `New-SyntheticRulebook` (the 650-id performance rulebook), `New-SmallTemplate` (a copy of `template/` cut down to about 45 of its 634 ids, without a twin pair, with regenerated endpoints, for tests that stage or generate but do not check the shipped content). |
| `tests/Helpers/StubFeed.ps1` | `New-StubFeed` (a NuGet flat container of stub packages), `Expand-StubPackage`, `Get-FaultyToolsFolder`; builds the stubs in a child pwsh and caches them by source hash. |
| `tests/Helpers/MarkdownCheck.ps1` | The checks of `Docs.Tests.ps1`: relative links and anchors (`Test-MarkdownLink`), fenced JSON (`Test-MarkdownJson`), the page shape of the user documentation (`Test-MarkdownShape`, `Test-MarkdownTroubleshooting`). |
| `tests/Helpers/HugoStub.ps1` | A stand-in for `hugo`, passed as `-HugoPath`: records its arguments in `$env:HUGO_STUB_LOG`, writes the pages and assets the shipped site writes from `<site>/data/rulebook.json` (index with the matrix marker, stage, level, setup and rule pages), leaves the marker out with `$env:HUGO_STUB_NOMARKER` and exits with `$env:HUGO_STUB_EXIT` after 25 lines of output. The Site and Publish action suites use it, so the `pester` jobs need no Hugo. |
| `tests/Helpers/EngineRef.ps1` | `Clear-EngineRefEnvironment` (removes `GITHUB_ACTION_REF` and `GITHUB_ACTION_PATH`, returns the old values) and `Restore-EngineRefEnvironment`, in `BeforeAll` and `AfterAll` of every suite that asserts a schema, script or docs URL built from the engine ref (D52); `Rulebook.Common.Tests.ps1` sets and restores the two variables per test itself. |

## 4. CI reporting and coverage

Three jobs of `.github/workflows/ci.yml` share the work ([#234](https://github.com/ALCops/rulebook-engine/issues/234)). `analyze` runs PSScriptAnalyzer and the matrix checks V1 to V15. `pester` is a matrix of four parallel jobs, one per group of suites (`tools/ci/Get-TestGroup.ps1`): each runs Pester with `Normal` verbosity, NUnit results in `testResults-<group>.xml` and JaCoCo line coverage of `modules/`, `actions/` and `scripts/` in `coverage-<group>.xml` (profiler tracer, `UseBreakpoints` false). `test` waits for both, writes one summary of all groups and is green only when every one of them is. Three groups list their suites and `rest` takes every other one, so a new suite needs no edit; `tests/Get-TestGroup.Tests.ps1` checks that every suite is in exactly one group and that the matrix names every group. Coverage is a report, not a gate ([D51](../adr/0051-test-coverage-is-a-report-not-a-gate.md)): `CoveragePercentTarget` is 0, so Pester's console line ends in `/ 0%` and is always met. `tools/rulebook/` is not measured; `Test-Rulebook.ps1` and the template drift test prove its output. That the checks also fail is proven by `tests/Build-Matrix.Tests.ps1` (the refusals of `placements.json`, [#156](https://github.com/ALCops/rulebook-engine/issues/156)) and `tests/Test-Rulebook.Tests.ps1` (V4, V6, V9 and V15, each on a copy of `docs/rulebook/` with one placement changed; the other checks have no failing case).

The `Test summary` step of `test` runs `tools/ci/Write-TestSummary.ps1` on the files of every group, also after a failure (the job has `if: always()`):

- **Pester table:** one row per test file (Tests, Failed, Skipped, Seconds) under a totals line. Ignored and Inconclusive tests count as skipped; a file that failed outside its tests (a parse error, a failed file-level setup) counts as one failed test.
- **Coverage table:** one row per source file (Covered, Missed, Percent of lines, rounded down so only a fully covered file shows 100.0) in ordinal order, and a totals row. The groups measure the same sources and are merged by line: a line is covered when one group covered it.
- **Annotations:** one `::error file=<suite path>,title=Pester::<test name>: <first message line>` per failed test; they show on the run page and in the pull request's Files changed tab.

A missing or unreadable results or coverage file is one line in its section; the script never fails the step (Pester's `Run.Exit` already failed the job). A group whose job died shows as such a line and fails `test` through its result. The `testResults` artifact holds the two files of every group, also after a failure (`testResults-<group>` those of one). Read the tables on the run's Summary tab: `gh` does not show the job summary. The local command (the same configuration into a scratch folder, then the summary on the console) is in [CONTRIBUTING.md](../../CONTRIBUTING.md) section 3.

### 4.1 The compat job

The `compat` job ([#106](https://github.com/ALCops/rulebook-engine/issues/106)) exports the newest `v1.*` tag (`git tag --sort=-v:refname` with `versionsort.suffix=-`, so a prerelease sorts before its release) and runs [`tools/compat/Compare-RulebookContract.ps1`](../../tools/compat/Compare-RulebookContract.ps1) on that folder and the checkout. It enforces [releasing.md](../releasing.md) section 4; the job summary has one row per finding, and every finding that is not allowed is an error annotation. It runs on every pull request and on pushes to `main` and `v*`, and it is not a required check. The rules are in `tools/compat/RulebookContract.psm1`, tested by `tests/Compare-RulebookContract.Tests.ps1`.

| Surface | Compared | Not seen |
|---|---|---|
| Schemas and settings keys | Every file in `schemas/`, with each `$ref` resolved: removed properties and values, new requirements, narrower types and bounds, a changed `default`. | Overlapping `oneOf` branches; whether the default of a new settings key keeps today's behaviour. |
| Validate checks | The `Add-Finding` calls in the source of `Rulebook.Validate`, per check and message: a severity that rises, a new check that does not start as a warning. An error that exists only once a registry entry has expired counts as a warning. | An error that fires in more cases under the same message; checks outside that module. |
| Actions | The inputs, `required` and the outputs of `actions/*/action.yaml`. | A changed input default. |
| File classes | `Get-RulebookFileClass` of both versions for every file either template ships, with `updateMode` at `skip` and at `overwrite`. | A path no template ships. |

A change that cannot be shown to be safe is reported too: a different `pattern`, even a looser one, an unknown schema keyword, a new `patternProperties` entry that may overlap an old one, and an error message that is reworded beyond half of its words. Something the script cannot read (a recursive `$ref`, a splatted `Add-Finding` or one whose `-Rule` is computed, another layout of `action.yaml`) ends it with an error.

Run it locally against a worktree of the tag:

```powershell
git worktree add --detach ../last-release v1.0.0-beta.10
./tools/compat/Compare-RulebookContract.ps1 -Baseline ../last-release -BaselineName v1.0.0-beta.10
git worktree remove ../last-release
```

### 4.2 Durations

Measured for [#234](https://github.com/ALCops/rulebook-engine/issues/234). *CI before* is run [53285406034](https://github.com/ALCops/rulebook-engine/actions/runs/53285406034) of 2027-01-02 (ubuntu-26.04, one `test` job), *CI after* is run [53293881644](https://github.com/ALCops/rulebook-engine/actions/runs/53293881644), the first with the four groups (`ubuntu-latest`); both with coverage on, from their `testResults` files. The local columns are one Windows machine, each suite alone, coverage off.

| Suite | Tests | CI before (s) | CI after (s) | Local before (s) | Local after (s) |
|---|---|---|---|---|---|
| `Publish.Action.Tests.ps1` | 69 | 238.0 | 43.6 | 211 | 134 |
| `Rulebook.Publish.Tests.ps1` | 123 | 151.5 | 38.7 | 89 | 47 |
| `Rulebook.Scan.Tests.ps1` | 63 | 75.0 | 31.7 | 115 | 70 |

Of the 134 s of the Publish action suite, 76 s are one test that asks 37 URLs of a closed port: on that Windows machine a refused connection takes 2 s, while the whole test takes 1.2 s in CI after the change. The suites that run git (the push tests of Publish and Scan, Update, Edit, ApplyChangeSet) are also much slower on Windows than in CI.

**What the time went to.** In CI, per test, before the change:

| Test | Seconds | Cause |
|---|---|---|
| Publish action: 17 tests that stage once | 8.9 to 9.9 each | The endpoints and the site data of 634 ids, 4 levels and 3 stages, computed from a copy of `template/`. |
| Publish action: `commits once for two runs of an unchanged rulebook, and again after a new commit (#175)` | 29.0 | Three stages. |
| Publish action: `stages dist-repo against the raw address ...` and `pushes the staged folder in one commit ...` | 18.3 and 17.0 | Two stages each. |
| Publish: `stages endpoints with justifications ...` (#162) | 26.8 | Two stages, two refused ones and two regenerations of the endpoints. |
| Publish: ten more tests that stage a template copy | 6.2 to 11.3 each | One stage, or the site data of one. |
| Scan: `records no commit without git ...` and `records the checked-out commit through Invoke-Git` | 34.1 and 17.1 | The feed path did not exist, so it was requested as a URL and each scan waited for the retries (2, 5 and 10 s). |

**What changed.** The tests of the Publish suites that prove a mechanism stage a small template (`New-SmallTemplate`, section 3); the shipped content and its counts are still staged from `template/` by the first stage test of the action suite and the first `Describe` of the module suite. The two scan tests use an empty feed. No test was removed, and the merged coverage of the four groups is that of the run before: 7499 of 7671 lines in both CI runs. The slowest test left in the three suites is that first stage test of the action suite, 12.8 s; every other one is under 5 s.

**The groups** (`tools/ci/Get-TestGroup.ps1`) and the seconds of their suites in the same two runs. The Pester step took 166 s in `publish`, 147 s in `scan`, 109 s in `change` and 134 s in `rest`:

| Suite | CI before (s) | CI after (s) | Group |
|---|---|---|---|
| `Publish.Action.Tests.ps1` | 238.0 | 43.6 | `publish` |
| `Rulebook.Publish.Tests.ps1` | 151.5 | 38.7 | `publish` |
| `Rulebook.Scan.Tests.ps1` | 75.0 | 31.7 | `scan` |
| `ScanDiagnostics.Action.Tests.ps1` | 38.0 | 53.2 | `scan` |
| `Rulebook.Update.Tests.ps1` | 33.5 | 30.0 | `rest` |
| `ApplyChangeSet.Action.Tests.ps1` | 33.3 | 27.5 | `change` |
| `Rulebook.Edit.Tests.ps1` | 31.8 | 26.4 | `change` |
| `Rulebook.Template.Tests.ps1` | 25.9 | 31.2 | `publish` |
| `Test-Rulebook.Tests.ps1` | 25.1 | 23.8 | `scan` |
| `Rulebook.Validate.Tests.ps1` | 22.1 | 19.5 | `change` |
| `Validate.Action.Tests.ps1` | 20.8 | 19.5 | `rest` |
| `Get-RulebookSkeletons.Tests.ps1` | 14.6 | 14.0 | `rest` |
| `Rulebook.Site.Tests.ps1` | 13.8 | 16.6 | `publish` |
| `CheckForUpdates.Action.Tests.ps1` | 13.5 | 16.8 | `rest` |
| `Rulebook.Generate.Tests.ps1` | 11.5 | 10.0 | `change` |
| `ChangeRule.Action.Tests.ps1` | 9.4 | 7.9 | `change` |
| `Rulebook.Extract.Tests.ps1` | 8.8 | 13.6 | `scan` |
| `Rulebook.Levels.Tests.ps1` | 8.3 | 10.2 | `publish` |
| `Rulebook.Deploy.Tests.ps1` | 6.2 | 5.7 | `rest` |
| `Fixtures.Tests.ps1` | 5.7 | 5.9 | `rest` |
| `Rulebook.GitHub.Tests.ps1` | 3.9 | 3.4 | `rest` |

The suites not in the table took less than 3 s each before the change.

**Coverage.** Three suites, each run alone without and with it on the Windows machine: the Scan suite took 115 and 117 s, the ApplyChangeSet suite 69 and 79 s, the Site suite 18 and 22 s, and every Pester run took about 20 s more to instrument the sources and write the report. With the groups side by side, three of them took 1.45 to 1.55 times as long with coverage as without. It stays on in every group: D51 reports it on every run.

## 5. No network

No test talks to a server outside the runner. That is a rule kept by review, not a property a run verifies (a decision of the WP12 planning interview). The seams that make it possible:

- **GitHub:** `Invoke-GitHubApi` of `Rulebook.GitHub` is the one mock point of every REST call the other modules make, the template zipball included (`Mock Invoke-GitHubApi -ModuleName Rulebook.GitHub`); the GitHub suite tests `Invoke-GitHubApi` itself and the GitHub App token exchange with `Invoke-WebRequest` mocked.
- **NuGet:** `Invoke-NuGetRequest` of `Rulebook.NuGet` is mocked, or `-Source` points at a folder (a stub feed from `New-StubFeed`, built offline).
- **Publish and the init script:** the reachability and preflight requests of `Rulebook.Publish`, the Hugo download of `Install-Hugo` (with `Invoke-HugoInstallCommand`, `Get-HugoVersionText` and `Test-HugoInstallPlatform` of `Rulebook.Site`) and the downloads of `scripts/Get-RulebookSkeletons.ps1` are mocked at `Invoke-WebRequest`. The `publish-action` job runs the script over real HTTP, as a plain download and with `-RefreshInclude`.
- **Actions:** five of the six action suites pass `-ApiUrl 'http://127.0.0.1:9'` (a port that refuses every connection), so an unmocked call fails at once; the ScanDiagnostics suite stops before any request, at the token guard, an earlier outcome or the `-PublishCommand` seam. The ApplyChangeSet suite reads its issues from files (`-IssuePath`) and, for the API path, points `-ApiUrl` at a fake GitHub API it starts in the suite (`Start-FakeApi`: a `System.Net.HttpListener` on `localhost` with a free port, canned answers per method and path, every request recorded), so its requests never leave the runner either. The update reads `-TemplatePath` folders instead of downloading.
- **git:** real git runs only against repositories in `TestDrive`: bare origins from `New-BareFixtureRepo`, with `Add-RejectPushHook` standing in for branch protection. The token reaches git only as an environment header, and the GitHub suite checks that it never lands in the git config of a clone.

Real packages and real deploys run only in CI jobs and live runs: `scan-action` scans the real packages on nuget.org, `compile-fixture` downloads the AL compiler and the platform symbols (section 7.1), `publish-action` installs the pinned Hugo from its GitHub release, builds the site, stages without deploying, serves the staging folder on `127.0.0.1` and runs the cart and drawer tests (`tests/site/cart-core.test.mjs`, `tests/site/drawer-core.test.mjs`) with `node --test tests/site/*.test.mjs` (Node of `ubuntu-latest`, no npm, no package), and the live runs of the mechanics pages ([update](update-mechanics.md), [scan](scan-mechanics.md), [change](change-mechanics.md)) exercised GitHub itself.

## 6. Accepted untested paths

Every line the coverage report lists as missed, with the reason no test reaches it. The list is the coverage pass of WP12: the paths worth a test got one (the exported functions no suite named, the in-process `Get-AnalyzerDescriptor` call, the publish results and token failures of the action scripts, the reader errors and the files that are not JSON), one function nobody called was removed (`ConvertFrom-JsonFile` of `Rulebook.Generate`), and what is left is defensive (a fault after an earlier check passed), platform or runner-dependent, interactive, or a live-run path. The scan body sections that were a gap then have had fake-plan cases in the Scan suite since [#98](https://github.com/ALCops/rulebook-engine/issues/98), so their row is down to the one branch those cases cannot reach; the totals below still count the 22 lines.

The line numbers are those of the WP12 testing-docs pull request on its Linux CI run (176 of 5720 lines, 96.9 percent); a local Windows run also covers the five lines of the assembly-resolve handler, so it reports 171. When this table and the job summary of a later run disagree, the job summary is the current picture and this table is the reasoning.

| File | Lines | Missed | Reason |
|---|---|---|---|
| `actions/ChangeRule/ChangeRule.ps1` | 41 | 1 | A param-block default (`GITHUB_API_URL`); the profiler tracer does not record default expressions. |
| `actions/ChangeRule/ChangeRule.ps1` | 121-122 | 2 | (#120 numbering.) Defensive: the settings schema check of the plan rejects the name first (the ChangeRule suite proves that order). |
| `actions/ChangeRule/ChangeRule.ps1` | 196 | 1 | (#120 numbering.) The job summary file cannot be written (a runner fault); not reproducible in-process. |
| `actions/ApplyChangeSet/ApplyChangeSet.ps1` | 76 | 1 | (WP15 follow-up numbering, a Linux run of the ApplyChangeSet suite.) A param-block default (`GITHUB_API_URL`); the profiler tracer does not record default expressions. |
| `actions/ApplyChangeSet/ApplyChangeSet.ps1` | 483-484 | 2 | (#120 numbering.) Defensive: an invalid `ghTokenWorkflowSecretName` fails the settings schema (C5) in the candidate first, as for Change Rule (the ApplyChangeSet suite proves that order). |
| `actions/ApplyChangeSet/ApplyChangeSet.ps1` | 616 | 1 | (#120 numbering.) The job summary cannot be rendered; not reproducible in-process. |
| `actions/CheckForUpdates/CheckForUpdates.ps1` | 40 | 1 | A param-block default (`GITHUB_API_URL`); the profiler tracer does not record default expressions. |
| `actions/CheckForUpdates/CheckForUpdates.ps1` | 241 | 1 | (#120 numbering.) The job summary file cannot be written (a runner fault); not reproducible in-process. |
| `actions/Publish/Publish.ps1` | 40 | 1 | A param-block default (`GITHUB_API_URL`); the profiler tracer does not record default expressions. |
| `actions/Publish/Publish.ps1` | 82 | 1 | Settings that are not JSON in the Install phase; the step then skips, and the stage step reports the file. |
| `actions/Publish/Publish.ps1` | 149-151 | 3 | Pages preflight of a real deploy (`-Deploy`); the module function is tested, the action branch runs in the live publish runs only. |
| `actions/Publish/Publish.ps1` | 256-259 | 4 | Reachability reasons of a deployed site; `Test-PublishedEndpoint` is tested in the Publish suite, the action wording only in live runs. |
| `actions/ScanDiagnostics/ScanDiagnostics.ps1` | 36 | 1 | A param-block default (`GITHUB_API_URL`); the profiler tracer does not record default expressions. |
| `actions/ScanDiagnostics/ScanDiagnostics.ps1` | 210 | 1 | (#120 numbering.) The job summary file cannot be written (a runner fault); not reproducible in-process. |
| `actions/Validate/Validate.ps1` | 39 | 1 | A param-block default (`GITHUB_API_URL`); the profiler tracer does not record default expressions. |
| `actions/Validate/Validate.ps1` | 78, 123 | 2 | Verbose note when an optional file is unreadable; the check goes on without it. |
| `actions/Validate/Validate.ps1` | 114, 136-142 | 8 | Event-derived refs and their fetches (`pull_request` base, `push` before-sha) need the GitHub checkout and its remote; the `validate-action` job runs the pull request path. |
| `actions/Validate/Validate.ps1` | 133 | 1 | git missing from the path; every runner and the suites have git. |
| `actions/Validate/Validate.ps1` | 151 | 1 | The effective diff throws after the ref resolved (an unreadable rulebook at that ref); defensive. |
| `modules/Rulebook.Catalog.psm1` | 128 | 1 | Invalid JSON in a file the schema or Validate check reports first; the reader's own message is defensive. |
| `modules/Rulebook.Catalog.psm1` | 226 | 1 | Writer branch for an empty array; no shipped or fixture file has one. |
| `modules/Rulebook.Common.psm1` | 104 | 0 | (#114 numbering; the line runs, its branch does not.) The `Add-Type` of `JsonSchema.Net.dll`: every pwsh the suites run on has the type loaded already. |
| `modules/Rulebook.Common.psm1` | 110 | 0 | (#114 numbering; the line runs, its branch does not.) The `$null` of the `Fetch` delegate for a URI that is not a file: no Rulebook schema references one. |
| `modules/Rulebook.Common.psm1` | 127, 249, 265 | 0 | (#114 numbering; the lines run, their branch does not.) An exception without an inner exception; .NET method calls from PowerShell always wrap one. |
| `modules/Rulebook.Common.psm1` | 288 | 0 | (#114 numbering; the line runs, its branch does not.) An invalid result without an error line; JsonSchema.Net in List output always names one. Kept so callers can index `Errors[0]` under strict mode. |
| `modules/Rulebook.Edit.psm1` | 160, 166 | 2 | Describe texts for an unchanged entry and a replaced entry with another action; the rendered cases cover the other branches. |
| `modules/Rulebook.Edit.psm1` | 583-585, 600-602, 650-652, 702-704 | 12 | The rulebook cannot be read at plan time after Validate passed; defensive. |
| `modules/Rulebook.Edit.psm1` | 723 | 1 | Regeneration throws after the plan validated; defensive. |
| `modules/Rulebook.Edit.psm1` | 826-829 | 4 | A change pull request body over the GitHub limit; one change cannot produce one. |
| `modules/Rulebook.Edit.psm1` | 876 | 1 | Rendering of a diff note (the effective diff failed after the push, a path listed as defensive in this table). |
| `modules/Rulebook.Edit.psm1` | 951 | 1 | A planned deletion whose file is already gone in the clone (someone deleted it in between). |
| `modules/Rulebook.Edit.psm1` | 969-970 | 2 | Nothing to commit after the plan saw changes (the base moved to the same content in between). |
| `modules/Rulebook.Edit.psm1` | 975 | 1 | The effective diff fails in the clone after the push; the result carries a note instead. |
| `modules/Rulebook.Edit.psm1` | 733-735 | 3 | (WP15 follow-up numbering, a Linux run of the Edit, ChangeRule and GitHub suites.) A quarantine file that cannot be read when a release is planned; `Read-RulebookInputs` reads every quarantine file first and stops the plan with "The rulebook cannot be read". |
| `modules/Rulebook.Edit.psm1` | 1198-1199 | 2 | (#114 numbering.) A JSON parse failure that is not a `JsonException`; `System.Text.Json` throws one for every syntax error. |
| `modules/Rulebook.Extract.psm1` | 65-67 | 3 | pwsh not in `$PSHOME` (a .NET global tool install); the suites run the pwsh of `$PSHOME`. |
| `modules/Rulebook.Extract.psm1` | 122, 129 | 2 | Defensive fallbacks for an assembly or package id outside the two known packages. |
| `modules/Rulebook.Extract.psm1` | 205-208, 210 | 5 | The body of the `AssemblyResolve` handler of the in-process extraction: on `ubuntu-latest` the runtime finds the stub dependencies next to the loading assembly on its own and never asks the handler; on Windows it asks, and the in-process case covers these lines there. |
| `modules/Rulebook.Extract.psm1` | 219, 265, 271-274, 284 | 7 | An assembly that does not load or a type that cannot be instantiated, in the in-process call; the child-process cases (BrokenCop, MissingDependency) prove the same failures, but the coverage tracer does not see the child. |
| `modules/Rulebook.Extract.psm1` | 401 | 1 | The child wrote a result file that is not JSON; not reproducible with the stubs. |
| `modules/Rulebook.Generate.psm1` | 997 | 1 | (#121 numbering.) A change declined at a `-Confirm` prompt; interactive only. |
| `modules/Rulebook.GitHub.psm1` | 76-78 | 3 | An API error answer without a JSON message; every mocked error has one. |
| `modules/Rulebook.GitHub.psm1` | 242 | 1 | A GitHub App private key that is JSON but not PEM; the token tests use a generated key. |
| `modules/Rulebook.GitHub.psm1` | 419 | 1 | A zipball without the single top folder GitHub always writes. |
| `modules/Rulebook.GitHub.psm1` | 546 | 1 | Labels not added after the pull request was created (HTTP error on the labels call); a warning only. |
| `modules/Rulebook.GitHub.psm1` | 590 | 1 | The tree listing of the API throws; the caller then falls back to the root commit walk. |
| `modules/Rulebook.Levels.psm1` | 144, 446 | 2 | Level page of a level based on an unpublished level, or of a root level with no entries; no shipped or fixture level has one. |
| `modules/Rulebook.Levels.psm1` | 252-253 | 2 | Writing the temp file or the move fails (disk full, permissions); cleanup and rethrow. |
| `modules/Rulebook.NuGet.psm1` | 24-25 | 2 | `Invoke-NuGetRequest -OutFile`, the real package download; the suites read packages from stub folders. |
| `modules/Rulebook.Publish.psm1` | 89 | 1 | A response without the requested header; the mocked responses always send it. |
| `modules/Rulebook.Publish.psm1` | 512-513 | 2 | `Invoke-WebRequest` returned nothing (a network fault); the suites mock a response. |
| `modules/Rulebook.Publish.psm1` | 525 | 1 | An HTTP status other than 200, 30x or 404 from the published site. |
| `modules/Rulebook.Site.psm1` | 434-441, 446, 452-453 | 10 | The real `hugo version`, the platform check and `sudo dpkg -i` of `Install-Hugo`: mocked in the Site suite; the `publish-action` job runs them on `ubuntu-latest` through the action's Install Hugo step. |
| `modules/Rulebook.Scan.psm1` | 38 | 1 | Scan package label of an unknown package id. |
| `modules/Rulebook.Scan.psm1` | 183, 221 | 2 | An input the plan cannot read after the settings passed (C5 or later); the Validate suite covers the same inputs. |
| `modules/Rulebook.Scan.psm1` | 206-207 | 2 | A NuGet index without a stable version; both real packages have one. |
| `modules/Rulebook.Scan.psm1` | 324 | 1 | Regeneration throws after the plan validated; defensive. |
| `modules/Rulebook.Scan.psm1` | 454 | 0 | (#98 numbering; the line runs, its branch does not.) `nowhere (policy [])` for a new id of a channel with an empty policy: the renderer throws before it gets there, because the empty stage list unrolls to `$null` and strict mode refuses its `Count`. A defect of the renderer ([#195](https://github.com/ALCops/rulebook-engine/issues/195)), not an accepted path; its fix brings the case. |
| `modules/Rulebook.Scan.psm1` | 542 | 1 | Rendering of a plan with no file changes; no suite renders the sections of such a plan (the runs end as nothing-new or no-op first). |
| `modules/Rulebook.Scan.psm1` | 748 | 1 | A planned deletion whose file is already gone in the clone (someone deleted it in between). |
| `modules/Rulebook.Scan.psm1` | 779-781 | 3 | Closing a stale scan pull request fails (API error); the failure path of the living pull request. |
| `modules/Rulebook.Scan.psm1` | 792 | 1 | The effective diff fails in the clone after the push; the result carries a note instead. |
| `modules/Rulebook.Template.psm1` | 41, 116, 121 | 3 | Malformed `docs/rulebook/` input; `Test-Rulebook.ps1` (V1 to V15) rejects it before the template build. |
| `modules/Rulebook.Template.psm1` | 68 | 1 | Writer branch for an empty array; no shipped or fixture file has one. |
| `modules/Rulebook.Update.psm1` | 171 | 1 | A template folder whose workflows sit one or two levels down (the zipball layout); the suites pass the folder itself. |
| `modules/Rulebook.Update.psm1` | 203 | 1 | `templateSha` not on a line of its own; the settings writer always puts it on its own line. |
| `modules/Rulebook.Update.psm1` | 258 | 1 | A one-line YAML key at the path the workflow edit looks for; the shipped workflows use a block. |
| `modules/Rulebook.Update.psm1` | 429 | 1 | The REST commit list returns no commits; a repository always has one. |
| `modules/Rulebook.Update.psm1` | 922-923, 985-986 | 4 | An input the plan cannot read after the settings passed (C5 or later); the Validate suite covers the same inputs. |
| `modules/Rulebook.Update.psm1` | 1000 | 1 | An `unusedRulebookFiles` entry for a file present but not managed by the template; no fixture has one. |
| `modules/Rulebook.Update.psm1` | 1151 | 1 | Rendering of a plan with no file changes; no suite renders the sections of such a plan (the runs end as nothing-new or no-op first). |
| `modules/Rulebook.Update.psm1` | 1257 | 1 | Rendering of a diff note (the effective diff failed after the push, a path listed as defensive in this table). |
| `modules/Rulebook.Update.psm1` | 1325 | 1 | Fallback text for an unknown result kind. |
| `modules/Rulebook.Update.psm1` | 1436 | 1 | A planned deletion whose file is already gone in the clone (someone deleted it in between). |
| `modules/Rulebook.Update.psm1` | 1446 | 1 | Nothing to commit after the plan saw changes (the base moved to the same content in between). |
| `modules/Rulebook.Update.psm1` | 1454 | 1 | The effective diff fails in the clone after the push; the result carries a note instead. |
| `modules/Rulebook.Validate.psm1` | 86 | 0 | (#114 numbering; the line runs, its throw path does not.) An engine schema file that cannot be read, parsed or resolved: `Test-RulebookSchema` throws and the exception leaves `Test-Rulebook` on purpose, because the schemas are engine files, not rulebook input (the header's "never throws on bad input" is about the repository). The Common suite proves the throws; no Validate case breaks an engine schema. |
| `modules/Rulebook.Validate.psm1` | 265-266 | 2 | `Read-Catalog` throws after the catalog schema passed; defensive. |
| `modules/Rulebook.Validate.psm1` | 418-419 | 2 | C4 hint for `Default` in overrides.json; the overrides schema rejects it first (C10). |
| `modules/Rulebook.Validate.psm1` | 699 | 1 | The regeneration check throws after its prerequisites passed; defensive. |
| `scripts/Get-RulebookSkeletons.ps1` | 83-84, 92 | 3 | A download that fails without an error record, or answers with a stream; the suites mock text responses. |
| `scripts/Get-RulebookSkeletons.ps1` | 113 | 1 | An address that is not an absolute URL; the script builds every address from `-BaseUrl`. |
| `scripts/Get-RulebookSkeletons.ps1` | 230, 236 | 2 | A served skeleton that is not JSON or not a Rulebook skeleton; the publish job serves only generated skeletons. |
| `scripts/Get-RulebookSkeletons.ps1` | 267 | 1 | The output folder cannot be created (permissions). |
| `scripts/Get-RulebookSkeletons.ps1` | 283-287 | 5 | Writing the skeletons fails halfway (disk full, permissions); cleanup and the message of what was written. |
| `scripts/Get-RulebookSkeletons.ps1` | 298 | 1 | Hint for a stage other than default, ci and vnext; the published fixtures have only those. |
| `scripts/New-RulebookOffLevel.ps1` | 114 | 1 | Invalid JSON in a file the schema or Validate check reports first; the reader's own message is defensive. |
| `scripts/New-RulebookOffLevel.ps1` | 138 | 1 | Writer branch for an empty array; no shipped or fixture file has one. |
| `scripts/New-RulebookOffLevel.ps1` | 194-195 | 2 | Writing the temp file or the move fails (disk full, permissions); cleanup and rethrow. |

## 7. Later layers

D12 keeps v1 at Pester unit tests. Of the three heavier layers considered, the end-to-end compile is built as a CI job and the template smoke test as a script run by hand; the endpoint snapshots are documented here, not built.

### 7.1 End-to-end compile

The `compile-fixture` job of [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml) ([#92](https://github.com/ALCops/rulebook-engine/issues/92)) compiles `tests/fixtures/al/compile` with the real compiler against every endpoint the `publish-action` job staged, one compile per level and stage, so that a ruleset the compiler rejects fails the pull request. It runs on every pull request and on pushes to `main` and `v*`, after `publish-action`, and is not a required check. The recipe comes from [spike (c)](spikes/c-alc-on-ubuntu.md).

- **Input.** The `publish-staging` artifact of `publish-action`. Each staged skeleton is copied with the published base URL of its include replaced by the path of the staging folder; the endpoints are the staged files, unchanged.
- **Not over HTTP.** The endpoints are not read from `127.0.0.1`: the compiler refuses a loopback URL with AL1033 before it sends a request. In the source `RuleSetLoader.cs` fetches through the anti-SSRF policy `ExternalOnlyLatest`; observed on 2027-01-01 with 18.1.43.24897, as root path and as include, with no request in the server's log. So the job proves that the compiler accepts and applies the content of the endpoints, not that it can fetch them; the fetch from the two public hosts was observed in [spike (a)](spikes/a-hosts-and-skeleton-include.md).
- **Checks.** Each compile must exit 0 (1 when AA0137 is at `Error`, with no other error in the log), its log must hold no AL1003 (an analyzer that does not load leaves the exit code at 0), and AA0137 must come out at the action `rulebook.json` gives that level and stage (`None` and `Hidden`: no line). At least one cell must differ from the analyzer default, otherwise the job fails because nothing shows that the ruleset was applied.
- **Limits.** Only AA0137 is compared, and only CodeCop, UICop and PerTenantExtensionCop run. Every entry of every endpoint is still parsed: an action the compiler does not know ends the compile with AL1033 and exit 1 ([compiler-ruleset-internals.md section 7](compiler-ruleset-internals.md#7-failure-model); observed on 2027-01-01 with the action `Inffo` in a staged endpoint).
- **Pins.** `AL_TOOLS_VERSION` and `AL_PLATFORM_MAJOR` in the job, bumped by hand; the platform symbols are the newest stable version of that major on the MSSymbols feed. The analyzer folder is read at run time from the host trace of the `al` shim.

The job summary holds the runner image, the default `dotnet`, the folder the shim loads, the symbols version and the result per level and stage. The re-check on Ubuntu 26 is recorded in the [spike](spikes/c-alc-on-ubuntu.md#re-check-on-ubuntu-26).

### 7.2 Endpoint snapshots

Comparing generated endpoints with committed snapshots adds nothing: the committed `rulesets/` of every rulebook repository are that snapshot, C12 fails when they drift from their inputs, and the effective diff of the Validate action shows every change of an effective action in the pull request. No issue.

### 7.3 Template smoke test

[`tools/smoke/Invoke-TemplateSmoke.ps1`](../../tools/smoke/Invoke-TemplateSmoke.ps1) ([#93](https://github.com/ALCops/rulebook-engine/issues/93)) creates a public repository from the released template (`ALCops/rulebook@main`, with the engine at `v1`), runs its workflows and checks their outcomes. It is run by hand from a workstation with the login of `gh` (scopes `repo` and `workflow`) and creates the repository under a personal account: the ALCops organization policy does not allow GitHub Actions to create or approve pull requests.

```powershell
./tools/smoke/Invoke-TemplateSmoke.ps1
```

The repository is `Arthurvdv/rulebook-smoke-<run id>`, where the run id is the UTC time `yyyyMMdd-HHmmss`; `-Owner` and `-RunId` change the two parts. **The script never deletes it**, also not after a failure: its owner deletes it by hand.

| Workflow | How it runs | Passes when |
|---|---|---|
| Validate | It has no manual trigger: the run of the first push, which GitHub makes when it copies the template. | The run succeeds. |
| Publish | It has no input to skip the deploy: the script commits a copy of the shipped `Publish.yaml` with `deploy: 'false'` and a `baseUrl` to the branch `smoke/publish-no-deploy-<run id>` and runs it there. `main` keeps the shipped file. | The run succeeds and its log has the "Staged … endpoints" line. |
| Update Rulebook System Files | On `main` with the default inputs. The first update of a fresh repository opens a pull request that records the template commit; the script waits for Validate on it, squash-merges it and runs the workflow again. | Validate passes on that pull request (otherwise it is not merged) and a run reports "No updates available". |
| Change Rule | On `main`: LC0031 to `None` on every level and stage. | The run reports a pull request of the repository and that pull request is open. On a repository where an earlier one is merged, the run reports "No change" and the merged pull request counts. |

**The secret.** Update and Change Rule push with the `GHTOKENWORKFLOW` secret ([ghtokenworkflow.md](../../template/docs/ghtokenworkflow.md)), which the script never sets. Without it both runs fail with the message about the missing secret; the script then reports `needs-secret` for them and `incomplete` for the run, not a failure. To finish the checks, set the secret on that repository and run the script again on it:

```powershell
./tools/smoke/Invoke-TemplateSmoke.ps1 -Repository Arthurvdv/rulebook-smoke-<run id>
```

A failed check does not stop the others; the script throws at the end when one failed. Once the checks have run, it prints a Markdown record (one row per workflow with its run links, pull request, result and what was observed) and writes it to `-RecordPath` (default: the temp folder). A failed row keeps the links known at that moment. The Publish run GitHub starts for the first push on `main` fails, because a new repository has no Pages site; the script does not look at it. The suite `tests/Invoke-TemplateSmoke.Tests.ps1` runs the script against a mocked `gh`, the two checks with the secret included.

#### Live run

2027-01-02 (UTC), all *observed*: smoke run 20270102-120044, result **passed**. Repository [Arthurvdv/rulebook-smoke-20270102-114335](https://github.com/Arthurvdv/rulebook-smoke-20270102-114335), template [ALCops/rulebook](https://github.com/ALCops/rulebook) at [bb25a05](https://github.com/ALCops/rulebook/commit/bb25a05d2125b599493581699f6dd2d29f5f432e) (v1.0.0-beta.11), with the `GHTOKENWORKFLOW` secret (GitHub App) set by the maintainer.

| Workflow | Run | Pull request | Result | Observed |
|---|---|---|---|---|
| Validate | [53294359810](https://github.com/Arthurvdv/rulebook-smoke-20270102-114335/actions/runs/53294359810) |  | passed | validation passed on main |
| Publish (no deploy) | [53294431371](https://github.com/Arthurvdv/rulebook-smoke-20270102-114335/actions/runs/53294431371) |  | passed | staged 12 endpoints and 12 skeletons without deploying |
| Update Rulebook System Files | [53294526204](https://github.com/Arthurvdv/rulebook-smoke-20270102-114335/actions/runs/53294526204) |  | passed | No updates available |
| Change Rule | [53294594373](https://github.com/Arthurvdv/rulebook-smoke-20270102-114335/actions/runs/53294594373) | [#2](https://github.com/Arthurvdv/rulebook-smoke-20270102-114335/pull/2) | passed | the pull request is open |

This was a call with `-Repository` on a repository the script had created earlier that day. Before the call the repository had been moved by hand to the previous release (`templateUrl` at `@v1.0.0-beta.10`, a direct commit) and back to `@main` through an update pull request ([#1](https://github.com/Arthurvdv/rulebook-smoke-20270102-114335/pull/1)), merged by hand, so the update was current at its first run. The script's own merge of a first update pull request has therefore run only against the mocked `gh`, not live.

**The standing smoke repository.** This repository is kept, with its secret, for later runs with `-Repository`; do not delete it, although its description says that it can be deleted. The release check of [#236](https://github.com/ALCops/rulebook-engine/issues/236) reuses it.

An earlier run on 2027-01-01, with the first version of the script on template [def0516](https://github.com/ALCops/rulebook/commit/def05162b64f9f956d62bdb583a258ee456ab931) (v1.0.0-beta.10) and without the secret, was **incomplete**: Validate and Publish passed, Update and Change Rule stopped at the missing secret (`needs-secret`). Its repository `Arthurvdv/rulebook-smoke-20270101-083729` no longer exists, so its runs cannot be linked.
