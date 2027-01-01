#requires -Version 7.4
<#
.SYNOPSIS
Smoke test of the shipped template: creates a repository from it under a personal account, runs its workflows, checks
their outcomes and writes a Markdown record of the run.

.DESCRIPTION
Runs from a workstation with the login of the GitHub CLI (gh, scopes repo and workflow), not in GitHub Actions: the
organization policy does not let Actions create pull requests (docs/reference/testing.md section 7.3).

1. Creates <Owner>/rulebook-smoke-<RunId> (public) from -Template and waits until GitHub has copied the files. With
   -Repository it uses a repository of an earlier run instead, for example after its GHTOKENWORKFLOW secret was set.
2. Validate: the latest run a push to main started (the workflow has no manual trigger) must succeed.
3. Publish: the workflow has no input to skip the deploy, so the script commits a copy of Publish.yaml with
   deploy 'false' and a base URL to the branch smoke/publish-no-deploy-<RunId> and runs it there; main keeps the shipped
   file. The run must succeed and its log must show the staged files.
4. Update Rulebook System Files: the run must report "No updates available". The first update of a fresh repository
   opens a pull request that records the template commit; the script squash-merges it and runs the workflow once more.
5. Change Rule (LC0031 to None everywhere): the run must report a pull request, and that pull request must be open.

Steps 4 and 5 push with the GHTOKENWORKFLOW secret, which the script never sets. Without it their status is needs-secret
when the workflow fails with its message about the missing secret; set the secret and run again with -Repository.

A failed check does not stop the others. The repository is never deleted: the record names it, its owner deletes it.
The record goes to -RecordPath (default <temp>/rulebook-smoke-<RunId>.md) and the console. The script never calls exit;
it throws when a check failed, after the record is written, and returns
{ Repository, TemplateSha, Result (passed, incomplete, failed), Checks, RecordPath, Record } otherwise.

.EXAMPLE
./tools/smoke/Invoke-TemplateSmoke.ps1

.EXAMPLE
./tools/smoke/Invoke-TemplateSmoke.ps1 -Repository Arthurvdv/rulebook-smoke-20270101-120000
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [ValidatePattern('^[A-Za-z0-9-]+$')][string]$Owner = 'Arthurvdv',
    [ValidatePattern('^[A-Za-z0-9-]+$')][string]$RunId = [System.DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss', [System.Globalization.CultureInfo]::InvariantCulture),
    [ValidatePattern('^[^/\s]+/[^/\s]+$')][string]$Template = 'ALCops/rulebook',
    # Only a repository of this script: it gets commits, workflow runs and merged pull requests.
    [ValidatePattern('^[A-Za-z0-9-]+/rulebook-smoke-[A-Za-z0-9-]+$')][string]$Repository,
    [string]$RecordPath,
    [ValidateRange(0, 3600)][int]$TimeoutSeconds = 1200,
    [ValidateRange(0, 300)][int]$PollSeconds = 10
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$secretName = 'GHTOKENWORKFLOW'
$pollInterval = [timespan]::FromSeconds($PollSeconds)

function Invoke-Gh {
    # The standard output of gh as one string; throws with the standard error text when gh fails.
    param([Parameter(Mandatory)][string[]]$Arguments)
    $output = @(& gh @Arguments 2>&1)
    $code = $LASTEXITCODE
    $errors = @($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] }) -join ' '
    $text = @($output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n"
    if ($code -ne 0) { throw "gh $(@($Arguments | Select-Object -First 4) -join ' ') failed ($code): $errors" }
    return $text
}

function Invoke-GhJson {
    param([Parameter(Mandatory)][string[]]$Arguments)
    return Invoke-Gh -Arguments $Arguments | ConvertFrom-Json
}

function Wait-Result {
    # Runs Command until it returns something and throws when Timeout passes; an error of Command counts as not yet.
    param([Parameter(Mandatory)][scriptblock]$Command, [Parameter(Mandatory)][string]$What, [int]$Timeout = $TimeoutSeconds)
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        $reason = ''
        try {
            $value = & $Command
            if ($null -ne $value) { return $value }
        } catch {
            $reason = " ($($_.Exception.Message))"
        }
        if ($clock.Elapsed.TotalSeconds -ge $Timeout) { throw "$What did not happen within $Timeout s$reason" }
        Start-Sleep -Duration $pollInterval
    }
}

function Get-LatestRun {
    # The newest run of a workflow on a branch for an event, or nothing.
    param([string]$Workflow, [string]$Branch, [string]$EventName)
    $query = "repos/$Repository/actions/workflows/$Workflow/runs?branch=$([uri]::EscapeDataString($Branch))&event=$EventName&per_page=1"
    return @((Invoke-GhJson 'api', $query).workflow_runs) | Select-Object -First 1
}

function Wait-Run {
    # Waits for the end of a run; returns its url, conclusion, job ids and annotation messages.
    param([Parameter(Mandatory)][long]$Id)
    $run = Wait-Result -What "The end of run $Id" -Command {
        $current = Invoke-GhJson 'api', "repos/$Repository/actions/runs/$Id"
        if ($current.status -ceq 'completed') { $current }
    }
    $jobs = @((Invoke-GhJson 'api', "repos/$Repository/actions/runs/$Id/jobs").jobs)
    $messages = foreach ($job in $jobs) {
        # A job id is the id of its check run, which holds the annotations.
        foreach ($annotation in @(Invoke-GhJson 'api', "repos/$Repository/check-runs/$($job.id)/annotations")) { $annotation.message }
    }
    Write-Host "  $($run.html_url): $($run.conclusion)"
    return [pscustomobject]@{ Id = $Id; Url = $run.html_url; Conclusion = $run.conclusion; JobIds = @($jobs | ForEach-Object id); Messages = [string[]]@($messages) }
}

function Invoke-Workflow {
    # Starts a workflow by hand and waits for the run it made.
    param([string]$Workflow, [string]$Branch = 'main', [string[]]$Fields = @())
    $before = Get-LatestRun -Workflow $Workflow -Branch $Branch -EventName 'workflow_dispatch'
    $beforeId = if ($null -ne $before) { $before.id } else { 0 }
    Write-Host "Running $Workflow on $Branch"
    $arguments = @('workflow', 'run', $Workflow, '-R', $Repository, '--ref', $Branch) + @($Fields | ForEach-Object { '-f'; $_ })
    $null = Invoke-Gh -Arguments $arguments
    $run = Wait-Result -What "A run of $Workflow" -Timeout ([math]::Min($TimeoutSeconds, 180)) -Command {
        $latest = Get-LatestRun -Workflow $Workflow -Branch $Branch -EventName 'workflow_dispatch'
        if ($null -ne $latest -and $latest.id -gt $beforeId) { $latest }
    }
    return Wait-Run -Id $run.id
}

function New-CheckResult {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Returns an object, changes nothing.')]
    param([string]$Status, [string]$Observed, [object[]]$Runs = @(), [string]$PullRequestUrl = '')
    return [pscustomobject]@{ Workflow = ''; Status = $Status; Observed = $Observed; Runs = [string[]]@($Runs | ForEach-Object Url); PullRequestUrl = $PullRequestUrl }
}

function Get-FailureText {
    # What a run that did not do the expected thing said.
    param([Parameter(Mandatory)][pscustomobject]$Run)
    $said = if ($Run.Messages.Count -gt 0) { $Run.Messages -join '; ' } else { 'no annotation' }
    return "the run ended with $($Run.Conclusion): $said"
}

function Test-MissingSecret {
    # True when the run failed with the message about the missing secret and the repository really has none.
    param([Parameter(Mandatory)][pscustomobject]$Run)
    if ($Run.Conclusion -ceq 'success' -or -not ($Run.Messages -match "^The $secretName secret is needed")) { return $false }
    $names = @((Invoke-GhJson 'api', "repos/$Repository/actions/secrets").secrets | ForEach-Object name)
    return $names -cnotcontains $secretName
}

function Get-PullRequestNumber {
    # The number of the pull request of this repository a run reported, or 0.
    param([Parameter(Mandatory)][pscustomobject]$Run)
    $pattern = '^Pull request(?: already exists)?: https://github\.com/' + [regex]::Escape($Repository) + '/pull/(\d+)'
    foreach ($message in $Run.Messages) { if ($message -match $pattern) { return [int]$Matches[1] } }
    return 0
}

function ConvertTo-NoDeployWorkflow {
    # Publish.yaml with deploy 'false' and a base URL (a run without deploy has no Pages site to take it from).
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)][string]$BaseUrl)
    $pattern = [regex]'(?m)^(?<indent> +)(?<uses>uses: \S+/actions/Publish@\S+)[ \t]*(?:\n|\z)(?:\k<indent>with:[ \t]*\n)?'
    $text = $Text.Replace("`r`n", "`n")
    if ($pattern.Matches($text).Count -ne 1) { throw 'Publish.yaml does not use the Publish action exactly once' }
    return $pattern.Replace($text, "`${indent}`${uses}`n`${indent}with:`n`${indent}  deploy: 'false'`n`${indent}  baseUrl: $BaseUrl`n")
}

function Test-ValidateWorkflow {
    $first = Wait-Result -What 'A Validate run on main' -Timeout ([math]::Min($TimeoutSeconds, 300)) -Command { Get-LatestRun -Workflow 'Validate.yaml' -Branch 'main' -EventName 'push' }
    $run = Wait-Run -Id $first.id
    if ($run.Conclusion -cne 'success') { return New-CheckResult -Status 'failed' -Observed (Get-FailureText $run) -Runs $run }
    return New-CheckResult -Status 'passed' -Observed 'validation passed on main' -Runs $run
}

function Test-PublishWorkflow {
    $branch = "smoke/publish-no-deploy-$RunId"
    $name = $Repository.Split('/')
    $baseUrl = "https://$($name[0].ToLowerInvariant()).github.io/$($name[1])"
    $head = (Invoke-GhJson 'api', "repos/$Repository/git/ref/heads/main").object.sha
    $null = Invoke-Gh 'api', '--method', 'POST', "repos/$Repository/git/refs", '-f', "ref=refs/heads/$branch", '-f', "sha=$head"
    $path = "repos/$Repository/contents/.github/workflows/Publish.yaml"
    $file = Invoke-GhJson 'api', "$($path)?ref=$head"
    $text = ConvertTo-NoDeployWorkflow -Text ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($file.content))) -BaseUrl $baseUrl
    $content = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($text))
    $null = Invoke-Gh 'api', '--method', 'PUT', $path, '-f', 'message=Smoke test: publish without deploy', '-f', "branch=$branch", '-f', "sha=$($file.sha)", '-f', "content=$content"

    $run = Invoke-Workflow -Workflow 'Publish.yaml' -Branch $branch
    if ($run.Conclusion -cne 'success') { return New-CheckResult -Status 'failed' -Observed (Get-FailureText $run) -Runs $run }
    $log = @($run.JobIds | ForEach-Object { Invoke-Gh 'api', "repos/$Repository/actions/jobs/$_/logs" }) -join "`n"
    if ($log -notmatch 'Staged (\d+) endpoints, (\d+) skeletons') { return New-CheckResult -Status 'failed' -Observed 'the run succeeded but its log has no "Staged" line' -Runs $run }
    return New-CheckResult -Status 'passed' -Observed "staged $($Matches[1]) endpoints and $($Matches[2]) skeletons without deploying" -Runs $run
}

function Test-UpdateWorkflow {
    $runs = @()
    $recorded = ''
    foreach ($attempt in 1, 2) {
        $run = Invoke-Workflow -Workflow 'UpdateRulebookSystemFiles.yaml'
        $runs += $run
        if (Test-MissingSecret $run) { return New-CheckResult -Status 'needs-secret' -Observed "stopped at the missing $secretName secret" -Runs $runs }
        if ($run.Conclusion -cne 'success') { return New-CheckResult -Status 'failed' -Observed (Get-FailureText $run) -Runs $runs -PullRequestUrl $recorded }
        if ($run.Messages -ccontains 'No updates available') { return New-CheckResult -Status 'passed' -Observed 'No updates available' -Runs $runs -PullRequestUrl $recorded }
        $number = Get-PullRequestNumber $run
        if ($attempt -eq 2 -or $number -eq 0) { break }
        # Right after its creation GitHub may not know yet whether the pull request can be merged.
        $null = Wait-Result -What "The merge of pull request $number" -Timeout ([math]::Min($TimeoutSeconds, 120)) -Command {
            Invoke-Gh 'api', '--method', 'PUT', "repos/$Repository/pulls/$number/merge", '-f', 'merge_method=squash'
        }
        $recorded = "https://github.com/$Repository/pull/$number"
    }
    return New-CheckResult -Status 'failed' -Observed "not current: $(Get-FailureText $run)" -Runs $runs -PullRequestUrl $recorded
}

function Test-ChangeRuleWorkflow {
    $run = Invoke-Workflow -Workflow 'ChangeRule.yaml' -Fields 'ruleId=LC0031', 'action=None', 'levels=*', 'stages=*', 'justification=Template smoke test'
    if (Test-MissingSecret $run) { return New-CheckResult -Status 'needs-secret' -Observed "stopped at the missing $secretName secret" -Runs $run }
    $number = Get-PullRequestNumber $run
    if ($run.Conclusion -cne 'success' -or $number -eq 0) { return New-CheckResult -Status 'failed' -Observed "no pull request: $(Get-FailureText $run)" -Runs $run }
    $pull = Invoke-GhJson 'api', "repos/$Repository/pulls/$number"
    $status = if ($pull.state -ceq 'open') { 'passed' } else { 'failed' }
    return New-CheckResult -Status $status -Observed "the pull request is $($pull.state)" -Runs $run -PullRequestUrl $pull.html_url
}

function ConvertTo-SmokeRecord {
    # The Markdown record of a run, ready for docs/reference/testing.md.
    param([object[]]$Checks, [string]$Result, [string]$TemplateSha)
    $sha = if ($TemplateSha) { " at [$($TemplateSha.Substring(0, 7))](https://github.com/$Template/commit/$TemplateSha)" } else { '' }
    $lines = @(
        "Smoke run $RunId, result **$Result**. Repository [$Repository](https://github.com/$Repository), template [$Template](https://github.com/$Template)$sha."
        ''
        '| Workflow | Run | Pull request | Result | Observed |'
        '|---|---|---|---|---|'
    )
    foreach ($check in $Checks) {
        $runs = @($check.Runs | ForEach-Object { "[$($_.Split('/')[-1])]($_)" }) -join ', '
        $pull = if ($check.PullRequestUrl) { "[#$($check.PullRequestUrl.Split('/')[-1])]($($check.PullRequestUrl))" } else { '' }
        $observed = ($check.Observed -replace '\s+', ' ').Replace('|', '\|')
        $lines += "| $($check.Workflow) | $runs | $pull | $($check.Status) | $observed |"
    }
    $lines += ''
    if ($Result -ceq 'incomplete') { $lines += "Set the $secretName secret of the repository and run ``./tools/smoke/Invoke-TemplateSmoke.ps1 -Repository $Repository`` to finish the checks.", '' }
    $lines += 'The script does not delete the repository; its owner deletes it when the run is no longer needed.'
    return ($lines -join "`n") + "`n"
}

if (-not $RecordPath) { $RecordPath = Join-Path ([System.IO.Path]::GetTempPath()) "rulebook-smoke-$RunId.md" }
$create = -not $Repository
if ($create) { $Repository = "$Owner/rulebook-smoke-$RunId" }
$templateSha = ''
$savedPrompt = $env:GH_PROMPT_DISABLED
$env:GH_PROMPT_DISABLED = '1'
try {
    if ($create) {
        $templateSha = (Invoke-GhJson 'api', "repos/$Template/commits/HEAD").sha
        Write-Host "Creating $Repository from $Template at $templateSha"
        $null = Invoke-Gh 'repo', 'create', $Repository, '--template', $Template, '--public', '--description', 'Smoke test of the Rulebook template; can be deleted'
    }
    Write-Host "Repository: https://github.com/$Repository"

    $tests = [ordered]@{
        'Validate'                     = { Test-ValidateWorkflow }
        'Publish (no deploy)'          = { Test-PublishWorkflow }
        'Update Rulebook System Files' = { Test-UpdateWorkflow }
        'Change Rule'                  = { Test-ChangeRuleWorkflow }
    }
    $blocked = ''
    try {
        # The copy of a template is asynchronous; the workflows are registered a moment after the files.
        $null = Wait-Result -What 'The copy of the template' -Timeout ([math]::Min($TimeoutSeconds, 300)) -Command {
            $known = @((Invoke-GhJson 'api', "repos/$Repository/actions/workflows?per_page=100").workflows | ForEach-Object { $_.path.Split('/')[-1] })
            if (@('Validate.yaml', 'Publish.yaml', 'UpdateRulebookSystemFiles.yaml', 'ChangeRule.yaml' | Where-Object { $known -cnotcontains $_ }).Count -eq 0) { $true }
        }
    } catch {
        $blocked = $_.Exception.Message
    }
    $checks = foreach ($name in $tests.Keys) {
        Write-Host "Check: $name"
        $check = try {
            if ($blocked) { throw $blocked }
            & $tests[$name]
        } catch {
            New-CheckResult -Status 'failed' -Observed $_.Exception.Message
        }
        $check.Workflow = $name
        Write-Host "  $($check.Status): $($check.Observed)"
        $check
    }
} finally {
    $env:GH_PROMPT_DISABLED = $savedPrompt
}

$result = if ($checks.Status -ccontains 'failed') { 'failed' } elseif ($checks.Status -ccontains 'needs-secret') { 'incomplete' } else { 'passed' }
$record = ConvertTo-SmokeRecord -Checks $checks -Result $result -TemplateSha $templateSha
[System.IO.File]::WriteAllText($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($RecordPath), $record)
Write-Host "`n$record"
Write-Host "Record: $RecordPath"
if ($result -ceq 'failed') { throw "The smoke test of $Repository failed: $(@($checks | Where-Object Status -CEQ 'failed' | ForEach-Object Workflow) -join ', '). Record: $RecordPath" }
[pscustomobject]@{ Repository = $Repository; TemplateSha = $templateSha; Result = $result; Checks = @($checks); RecordPath = $RecordPath; Record = $record }
