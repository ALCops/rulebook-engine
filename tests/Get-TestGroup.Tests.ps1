# Suite for tools/ci/Get-TestGroup.ps1 (#234): the groups of test files that the pester jobs of ci.yml run in parallel.

BeforeAll {
    $script:repoRoot = Split-Path -Parent $PSScriptRoot
    $script:entry = Join-Path $repoRoot 'tools' 'ci' 'Get-TestGroup.ps1'
}

Describe 'Get-TestGroup.ps1' {
    It 'puts every suite under tests/ in exactly one group' {
        [string[]]$grouped = @(& $entry | ForEach-Object { & $entry -Name $_ })
        [string[]]$suites = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.Tests.ps1' -File -Recurse | ForEach-Object { [System.IO.Path]::GetRelativePath($repoRoot, $_.FullName).Replace('\', '/') })
        [System.Array]::Sort($grouped, [System.StringComparer]::Ordinal)
        [System.Array]::Sort($suites, [System.StringComparer]::Ordinal)
        $grouped | Should-BeCollection $suites
    }

    It 'names the groups of the pester matrix in ci.yml' {
        $workflow = [System.IO.File]::ReadAllText((Join-Path $repoRoot '.github' 'workflows' 'ci.yml'))
        $matrix = [regex]::Match($workflow, '(?ms)^  pester:\n.*?^        group: \[ ([a-z, ]+) \]$')
        $matrix.Success | Should-BeTrue
        $matrix.Groups[1].Value -split ', ' | Should-BeCollection @(& $entry)
    }

    It 'gives a suite no list names to the group rest' {
        @(& $entry -Name rest) | Should-ContainCollection @('tests/Get-TestGroup.Tests.ps1')
        @(& $entry -Name publish) | Should-ContainCollection @('tests/Publish.Action.Tests.ps1')
    }

    It 'throws on a listed suite that does not exist' {
        $copy = Join-Path $TestDrive 'engine'
        $null = New-Item -ItemType Directory -Path (Join-Path $copy 'tools' 'ci'), (Join-Path $copy 'tests')
        Copy-Item -LiteralPath $entry -Destination (Join-Path $copy 'tools' 'ci')
        { & (Join-Path $copy 'tools' 'ci' 'Get-TestGroup.ps1') -Name scan } | Should-Throw -ExceptionMessage "Test group 'scan' lists tests/Rulebook.Catalog.Tests.ps1, which does not exist*"
    }
}

Describe 'The test job of ci.yml' {
    It 'runs always and fails unless every job it needs succeeded, because a skipped required check passes' {
        $workflow = [System.IO.File]::ReadAllText((Join-Path $repoRoot '.github' 'workflows' 'ci.yml'))
        $job = [regex]::Match($workflow, '(?ms)^  test:\n.*?(?=^  \S)').Value
        $job | Should-MatchString '(?m)^    needs: \[ analyze, pester \]$'
        $job | Should-MatchString '(?m)^    if: always\(\)$'
        $job | Should-MatchString ([regex]::Escape("if: needs.analyze.result != 'success' || needs.pester.result != 'success'"))
    }
}
