#requires -Version 7.4
<#
.SYNOPSIS
Compares the engine with its last release and fails on a change that breaks the promise of docs/releasing.md section 4.

.DESCRIPTION
-Baseline is a checkout of the last release tag, -Candidate the engine to check (default: this repository). Compared:
the schemas (a file that validated keeps validating), the settings keys and their schema defaults, the severities of the
Validate checks, the actions with their inputs and outputs, and the file classes of the update. The module files of both
checkouts are loaded, so run it on trusted checkouts only.

A breaking change is allowed when the deprecation registry of the baseline covers it and its date has passed (-AsOf,
default now in UTC), or when -AllowedPath (default allowed.json next to this script) lists it. Every other one is an
error annotation, and the script exits 1.

Writes a Markdown table to -SummaryPath (default GITHUB_STEP_SUMMARY; without one only the console lines) and returns
{ Surface, Item, Change, Status, AllowedBy } per finding.

.EXAMPLE
git worktree add --detach ../last-release v1.0.0-beta.10
./tools/compat/Compare-RulebookContract.ps1 -Baseline ../last-release -BaselineName v1.0.0-beta.10
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory)][string]$Baseline,
    [string]$Candidate = (Join-Path $PSScriptRoot '..' '..'),
    [string]$BaselineName = 'the last release',
    [string]$AllowedPath = (Join-Path $PSScriptRoot 'allowed.json'),
    [datetime]$AsOf = [datetime]::UtcNow,
    [AllowEmptyString()][string]$SummaryPath = $env:GITHUB_STEP_SUMMARY
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..' '..' 'modules' 'Rulebook.Action.psd1') -Force
Import-Module (Join-Path $PSScriptRoot 'RulebookContract.psm1') -Force

$old = (Resolve-Path -LiteralPath $Baseline).ProviderPath
$new = (Resolve-Path -LiteralPath $Candidate).ProviderPath
$ctx = New-ActionContext -Title 'Compat'
$validate = { param($Root) [System.IO.File]::ReadAllText((Join-Path $Root 'modules' 'Rulebook.Validate.psm1')) }
$paths = [string[]]@(@(Get-ContractTemplatePath -Root $old) + @(Get-ContractTemplatePath -Root $new) | Sort-Object -Unique -CaseSensitive)

$findings = @(
    Compare-ContractSchema -Baseline (Read-ContractSchema -Root $old) -Candidate (Read-ContractSchema -Root $new)
    Compare-ContractCheck -Baseline (& $validate $old) -Candidate (& $validate $new)
    Compare-ContractAction -Baseline (Read-ContractAction -Root $old) -Candidate (Read-ContractAction -Root $new)
    Compare-ContractFileClass -Baseline (Get-ContractFileClass -Root $old -Path $paths) -Candidate (Get-ContractFileClass -Root $new -Path $paths)
)
$allowances = @(Read-ContractAllowance -Path $AllowedPath)
$results = @(Resolve-ContractFinding -Findings $findings -Deprecations @(Get-ContractDeprecation -Root $old -AsOf $AsOf) -Allowances $allowances)
$breaking = @($results | Where-Object Status -CEQ 'breaking')
$unused = @($allowances | Where-Object { "$($_.Key): $($_.Change)" -cnotin @($findings | ForEach-Object { "$($_.Surface):$($_.Item): $($_.Change)" }) })

$headline = "$($breaking.Count) breaking and $($results.Count - $breaking.Count) allowed change(s) since $BaselineName"
Write-Host $headline
foreach ($result in $results) {
    $note = if ($result.AllowedBy) { " ($($result.AllowedBy))" } else { '' }
    Write-Host "$($result.Status): $($result.Surface):$($result.Item): $($result.Change)$note"
}
foreach ($result in $breaking) {
    Add-Annotation -Context $ctx -Message "$($result.Surface):$($result.Item): $($result.Change). Ship it as a deprecation (docs/releasing.md section 5)."
}
foreach ($entry in $unused) { Write-Host "No longer needed in $(Split-Path -Leaf $AllowedPath): $($entry.Key)" }

if (-not [string]::IsNullOrEmpty($SummaryPath)) {
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('## Compatibility')
    $lines.Add('')
    $lines.Add("$headline. The contract is docs/releasing.md section 4.")
    $lines.Add('')
    if ($results.Count -gt 0) {
        $lines.Add('| Status | Surface | Item | Change | Allowed by |')
        $lines.Add('|---|---|---|---|---|')
        foreach ($result in $results) { $lines.Add('| ' + (@($result.Status, $result.Surface, $result.Item, $result.Change, $result.AllowedBy | ForEach-Object { Format-TableCell $_ }) -join ' | ') + ' |') }
        $lines.Add('')
    }
    if ($unused.Count -gt 0) {
        $lines.Add("No longer needed in $(Split-Path -Leaf $AllowedPath), because the last release has the change or it is gone:")
        $lines.Add('')
        foreach ($entry in $unused) { $lines.Add("- $($entry.Key)") }
        $lines.Add('')
    }
    Write-Text -Path $SummaryPath -Text (($lines -join "`n") + "`n")
}

$results
if ($breaking.Count -gt 0) { exit 1 }
exit 0
