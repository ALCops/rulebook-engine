# Suite for tools/rulebook/Build-Matrix.ps1 (#156): the validation of inventory/placements.json refuses each case it
# was written for. Every case is a copy of tests/fixtures/matrix/tiny with a valid placements.json for its six ids, one
# thing changed in it, and the script run in-process (&). A refused file must leave no output behind.

BeforeAll {
    $script:repoRoot = Split-Path -Parent $PSScriptRoot
    $script:entry = Join-Path $repoRoot 'tools' 'rulebook' 'Build-Matrix.ps1'
    $script:tiny = Join-Path $PSScriptRoot 'fixtures' 'matrix' 'tiny'
    . (Join-Path $PSScriptRoot 'Helpers' 'RepoFixture.ps1')

    function Get-ValidPlacement {
        # One entry per id of the tiny inventory, in inventory order. AL0200 sits on the accepted side of two limits:
        # 200 characters, and an equals sign inside a sentence. AL0432 has both stages.
        return [ordered]@{
            AL0200  = [ordered]@{ ladder = 'None/Warning/Warning/Warning'; justification = 'A = B '.PadRight(200, 'x') }
            AL0432  = [ordered]@{
                ladder        = 'None/Info/Warning/Warning'
                justification = 'The field goes away in a later release.'
                stages        = [ordered]@{
                    ci    = [ordered]@{ action = 'Info'; justification = 'The replacement may not have shipped yet.' }
                    vnext = [ordered]@{ action = 'Warning'; justification = 'The removal is near.' }
                }
                dr            = 'DR-016'
            }
            AL0603  = [ordered]@{ ladder = 'None/None/None/Info'; justification = 'Advice.' }
            PTE0003 = [ordered]@{ ladder = 'Error/Error/Error/Error'; justification = 'Blocks the deployment.' }
            AS0061  = [ordered]@{ ladder = 'Error/Error/Error/Error'; justification = 'Blocks the deployment.' }
            AS0084  = [ordered]@{ ladder = 'None/Error/Error/Error'; justification = 'Blocks the submission.' }
        }
    }

    function New-PlacementCase {
        # A copy of the tiny level content with Placements as its placements.json; returns the folder.
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Test helper; writes only to TestDrive')]
        param([Parameter(Mandatory)][System.Collections.IDictionary]$Placements)
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n').Substring(0, 12))
        Copy-FixtureTree -Source $tiny -Destination $root
        Write-FixtureText -Path (Join-Path $root 'inventory' 'placements.json') -Text ($Placements | ConvertTo-Json -Depth 6)
        return $root
    }
}

AfterAll {
    Remove-Module Rulebook.Generate, Rulebook.Common -ErrorAction SilentlyContinue
}

Describe 'Build-Matrix.ps1 placements.json' {
    It 'accepts a valid file and writes its entries to the matrix' {
        $root = New-PlacementCase -Placements (Get-ValidPlacement)
        $lines = @(& $entry -RulebookDir $root 6>&1 | ForEach-Object { [string]$_ })
        $lines[0] | Should-Be 'placed 6 / unplaced 0'
        $matrix = Get-Content -Raw -LiteralPath (Join-Path $root 'matrix' 'matrix.json') | ConvertFrom-Json
        $rows = @($matrix | ForEach-Object { '{0} {1}/{2}/{3}/{4} {5} {6} {7}' -f $_.id, $_.Essential, $_.Recommended, $_.Strict, $_.Complete, $_.CI, $_.vNext, $_.Basis })
        $rows | Should-BeCollection @(
            'AL0200 None/Warning/Warning/Warning = = DR-022'
            'AL0432 None/Info/Warning/Warning Info Warning DR-016'
            'AL0603 None/None/None/Info = = DR-022'
            'PTE0003 Error/Error/Error/Error = = DR-022'
            'AS0061 Error/Error/Error/Error = = DR-022'
            'AS0084 None/Error/Error/Error = = DR-022'
        )
    }

    It 'refuses <Name>' -ForEach @(
        @{ Name = 'an id that is not in the inventory'
            Mutate = { $args[0]['ZZ0001'] = [ordered]@{ ladder = 'None/None/None/None'; justification = 'Nobody.' } }
            Message = 'placements.json: unknown id ZZ0001'
        }
        @{ Name = 'keys out of inventory order'
            Mutate = { $first = $args[0]['AL0200']; $args[0].Remove('AL0200'); $args[0].Insert(1, 'AL0200', $first) }
            Message = 'placements.json: AL0200 is out of inventory order (after AL0432)'
        }
        @{ Name = 'an extra key on an entry'
            Mutate = { $args[0]['AL0200']['note'] = 'x' }
            Message = "placements.json: AL0200 has unknown key 'note'"
        }
        @{ Name = 'an extra key on a stage'
            Mutate = { $args[0]['AL0432']['stages']['ci']['note'] = 'x' }
            Message = "placements.json: stage ci of AL0432 has unknown key 'note'"
        }
        @{ Name = 'a stage that does not exist'
            Mutate = { $args[0]['AL0432']['stages']['default'] = [ordered]@{ action = 'Info'; justification = 'x' } }
            Message = "placements.json: AL0432 names stage 'default'; expected one of ci, vnext"
        }
        @{ Name = 'a ladder of three levels'
            Mutate = { $args[0]['AL0200']['ladder'] = 'None/Warning/Warning' }
            Message = "placements.json: AL0200 has ladder 'None/Warning/Warning'; expected four actions E/R/S/C"
        }
        @{ Name = 'a ladder of five levels'
            Mutate = { $args[0]['AL0200']['ladder'] = 'None/Info/Warning/Warning/Warning' }
            Message = "placements.json: AL0200 has ladder 'None/Info/Warning/Warning/Warning'; expected four actions E/R/S/C"
        }
        @{ Name = 'a ladder with an unknown action'
            Mutate = { $args[0]['AL0200']['ladder'] = 'None/Warning/Warning/Fatal' }
            Message = "placements.json: AL0200 has ladder 'None/Warning/Warning/Fatal'; expected four actions E/R/S/C"
        }
        @{ Name = 'a stage action of None'
            Mutate = { $args[0]['AL0432']['stages']['vnext']['action'] = 'None' }
            Message = "placements.json: stage vnext of AL0432 has action 'None'; expected Error, Warning, Info or Hidden"
        }
        @{ Name = 'a justification of 201 characters'
            Mutate = { $args[0]['AL0200']['justification'] = 'x' * 201 }
            Message = 'placements.json: the justification of AL0200 must be 1 to 200 characters without a pipe or a line break'
        }
        @{ Name = 'a justification with a pipe'
            Mutate = { $args[0]['AL0200']['justification'] = 'This | that.' }
            Message = 'placements.json: the justification of AL0200 must be 1 to 200 characters without a pipe or a line break'
        }
        @{ Name = 'a justification with a line break'
            Mutate = { $args[0]['AL0200']['justification'] = "This`nthat." }
            Message = 'placements.json: the justification of AL0200 must be 1 to 200 characters without a pipe or a line break'
        }
        @{ Name = 'an equals sign as the justification'
            Mutate = { $args[0]['AL0200']['justification'] = '=' }
            Message = "placements.json: the justification of AL0200 is '='; a justification is a sentence"
        }
        @{ Name = 'an equals sign as the justification of a stage'
            Mutate = { $args[0]['AL0432']['stages']['ci']['justification'] = '=' }
            Message = "placements.json: the ci justification of AL0432 is '='; a justification is a sentence"
        }
    ) {
        $placements = Get-ValidPlacement
        & $Mutate $placements
        $root = New-PlacementCase -Placements $placements
        { & $entry -RulebookDir $root 6>$null } | Should-Throw -ExceptionMessage $Message
        Test-Path -LiteralPath (Join-Path $root '02-placement-algorithm.md') | Should-BeFalse
        Test-Path -LiteralPath (Join-Path $root 'matrix' 'AL.md') | Should-BeFalse
    }

    It 'ends with exit code 1 on the command line' {
        $placements = Get-ValidPlacement
        $placements['ZZ0001'] = [ordered]@{ ladder = 'None/None/None/None'; justification = 'Nobody.' }
        $root = New-PlacementCase -Placements $placements
        $output = & (Get-Process -Id $PID).Path -NoProfile -NonInteractive -File $entry -RulebookDir $root 2>&1 | Out-String
        $LASTEXITCODE | Should-Be 1
        $output | Should-MatchString 'unknown id ZZ0001'
    }
}
