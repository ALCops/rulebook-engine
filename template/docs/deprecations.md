# Deprecations

Every form of your repository that a release has deprecated, by the date after which it stops working. How a deprecation works is [versioning.md](versioning.md) section 5: the old form keeps working until the date, Validate warns about it on every pull request, and the first release after the date turns the warning into an error.

> **Status:** written 2026-12-31 with the first deprecation ([rulebook-engine#57](https://github.com/ALCops/rulebook-engine/issues/57)); the rules are [D53](https://github.com/ALCops/rulebook-engine/blob/main/docs/adr/0053-template-main-is-the-release-preview-the-bleeding-edge-and-deprecations-replace-majors.md).

## Contents

1. [Changes in effect after 2027-06-30](#1-changes-in-effect-after-2027-06-30)
2. [Troubleshooting](#2-troubleshooting)

## 1. Changes in effect after 2027-06-30

| Deprecated | Use instead | Warning (Validate, C5) | Decision |
|---|---|---|---|
| `"target": "gist"` under `publish` in `.github/Rulebook-Settings.json` | `"target": "pages"` (GitHub Pages, [hosting.md](hosting.md)) or `"target": "dist-repo"` (a separate public repository, [hosting.md](hosting.md#a-separate-public-repository-dist-repo)) | `publish.target 'gist' is deprecated; use publish.target 'pages' or 'dist-repo'. After 2027-06-30 it is an error.` | [D62](https://github.com/ALCops/rulebook-engine/blob/main/docs/adr/0062-the-gist-publish-target-is-dropped-through-a-dated-deprecation.md) |
| `"gistId"` under `publish` | Remove the key; no target reads it. | `publish.gistId is deprecated; remove it, no publish target reads it. After 2027-06-30 it is an error.` | [D62](https://github.com/ALCops/rulebook-engine/blob/main/docs/adr/0062-the-gist-publish-target-is-dropped-through-a-dated-deprecation.md) |

The gist target was never implemented: Publish fails it with "Publish target 'gist' is not implemented and is deprecated", so a repository that sets it publishes nothing today. A gist has no folders, so the endpoints and the skeletons of the same level and stage would collide. After the date the settings schema no longer accepts the value or the key, and Validate reports them as errors.

## 2. Troubleshooting

| Message | Cause | Fix |
|---|---|---|
| `... is deprecated; use ... After <date> it is an error.` (Validate, warning) | Your repository uses a form listed in section 1. | Make the change the message names before the date. |
| `publish.target 'gist' is deprecated; ...` (Validate, error) | The date has passed and your settings still name the gist target. | Set `publish.target` to `pages` or `dist-repo` and remove `gistId`. |
| `Publish target 'gist' is not implemented and is deprecated; ...` (Publish) | `publish.target` is `gist`, which never published anything. | Set `publish.target` to `pages` ([hosting.md](hosting.md)) or `dist-repo`, then run Publish again. |
