# gh recipes for the board loop

Every id and name comes from `config.json` (`$P` = `project.id`, `$ST` = `project.fields.status.id`, `$SZ` = `project.fields.size.id`, `$OR` = `project.fields.order.id`, `$R` = `issues.repository`). The `gh` token needs the scopes `repo`, `workflow`, `project` and `read:org`. Run `gh` through the Bash tool except where a recipe says PowerShell.

## R0. The current run issue

```sh
gh issue list -R $R --label loop-run --state open --limit 5 --json number,title,body,createdAt \
  --jq '[.[] | select(.body | test("(^|\n)Ended:") | not)] | sort_by(.createdAt) | reverse | .[0] // empty | {number, title, started: (.body | capture("Started: (?<t>[^\r\n]+)").t), hours: (.body | (capture("(^|\n)Cap: *(?<h>[0-9]+([.][0-9]+)?) *h") | .h | tonumber) // null)}'
```

No output means no current run. An open run issue that does have an `Ended:` line and no *Run ended* comment was interrupted in its end step (SKILL.md step 1 completes its tail with R4); one whose comment says "Nothing waits for the maintainer" had its close fail (close it, nothing else); one whose comment says lines wait is the maintainer's and is left alone:

```sh
gh issue list -R $R --label loop-run --state open --limit 5 --json number,title,body --jq '.[] | select(.body | test("(^|\n)Ended:")) | {number, title}'
gh api --paginate repos/$R/issues/<n>/comments --jq '.[] | select((.body | startswith("Ended ")) and (.author_association == "OWNER" or .author_association == "MEMBER" or .user.login == "<a login of config.trustedAuthors.logins>")) | .body | split("\n")[0]'   # trusted authors only (config.trustedAuthors: the associations or the listed logins); no output: the tail is missing; else the comment's first line
```

`hours` is the time window of the run (null: no hours in the `Cap:` line, use `caps.runHours`). (`test("^Ended:"; "m")` does not match a later line in gh's jq; a body edited on the web carries `\r`, which the capture excludes.)

Create one: `gh api repos/$R/issues -f title="Loop run <yyyy-mm-dd>" -F body=@<file> -f 'labels[]=loop-run'` (the body from the *Run summary* template; no board placement). The day already has a run, open or closed (`gh issue list -R $R --label loop-run --state all --search "Loop run <yyyy-mm-dd> in:title" --json number`): the title gets ` (second)`, ` (third)` and so on.

## R1. Board items

```sh
gh project item-list <project.number> --owner <organization> --format json --limit 500
```

Each item has `id`, `status`, `order` (absent when unset), `size`, `labels`, `title`, `content.number`, `content.repository`, `content.type`, `content.url`. The issue's own state, labels, `createdAt`, `author_association` and sub-issue counts come from `gh api repos/$R/issues/<n> --jq '{state, labels: [.labels[].name], created_at, author_association, parent_issue_url, sub_issues_summary}'`; `gh issue list -R $R --state open --limit 500 --json number,labels,createdAt` gives state, labels and dates for all open issues in one call. Comments with their trust: `gh api repos/$R/issues/<n>/comments --jq '.[] | {user: .user.login, author_association, body}'`. Sub-issues: `gh api repos/$R/issues/<n>/sub_issues`; the parent is the `parent_issue_url` field of the issue (`.parent` is always null).

## R2. CI on the default branch

```sh
gh run list -R <owner/repo> --workflow <ciWorkflow> --branch <defaultBranch> --limit 3 --json databaseId,status,conclusion,headSha,createdAt
```

A run that is `queued` or `in_progress` is waited for: `gh run watch <databaseId> -R <owner/repo> --exit-status` in the background (up to 30 minutes). The gate is the newest `completed` run: green means `success`. A repository without `ciWorkflow` (null), or an empty list because the workflow never ran on that branch, has no gate.

## R3. Board status of an item

The item id: from R1 (`id` of the item whose `content.number` matches), or `gh project item-add <number> --owner <org> --url <issue url> --format json --jq .id` for an issue that is not on the board yet.

```sh
gh project item-edit --project-id $P --id <item> --field-id $ST --single-select-option-id <status option> --format json --jq .id
gh project item-edit --project-id $P --id <item> --field-id $SZ --single-select-option-id <size option> --format json --jq .id
gh project item-edit --project-id $P --id <item> --field-id $OR --number <order> --format json --jq .id
```

## R4. The run issue body

Read, change, write back the whole body (the Items table gets a row per item; the row's outcome column is rewritten when the item ends):

```sh
gh api repos/$R/issues/<run> --jq .body > <file>     # PowerShell: join the lines before writing
gh api -X PATCH repos/$R/issues/<run> -F body=@<file>
```

At the end of the run (SKILL.md step 8), after the body with its `Ended:` line, in this order: the title, the count of unticked task lines, the *Run ended* comment that states the count, and the close only when the count is 0. Two calls, because the comment text needs the count. The count is taken from the body you just wrote; a read that fails is not 0: stop and leave the issue open, the next tick completes the tail (step 1).

```sh
t=$(gh api repos/$R/issues/<run> --jq .title) || exit 1
case "$t" in *" merged,"*) ;; *) gh api -X PATCH repos/$R/issues/<run> -f title="$t: <a> merged, <b> parked, <c> filed" --jq .title || exit 1 ;; esac   # the counts once
gh api repos/$R/issues/<run> --jq .body > <file> || exit 1
k=$(grep -c '^- \[ \]' <file> || true); echo "k=$k"   # grep exits 1 when the count is 0, which is the close case
```

Write the *Run ended* comment with that count, then:

```sh
gh issue comment <run> -R $R --body-file <comment> && if [ <k> = 0 ]; then gh issue close <run> -R $R --reason completed; fi
```

## R5. File an issue (spin-off or question) and place it

`gh issue create` cannot set the issue type; use the REST call:

```sh
gh api repos/$R/issues -f title="<title>" -F body=@<file> -f type=<issues.taskType> -f 'labels[]=<spin-off | needs-input>' -f 'labels[]=<labels.size of filed.size>' --jq '[.number,.id,.html_url]|@tsv'
item=$(gh project item-add <project.number> --owner <org> --url <url> --format json --jq .id)
# then R3: status Todo, size filed.size, order filed.order
```

Link it from the originating issue with a comment (templates *Parked* or *Spin-off filed*). A sub-issue relation: `gh api --method POST repos/$R/issues/<parent>/sub_issues -F sub_issue_id=<database id of the child>` (the `id` field of the create response, not the number).

## R6. The pull request

```sh
gh pr list -R <owner/repo> --state all --limit 100 --json number,headRefName,state,isDraft,isCrossRepository,url,body --jq '[.[] | select((.headRefName | startswith("loop/<n>-")) and (.isCrossRepository | not))]'   # resume: merged pull requests have no branch any more; a fork's pull request never counts; before creating: reuse an open one
git -C <worktree> push -u origin <branch>
gh pr create -R <owner/repo> --head <branch> --base <defaultBranch> --draft --title "<release line>" --body-file <file>
```

The title reads as a release line (CONTRIBUTING section 7 of the engine). The repository has no CI on a pushed branch until the pull request exists.

## R7. The pull request body

`gh pr edit` fails on these repositories (a Projects classic deprecation error). Use:

```sh
gh api -X PATCH repos/<owner/repo>/pulls/<n> -F body=@<file>
gh pr ready <n> -R <owner/repo>            # and: gh pr ready --undo <n>
gh pr checks <n> -R <owner/repo> --watch --fail-fast    # run in the background; the harness notifies on exit; "no checks reported" on a repository without ciWorkflow is green
```

## R8. Acceptance gate, then squash-merge

The gate reads the body as GitHub has it (after every PATCH and any tick the maintainer made) and passes only when the `## Acceptance` section exists, holds at least one box or the line `none in the issue`, and every unticked box in it is deferred with `After release:` or `In <owner>/<repo>:`. Run it with the Bash tool; exit 0 is a pass, exit 1 a refusal with the reason on stdout:

```sh
gh api repos/<owner/repo>/pulls/<n> --jq .body | tr -d '\r' | awk '
  /^## / { acc = ($0 == "## Acceptance"); if (acc) seen = 1; next }
  acc && (/^[[:space:]]*[-*] \[[ xX]\]/ || /^[[:space:]]*[-*] none in the issue/) { items = 1 }
  acc && /^[[:space:]]*[-*] \[ \]/ && !/^[[:space:]]*[-*] \[ \] (After release|In [^ :]+\/[^ :]+):/ { print "unticked: " $0; bad = 1 }
  END { if (!seen) { print "refused: no ## Acceptance section"; bad = 1 } else if (!items) { print "refused: empty ## Acceptance section"; bad = 1 } else if (!bad) print "gate: pass"; exit bad }'
```

Boxes are `- [ ]` at the start of a line, as the template writes them; a fenced log in the section must not contain a `## ` line.

A refusal is never worked around: no merge, step 7 (held on acceptance). The gate does not judge evidence or reasons; the reviewer does (step 5).

`gh pr merge` through the Bash tool hangs on an interactive prompt. Use the PowerShell tool, with the body in a single-quoted here-string:

```powershell
$env:GH_PROMPT_DISABLED = '1'
$body = @'
<pull request body>

Co-Authored-By: <the merging model's trailer>
'@
gh pr merge <n> -R <owner/repo> --squash --subject '<title> (#<n>)' --body $body
```

`--auto` is not allowed on the engine repository. The engine's ruleset requires the checks `test`, `validate-action`, `publish-action`, `update-action`, `scan-action`, `changerule-action` and `applychangeset-action` green and a pull request; no approval.

## R9. Comments and labels

```sh
gh issue comment <n> -R $R --body-file <file>
gh issue edit <n> -R $R --add-label <label>      # --remove-label
gh issue close <n> -R $R --reason "not planned"   # only when a trusted Clarifications comment says so; the run issue closes with --reason completed (R4)
gh api repos/$R/issues/<n> --jq .author_association   # OWNER, MEMBER, CONTRIBUTOR, NONE: trust per config.trustedAuthors
```

Tick the issue's boxes at close-out (SKILL.md step 6.4), only when the issue's author is the account the loop runs as; an issue someone else wrote keeps its body:

```sh
[ "$(gh api user --jq .login)" = "$(gh api repos/$R/issues/<n> --jq .user.login)" ] && echo own
gh api repos/$R/issues/<n> --jq .body > <file>
# in <file>: turn "- [ ] <criterion>" into "- [x] <criterion>" for every criterion the merged Acceptance section ticked;
# a deferred box (After release:, In <owner/repo>:) stays unticked, and no other text of the body changes
gh api -X PATCH repos/$R/issues/<n> -F body=@<file>
```

## R10. Live-run repository

Run `gh repo create --clone` from inside the scratch folder: it clones into the current directory.

```sh
gh repo create <owner>/<name> --template <liveRuns.template> --public --clone
gh api --method POST repos/<owner>/<name>/pages -f build_type=workflow
gh workflow run <file> -R <owner>/<name> --ref main -f <input>=<value>
gh run list -R <owner>/<name> --limit 5 --json name,status,conclusion,url
```

A workflow file must be on the default branch before `gh workflow run` finds it (HTTP 404 otherwise). An issue created with `GITHUB_TOKEN` triggers no workflow. The App secret (`GHTOKENWORKFLOW`) is a card for the maintainer; a `workflow_dispatch` throwaway with `GITHUB_TOKEN` can stand in for a step the App would do when the step needs no cross-repository write.
