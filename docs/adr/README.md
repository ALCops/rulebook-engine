# Rulebook decision records

Every decision that shapes Rulebook, one file per decision, with the alternatives that were considered and why they lost. The numbers are the `D` numbers used throughout the docs: `D12` is [0012](0012-testing-scope-for-v1-is-pester-unit-tests.md). Open decisions are tracked as issues labeled [`decision`](https://github.com/ALCops/rulebook-engine/issues?q=is%3Aissue+label%3Adecision) and closed by the pull request that adds the record.

> **Rule:** a decision is changed by adding a new record that supersedes the old one, never by editing history. The superseded record gets a status line pointing forward and keeps its text.

## Adding a record

1. Copy [0000-adr-template.md](0000-adr-template.md) to `NNNN-kebab-title.md` with the next free number.
2. Fill the five fields. Keep the decision to one sentence; put the discussion in Rationale and Rejected.
3. Add a row to the index below. If the record supersedes an earlier one, add the status line to that earlier record.

## Format

| Field | Meaning |
|---|---|
| Decision | What was decided, in one sentence. |
| Rationale | Why. |
| Rejected | The alternatives and the reason each one lost. |
| Consequences | What the decision forces elsewhere in the design. |
| Affects | Work packages (issues) that implement or depend on it. |

## Index

D1 to D14 were taken in the requirements interview of 2026-09-29, D15 to D20 in the rule interview of the same day, D21 to D24 in the interview of 2026-10-01 that removed the target dimension, D25 to D30 in the second interview of 2026-10-01 that dropped `L0`, made levels and stages configuration and turned the source files into deltas, D31 to D37 in the interview of 2026-10-03 that added the dashboard and the issue-form write path, D38 and D39 in the bootstrap interview of the same day (WP00) that chose generated release notes and Pester 6, D40 in the WP02 planning interview of 2026-10-04 that made the justification optional in level and stage files, D41 in the WP03 planning interview of 2026-10-05 that let quarantine win over a stage entry for an id no level file mentions, D42 in the WP05 planning interview of 2026-10-06 that made Publish a gate that never commits, D43 in the WP06 planning interview of the same day that publishes `rulebook.json` with the levels and stages, D44 in the WP07 planning interview of 2026-10-07 that keeps the AL-Go secret `GHTOKENWORKFLOW` and its format for the write token, D45 and D46 in the WP08 planning interview of the same day that made the scan keep one living pull request and treat seeded, unadvertised, deprecated and vanished ids as catalog facts, D47 and D48 in the WP09 planning interview of 2026-10-08 that let the Change Rule workflow follow `commitOptions.createPullRequest` and report no-op changes without writing them, D49 in the WP10 planning interview of 2026-10-09 that keeps the generated pages of the shipped levels in the engine's `docs/levels/`, D50 in the WP11 planning interview of the same day ([#13](https://github.com/ALCops/rulebook-engine/issues/13)) that makes `docs/**` customizable and recovers an unrecorded installed template commit from the root commit's tree, D51 in the WP12 planning interview of 2026-10-10 ([#14](https://github.com/ALCops/rulebook-engine/issues/14)) that makes test coverage a report, not a gate, and D52 in the O3 interview and the WP13 planning interview of the same day ([#15](https://github.com/ALCops/rulebook-engine/issues/15), [#27](https://github.com/ALCops/rulebook-engine/issues/27)) that releases a floating `v1` from hand-written release notes and supersedes D38, and D53 in the planning interview of 2026-10-11 for [#104](https://github.com/ALCops/rulebook-engine/issues/104) that makes the template's `main` the release and `preview` the bleeding edge, pins a release by a tag and replaces majors with deprecations, superseding D52.

| # | Title | Status | Date |
|---|---|---|---|
| [D1](0001-topology-one-rulebook-repo-per-organization.md) | Topology: one rulebook repo per organization | Accepted | 2026-09-29 |
| [D2](0002-two-repositories-template-and-engine.md) | Two repositories: template and engine | Accepted | 2026-09-29 |
| [D3](0003-managed-levels-are-vendored-into-the-org-repo.md) | Managed levels are vendored into the org repo | Accepted | 2026-09-29 |
| [D4](0004-level-content-starts-empty-placeholder-names-l0-to-l5.md) | Level content starts empty, placeholder names L0 to L5 | Superseded by D25, D26 and D28 (2026-10-01) | 2026-09-29 |
| [D5](0005-endpoint-dimensions-level-x-target-x-stage.md) | Endpoint dimensions: level x target x stage | Partly superseded by D21 and D28 (2026-10-01) | 2026-09-29 |
| [D6](0006-levels-are-cumulative.md) | Levels are cumulative | Superseded by D18, partly reinstated by D27 (2026-10-01) | 2026-09-29 |
| [D7](0007-hosting-is-pluggable-github-pages-is-the-default.md) | Hosting is pluggable, GitHub Pages is the default | Partly superseded by D62 (2026-12-31) | 2026-09-29 |
| [D8](0008-endpoint-urls-are-unversioned-in-v1.md) | Endpoint URLs are unversioned in v1 | Accepted | 2026-09-29 |
| [D9](0009-tooling-powershell-7-and-pester-on-ubuntu-runners.md) | Tooling: PowerShell 7 and Pester on ubuntu runners | Partly superseded by D39 (2026-10-03) | 2026-09-29 |
| [D10](0010-the-diagnostic-scan-runs-in-each-org-repo.md) | The diagnostic scan runs in each org repo | Accepted | 2026-09-29 |
| [D11](0011-rule-changes-go-through-a-workflow-dispatch-form.md) | Rule changes go through a workflow_dispatch form | Partly superseded by D32 (2026-10-03) | 2026-09-29 |
| [D12](0012-testing-scope-for-v1-is-pester-unit-tests.md) | Testing scope for v1 is Pester unit tests | Partly superseded by D39 (2026-10-03) | 2026-09-29 |
| [D13](0013-compiler-format-files-are-the-source-and-are-published-as-is.md) | Compiler-format files are the source and are published as-is | Superseded by D18 (2026-09-29) | 2026-09-29 |
| [D14](0014-the-quarantine-policy-is-configured-per-org-with-no-default.md) | The quarantine policy is configured per org, with no default | Partly superseded by D26 (2026-10-01) | 2026-09-29 |
| [D15](0015-four-named-content-levels-l0-kept-l5-dropped.md) | Four named content levels, L0 kept, L5 dropped | Superseded by D25, D26 and D28 (2026-10-01) | 2026-09-29 |
| [D16](0016-level-content-comes-from-a-markdown-matrix-target-and-stage.md) | Level content comes from a Markdown matrix; target and stage layers are generated ancestors | Accepted | 2026-09-29 |
| [D17](0017-stage-treatment-is-decided-per-rule-in-the-matrix.md) | Stage treatment is decided per rule in the matrix | Partly superseded by D26 and D27 (2026-10-01) | 2026-09-29 |
| [D18](0018-every-endpoint-is-one-flat-ruleset-file-there-is-no-include.md) | Every endpoint is one flat ruleset file; there is no include chain | Partly superseded by D25 and D28 (2026-10-01) | 2026-09-29 |
| [D19](0019-organization-overrides-and-quarantine-are-generator-inputs.md) | Organization overrides and quarantine are generator inputs | Partly superseded by D27 (2026-10-01) | 2026-09-29 |
| [D20](0020-custom-levels-are-out-of-scope-for-v1.md) | Custom levels are out of scope for v1 | Superseded by D26, D27 and D29 (2026-10-01) | 2026-09-29 |
| [D21](0021-no-target-dimension-one-ladder-per-rule-both-microsoft-cops.md) | No target dimension: one ladder per rule, both Microsoft cops at their native severity | Partly superseded by D25 and D28 (2026-10-01) | 2026-10-01 |
| [D22](0022-sparse-endpoints-an-id-at-its-analyzer-default-is-not-listed.md) | Sparse endpoints: an id at its analyzer default is not listed | Partly superseded by D25 and D27 (2026-10-01) | 2026-10-01 |
| [D23](0023-twin-pairs-are-an-organization-setting.md) | Twin pairs are an organization setting | Accepted | 2026-10-01 |
| [D24](0024-the-catalog-records-analyzer-defaults-and-the-scan-reports.md) | The catalog records analyzer defaults and the scan reports changes | Accepted | 2026-10-01 |
| [D25](0025-l0-is-removed-the-starting-point-is-the-closest-shipped.md) | `L0` is removed; the starting point is the closest shipped level plus overrides | Accepted | 2026-10-01 |
| [D26](0026-levels-and-stages-are-configuration.md) | Levels and stages are configuration | Accepted | 2026-10-01 |
| [D27](0027-source-files-are-deltas-level-chain-and-stage-deltas-flat.md) | Source files are deltas: level chain and stage deltas, flat sparse endpoints | Accepted | 2026-10-01 |
| [D28](0028-identity-is-one-name-the-slug-names-every-file-url-selector.md) | Identity is one `name`; the slug names every file, URL, selector and key | Accepted | 2026-10-01 |
| [D29](0029-basedon-references-any-level-file-removing-an-entry-stops.md) | `basedOn` references any level file; removing an entry stops publishing, not content | Accepted | 2026-10-01 |
| [D30](0030-changerule-dropdowns-are-rewritten-from-the-settings-by-the.md) | ChangeRule dropdowns are rewritten from the settings by the update workflow | Accepted | 2026-10-01 |
| [D31](0031-the-dashboard-is-a-hugo-site-shipped-in-the-template-and.md) | The dashboard is a Hugo site shipped in the template and published next to the endpoints | Accepted | 2026-10-03 |
| [D32](0032-dashboard-writes-go-through-a-prefilled-github-issue-form.md) | Dashboard writes go through a prefilled GitHub issue form applied by a workflow | Accepted | 2026-10-03 |
| [D33](0033-one-submission-is-a-change-set-many-changes-one-issue-one.md) | One submission is a change set: many changes, one issue, one pull request or commit | Accepted | 2026-10-03 |
| [D34](0034-the-apply-workflow-trusts-collaborator-association-and.md) | The apply workflow trusts collaborator association and nothing else | Mechanism amended by D55 (2026-10-18) | 2026-10-03 |
| [D35](0035-site-is-a-customizable-file-class-overwritten-only-when.md) | `site/**` is a customizable file class: overwritten only when unchanged locally | Partly superseded by D50 (2026-10-09) | 2026-10-03 |
| [D36](0036-the-public-site-omits-the-organization-s-free-text.md) | The public site omits the organization's free-text justifications by default | Partly superseded by the setting `endpoints.includeJustifications` ([#223](https://github.com/ALCops/rulebook-engine/pull/223)) | 2026-10-03 |
| [D37](0037-justification-is-optional-in-every-change-path.md) | Justification is optional in every change path | Accepted | 2026-10-03 |
| [D38](0038-release-notes-are-generated-from-pull-request-labels.md) | Release notes are generated from pull request labels | Superseded by D52 (2026-10-10) | 2026-10-03 |
| [D39](0039-test-framework-is-pester-6.md) | Test framework is Pester 6 | Accepted | 2026-10-03 |
| [D40](0040-justification-is-optional-in-level-and-stage-files-too.md) | Justification is optional in level and stage files too | Partly superseded by the setting `endpoints.includeJustifications` ([#223](https://github.com/ALCops/rulebook-engine/pull/223)) | 2026-10-04 |
| [D41](0041-quarantine-wins-over-a-stage-entry-for-an-unmentioned-id.md) | Quarantine wins over a stage entry for an id no level file mentions | Accepted | 2026-10-05 |
| [D42](0042-publish-is-a-gate-and-never-commits.md) | Publish is a gate and never commits | Accepted | 2026-10-06 |
| [D43](0043-rulebook-json-is-published-from-wp06-with-levels-and-stages.md) | `rulebook.json` is published from WP06 with the levels and stages | Accepted | 2026-10-06 |
| [D44](0044-the-write-token-secret-is-ghtokenworkflow-in-al-go-format.md) | The write token secret is `GHTOKENWORKFLOW` in the AL-Go format | Accepted | 2026-10-07 |
| [D45](0045-the-scan-keeps-one-living-pull-request-and-records-every-package-version.md) | The scan keeps one living pull request and records every package version | Accepted | 2026-10-07 |
| [D46](0046-seeded-catalog-ids-are-known-unadvertised-deprecated-and-vanished-ids-are-catalog-flags.md) | Seeded catalog ids are known; unadvertised, deprecated and vanished ids are catalog flags | Accepted | 2026-10-07 |
| [D47](0047-changerule-follows-commitoptions-and-has-no-directcommit-input.md) | ChangeRule follows `commitOptions.createPullRequest` and has no `directCommit` input | Accepted | 2026-10-08 |
| [D48](0048-no-op-changes-are-reported-and-never-written.md) | No-op changes are reported and never written | Accepted | 2026-10-08 |
| [D49](0049-shipped-level-pages-live-in-the-engine-docs.md) | The pages of the shipped levels live in the engine's docs | Accepted | 2026-10-09 |
| [D50](0050-docs-is-a-customizable-file-class-and-the-installed-commit-is-recovered.md) | `docs/**` is customizable too, and an unrecorded installed template commit is recovered from the root commit's tree | Accepted | 2026-10-09 |
| [D51](0051-test-coverage-is-a-report-not-a-gate.md) | Test coverage is a report, not a gate | Accepted | 2026-10-10 |
| [D52](0052-releases-are-a-floating-major-branch-cut-from-hand-written-release-notes.md) | Releases are a floating major branch cut from hand-written release notes | Superseded by D53 (2026-10-11) | 2026-10-10 |
| [D53](0053-template-main-is-the-release-preview-the-bleeding-edge-and-deprecations-replace-majors.md) | Template main is the release, preview the bleeding edge, tags the pin, and deprecations replace majors | Accepted | 2026-10-11 |
| [D54](0054-the-site-renders-one-page-per-stage-and-the-engine-exports-the-fallback-action.md) | The site renders one page per stage, and the engine exports the fallback action | Accepted; "/" is a landing page since 2026-10-28 (#139) | 2026-10-17 |
| [D55](0055-the-apply-workflow-gates-on-push-permission.md) | The apply workflow gates on push permission: the issue author, and the editor of a body edit | Accepted | 2026-10-18 |
| [D56](0056-schema-validation-uses-jsonschema-net-directly.md) | Schema validation uses JsonSchema.Net directly, not Test-Json | Accepted | 2026-10-21 |
| [D57](0057-baseurl-is-derived-from-the-pages-site-and-the-setting-overrides.md) | baseUrl is derived from the Pages site, and the setting overrides it | Accepted | 2026-10-21 |
| [D58](0058-alcops-dev-is-canonical-the-site-explains-itself-the-organization-repository-keeps-its-own-text.md) | alcops.dev is canonical, the site explains itself, the organization repository keeps its own text | Accepted | 2026-10-28 |
| [D59](0059-the-site-shell-is-own-css-and-no-vendored-theme.md) | The site shell is own CSS, not a vendored theme | Accepted | 2026-10-28 |
| [D60](0060-per-rule-placements-and-the-error-criterion.md) | Every diagnostic is placed on its own, and Error marks a definite defect | Accepted | 2026-11-16 |
| [D61](0061-the-differences-view-compares-effective-actions-and-the-matrix-shows-the-analyzer-default.md) | The differences view compares effective actions, and the matrix shows the analyzer default | Accepted | 2026-11-30 |
| [D62](0062-the-gist-publish-target-is-dropped-through-a-dated-deprecation.md) | The gist publish target is dropped through a dated deprecation | Accepted | 2026-12-31 |

## Open decisions

None. A new open decision is an issue labeled [`decision`](https://github.com/ALCops/rulebook-engine/issues?q=is%3Aissue+label%3Adecision) and a row here: number, question, recommendation, issue.

Closed: O1 and O2 by D19 (and D17), O3 by D52 ([#27](https://github.com/ALCops/rulebook-engine/issues/27)), O4 by D44 ([#28](https://github.com/ALCops/rulebook-engine/issues/28)), O5 moot since D21, O6 by D28 (one skeleton file per stage).

## References

- Requirements interview and plan of 2026-09-29 (summarised in [ARCHITECTURE.md](../ARCHITECTURE.md) section 1).
- Interview of 2026-10-01 (target removal, sparse endpoints, twins, default drift): D21 to D24.
- Second interview of 2026-10-01 (no `L0`, configurable levels and stages, delta sources, slugs, rewritten dropdowns): D25 to D30.
- Interview of 2026-10-03 (dashboard on the published site, issue-form write path, change sets, collaborator gate, customizable site files, exposure, optional justification): D31 to D37. Design in [dashboard.md](../dashboard.md).
- Bootstrap interview of 2026-10-03 for WP00 ([#2](https://github.com/ALCops/rulebook-engine/issues/2)): generated release notes and Pester 6, D38 and D39.
- WP03 planning interview of 2026-10-05 ([#5](https://github.com/ALCops/rulebook-engine/issues/5), [#42](https://github.com/ALCops/rulebook-engine/issues/42)): D41.
- WP05 planning interview of 2026-10-06 ([#7](https://github.com/ALCops/rulebook-engine/issues/7)): D42.
- WP06 planning interview of 2026-10-06 ([#8](https://github.com/ALCops/rulebook-engine/issues/8)): D43.
- WP07 planning interview of 2026-10-07 ([#9](https://github.com/ALCops/rulebook-engine/issues/9), [#28](https://github.com/ALCops/rulebook-engine/issues/28)): D44.
- WP09 planning interview of 2026-10-08 ([#11](https://github.com/ALCops/rulebook-engine/issues/11), [#58](https://github.com/ALCops/rulebook-engine/issues/58), [#67](https://github.com/ALCops/rulebook-engine/issues/67)): D47 and D48.
- WP10 planning interview of 2026-10-09 ([#12](https://github.com/ALCops/rulebook-engine/issues/12)): D49.
- WP11 planning interview of 2026-10-09 ([#13](https://github.com/ALCops/rulebook-engine/issues/13)): D50.
- WP12 planning interview of 2026-10-10 ([#14](https://github.com/ALCops/rulebook-engine/issues/14)): D51.
- O3 interview and WP13 planning interview of 2026-10-10 ([#15](https://github.com/ALCops/rulebook-engine/issues/15), [#27](https://github.com/ALCops/rulebook-engine/issues/27)): D52.
- #104 planning interview of 2026-10-11 ([#104](https://github.com/ALCops/rulebook-engine/issues/104)): D53.
- WP14 planning interview of 2026-10-12 and 2026-10-17 ([#16](https://github.com/ALCops/rulebook-engine/issues/16), [#84](https://github.com/ALCops/rulebook-engine/issues/84)): D54.
- WP15 planning interview of 2026-10-18 ([#17](https://github.com/ALCops/rulebook-engine/issues/17)): D55.
- #114 and #96 planning interview of 2026-10-21 ([#114](https://github.com/ALCops/rulebook-engine/issues/114), [#96](https://github.com/ALCops/rulebook-engine/issues/96)): D56.
- WP16 planning interview of 2026-10-24 ([#136](https://github.com/ALCops/rulebook-engine/issues/136)), where the direction came from, and WP16 execution interview of 2026-10-28 ([#142](https://github.com/ALCops/rulebook-engine/issues/142)): D58; the choice on [#137](https://github.com/ALCops/rulebook-engine/issues/137): D59.
- Per-rule placement interview of 2026-11-16 (every diagnostic judged on its own, the Error criterion): D60.
- #144 planning of 2026-11-30 ([#144](https://github.com/ALCops/rulebook-engine/issues/144)): D61.
- #57 interview of 2026-12-31 ([#57](https://github.com/ALCops/rulebook-engine/issues/57)): D62.
- [reference/compiler-ruleset-internals.md](../reference/compiler-ruleset-internals.md): the merge rules behind D6, D13, D16 and their supersession by D18; the `suppressWarnings` merge behind D22.
- [reference/al-go-template-mechanics.md](../reference/al-go-template-mechanics.md): the update mechanism and the deploy behind D2, D3, D44, D52 and D53.
- Work package issues: where each decision is implemented, see the `Affects` field and the [work package list](https://github.com/ALCops/rulebook-engine/issues?q=is%3Aissue+label%3Aworkpackage).
