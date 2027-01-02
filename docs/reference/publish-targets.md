# Publish targets

How the Publish action gets an organization's endpoints to a URL the AL compiler can fetch, how to set up each target, what the action checks before and after the deploy, and what the live run showed. The design is in [ARCHITECTURE.md](../ARCHITECTURE.md) sections 7.2 and 9; the decision that Publish never commits is [D42](../adr/0042-publish-is-a-gate-and-never-commits.md).

> **Status:** written by WP05 ([#7](https://github.com/ALCops/rulebook-engine/issues/7)). The `pages` target since WP05, the `dist-repo` target since [#55](https://github.com/ALCops/rulebook-engine/issues/55) (sections 8 and 9). `azure-blob` is backlog ([#56](https://github.com/ALCops/rulebook-engine/issues/56)); `gist` will not be implemented and is deprecated until 2027-06-30 ([D62](../adr/0062-the-gist-publish-target-is-dropped-through-a-dated-deprecation.md), [#57](https://github.com/ALCops/rulebook-engine/issues/57)).

---

## Contents

1. [Targets](#1-targets)
2. [GitHub Pages, step by step](#2-github-pages-step-by-step)
3. [Preflight messages](#3-preflight-messages)
4. [The reachability check](#4-the-reachability-check)
5. [Action reference](#5-action-reference)
6. [Live run of 2026-10-06](#6-live-run-of-2026-10-06)
7. [Live run of WP06 (skeletons)](#7-live-run-of-wp06-skeletons)
8. [The dist-repo target](#8-the-dist-repo-target)
9. [Manual run of #55 (dist-repo)](#9-manual-run-of-55-dist-repo)
10. [Backlog targets](#10-backlog-targets)

---

## 1. Targets

| `publish.target` | Endpoint URL | Status |
|---|---|---|
| `pages` (default) | `https://<owner>.github.io/<repo>/rulesets/...`, or a custom domain | Implemented |
| `dist-repo` | `https://raw.githubusercontent.com/<owner>/<dist>/<branch>/rulesets/...` | Implemented ([#55](https://github.com/ALCops/rulebook-engine/issues/55), section 8) |
| `azure-blob` | `https://<account>.blob.core.windows.net/<container>/rulesets/...` or the static website endpoint | Backlog, [#56](https://github.com/ALCops/rulebook-engine/issues/56) |
| `gist` | none | Deprecated until 2027-06-30, not implemented ([D62](../adr/0062-the-gist-publish-target-is-dropped-through-a-dated-deprecation.md)) |

The settings schema accepts all four, so an organization's settings stay valid while a target is in the backlog. Publish fails a target that is not implemented with `Publish target '<target>' is not implemented yet; see <issue>`. `gist` fails with `Publish target 'gist' is not implemented and is deprecated; see <D62>`, Validate warns about `publish.target` `gist` and a `publish.gistId` with the date (C5), and the first release after 2027-06-30 removes both from the schema (D62).

Every target publishes the same files ([naming.md](naming.md) section 4): `index.html`, the levels x stages endpoints of `rulesets/` as committed, the skeletons with `{BASEURL}` rendered, `rulebook.json` (since WP06 with the levels and stages, D43, which the init script `scripts/Get-RulebookSkeletons.ps1` reads; since WP14 the full site data of [dashboard.md](../dashboard.md) section 5) and `catalog/diagnostics.json`. With `site.enabled` the boolean `true` the dashboard site replaces the plain `index.html` and adds `stages/`, `levels/`, `rules/`, `setup/`, `css/` and `js/` ([dashboard.md](../dashboard.md) section 4); a target that cannot serve HTML keeps the plain page with a warning. A file that is no longer staged (a removed stage or level, a stray file in `rulesets/`) is not published; on Pages a deploy replaces the whole site, and on `dist-repo` the commit replaces the whole branch, so it disappears with the next run.

## 2. GitHub Pages, step by step

### Prerequisites

- **Visibility and plan.** On GitHub Free the rulebook repository must be **public**. A private repository can serve a public Pages site on GitHub Pro, Team or Enterprise Cloud (per GitHub's docs, not observed); a private site needs Enterprise Cloud ([spike (d)](spikes/d-pages-private-repo.md)). A private site is useless for endpoints: it is served from a random `https://<name>.pages.github.io/` host, `https://<owner>.github.io/<repo>/` answers `301` to it, and the host answers every anonymous request with `302` to a sign-in (header `x-pages-private: 1`); the compiler fetches anonymously and does not follow redirects. A private or internal repository of an Enterprise Cloud organization can publish its site privately; the "GitHub Pages visibility" dropdown under Settings > Pages shows and switches it. With Enterprise Managed Users the dropdown is absent and the site is private (*observed* 2026-10-21, [#134](https://github.com/ALCops/rulebook-engine/issues/134)), so its endpoints need another target ([#56](https://github.com/ALCops/rulebook-engine/issues/56)). Publish ends green on a private site with a warning (section 3), and the dashboard works for signed-in readers.
- **Organization policy.** An organization owner must allow *Pages creation > Public* under Organization settings > Member privileges. With it off, nobody (owners included) can create a site; an existing site keeps serving.

### One-time setup

1. **Enable Pages once**, by someone with admin rights on the repository: Settings > Pages > Build and deployment > Source **GitHub Actions**. The same from the command line: `gh api -X POST repos/<owner>/<repo>/pages -f build_type=workflow` (answers `201 Created`). Publish never creates the site itself; its workflow token has no admin rights, and `actions/configure-pages` with `enablement: true` fails with "Resource not accessible by integration" for the same reason (spike (d)).
2. **`baseUrl` (optional).** With `baseUrl` empty in `.github/Rulebook-Settings.json` (the template ships `""`), Publish with `deploy` true takes `html_url` of the preflight answer without its trailing slash as the base URL, logs `Base URL from the Pages site: <url>` and writes it into the job summary ([D57](../adr/0057-baseurl-is-derived-from-the-pages-site-and-the-setting-overrides.md)). `html_url` exists as soon as the site is created, before any deploy, and reflects a custom domain. A set value (the setting or the `baseUrl` input) overrides it: `https://<owner>.github.io/<repo>`, all lowercase, `https://<owner>.github.io` for a repository named `<owner>.github.io`, or a custom domain, without a trailing slash. A dry run (`deploy: 'false'`) makes no API call, so an empty `baseUrl` fails it with `baseUrl-empty` and the proposed value.
3. **Run Publish**: a push to `main` that changes the settings triggers it, or run it by hand (Actions > Publish > Run workflow). The first run creates the `github-pages` environment if it does not exist yet; this also happens on a run that fails the preflight.

After the run, `<baseUrl>/` lists every endpoint and skeleton and shows the two commands that download the skeletons of a level into an AL project with the init script. Copy a skeleton from there or use the script; the repository copies under `skeletons/` keep `{BASEURL}`.

### The workflow

`template/.github/workflows/Publish.yaml`: on a push to `main` that changes `rulesets/**`, `skeletons/**`, `.github/Rulebook-Settings.json` or `.github/workflows/Publish.yaml`, and `workflow_dispatch` (run it by hand after any other change, for example an engine update you want published at once); `permissions: contents: read, pages: write, id-token: write`; `concurrency: publish-pages` without cancelling a running deploy; one job in the `github-pages` environment that checks out with full history, runs the Validate action and then the Publish action. The workflow holds no write token: Publish refuses stale endpoints instead of committing them (D42). The fix for a failing run is a pull request.

### Custom domain

An Actions-built Pages site takes its custom domain from Settings > Pages > Custom domain (with the DNS records GitHub lists there); a `CNAME` file in the published folder is ignored, so Publish does not write one. With `baseUrl` empty, the next run takes the custom domain from `html_url`. With `baseUrl` set, change it to `https://<custom domain>` (or empty it) in a pull request after the domain is set. Until then the preflight warns that the site is served at another address than `baseUrl`, and the skeletons keep pointing at the `github.io` address, which GitHub then redirects to the custom domain. The compiler does not follow redirects, and neither does the reachability check: every URL fails as `redirect` (naming the target) on the first attempt, so the run fails at once, until `baseUrl` is the final address. The same applies after renaming the repository or the owner. A custom domain has not been tested with the compiler's anti-SSRF policy ([naming.md](naming.md) section 4), so compile once against it.

### Cache

Pages answers with `Cache-Control: max-age=600`. In the live run (section 6) the CDN served a changed endpoint and dropped a removed one within about 10 s of the deploy, so a client that does not cache sees the change right away; a client or proxy that honours `max-age` may keep the old file for up to 10 minutes. The reachability check waits up to 660 s for that reason. VS Code re-reads the ruleset on Developer: Reload Window or a change to `app.json` ([spike (e)](spikes/e-vscode-refetch.md)).

### When the repository goes private later

On GitHub Free a public repository made private loses its Pages site: the endpoints answered `404` about 9.5 minutes after the change (spike (d)), and every consumer then compiles with AL1033. Making the repository public again does **not** restore the site; enable Pages again (step 1) and run Publish.

## 3. Preflight messages

Before the deploy, Publish calls `GET /repos/{owner}/{repo}/pages` with the workflow token and maps the answer (`Get-PagesPreflightResult`, which returns `Ok`, `Message`, `Warning`, `HtmlUrl` and `Private`). Every row but the first two fails the run before anything is uploaded.

| Answer | Message (shortened) | What to do |
|---|---|---|
| `200`, `build_type: workflow` | GitHub Pages is enabled with Source GitHub Actions. | Nothing. With `baseUrl` empty, `html_url` without its trailing slash is the base URL (D57); an answer without `html_url` then fails with `baseUrl-empty` and the proposed value, and an `html_url` that fails the base URL check (`http://`, a custom domain without Enforce HTTPS) with `baseUrl-invalid`. When a set `baseUrl` differs from `html_url` (a custom domain), a **warning**: set `baseUrl` to the address the site is served at, or empty it. |
| `200`, `build_type: workflow`, `public: false` | The same, and a **warning**: the Pages site is published privately at `<html_url>`; only signed-in people with read access see it and the AL compiler cannot fetch the endpoints; make it public under Settings > Pages (GitHub Pages visibility) or publish from a public host; with Enterprise Managed Users it cannot be public ([#56](https://github.com/ALCops/rulebook-engine/issues/56)). | The run stays green: the stage step writes the output `private` `true` and a summary line that no endpoint was checked, and the check step is skipped. With a set `baseUrl` that differs from `html_url` both warnings are written. |
| `200`, `build_type: legacy` | The site builds from a branch. | Settings > Pages > Source **GitHub Actions**. |
| `404` | GitHub Pages is not enabled for this repository. Enable it once (Source GitHub Actions); on a Free organization the repository must be public and an owner must allow Pages creation. Publish never creates the site itself. | Section 2, step 1. |
| "Your current plan does not support GitHub Pages for this repository." | The plan does not support Pages for a private repository. | Make the repository public, upgrade, or publish from a separate public repository with `publish.target` `dist-repo` (section 8). |
| "GitHub organization administrators disabled Pages creation." | An organization administrator has disabled Pages creation. | An owner allows Member privileges > Pages creation (Public). |
| `403` or `429` with `X-RateLimit-Remaining: 0` or a "rate limit" message | The GitHub API rate limit is exhausted. | Run Publish again later. |
| `403` or "Resource not accessible by integration" | The workflow token cannot read the Pages site. | Give the job `pages: write` and `id-token: write`; make sure Pages is enabled. |
| Anything else | Reading the GitHub Pages site failed with HTTP `<status>`. | Rerun; check [githubstatus.com](https://www.githubstatus.com). |

The two `422` messages come from the create call (`POST /pages`) in spike (d); a `GET` answers `404` in both situations. They are mapped anyway, for a caller that passes a create response.

## 4. The reachability check

After `deploy-pages` reports success, `Test-RulebookEndpoints` requests every endpoint and skeleton URL, `<baseUrl>/rulebook.json`, `<baseUrl>/catalog/diagnostics.json`, `<baseUrl>/` for `index.html` and, with the site, every stage page, every level page, the setup page, `how-it-works/` and the first rule page (37 URLs in the shipped set, 27 with `site.enabled` false) with a 15 s timeout per request, as the compiler does. Requests are sequential. A URL passes on HTTP 200 with a body equal to the staged file (UTF-8, compared ordinally, line ends included). Redirects are not followed (`-MaximumRedirection 0`), as the compiler does not follow them: a 3xx answer is `redirect`, with the `Location` in the message, and is not retried: the run fails right after the first pass instead of after the window. Pending URLs are retried every 30 s until `checkWindowSeconds` (default 660) is used up; the first pass always requests every URL once, the waits end at the window, a pass that starts by then still runs, and no request starts later than one request timeout (15 s) after the window, so the check ends at most two timeouts after it. A manifest with no URL fails the check. A timeout is recognized by its exception type (`TimeoutException` inside the `TaskCanceledException` of `Invoke-WebRequest -TimeoutSec`); a staged file that cannot be read is an `error` without a request. A URL still `missing` (404), `different`, `redirect`, `timeout` or `error` then fails the job with one annotation:

```
::error title=Publish::https://contoso.github.io/rulebook/rulesets/strict.ci.ruleset.json is missing (HTTP 404) after 23 attempt(s) in 660.4 s. Consumers of this URL compile with AL1033 (alc aborts; VS Code falls back to the analyzer defaults).
```

The job summary lists every URL with its result, HTTP status, attempts and seconds. `skipCheck: 'true'` skips the check, and so does a private site (the stage output `private` is `true`).

## 5. Action reference

`ALCops/rulebook-engine/actions/Publish` (composite; `@main` in `template/`, rewritten to `@v1` by the release deploy and left at `@main` on the template's `preview`, D53).

| Input | Default | Meaning |
|---|---|---|
| `repositoryRoot` | `.` | The rulebook repository, relative to the workspace. |
| `baseUrl` | empty | Overrides `baseUrl` of the settings (https, no trailing slash). With both empty, `deploy` true takes the address of the Pages site (D57). |
| `target` | empty | Overrides `publish.target`. `pages` and `dist-repo` are implemented. |
| `deploy` | `'true'` | `'false'` stages only: no preflight, no deploy or push, no check. The engine's `publish-action` CI job runs this way. |
| `skipCheck` | `'false'` | `'true'` skips the reachability check. |
| `checkWindowSeconds` | empty | How long the check waits for every URL, in seconds. Empty is 660 for `pages` and 360 for `dist-repo` (the stage output `checkWindowSeconds`). |
| `token` | `github.token` | Token for the Pages preflight. The stage step removes it from the environment before the script runs, so git and Hugo do not inherit it. |
| `distToken` | empty | The `GHTOKENWORKFLOW` value that pushes to the dist repository of `dist-repo` (section 8). The template's workflow passes the secret only when `publish.target` is `dist-repo`. |
| `hugoPath` | `'hugo'` | The Hugo that builds the site. `'hugo'` installs the pinned version on a Linux runner when `site.enabled` is true (off Linux an installed extended Hugo 0.156.0 or later is used as it is); any other value (a path to Hugo 0.156.0 or later, extended) is used as it is and nothing is installed. |

| Output | Meaning |
|---|---|
| `stagingPath` | The staging folder (`$RUNNER_TEMP/rulebook-publish`). |
| `failure` | Empty on success; otherwise why the install, stage or push step failed: `target`, `baseUrl-empty`, `baseUrl-invalid`, `preflight`, `stage`, `site` (Hugo missing, its install or the build failed; the annotation carries the last 20 lines of Hugo's output), `token` or `push` (`dist-repo`, section 8) or `error`. |
| `pageUrl` | The site URL from `deploy-pages`, or `<baseUrl>/` when nothing was deployed to Pages; `<baseUrl>/index.html` for `dist-repo` (section 8). |
| `target` | The target the stage step resolved, `pages` or `dist-repo`; it selects the deploy steps or the push step. Empty when the stage step failed. |
| `private` | `'true'` when the preflight found a private Pages site (`public: false`), which skips the check; `'false'` otherwise (also in a dry run). Empty when the stage step failed. |

Steps: Install Hugo (`Publish.ps1 -Phase Install`: when `site.enabled` is true and `hugoPath` is `'hugo'`, `Install-Hugo` installs `hugo_extended_<HUGO_VERSION>_linux-amd64.deb` of the Hugo release after comparing it with `HUGO_SHA256`; both are step variables of `action.yaml`, `HUGO_VERSION` 0.167.0, the hash taken from `hugo_0.167.0_checksums.txt` of the release; otherwise the step prints why it skips), `Publish.ps1 -Phase Stage` (settings, target, base URL, preflight, `New-RulebookPublishStage`, the site build of [dashboard.md](../dashboard.md) section 4, the manifest `$RUNNER_TEMP/rulebook-publish.manifest.json` next to the staging folder, the URL list in the job summary), `actions/upload-pages-artifact` and `actions/deploy-pages` (target `pages`; `action.yaml` pins their versions and Dependabot bumps them, [#172](https://github.com/ALCops/rulebook-engine/issues/172)) or `Publish.ps1 -Phase Push` (target `dist-repo`, section 8), `Publish.ps1 -Phase Check`. To move the pin, take the new version's hash from its checksums file and change both variables together. The modules are `modules/Rulebook.Publish` and `modules/Rulebook.Site`; the tests are `tests/Rulebook.Publish.Tests.ps1`, `tests/Rulebook.Site.Tests.ps1` and `tests/Publish.Action.Tests.ps1`.

## 6. Live run of 2026-10-06

A public scratch repository under a personal account, `Arthurvdv/rulebook-e2e-publish`, seeded from the engine's `template/` on branch `wp05/publish` with both workflows pointing at `@wp05/publish` and `baseUrl` set to `https://arthurvdv.github.io/rulebook-e2e-publish`. The ALCops organization has Pages creation off, so the run could not use an organization repository. Times are UTC.

| Step | Run | Result |
|---|---|---|
| Push of the seed, Pages not enabled | [37451961423](https://github.com/Arthurvdv/rulebook-e2e-publish/actions/runs/37451961423) | Failed in the preflight after 26 s: `Pages preflight: HTTP 404. GitHub Pages is not enabled for this repository. Enable it once: https://github.com/Arthurvdv/rulebook-e2e-publish/settings/pages, Source 'GitHub Actions'. ...`. Validate passed first; the site notice was printed; the `github-pages` environment was created by this run. |
| `gh api -X POST .../pages -f build_type=workflow` at 10:46:56 | | `201 Created`, `build_type: workflow`, `html_url` `https://arthurvdv.github.io/rulebook-e2e-publish/` |
| `workflow_dispatch` at 10:47:00 | [37452048589](https://github.com/Arthurvdv/rulebook-e2e-publish/actions/runs/37452048589) | Success in 35 s. Preflight `HTTP 200`; staged 12 endpoints, 12 skeletons and `index.html`; `deploy-pages` "Reported success!" at 10:47:28; check: 24 of 24 URLs on the first attempt, the last after 2.4 s. |
| `curl` from a workstation | | All 12 endpoints and 12 skeletons `200`, `application/json; charset=utf-8`, bodies byte-equal to the repository files (skeletons after replacing `{BASEURL}`); the repository skeletons still contain `{BASEURL}`; `<baseUrl>/` `200 text/html` with 12 endpoint links; headers `Cache-Control: max-age=600`, `X-Cache: HIT`. |
| Push removing the `vNext` stage (settings, `stages/vnext.json`, `quarantine.vnext.json`, the 4 `*.vnext` skeletons, endpoints regenerated with `Update-RulebookEndpoints`) and an override `AA0137` `Error` on `strict` / `ci`, at 10:49:41 | [37452356134](https://github.com/Arthurvdv/rulebook-e2e-publish/actions/runs/37452356134) | Success in 32 s. Staged 8 endpoints and 8 skeletons; `deploy-pages` success at 10:50:11; check: 16 of 16 on the first attempt after 1.4 s, the changed `strict.ci` endpoint included. |
| Poll from a workstation every 10 s from the push | | `rulesets/strict.vnext.ruleset.json` and `skeletons/strict.vnext.ruleset.json` `404`, and the new `strict.ci` body, all at 10:50:18: the first poll after the deploy, at most 7 s after it. The index page no longer mentions `vnext`. |

**AL compile** (Windows, `al` 30.0.42.11883-beta, `Microsoft_System_28.0.54476.0.app`, one codeunit with an unused local variable, CodeCop, `/enableexternalrulesets`, `/ruleset:` the downloaded published skeleton):

- `strict.ci` skeleton: exit 0 with the `.app`, no AL1033; `AA0137` at Warning (its analyzer default: `strict.ci` does not list it).
- `essential.default` skeleton: exit 0, no diagnostics (`essential` sets `AA0137`, `AA0215` and `AA0247` to `None`).
- `strict.ci` skeleton after the override was published: `error AA0137`, exit 1, no `.app`. The organization's override reached the compiler through Pages.

A last push to the scratch repository (a workflow file only) re-published unchanged content: [37453345103](https://github.com/Arthurvdv/rulebook-e2e-publish/actions/runs/37453345103), 16 of 16 URLs after 1.6 s. The same push added a copy of the engine's `publish-action` CI job (checking out the engine at `wp05/publish`), since the engine's CI does not run on a branch push: [37453358932](https://github.com/Arthurvdv/rulebook-e2e-publish/actions/runs/37453358932) staged 12 endpoints, 12 skeletons and `index.html`, uploaded the 25 files as an artifact, and the step without `baseUrl` failed as required with the proposal `https://arthurvdv.github.io/rulebook-e2e-publish`.

The runs above checked endpoints and skeletons only. After the first review round the check also covers `index.html`: a dispatch at 11:15:43 ([37455222944](https://github.com/Arthurvdv/rulebook-e2e-publish/actions/runs/37455222944)) passed with 17 of 17 URLs (8 endpoints, 8 skeletons, the index) after 0.8 s, and the `publish-action` copy passed again ([37455302143](https://github.com/Arthurvdv/rulebook-e2e-publish/actions/runs/37455302143)). After the second review round a dispatch first failed in the preflight ([37456718154](https://github.com/Arthurvdv/rulebook-e2e-publish/actions/runs/37456718154): the rate-limit header lookup assumed a hashtable, while `Invoke-WebRequest` returns a generic dictionary); with that fixed, [37456927281](https://github.com/Arthurvdv/rulebook-e2e-publish/actions/runs/37456927281) passed with 17 of 17 URLs after 1.1 s. After the third round (no redirects followed, the `paths` filter, the `failure` output) a push of the updated `Publish.yaml` ran [37459341607](https://github.com/Arthurvdv/rulebook-e2e-publish/actions/runs/37459341607): 17 of 17 URLs after 2.8 s; the `publish-action` copy ([37459350642](https://github.com/Arthurvdv/rulebook-e2e-publish/actions/runs/37459350642)) passed, its negative step reporting `failure` `baseUrl-empty` through the composite action's output. A URL that redirects was checked from a workstation: `https://github.com/<owner>/<repo>/raw/main/...` is reported as `redirect` (302) with its `raw.githubusercontent.com` target.

The number of fetches per compile was not measured here (no `strace` on Windows); [spike (a)](spikes/a-hosts-and-skeleton-include.md) measured one request per compile on `github.io`. The failure path of the check (a missing or different URL) is covered by the Pester tests, not by the live run.

## 7. Live run of WP06 (skeletons)

The WP06 pull request ([#60](https://github.com/ALCops/rulebook-engine/pull/60)) on 2026-10-06: a public scratch repository under a personal account, `Arthurvdv/rulebook-e2e-skeletons`, seeded from the engine's `template/` (including `skeletons/README.md`) with both workflows pointing at `@wp06/skeletons` and `baseUrl` `https://arthurvdv.github.io/rulebook-e2e-skeletons`. Times are UTC. "Observed" is what was seen; "code-derived" comes from reading the analyzer source.

| Step | Run | Result |
|---|---|---|
| Push of the seed to `main` at 15:16:21 | [37486055091](https://github.com/Arthurvdv/rulebook-e2e-skeletons/actions/runs/37486055091) | Validate passed. Publish did not start: the push created the branch, and the `paths` filter did not trigger on it (observed). |
| `gh api -X POST .../pages -f build_type=workflow` | | `build_type: workflow`, `html_url` `https://arthurvdv.github.io/rulebook-e2e-skeletons/` |
| `workflow_dispatch` of Publish at 15:16:44 | [37486112176](https://github.com/Arthurvdv/rulebook-e2e-skeletons/actions/runs/37486112176) | Success. Preflight `HTTP 200`; staged 12 endpoints, 12 skeletons, `rulebook.json` and `index.html`; check: 26 of 26 URLs, the last after 2.9 s. |
| Workstation checks at 15:17 | | `rulebook.json` `200 application/json; charset=utf-8` with the levels `essential, recommended, strict, complete`, the stages `default, ci, vnext`, `repository` `Arthurvdv/rulebook-e2e-skeletons` and the `baseUrl`; `<baseUrl>/` `200` with the "Set up an AL project" section; `<baseUrl>/skeletons/README.md` `404`. |
| Init script from the branch, `-Level strict`, at 15:17:55 | | Three files in `.rulebook/`, no warning; each byte-equal (SHA-256) to a `curl` download of the same skeleton URL. |

**VS Code** (Windows, the AL extension of [spike (e)](spikes/e-vscode-refetch.md), CodeCop only, a one-codeunit fixture with `System.app` 28, `al.enableExternalRulesets` true). Probes: AA0247 "Use namespaces" (CodeCop default Info, listed at Warning by `strict` and `strict.ci`), AA0137 (unused variable, default Warning, not listed: the control) and AA0215 (default Warning, not listed). All observed:

| # | Action | Problems pane |
|---|---|---|
| 1 | Folder opened, no `al.ruleSetPath` | AA0247 Information, AA0137 Warning, AA0215 Warning, no AL1033 |
| 2 | Init script from the branch's raw URL, `-Level strict` | Three files, no warning. After a hand edit of `default.ruleset.json`, a second run with `-Force` rewrote all three. |
| 3 | `al.ruleSetPath` `.rulebook/default.ruleset.json`, Reload Window | AA0247 **Warning**, AA0137 Warning, AA0215 Warning, no AL1033 |
| 4 | Exception `AA0247` `None` in the file's `rules`, Reload Window | AA0247 gone; AA0137 and AA0215 stay; no AL1033 |
| 5 | `rules` empty again, `suppressWarnings` `["AA0247", "AA0137"]` in `app.json`, Reload Window | AA0137 gone; AA0247 Warning stays (listed by the endpoint, so `suppressWarnings` is a no-op, as in [spike (f)](spikes/f-suppresswarnings-sparse-endpoint.md)) |
| 6 | Include of `.rulebook/ci.ruleset.json` broken (`.jsonx`), `al.ruleSetPath` at that file, Reload Window | AL1033 on `app.json`; AA0247 back to Information (analyzer defaults); restored afterwards |

Side observation: VS Code shows the JSON schema warning "Array has too few items. Expected 1 or more." on `"rules": []` of a skeleton; the AL extension's schema for `*.ruleset.json` asks for at least one rule. The compiler accepts the empty array (step 3). Since [#65](https://github.com/ALCops/rulebook-engine/issues/65) the skeletons have no `rules` property, so the warning is gone for a newly downloaded skeleton.

**Do not use AA0235 as a probe.** The first fixture used AA0235 (an `OnInstallAppPerCompany` trigger without a `Company-Initialize` subscriber, default Info, listed at Warning by `strict`). It never fired, not even with the local file setting it to Error (observed): its analyzer (`Rule0235OnInstallPerCompanyOnCompanyInitializeSubscriptionAnalyzer`, `BaseAppDependencyExists`) returns at once unless `app.json` depends on Microsoft's Base Application (code-derived), and the fixture has only `System.app`.

## 8. The dist-repo target

`publish.target` `dist-repo` pushes the staged folder to a second, public repository, so the rulebook repository can stay private on any plan; the AL compiler fetches the endpoints from `https://raw.githubusercontent.com/<owner>/<dist>/<branch>/rulesets/...`, which passes its anti-SSRF policy with one request per compile and no redirect ([spike (a)](spikes/a-hosts-and-skeleton-include.md), observed with `alc` on a runner). From the source (`RuleSetLoader.GetHttpMessageHandler` in the decompiled compiler 30.0): the loader fetches through `new AntiSSRFPolicy(PolicyConfigOptions.ExternalOnlyLatest) { AllowPlainTextHttp = true, AddXFFHeader = false }` with a 15 s `HttpClient` timeout, a policy that blocks internal addresses rather than allowing named hosts, so the public addresses of `raw.githubusercontent.com` pass.

### Setup

1. **Create the dist repository**, public, under any account the token can write to. It may be empty; the first run creates the branch. Do not keep anything else in it: every run replaces the whole content of the branch, a README included.
2. **Settings.** In `.github/Rulebook-Settings.json`: `"publish": { "target": "dist-repo", "repository": "<owner>/<dist>", "branch": "main" }`. The schema requires `repository` (`owner/name`) and `branch` for this target; Publish also refuses a branch that cannot be part of the raw URL (a space, `?`, `#`, a quote, a backslash, a `.` or `..` segment, a trailing slash). Leave `baseUrl` empty: Publish then uses `https://raw.githubusercontent.com/<repository>/<branch>`, with or without `deploy`, because it needs no API call. A set `baseUrl` overrides it (a proxy in front of the raw host) and draws the warning "The dist repository ... is served at ..., but baseUrl is ...".
3. **The write token.** `GITHUB_TOKEN` cannot push to another repository, so the push uses the `GHTOKENWORKFLOW` secret (D44; the name comes from `ghTokenWorkflowSecretName`), passed to the action as `distToken`. A GitHub App value is exchanged for an installation token on the dist repository with `contents: write` and `metadata: read` only, so the App must be installed on the dist repository with Contents read and write; a personal access token needs Contents read and write on it. The template's Publish workflow reads the settings after Validate and passes the secret only when `publish.target` is `dist-repo`; the `pages` target gets no secret.
4. **Run Publish.** Pages does not have to be enabled. The job still runs in the `github-pages` environment of the workflow, which GitHub creates on the first run if it does not exist.

### What the action does

- **Install Hugo** skips: `raw.githubusercontent.com` serves HTML as `text/plain` (spike (a) for JSON; `index.html` the same, see section 9), so `site.enabled` true draws the warning "site.enabled is true, but the publish target 'dist-repo' serves HTML as plain text: this run publishes the plain index.html." (D31) and the plain `index.html` is staged. It is published, but a browser shows its source.
- **Stage** as for Pages (section 1), against the raw base URL; no Pages preflight. The raw host serves no file for a folder URL (`<baseUrl>/` answers `404`, observed in section 9), so the index is requested by the check and announced in `pageUrl` as `<baseUrl>/index.html`. Outputs `target` `dist-repo` and `checkWindowSeconds` `360`.
- **Push** (`Publish.ps1 -Phase Push`, `Publish-RulebookDistRepository`): `git init` in a fresh folder under `RUNNER_TEMP`, `git ls-remote` for the branch; an existing branch is fetched with depth 1 and checked out and every tracked file is removed (`git rm -r`), a missing one starts as an orphan branch. The staged files are copied in and `git add -A`; only when something changed is there one commit (see [Unchanged rulebook](#unchanged-rulebook)), `Publish <owner>/<rulebook repository> at <sha, 12 characters>` by the run's actor (`<actor>@users.noreply.github.com`), pushed to `refs/heads/<branch>` without force: a push someone made in between is rejected, never overwritten. A removed endpoint, stage or level disappears in the same commit. The token reaches git as an `http.<server>/.extraheader` in the environment of each git process, never in a URL or in git config. The job summary names the commit with the number of added, changed and removed files and lists the removed ones; the outputs `pushed` and `sha` of the step say the same. `core.autocrlf` is false in the work folder, so the published bytes are the staged bytes.
- **Check** as for Pages (section 4), with a 360 s window: the raw host answers with `Cache-Control: max-age=300` (spike (a)), one minute on top as for Pages. The check passes on the first pass when the cache has nothing yet for a URL, and waits out the cache for a URL that changed.

| Failure | Cause | Message (shortened) |
|---|---|---|
| `target` | The `target` input selects `dist-repo` on settings without `publish.repository` or `publish.branch`, the branch cannot be part of the raw URL, or `publish.repository` is the rulebook repository itself (compared case-insensitively with `GITHUB_REPOSITORY`; checked by the stage step and again before any git call of the push step), which the push would overwrite. | `Publish target 'dist-repo' needs publish.repository (owner/name of the public dist repository) and publish.branch in .github/Rulebook-Settings.json.` |
| `token` | No secret value, or a GitHub App value that cannot be exchanged on the dist repository (not installed there). | `The GHTOKENWORKFLOW secret is needed to push to the dist repository <owner>/<dist>: a GitHub App installed on it, or a personal access token, with Contents read and write. GITHUB_TOKEN cannot push to another repository. If the secret is set, run Update Rulebook System Files first, ...` (a `Publish.yaml` from before `dist-repo` passes no `distToken`). |
| `push` | A git call failed: the token cannot write, the repository does not exist, branch protection refused the push, or someone pushed in between. | `git push <branch> failed: <git output>`, then "Check that the GHTOKENWORKFLOW token can write to <owner>/<dist>". |

A private dist repository makes every raw URL `404` for the compiler; the check then fails with `missing` after the window.

### Unchanged rulebook

`generatedAt` in `rulebook.json` is the source time: the committer time of `HEAD` of the checked-out rulebook repository (`Get-RulebookSourceTime`, `git log -1 --format=%ct HEAD`), not the time of the run. Two runs of the same commit with the same action inputs and engine stage the same bytes, so the second one finds nothing to commit and the push step says "already holds the staged files: nothing to commit" ([#175](https://github.com/ALCops/rulebook-engine/issues/175)). The stage step logs the value and where it came from.

- **Why not the comparison.** Leaving `generatedAt` out of the comparison needs a second notion of "changed" beside git's, which every file that repeats the time (the site pages on a target that serves HTML) would have to join. With the source time the plain `git status` stays the test, and a Pages deploy gets the same `rulebook.json` and the same times on its pages for the same commit.
- **What still commits.** Every new commit in the rulebook repository changes `generatedAt`, so a run after one makes a commit even when the commit touched nothing that is published. The template's Publish workflow runs by itself only for pushes that touch a published path, the settings, `site/` or the workflow. A new engine version can change the staged files as well.
- **Fallback.** Without a commit to read (the repository root is not in a git checkout, or git refuses the folder), the time is the current time, as before, every run differs, and the log line carries git's error ("detected dubious ownership" on a runner whose checkout belongs to another user). A shallow checkout is enough: it has the commit of `HEAD`.
- **For a reader.** "Last published" on the landing page and "Generated" in the footer show the same value: the time of the published commit. When a run happened is in the run itself and, for this target, in the commit of the dist repository.

## 9. Manual run of #55 (dist-repo)

Run from a workstation on 2026-12-31 (UTC) with the branch `loop/55-publish-target-dist-repo-raw` at `f065e2b` (the push step and the check as committed; run 2 onwards with the index fix of the next commit): the workflow run with the `GHTOKENWORKFLOW` secret followed the next day (below). The dist repository was the public scratch repository `Arthurvdv/rulebook-loop-55` (deleted since), created empty with `gh repo create --public`. The script copies the engine's `template/` to a work folder, sets `"publish": { "target": "dist-repo", "repository": "Arthurvdv/rulebook-loop-55", "branch": "main" }` with `baseUrl` empty, and calls the action's entry script three times per run, as the composite action does:

```powershell
$common = @{ RepositoryRoot = $root; StagingPath = $staging; ManifestPath = $manifest; Repository = 'Arthurvdv/rulebook-loop-55-source' }
./actions/Publish/Publish.ps1 -Phase Stage @common -Deploy
./actions/Publish/Publish.ps1 -Phase Push @common -DistToken (gh auth token) -Actor Arthurvdv -CommitSha <engine sha>
./actions/Publish/Publish.ps1 -Phase Check -ManifestPath $manifest -WindowSeconds 360
```

The token is a personal `gh` token (`Write token: pat`); the GitHub App exchange on the dist repository is covered by the Pester tests only.

| Run | Commit | Result |
|---|---|---|
| 1, empty repository, 20:28 | `a580718` at 20:28:50 | Stage: base URL `https://raw.githubusercontent.com/Arthurvdv/rulebook-loop-55/main`, 12 endpoints, 12 skeletons, `rulebook.json`, the catalog and `index.html` (27 files), the `site.enabled` warning. Push: the branch `main` created, 27 added. Check: 26 of 27 URLs on the first attempt; `<baseUrl>/` stayed `404` for the whole 360 s window (13 attempts): the raw host serves no folder URL, while `<baseUrl>/index.html` answered `200 text/plain; charset=utf-8`. Fixed in the next commit: the index is checked as `<baseUrl>/index.html`. |
| 2, same settings, 20:35 | `2286bfc` at 20:35:34 | Push: 0 added, 1 changed (`rulebook.json`, its `generatedAt`, the run time until [#175](https://github.com/ALCops/rulebook-engine/issues/175)), 0 removed. Check: 27 of 27 URLs on the first attempt, the last after 9.5 s; the changed `rulebook.json` included, because its last fetch was more than 300 s earlier. |
| 3, stage `vNext` removed from the settings, 20:36 | `6749ba5` at 20:36:06 | Stage: 8 endpoints, 8 skeletons (19 files). Push: 0 added, 2 changed (`index.html`, `rulebook.json`), 8 removed (the four `rulesets/*.vnext.ruleset.json` and the four `skeletons/*.vnext.ruleset.json`), in one commit. Check: 19 of 19 URLs; the 17 unchanged on the first attempt, `rulebook.json` and `index.html` after 10 attempts at 278 s: the raw host served the copies of run 2's check (fetched about 20 s after that push) until its `max-age=300` ran out. |
| `curl` at 20:40:49 | | `rulesets/strict.vnext.ruleset.json` and `skeletons/strict.vnext.ruleset.json` `404`; `rulesets/strict.ci.ruleset.json` and `index.html` `200` with `Cache-Control: max-age=300`. |

So the raw cache is observable: a URL fetched less than 300 s before a push keeps its old body (and a removed file its `200`) until the cache expires, and the 360 s window covered the 278 s it took. No AL compile was run against these URLs; spike (a) compiled against a raw URL of the same host.

### Workflow run

Run on 2027-01-01 (UTC) in GitHub Actions, with the engine's actions at `@main` (`e228157`). The rulebook repository was a private scratch repository with the content of `ALCops/rulebook@preview` (`8330f82`), and `publish` set to `dist-repo` with a public, empty scratch repository as `repository` and `main` as `branch`. Both are deleted after the run.

| Run | Result |
|---|---|
| Without the secret (twice: the first push, then by hand) | Validate and stage pass, the push step fails with "The GHTOKENWORKFLOW secret is needed to push to the dist repository ...", nothing is pushed and the check is skipped. |
| With a fine-grained personal access token (Contents read and write on the dist repository only) as `GHTOKENWORKFLOW`, 07:26 | `Publish.yaml` passes the secret (`Write token: pat`). Push: `affce59`, branch `main` created, 27 added, by the run's actor. Check: 27 of 27 URLs, the last after 2.5 s. |

The GitHub App exchange on the dist repository is still covered by the Pester tests only.

## 10. Backlog targets

| Target | Open points | Issue |
|---|---|---|
| `azure-blob` | OIDC login, static website (`$web`) or a container with anonymous read, deleting stale blobs (`upload-batch` does not), content types, the anti-SSRF policy against Azure hosts. | [#56](https://github.com/ALCops/rulebook-engine/issues/56) |

Each issue carries the acceptance criterion moved from #7: a documented, tested manual run, and removal of a file from the published location. For `dist-repo` that run is section 9. The `gist` target is not on this list: a gist has no folders, so `rulesets/strict.ci.ruleset.json` and `skeletons/strict.ci.ruleset.json` would collide, and [D62](../adr/0062-the-gist-publish-target-is-dropped-through-a-dated-deprecation.md) drops it instead of giving it a URL scheme of its own.
