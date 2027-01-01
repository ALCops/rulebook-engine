# Suite for tools/rulebook/Test-Rulebook.ps1 (#156): checks V4, V6, V9 and V15 of docs/rulebook/verification.md fail on
# the cases they were written for. The script of the level content, not Test-Rulebook of Rulebook.Validate (that one has
# tests/Rulebook.Validate.Tests.ps1).
# The cases run on a copy of the committed docs/rulebook/ and not on tests/fixtures/matrix/tiny: V1 pins the 634 ids, so
# tiny never passes, and only a start that passes proves that the changed entry is what fails. Each case changes one
# entry or twin pair of placements.json, rebuilds the copy with Build-Matrix.ps1 as a maintainer would, and expects exactly the
# findings of that change. The ids are picked by their properties, so a placement review does not break the suite.

BeforeAll {
    $script:repoRoot = Split-Path -Parent $PSScriptRoot
    $script:entry = Join-Path $repoRoot 'tools' 'rulebook' 'Test-Rulebook.ps1'
    $script:build = Join-Path $repoRoot 'tools' 'rulebook' 'Build-Matrix.ps1'
    $script:content = Join-Path $repoRoot 'docs' 'rulebook'
    . (Join-Path $PSScriptRoot 'Helpers' 'RepoFixture.ps1')

    $inventory = Get-Content -Raw -LiteralPath (Join-Path $content 'inventory' 'inventory.json') | ConvertFrom-Json
    $placed = Get-Content -Raw -LiteralPath (Join-Path $content 'inventory' 'placements.json') | ConvertFrom-Json -AsHashtable
    $plain = @($inventory | Where-Object { $_.family -eq 'general' -and @($_.flags).Count -eq 0 })
    # An enabled rule without a stage entry or a decision record of its own (so V8 stays out of it) and an opt-in rule, both without a twin or another flag.
    $script:enabledId = @($plain | Where-Object { $_.enabled -and $_.default -eq 'Warning' -and -not $placed[$_.id].Contains('stages') -and -not $placed[$_.id].Contains('dr') })[0].id
    $script:optInId = @($plain | Where-Object { -not $_.enabled })[0].id
    # A twin pair that is on at Essential, so None there is a difference and the ladder stays monotonic.
    $twins = Get-Content -Raw -LiteralPath (Join-Path $content 'matrix' 'twins.json') | ConvertFrom-Json
    $script:twin = @($twins.pairs | Where-Object { -not $placed[$_.pte]['ladder'].StartsWith('None/') })[0]

    function New-ContentCase {
        # A copy of docs/rulebook with Mutate run on its placements ($args[0]); returns the folder.
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Test helper; writes only to TestDrive')]
        param([scriptblock]$Mutate, [switch]$NoBuild)
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n').Substring(0, 12))
        Copy-FixtureTree -Source $content -Destination $root
        if ($Mutate) {
            $path = Join-Path $root 'inventory' 'placements.json'
            $placements = Get-Content -Raw -LiteralPath $path | ConvertFrom-Json -AsHashtable
            $null = & $Mutate $placements
            Write-FixtureText -Path $path -Text ($placements | ConvertTo-Json -Depth 6)
        }
        if (-not $NoBuild) {
            $null = & $build -RulebookDir $root 3>$null 6>$null
            # V14: the maintainer pastes the new counts into README.md.
            Add-Content -LiteralPath (Join-Path $root 'README.md') -Value (Get-Content -Raw -LiteralPath (Join-Path $root 'matrix' 'counts.md'))
        }
        return $root
    }

    function Invoke-Check {
        # Runs the script in-process; returns its exit code and the findings ("<Vn>  <message>").
        param([Parameter(Mandatory)][string]$Root)
        $global:LASTEXITCODE = $null
        $lines = @(& $entry -RulebookDir $Root 6>&1 | ForEach-Object { [string]$_ })
        return [pscustomobject]@{
            ExitCode = $global:LASTEXITCODE
            Findings = [string[]]@($lines | Where-Object { $_ -cmatch '^  V\d+  ' } | ForEach-Object { $_.Trim() })
            Lines    = $lines
        }
    }

    function Assert-Finding {
        # Exit code 1 with exactly the Expected findings.
        param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string[]]$Expected)
        $run = Invoke-Check -Root $Root
        Should-BeCollection -Actual $run.Findings -Expected $Expected
        $run.ExitCode | Should-Be 1
    }
}

AfterAll {
    Remove-Module Rulebook.Generate, Rulebook.Common -ErrorAction SilentlyContinue
}

Describe 'Test-Rulebook.ps1 on unchanged content' {
    It 'passes on a rebuilt copy of docs/rulebook' {
        $run = Invoke-Check -Root (New-ContentCase)
        Should-BeCollection -Actual $run.Findings -Expected ([string[]]@())
        $run.ExitCode | Should-Be 0
        ($run.Lines -join "`n") | Should-MatchString 'All checks V1-V15 passed'
    }
}

Describe 'V4 Error is confined' {
    It 'fails on Error in the ladder of an opt-in rule' {
        $root = New-ContentCase { $e = $args[0][$optInId]; $e.Remove('stages'); $e['ladder'] = 'None/None/None/Error' }
        Assert-Finding -Root $root -Expected "V4  $optInId is Error in the ladder but its author ships it disabled"
    }

    It 'fails on Error on vNext of an opt-in rule' {
        $root = New-ContentCase {
            $e = $args[0][$optInId]
            $e['ladder'] = 'None/None/None/Warning'
            $e['stages'] = [ordered]@{ vnext = [ordered]@{ action = 'Error'; justification = 'The next platform rejects it.' } }
        }
        Assert-Finding -Root $root -Expected "V4  $optInId is Error on vNext but its author ships it disabled"
    }

    It 'fails on vNext Error over an Info level' {
        $root = New-ContentCase {
            $e = $args[0][$enabledId]
            $e['ladder'] = 'None/Info/Warning/Warning'
            $e['stages'] = [ordered]@{ vnext = [ordered]@{ action = 'Error'; justification = 'The next platform rejects it.' } }
        }
        Assert-Finding -Root $root -Expected "V4  $enabledId vNext Error raises Info; only Warning or Error may become Error"
    }
}

Describe 'V6 twins share one placement' {
    It 'fails on twins with different ladders' {
        $action = ($placed[$twin.pte]['ladder'] -split '/')[0]
        $root = New-ContentCase { $e = $args[0][$twin.pte]; $e['ladder'] = $e['ladder'] -creplace '^[^/]+', 'None' }
        Assert-Finding -Root $root -Expected "V6  twins $($twin.pte) and $($twin.appsource) differ in Essential (None / $action); both sides share one ladder and one pair of stage columns"
    }

    It 'fails on twins with different texts' {
        $root = New-ContentCase { $args[0][$twin.pte]['justification'] = 'Another sentence.' }
        Assert-Finding -Root $root -Expected "V6  twins $($twin.pte) and $($twin.appsource) differ in Justification; both sides share one sentence"
    }

    It 'fails on twins with different stage entries' {
        $root = New-ContentCase {
            $args[0][$twin.appsource].Remove('stages')
            $args[0][$twin.pte]['stages'] = [ordered]@{
                ci    = [ordered]@{ action = 'Info'; justification = 'A sentence for CI.' }
                vnext = [ordered]@{ action = 'Warning'; justification = 'A sentence for vNext.' }
            }
        }
        $pair = "V6  twins $($twin.pte) and $($twin.appsource) differ in"
        Assert-Finding -Root $root -Expected @(
            "$pair CI (Info / =); both sides share one ladder and one pair of stage columns"
            "$pair vNext (Warning / =); both sides share one ladder and one pair of stage columns"
            "$pair CIJustification; both sides share one sentence"
            "$pair vNextJustification; both sides share one sentence"
        )
    }
}

Describe 'V9 justifications are well-formed' {
    It 'fails on a justification that ends in a basis token' {
        $root = New-ContentCase { $args[0][$enabledId]['justification'] = 'Advice; DR-022' }
        Assert-Finding -Root $root -Expected "V9  $enabledId justification ends in a basis token"
    }
}

Describe 'V15 every id is placed' {
    It 'fails on an id without an entry, as after an inventory refresh' {
        $root = New-ContentCase { $args[0].Remove($enabledId) }
        Assert-Finding -Root $root -Expected "V15  $enabledId has no entry in inventory/placements.json"
    }

    It 'fails on an entry whose <Name> disagrees with its matrix row' -ForEach @(
        @{ Name = 'ladder'; Change = { $args[0]['ladder'] = 'Hidden/Hidden/Hidden/Hidden' }; Expected = @('ladder in the matrix differs from placements.json') }
        @{ Name = 'justification'; Change = { $args[0]['justification'] = 'Another sentence.' }; Expected = @('justification in the matrix differs from placements.json') }
        @{ Name = 'decision record'; Change = { $args[0]['dr'] = 'DR-999' }; Expected = @('basis DR-022, placements.json gives DR-999') }
        @{ Name = 'CI stage'
            Change = { $args[0]['stages'] = [ordered]@{ ci = [ordered]@{ action = 'Hidden'; justification = 'Another sentence.' } } }
            Expected = @('CI column =, placements.json gives Hidden', 'CIJustification differs from placements.json')
        }
        @{ Name = 'vNext stage'
            Change = { $args[0]['stages'] = [ordered]@{ vnext = [ordered]@{ action = 'Hidden'; justification = 'Another sentence.' } } }
            Expected = @('vNext column =, placements.json gives Hidden', 'vNextJustification differs from placements.json')
        }
    ) {
        # The entry changes after the build: the edit a maintainer forgot to rebuild.
        $root = New-ContentCase -NoBuild { & $Change $args[0][$enabledId] }
        Assert-Finding -Root $root -Expected @($Expected | ForEach-Object { "V15  $enabledId $_" })
    }
}
