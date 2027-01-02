# D36. The public site omits the organization's free-text justifications by default

- **Status:** Partly superseded by the setting `endpoints.includeJustifications` ([#223](https://github.com/ALCops/rulebook-engine/pull/223))
- **Date:** 2026-10-03

- **Decision:** `site/data/rulebook.json` carries the effective action and provenance for every id and endpoint, the override entries and the quarantine ids, and the level and stage justifications from the engine. The justification text of override and quarantine entries is written only when `site.includeJustifications` is true.
- **Rationale:** outside Enterprise Cloud a Pages site is public. The endpoints are public already (the compiler fetches anonymously, D7), so the effective actions add nothing new; the organization's free text may name tickets, customers or dates. The engine's justifications are public in the engine repository.
- **Rejected:** everything public by default (one setting away from leaking a ticket reference); only what the endpoints reveal (loses the override and quarantine markers that make the matrix useful); a password-protected site (rejected in the interview).
- **Consequences:** the export has one switch; the user docs say what is public. There is no other access control; `site.enabled: false` is the off switch.
- **Endpoint part superseded** under [D53](0053-template-main-is-the-release-preview-the-bleeding-edge-and-deprecations-replace-majors.md) by the setting `endpoints.includeJustifications`, as of [#223](https://github.com/ALCops/rulebook-engine/pull/223) ([#162](https://github.com/ALCops/rulebook-engine/issues/162), accepted 2026-12-31): that the endpoints reveal only effective actions, as the rationale assumes, no longer holds when the setting is `true` (default `false`); they then carry the deciding justification, the organization's free text included. The decision stands for the site and `rulebook.json`, which `site.includeJustifications` alone decides.
- **Affects:** WP11, WP14.
