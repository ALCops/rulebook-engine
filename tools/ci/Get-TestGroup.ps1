#requires -Version 7.4
<#
.SYNOPSIS
The groups of test files that the pester jobs of ci.yml run in parallel (#234).

.DESCRIPTION
Without -Name, the group names. With -Name, the paths of the test files of that group, relative to the repository root
with '/' separators, in ordinal order.

Three groups list their suites; the group 'rest' is every other tests/*.Tests.ps1, so a new suite runs in CI without an
edit here. The groups are balanced by the measured durations in docs/reference/testing.md section 4.2: move a suite when
one group takes much longer than the others. A listed file that does not exist throws. tests/Get-TestGroup.Tests.ps1
checks that every suite is in exactly one group and that the matrix of ci.yml names every group.

.EXAMPLE
Invoke-Pester -Path (./tools/ci/Get-TestGroup.ps1 -Name publish)
#>
[CmdletBinding(PositionalBinding = $false)]
[OutputType([string])]
param(
    [ValidateSet('publish', 'scan', 'change', 'rest')][string]$Name
)

Set-StrictMode -Version 3.0

$groups = [ordered]@{
    publish = @('Publish.Action', 'Rulebook.Levels', 'Rulebook.Publish', 'Rulebook.Site', 'Rulebook.Template')
    scan    = @('Rulebook.Catalog', 'Rulebook.Extract', 'Rulebook.NuGet', 'Rulebook.Quarantine', 'Rulebook.Scan', 'ScanDiagnostics.Action', 'Test-Rulebook')
    change  = @('ApplyChangeSet.Action', 'ChangeRule.Action', 'Rulebook.Edit', 'Rulebook.Generate', 'Rulebook.Validate')
}
if (-not $Name) { return @($groups.Keys) + 'rest' }

$tests = Join-Path $PSScriptRoot '..' '..' 'tests'
[string[]]$files = if ($Name -eq 'rest') {
    $listed = @($groups.Values | ForEach-Object { $_ } | ForEach-Object { "$_.Tests.ps1" })
    Get-ChildItem -LiteralPath $tests -Filter '*.Tests.ps1' -File -Recurse | ForEach-Object { [System.IO.Path]::GetRelativePath((Resolve-Path -LiteralPath $tests).ProviderPath, $_.FullName).Replace('\', '/') } | Where-Object { $_ -cnotin $listed }
} else {
    $groups[$Name] | ForEach-Object { "$_.Tests.ps1" }
}
foreach ($file in $files) {
    if (-not (Test-Path -LiteralPath (Join-Path $tests $file) -PathType Leaf)) { throw "Test group '$Name' lists tests/$file, which does not exist; correct tools/ci/Get-TestGroup.ps1." }
}
[System.Array]::Sort($files, [System.StringComparer]::Ordinal)
return $files | ForEach-Object { "tests/$_" }
