#requires -Version 7.4
<#
.SYNOPSIS
Writes the Pester and coverage tables of a CI run into the job summary and one error annotation per failed test.

.DESCRIPTION
Reads the NUnit 2.5 XML Pester writes (-TestResultsPath) and, when given and present, the JaCoCo XML of its code
coverage (-CoveragePath), and appends two Markdown sections to -SummaryPath (default GITHUB_STEP_SUMMARY; without one
the Markdown goes to the host):

- "## Pester": a totals line and one row per test file (Suite, Tests, Failed, Skipped, Seconds). Ignored and
  Inconclusive tests count as skipped. A file that failed outside its tests (a parse error, a failed BeforeAll at
  file level) counts as one failed test of that file.
- "## Coverage": one row per source file (File, Covered, Missed, Percent of lines) in ordinal order and a totals row,
  or "No coverage report" when the file is not given or missing.

Every failed test is one error annotation, ::error file=<suite path>,title=Pester::<test name>: <first message
line>, unless -NoAnnotations. Paths are relative to -RepositoryRoot with '/' separators.

Both parameters take one file or the files of several runs, one per group of suites (#234). The suites of the results
files follow each other in the order given. Several coverage files are merged by line: a line is covered when one run
covered it, so the files must measure the same sources. A missing or unreadable file is one line in its section, and the
other files still count.

The script never calls exit and never fails the step: Pester's Run.Exit already failed the job, and a missing
results file is one line in the summary. Coverage is a report, not a gate (D51). It returns { Suites, Totals, Files,
CoverageTotals, FailedTests, Summary }.

.EXAMPLE
./tools/ci/Write-TestSummary.ps1 -TestResultsPath testResults.xml -CoveragePath coverage.xml

.EXAMPLE
./tools/ci/Write-TestSummary.ps1 -TestResultsPath testResults-scan.xml, testResults-rest.xml -CoveragePath coverage-scan.xml, coverage-rest.xml
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory)][string[]]$TestResultsPath,
    [AllowEmptyString()][string[]]$CoveragePath,
    [AllowEmptyString()][string]$SummaryPath = $env:GITHUB_STEP_SUMMARY,
    [string]$RepositoryRoot = (Join-Path $PSScriptRoot '..' '..'),
    [switch]$NoAnnotations
)

Set-StrictMode -Version 3.0
Import-Module (Join-Path $PSScriptRoot '..' '..' 'modules' 'Rulebook.Action.psd1') -Force

$invariant = [System.Globalization.CultureInfo]::InvariantCulture
$ctx = New-ActionContext -Title 'Pester'
$root = [System.IO.Path]::GetFullPath((Resolve-ActionPath $RepositoryRoot))

function Read-XmlFile {
    # The XML of Path; the DOCTYPE of the JaCoCo report names a DTD that is not there, so DTDs are ignored.
    param([Parameter(Mandatory)][string]$Path)
    $settings = [System.Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [System.Xml.DtdProcessing]::Ignore
    $settings.XmlResolver = $null
    $reader = [System.Xml.XmlReader]::Create($Path, $settings)
    try {
        $document = [System.Xml.XmlDocument]::new()
        $document.Load($reader)
        return $document
    } finally {
        $reader.Dispose()
    }
}

function Get-RelativePath {
    # A path relative to the repository root with '/' separators; a path outside it keeps its full form.
    param([Parameter(Mandatory)][string]$Path)
    $relative = [System.IO.Path]::GetRelativePath($root, $Path)
    $parent = $relative -eq '..' -or $relative.StartsWith('../') -or $relative.StartsWith('..' + [System.IO.Path]::DirectorySeparatorChar)
    if ($parent -or [System.IO.Path]::IsPathRooted($relative)) { $relative = $Path }
    return $relative.Replace('\', '/')
}

function Get-FirstLine {
    param([AllowNull()][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    return $Text.Replace("`r", '').Split("`n")[0].Trim()
}

function Get-ReadError {
    # The XML reader's own message ("Root element is missing."), not PowerShell's 'Exception calling "Load"' wrapper.
    param([Parameter(Mandatory)][System.Management.Automation.ErrorRecord]$Record)
    $exception = $Record.Exception
    if ($null -ne $exception.InnerException) { $exception = $exception.InnerException }
    return ConvertTo-SingleLine $exception.Message
}

function Format-Number {
    param([double]$Value)
    return $Value.ToString('0.0', $invariant)
}

function Format-Percent {
    # One decimal, rounded down below 100, so only a fully covered file shows 100.0.
    param([double]$Value)
    if ($Value -lt 100) { $Value = [Math]::Floor($Value * 10) / 10 }
    return Format-Number $Value
}

$summary = [System.Text.StringBuilder]::new()
$suites = [System.Collections.Generic.List[object]]::new()
$failedTests = [System.Collections.Generic.List[object]]::new()
$totals = [pscustomobject]@{ Tests = 0; Passed = 0; Failed = 0; Skipped = 0; Seconds = 0.0 }

# 1. Pester
[void]$summary.AppendLine('## Pester').AppendLine()
$results = [System.Collections.Generic.List[object]]::new()
foreach ($path in $TestResultsPath) {
    $resultsFile = Resolve-ActionPath $path
    if (-not (Test-Path -LiteralPath $resultsFile -PathType Leaf)) {
        [void]$summary.AppendLine("No test results ($(Split-Path -Leaf $path) not found).").AppendLine()
        continue
    }
    try {
        $results.Add((Read-XmlFile -Path $resultsFile))
    } catch {
        # An empty or cut file: one line, and the rest of the summary is still written.
        [void]$summary.AppendLine("Test results could not be read ($(Split-Path -Leaf $path)): $(Get-ReadError $_)").AppendLine()
    }
}
if ($results.Count -gt 0) {
    # The test files are the suites directly under the root suite 'Pester'.
    foreach ($fileSuite in @($results | ForEach-Object { $_.SelectNodes('/test-results/test-suite/results/test-suite') })) {
        $path = Get-RelativePath -Path $fileSuite.GetAttribute('name')
        $seconds = 0.0
        [void][double]::TryParse($fileSuite.GetAttribute('time'), [System.Globalization.NumberStyles]::Float, $invariant, [ref]$seconds)
        $row = [pscustomobject]@{ Suite = $path; Tests = 0; Failed = 0; Skipped = 0; Seconds = $seconds }
        foreach ($case in @($fileSuite.SelectNodes('.//test-case'))) {
            $row.Tests++
            switch ($case.GetAttribute('result')) {
                'Failure' {
                    $row.Failed++
                    $message = $case.SelectSingleNode('failure/message')
                    $failedTests.Add([pscustomobject]@{ Suite = $path; Name = $case.GetAttribute('name'); Message = Get-FirstLine $(if ($message) { $message.InnerText } else { '' }) })
                }
                { $_ -in 'Ignored', 'Inconclusive' } { $row.Skipped++ }
            }
        }
        # A file that failed outside its tests (a parse error or a failed setup at file level) counts as one failed
        # test of that file, so the totals add up.
        $ownFailure = $fileSuite.SelectSingleNode('failure/message')
        if ($null -ne $ownFailure) {
            $row.Tests++
            $row.Failed++
            $failedTests.Add([pscustomobject]@{ Suite = $path; Name = $path; Message = Get-FirstLine $ownFailure.InnerText })
        }
        $suites.Add($row)
        $totals.Tests += $row.Tests
        $totals.Failed += $row.Failed
        $totals.Skipped += $row.Skipped
        $totals.Seconds += $row.Seconds
    }
    $totals.Passed = $totals.Tests - $totals.Skipped - $totals.Failed
    [void]$summary.AppendLine(('**{0} tests**: {1} passed, {2} failed, {3} skipped in {4} s.' -f $totals.Tests, $totals.Passed, $totals.Failed, $totals.Skipped, (Format-Number $totals.Seconds))).AppendLine()
    [void]$summary.AppendLine('| Suite | Tests | Failed | Skipped | Seconds |').AppendLine('|---|---|---|---|---|')
    foreach ($row in $suites) {
        [void]$summary.AppendLine(('| `{0}` | {1} | {2} | {3} | {4} |' -f (Format-TableCell $row.Suite), $row.Tests, $row.Failed, $row.Skipped, (Format-Number $row.Seconds)))
    }
    [void]$summary.AppendLine()
    if (-not $NoAnnotations) {
        foreach ($failed in $failedTests) {
            Add-Annotation -Context $ctx -Command error -File $failed.Suite -Message "$($failed.Name): $($failed.Message)"
        }
    }
}

# 2. Coverage
$files = [System.Collections.Generic.List[object]]::new()
$coverageTotals = $null
[void]$summary.AppendLine('## Coverage').AppendLine()
$reports = [System.Collections.Generic.List[object]]::new()
foreach ($path in @($CoveragePath)) {
    $coverageFile = if ([string]::IsNullOrEmpty($path)) { '' } else { Resolve-ActionPath $path }
    if ([string]::IsNullOrEmpty($coverageFile) -or -not (Test-Path -LiteralPath $coverageFile -PathType Leaf)) {
        $name = if ([string]::IsNullOrEmpty($path)) { 'coverage.xml' } else { Split-Path -Leaf $path }
        [void]$summary.AppendLine("No coverage report ($name not found).").AppendLine()
        continue
    }
    try {
        $reports.Add((Read-XmlFile -Path $coverageFile))
    } catch {
        [void]$summary.AppendLine("Coverage report could not be read ($(Split-Path -Leaf $path)): $(Get-ReadError $_)").AppendLine()
    }
}
if ($reports.Count -gt 0) {
    $newRow = {
        param([string]$File, [int]$Covered, [int]$Missed)
        $percent = if ($Covered + $Missed -eq 0) { $null } else { 100.0 * $Covered / ($Covered + $Missed) }
        return [pscustomobject]@{ File = $File; Covered = $Covered; Missed = $Missed; Percent = $percent }
    }
    # Per source file: the LINE counter of a single report, or the union of the lines over several reports.
    $counters = [ordered]@{}
    foreach ($report in $reports) {
        foreach ($source in @($report.SelectNodes('/report/package/sourcefile'))) {
            $file = ($source.ParentNode.GetAttribute('name') + '/' + $source.GetAttribute('name')).Replace('\', '/').TrimStart('/')
            if (-not $counters.Contains($file)) { $counters[$file] = @{ Covered = 0; Missed = 0; Lines = @{} } }
            if ($reports.Count -eq 1) {
                $counter = $source.SelectSingleNode("counter[@type='LINE']")
                if ($null -ne $counter) {
                    $counters[$file].Covered = [int]$counter.GetAttribute('covered')
                    $counters[$file].Missed = [int]$counter.GetAttribute('missed')
                }
                continue
            }
            $lines = $counters[$file].Lines
            foreach ($line in $source.SelectNodes('line')) {
                $number = [int]$line.GetAttribute('nr')
                $lines[$number] = [int]$line.GetAttribute('ci') -gt 0 -or ($lines.ContainsKey($number) -and $lines[$number])
            }
        }
    }
    foreach ($file in $counters.Keys) {
        $entry = $counters[$file]
        if ($reports.Count -gt 1) {
            $entry.Covered = @($entry.Lines.Values | Where-Object { $_ }).Count
            $entry.Missed = $entry.Lines.Count - $entry.Covered
        }
        $files.Add((& $newRow $file $entry.Covered $entry.Missed))
    }
    $sorted = [System.Collections.Generic.List[object]]::new($files)
    $sorted.Sort([System.Comparison[object]] { param($a, $b) [string]::CompareOrdinal($a.File, $b.File) })
    $files = $sorted
    $covered = 0
    $missed = 0
    foreach ($row in $files) { $covered += $row.Covered; $missed += $row.Missed }
    $coverageTotals = & $newRow 'Total' $covered $missed
    [void]$summary.AppendLine('Line coverage of the files Pester ran; a report, not a gate (D51).').AppendLine()
    [void]$summary.AppendLine('| File | Covered | Missed | Percent |').AppendLine('|---|---|---|---|')
    foreach ($row in @($files) + @($coverageTotals)) {
        $percent = if ($null -eq $row.Percent) { '-' } else { Format-Percent $row.Percent }
        $name = if ($row -eq $coverageTotals) { '**Total**' } else { '`' + (Format-TableCell $row.File) + '`' }
        [void]$summary.AppendLine(('| {0} | {1} | {2} | {3} |' -f $name, $row.Covered, $row.Missed, $percent))
    }
    [void]$summary.AppendLine()
}

$text = $summary.ToString().Replace("`r`n", "`n")
if ([string]::IsNullOrEmpty($SummaryPath)) {
    Write-Host $text
} else {
    Write-Text -Path $SummaryPath -Text $text
}

[pscustomobject]@{
    Suites         = $suites.ToArray()
    Totals         = $totals
    Files          = @($files)
    CoverageTotals = $coverageTotals
    FailedTests    = $failedTests.ToArray()
    Summary        = $text
}
