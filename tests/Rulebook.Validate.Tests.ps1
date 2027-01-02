# Validate suite for WP03 (#5): Test-Rulebook checks C1 to C16 (docs/ARCHITECTURE.md section 5.3) against the
# repository fixtures under tests/fixtures/repos/ and mutations of valid-minimal in TestDrive.

BeforeAll {
    $script:repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $script:repoRoot 'modules' 'Rulebook.Generate.psd1') -Force
    Import-Module (Join-Path $script:repoRoot 'modules' 'Rulebook.Validate.psd1') -Force
    . (Join-Path $PSScriptRoot 'Helpers' 'RepoFixture.ps1')

    function Copy-Fixture {
        param([string]$Name = 'valid-minimal')
        return New-FixtureRepo -Name $Name -Destination (Join-Path $TestDrive ([guid]::NewGuid().ToString('n').Substring(0, 12)))
    }

    function Get-FindingText {
        # "Rule severity file id" per finding; '-' for a $null file or id.
        param([object[]]$Findings)
        return @($Findings | ForEach-Object {
                '{0} {1} {2} {3}' -f $_.Rule, $_.Severity, $(if ($_.File) { $_.File } else { '-' }), $(if ($_.Id) { $_.Id } else { '-' })
            })
    }

    function Get-RuleList {
        param([object[]]$Findings)
        return @($Findings | ForEach-Object Rule | Select-Object -Unique)
    }

    function Edit-SettingsFile {
        param([string]$Root, [scriptblock]$Script)
        Edit-FixtureJson -Path (Join-Path $Root '.github' 'Rulebook-Settings.json') -Script $Script
    }

    $script:skipMessage = 'Regeneration check skipped*'
}

AfterAll {
    Remove-Module Rulebook.Validate, Rulebook.Generate, Rulebook.Common -ErrorAction SilentlyContinue
}

Describe 'Test-Rulebook on valid-minimal' {
    It 'reports no finding' {
        @(Test-Rulebook -RepositoryRoot (Join-Path $PSScriptRoot 'fixtures' 'repos' 'valid-minimal')).Count | Should-Be 0
    }

    It 'writes the findings as a JSON array with -Json' {
        $path = Join-Path $TestDrive 'findings.json'
        $findings = @(Test-Rulebook -RepositoryRoot (Copy-Fixture 'stale-endpoints') -Json $path)
        $json = @(Get-Content -LiteralPath $path -Raw | ConvertFrom-Json)
        $json.Count | Should-Be $findings.Count
        (@($json[0].PSObject.Properties.Name) -join ',') | Should-Be 'Rule,Severity,File,Id,Message'
        $json[0].File | Should-Be 'rulesets/recommended.ci.ruleset.json'
        [System.IO.File]::ReadAllText($path).Contains("`r") | Should-BeFalse
    }

    It 'writes an empty array when there is no finding' {
        $path = Join-Path $TestDrive 'empty.json'
        $null = Test-Rulebook -RepositoryRoot (Copy-Fixture) -Json $path
        (Get-Content -LiteralPath $path -Raw).Trim() | Should-Be '[]'
    }

    It 'resolves a relative -Json path against the current location' {
        $root = Copy-Fixture 'stale-endpoints'
        $dir = Join-Path $TestDrive 'relative-json'
        $null = New-Item -ItemType Directory -Path $dir
        Push-Location -LiteralPath $dir
        try {
            $null = Test-Rulebook -RepositoryRoot $root -Json 'out.json'
        } finally {
            Pop-Location
        }
        Test-Path -LiteralPath (Join-Path $dir 'out.json') -PathType Leaf | Should-BeTrue
    }

    It 'sorts files ordinally, a path before its longer variants' {
        $findings = @(
            [pscustomobject]@{ Rule = 'C9'; Severity = 'warning'; File = 'stages/ci.json.bak'; Id = $null; Message = 'b' }
            [pscustomobject]@{ Rule = 'C9'; Severity = 'warning'; File = 'stages/ci.json'; Id = 'LC0001'; Message = 'a' }
            [pscustomobject]@{ Rule = 'C10'; Severity = 'error'; File = 'overrides.json'; Id = $null; Message = 'c' }
            [pscustomobject]@{ Rule = 'C9'; Severity = 'warning'; File = $null; Id = $null; Message = 'd' }
        )
        $sorted = & (Get-Module Rulebook.Validate) { param($items) @(Get-SortedFinding -Findings $items) } $findings
        (@($sorted | ForEach-Object Message) -join '') | Should-Be 'dabc'
    }

    It 'orders findings by rule, file and id' {
        $root = Copy-Fixture 'unknown-id'
        Edit-FixtureJson -Path (Join-Path $root 'stages' 'ci.json') -Script { $_.rules += @{ id = 'AA0999'; action = 'Info' } }
        $null = Update-RulebookEndpoints -RepositoryRoot $root
        $text = Get-FindingText (Test-Rulebook -RepositoryRoot $root)
        ($text -join ',') | Should-Be 'C7 warning base/complete.ruleset.json LC0999,C7 warning stages/ci.json AA0999'
    }
}

Describe 'C1 parse and schema profile' {
    It 'reports a file that is not JSON once and excludes it from later checks' {
        $root = Copy-Fixture
        Write-FixtureText -Path (Join-Path $root 'base' 'strict.ruleset.json') -Text '{ "name": "Rulebook Strict", "rules": [ '
        $findings = @(Test-Rulebook -RepositoryRoot $root)
        (Get-FindingText ($findings | Where-Object File -EQ 'base/strict.ruleset.json')) | Should-BeCollection @('C1 error base/strict.ruleset.json -')
        $skip = $findings | Where-Object Rule -EQ 'C12'
        $skip.Severity | Should-Be 'warning'
        $skip.Message | Should-BeLikeString $skipMessage
    }

    It 'reports a schema failure in an endpoint (endpoint-with-include)' {
        $findings = @(Test-Rulebook -RepositoryRoot (Copy-Fixture 'endpoint-with-include'))
        $c1 = $findings | Where-Object Rule -EQ 'C1'
        $c1.File | Should-Be 'rulesets/strict.ruleset.json'
        $c1.Message | Should-BeLikeString '*ruleset.endpoint.schema.json*includedRuleSets*'
    }

    It 'names the first schema error with its JSON pointer' {
        $root = Copy-Fixture
        Edit-FixtureJson -Path (Join-Path $root 'base' 'strict.ruleset.json') -Script { $_.rules[0].id = 'lc0015' }
        $c1 = @(Test-Rulebook -RepositoryRoot $root | Where-Object Rule -EQ 'C1')
        $c1.Count | Should-Be 1
        $c1[0].Message | Should-Be 'base/strict.ruleset.json does not match ruleset.delta.schema.json: The string value is not a match for the indicated regular expression at /rules/0/id'
    }

    It 'reports a property name repeated in one object as C1, without throwing' {
        $root = Copy-Fixture
        Write-FixtureText -Path (Join-Path $root 'base' 'strict.ruleset.json') -Text '{ "name": "Rulebook Strict", "name": "Again", "rules": [ { "id": "LC0015", "action": "Warning" } ] }'
        $c1 = @(Test-Rulebook -RepositoryRoot $root | Where-Object Rule -EQ 'C1')
        $c1.Count | Should-Be 1
        $c1[0].Message | Should-Be "base/strict.ruleset.json does not match ruleset.delta.schema.json: the text is not valid JSON: the property name 'name' is repeated at the root"
    }

    It 'reports an unparsable basedOn target as C1 only, not as an unresolved basedOn' {
        $root = Copy-Fixture
        Write-FixtureText -Path (Join-Path $root 'base' 'legacy.ruleset.json') -Text '{ "name": "Rulebook Legacy", "rules": [ '
        Edit-SettingsFile -Root $root -Script { $_.levels[2].basedOn = 'Legacy' }
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C1 error base/legacy.ruleset.json -', 'C12 warning - -')
    }

    It 'reports a quarantine entry with an action' {
        $root = Copy-Fixture
        Write-FixtureText -Path (Join-Path $root 'quarantine.ci.json') -Text '{ "rules": [ { "id": "LC0099", "action": "None" } ] }'
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C1 error quarantine.ci.json -', 'C12 warning - -')
    }
}

Describe 'C2 duplicate ids' {
    It 'reports an id listed twice (duplicate-id)' {
        (Get-FindingText (Test-Rulebook -RepositoryRoot (Copy-Fixture 'duplicate-id'))) | Should-BeCollection @('C2 error base/strict.ruleset.json AA0137', 'C12 warning - -')
    }

    It 'reports a twin side in two pairs' {
        $root = Copy-Fixture
        Edit-FixtureJson -Path (Join-Path $root 'base' 'twins.json') -Script {
            $_.pairs += @{ pte = 'PTE0003'; appsource = 'AS0001'; title = 'again' }
            $_.count = 3
        }
        $findings = @(Test-Rulebook -RepositoryRoot $root)
        (Get-FindingText ($findings | Where-Object Rule -EQ 'C2')) | Should-BeCollection @('C2 error base/twins.json PTE0003')
    }
}

Describe 'C3 includes and generalAction' {
    It 'reports an include in an endpoint (endpoint-with-include)' {
        $findings = @(Test-Rulebook -RepositoryRoot (Copy-Fixture 'endpoint-with-include'))
        (Get-RuleList $findings) | Should-BeCollection @('C1', 'C3', 'C12')
        ($findings | Where-Object Rule -EQ 'C3').Message | Should-BeLikeString 'includedRuleSets is not allowed*'
        ($findings | Where-Object Rule -EQ 'C12').Message | Should-BeLikeString '*would be modified*'
    }

    It 'reports generalAction in a level file' {
        $root = Copy-Fixture
        Edit-FixtureJson -Path (Join-Path $root 'base' 'strict.ruleset.json') -Script { $_.generalAction = 'Warning' }
        $c3 = @(Test-Rulebook -RepositoryRoot $root | Where-Object Rule -EQ 'C3')
        $c3.Count | Should-Be 1
        $c3[0].File | Should-Be 'base/strict.ruleset.json'
    }

    It 'accepts a skeleton with one include' {
        $root = Copy-Fixture
        Write-FixtureText -Path (Join-Path $root 'skeletons' 'strict.ci.ruleset.json') -Text '{ "name": "Rulebook Strict / CI", "includedRuleSets": [ { "action": "Default", "path": "{BASEURL}/rulesets/strict.ci.ruleset.json" } ], "rules": [] }'
        @(Test-Rulebook -RepositoryRoot $root | Where-Object Rule -In 'C1', 'C3').Count | Should-Be 0
    }

    It 'accepts a skeleton without rules and one with an empty rules array (#65)' {
        $root = Copy-Fixture
        Write-FixtureText -Path (Join-Path $root 'skeletons' 'strict.ci.ruleset.json') -Text '{ "name": "Rulebook Strict / CI", "includedRuleSets": [ { "action": "Default", "path": "{BASEURL}/rulesets/strict.ci.ruleset.json" } ] }'
        Write-FixtureText -Path (Join-Path $root 'skeletons' 'strict.default.ruleset.json') -Text '{ "name": "Rulebook Strict / default", "includedRuleSets": [ { "action": "Default", "path": "{BASEURL}/rulesets/strict.ruleset.json" } ], "rules": [] }'
        @(Test-Rulebook -RepositoryRoot $root | Where-Object Rule -In 'C1', 'C2', 'C3', 'C4').Count | Should-Be 0
    }

    It 'reports a skeleton with two includes' {
        $root = Copy-Fixture
        Write-FixtureText -Path (Join-Path $root 'skeletons' 'strict.ci.ruleset.json') -Text @'
{
  "name": "Rulebook Strict / CI",
  "includedRuleSets": [ { "action": "Default", "path": "{BASEURL}/rulesets/strict.ci.ruleset.json" }, { "action": "Default", "path": "{BASEURL}/rulesets/strict.ruleset.json" } ],
  "rules": []
}
'@
        $c3 = @(Test-Rulebook -RepositoryRoot $root | Where-Object Rule -EQ 'C3')
        $c3.Count | Should-Be 1
        $c3[0].Message | Should-BeLikeString '*exactly one include*2*'
    }
}

Describe 'C4 rule actions' {
    It 'reports action Default and names it' {
        $root = Copy-Fixture
        Edit-FixtureJson -Path (Join-Path $root 'stages' 'ci.json') -Script { ($_.rules | Where-Object { $_.id -eq 'AL1026' }).action = 'Default' }
        $findings = @(Test-Rulebook -RepositoryRoot $root)
        $c4 = @($findings | Where-Object Rule -EQ 'C4')
        (Get-FindingText $c4) | Should-BeCollection @('C4 error stages/ci.json AL1026')
        $c4[0].Message | Should-BeLikeString "*'Default'*Default is not a rule action*"
        ($findings | Where-Object Rule -EQ 'C12').Message | Should-BeLikeString $skipMessage
    }

}

Describe 'C5 settings' {
    It 'reports <Name> with one C5 finding and skips C12' -ForEach @(
        @{ Name = 'missing-default-stage'; Message = 'stages has no default stage*' }
        @{ Name = 'basedon-cycle'; Message = 'basedOn cycle: recommended -> strict -> recommended' }
        @{ Name = 'bad-twins-value'; Message = "twins is 'all'*" }
    ) {
        $findings = @(Test-Rulebook -RepositoryRoot (Copy-Fixture $Name))
        (Get-FindingText $findings) | Should-BeCollection @('C5 error .github/Rulebook-Settings.json -', 'C12 warning - -')
        ($findings | Where-Object Rule -EQ 'C5').Message | Should-BeLikeString $Message
        ($findings | Where-Object Rule -EQ 'C12').Message | Should-BeLikeString 'Regeneration check skipped: fix the C5 errors first*'
    }

    It 'reports <Case> once' -ForEach @(
        @{ Case = 'a duplicate slug'; Message = "levels slug 'strict' is used twice"; Edit = { $_.levels += @{ name = 'STRICT'; basedOn = 'Recommended' } } }
        @{ Case = 'a name that is not a slug'; Message = "stages entry 'Night.ly' does not lowercase to a slug*"; Edit = { $_.stages += @{ name = 'Night.ly' } } }
        @{ Case = 'a quarantine value that is not a stage'; Message = "quarantine.stages names 'nightly'*"; Edit = { $_.quarantine.stages = @('nightly') } }
        @{ Case = 'a baseUrl with a trailing slash'; Message = 'baseUrl ends with a slash'; Edit = { $_.baseUrl = 'https://contoso.github.io/rulebook/' } }
        @{ Case = 'an unresolved basedOn'; Message = "Unresolved basedOn 'paranoid' of level 'Complete'"; Edit = { $_.levels[3].basedOn = 'Paranoid' } }
        @{ Case = 'a schema failure the explicit checks do not cover'; Message = '*rulebook-settings.schema.json*'; Edit = { $_.unknownKey = 1 } }
        @{ Case = 'a name with a trailing newline'; Message = "levels entry 'Strict*' does not lowercase to a slug*"; Edit = { $_.levels[2].name = "Strict`n" } }
    ) {
        $root = Copy-Fixture
        Edit-SettingsFile -Root $root -Script $Edit
        $c5 = @(Test-Rulebook -RepositoryRoot $root | Where-Object Rule -EQ 'C5')
        $c5.Count | Should-Be 1
        $c5[0].Message | Should-BeLikeString $Message
    }

    It 'adds no C9 warning after a chain failure (basedon-cycle)' {
        @(Test-Rulebook -RepositoryRoot (Copy-Fixture 'basedon-cycle') | Where-Object Rule -EQ 'C9').Count | Should-Be 0
    }

    It 'warns about publish.target gist and publish.gistId with the removal date and runs every other check (D62)' {
        # The real registry text with Expired pinned to false, so the case does not turn red on the clock after the date.
        Mock -ModuleName Rulebook.Validate Get-RulebookDeprecation {
            # Run in the scope of Rulebook.Common, where this mock (in Rulebook.Validate's scope) does not apply.
            $common = Get-Module -All -Name Rulebook.Common | Select-Object -First 1
            $entry = & $common { param($Name) Get-RulebookDeprecation -Id $Name -Today ([datetime]'2027-01-15') } $Id
            $entry.Expired = $false
            $entry
        }
        $root = Copy-Fixture
        Edit-SettingsFile -Root $root -Script { $_.publish = [ordered]@{ target = 'gist'; gistId = '0123456789abcdef0123456789abcdef' } }
        $findings = @(Test-Rulebook -RepositoryRoot $root)
        (Get-FindingText $findings) | Should-BeCollection @('C5 warning .github/Rulebook-Settings.json -', 'C5 warning .github/Rulebook-Settings.json -')
        @($findings.Message) | Should-BeCollection @(
            "publish.target 'gist' is deprecated; use publish.target 'pages' or 'dist-repo'. After 2027-06-30 it is an error."
            "publish.gistId is deprecated; set publish.target to 'pages' or 'dist-repo' first, then remove publish.gistId. After 2027-06-30 it is an error."
        )
    }

    It 'warns about a gistId that another target ignores' {
        Mock -ModuleName Rulebook.Validate Get-RulebookDeprecation { [pscustomobject]@{ Id = $Id; Message = "$Id warning"; Expired = $false } }
        $root = Copy-Fixture
        Edit-SettingsFile -Root $root -Script { $_.publish = [ordered]@{ target = 'pages'; gistId = 'abc' } }
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C5 warning .github/Rulebook-Settings.json -')
    }

    It 'turns the deprecation into errors after the date, without skipping C12' {
        Mock -ModuleName Rulebook.Validate Get-RulebookDeprecation {
            [pscustomobject]@{ Id = $Id; Message = "$Id expired"; Expired = $true }
        }
        $root = Copy-Fixture
        Edit-SettingsFile -Root $root -Script { $_.publish = [ordered]@{ target = 'gist'; gistId = 'abc' } }
        $findings = @(Test-Rulebook -RepositoryRoot $root)
        (Get-FindingText $findings) | Should-BeCollection @('C5 error .github/Rulebook-Settings.json -', 'C5 error .github/Rulebook-Settings.json -')
        @($findings.Message) | Should-BeCollection @('publish-target-gist expired', 'publish-gist-id expired')
    }

    It 'stops after a missing settings file' {
        $root = Copy-Fixture
        Remove-Item -LiteralPath (Join-Path $root '.github' 'Rulebook-Settings.json')
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C5 error .github/Rulebook-Settings.json -')
    }
}

Describe 'C6 files the settings name' {
    It 'reports stages/default.json once' {
        $root = Copy-Fixture
        Write-FixtureText -Path (Join-Path $root 'stages' 'default.json') -Text '{ "name": "Rulebook stage default", "rules": [] }'
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C6 error stages/default.json -', 'C12 warning - -')
    }

    It 'reports a missing level file once, not as an unresolved basedOn' {
        $root = Copy-Fixture
        Remove-Item -LiteralPath (Join-Path $root 'base' 'strict.ruleset.json')
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C6 error base/strict.ruleset.json -', 'C12 warning - -')
    }

    It 'reports a missing stage file' {
        $root = Copy-Fixture
        Remove-Item -LiteralPath (Join-Path $root 'stages' 'vnext.json')
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C6 error stages/vnext.json -', 'C12 warning - -')
    }
}

Describe 'C7 catalog coverage' {
    It 'is a warning while catalog/scan-state.json is absent (unknown-id)' {
        $findings = @(Test-Rulebook -RepositoryRoot (Copy-Fixture 'unknown-id'))
        (Get-FindingText $findings) | Should-BeCollection @('C7 warning base/complete.ruleset.json LC0999')
        $findings[0].Message | Should-Be 'LC0999 is not in catalog/diagnostics.json (a warning while catalog/scan-state.json is absent (the first scan creates it))'
    }

    It 'is an error once catalog/scan-state.json exists' {
        $root = Copy-Fixture 'unknown-id'
        Write-FixtureText -Path (Join-Path $root 'catalog' 'scan-state.json') -Text '{ "version": 1, "packages": {} }'
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C7 error base/complete.ruleset.json LC0999')
    }

    It 'covers overrides, quarantine and twins' {
        $root = Copy-Fixture
        Edit-FixtureJson -Path (Join-Path $root 'overrides.json') -Script { $_.rules += @{ id = 'TA0999'; action = 'Info'; levels = @('strict'); stages = @('*') } }
        Edit-FixtureJson -Path (Join-Path $root 'quarantine.default.json') -Script { $_.rules += @{ id = 'CM0999' } }
        $null = Update-RulebookEndpoints -RepositoryRoot $root
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C7 warning overrides.json TA0999', 'C7 warning quarantine.default.json CM0999')
    }
}

Describe 'C8 stage entry no published level enables' {
    It 'reports a stage entry that is None in every published level' {
        $root = Copy-Fixture
        Edit-SettingsFile -Root $root -Script { $_.levels = @($_.levels[0]) }
        Edit-FixtureJson -Path (Join-Path $root 'stages' 'ci.json') -Script { $_.rules += @{ id = 'AL0200'; action = 'Info' } }
        $c8 = @(Test-Rulebook -RepositoryRoot $root | Where-Object Rule -EQ 'C8')
        (Get-FindingText $c8) | Should-BeCollection @('C8 warning stages/ci.json AL0200', 'C8 warning stages/ci.json AL0432', 'C8 warning stages/vnext.json LC0029')
    }
}

Describe 'C9 dead weight' {
    It 'reports a level entry equal to what its basedOn level gives' {
        $root = Copy-Fixture
        Edit-FixtureJson -Path (Join-Path $root 'base' 'recommended.ruleset.json') -Script { $_.rules += @{ id = 'AL0001'; action = 'Error' } }
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C9 warning base/recommended.ruleset.json AL0001')
    }

    It 'reports a level file nobody references, and clears with unusedRulebookFiles' {
        $root = Copy-Fixture
        Write-FixtureText -Path (Join-Path $root 'base' 'orphan.ruleset.json') -Text '{ "name": "Rulebook Orphan", "rules": [] }'
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C9 warning base/orphan.ruleset.json -')
        Edit-SettingsFile -Root $root -Script { $_.unusedRulebookFiles = @('base/orphan.ruleset.json') }
        @(Test-Rulebook -RepositoryRoot $root).Count | Should-Be 0
    }

    It 'a bare file name in unusedRulebookFiles does not silence C9' {
        # Entries are repository-relative paths (#49); the update matches them the same way (Rulebook.Update suite).
        $root = Copy-Fixture
        Write-FixtureText -Path (Join-Path $root 'base' 'orphan.ruleset.json') -Text '{ "name": "Rulebook Orphan", "rules": [] }'
        Edit-SettingsFile -Root $root -Script { $_.unusedRulebookFiles = @('orphan.ruleset.json') }
        # The settings schema rejects the entry (C5), which holds back C9; the matcher itself is path-only too.
        $findings = @(Test-Rulebook -RepositoryRoot $root)
        @($findings | Where-Object { $_.Rule -eq 'C5' -and $_.Message -like '*unusedRulebookFiles*' }).Count | Should-Be 1
        InModuleScope Rulebook.Validate { Test-UnusedListed -Unused @('orphan.ruleset.json') -Path 'base/orphan.ruleset.json' } | Should-BeFalse
        InModuleScope Rulebook.Validate { Test-UnusedListed -Unused @('base/orphan.ruleset.json') -Path 'base/orphan.ruleset.json' } | Should-BeTrue
    }

    It 'does not report a level file a published chain reaches' {
        $root = Copy-Fixture
        Edit-SettingsFile -Root $root -Script { $_.levels = @($_.levels | Where-Object { $_.name -ne 'Essential' }) }
        $null = Update-RulebookEndpoints -RepositoryRoot $root
        @(Test-Rulebook -RepositoryRoot $root | Where-Object Rule -EQ 'C9').Count | Should-Be 0
    }
}

Describe 'C10 override selectors' {
    It 'reports an unknown level slug (bad-selector)' {
        $findings = @(Test-Rulebook -RepositoryRoot (Copy-Fixture 'bad-selector'))
        (Get-FindingText $findings) | Should-BeCollection @('C10 error overrides.json LC0001')
        $findings[0].Message | Should-BeLikeString "*unknown level 'paranoid'*"
    }

    It 'reports an override with action Default as one C10 finding' {
        $root = Copy-Fixture
        Edit-FixtureJson -Path (Join-Path $root 'overrides.json') -Script { $_.rules[0].action = 'Default' }
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C10 error overrides.json -', 'C12 warning - -')
    }

    It 'reports a schema failure' {
        $root = Copy-Fixture
        Edit-FixtureJson -Path (Join-Path $root 'overrides.json') -Script { $_.rules[0].levels = @('*', 'strict') }
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C10 error overrides.json -', 'C12 warning - -')
    }
}

Describe 'C11 sparse and complete endpoints' {
    It 'reports an endpoint entry at its catalog default (endpoint-lists-default)' {
        $findings = @(Test-Rulebook -RepositoryRoot (Copy-Fixture 'endpoint-lists-default'))
        (Get-FindingText $findings) | Should-BeCollection @('C11 error rulesets/recommended.ruleset.json AL0200', 'C12 error rulesets/recommended.ruleset.json -')
    }

    It 'leaves a missing or extra endpoint to C12 when C12 runs (one finding per cause)' {
        $root = Copy-Fixture
        Remove-Item -LiteralPath (Join-Path $root 'rulesets' 'strict.ci.ruleset.json')
        Write-FixtureText -Path (Join-Path $root 'rulesets' 'extra.ruleset.json') -Text '{ "name": "x", "rules": [] }'
        $findings = @(Test-Rulebook -RepositoryRoot $root)
        (Get-FindingText $findings) | Should-BeCollection @('C12 error rulesets/extra.ruleset.json -', 'C12 error rulesets/strict.ci.ruleset.json -')
        (@($findings | ForEach-Object Message) -join ' ') | Should-BeLikeString '*would be deleted*would be created*'
    }

    It 'reports a missing or extra endpoint when C12 is skipped' {
        $root = Copy-Fixture
        Edit-FixtureJson -Path (Join-Path $root 'base' 'twins.json') -Script { $_.count = 3 }
        Remove-Item -LiteralPath (Join-Path $root 'rulesets' 'strict.ci.ruleset.json')
        Write-FixtureText -Path (Join-Path $root 'rulesets' 'extra.ruleset.json') -Text '{ "name": "x", "rules": [] }'
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root | Where-Object Rule -EQ 'C11')) |
            Should-BeCollection @('C11 error rulesets/extra.ruleset.json -', 'C11 error rulesets/strict.ci.ruleset.json -')
    }

    It 'always reports a file in rulesets/ that is not an endpoint name, also while C12 runs' {
        $root = Copy-Fixture
        Write-FixtureText -Path (Join-Path $root 'rulesets' 'notes.txt') -Text 'notes'
        Write-FixtureText -Path (Join-Path $root 'rulesets' 'extra.json') -Text '{ "name": "x", "rules": [] }'
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C11 error rulesets/extra.json -', 'C11 error rulesets/notes.txt -')
    }

    It 'exempts README.md in rulesets/ and skeletons/ (a template copy, which ships skeletons/README.md)' {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n').Substring(0, 12))
        Copy-FixtureTree -Source (Join-Path $repoRoot 'template') -Destination $root
        Test-Path -LiteralPath (Join-Path $root 'skeletons' 'README.md') -PathType Leaf | Should-BeTrue
        Write-FixtureText -Path (Join-Path $root 'rulesets' 'README.md') -Text 'notes'
        @(Test-Rulebook -RepositoryRoot $root).Count | Should-Be 0
    }

    It 'exempts README.md by its exact name only (ordinal)' {
        # A separate copy per spelling: on a case-insensitive file system readme.md would be README.md.
        $lower = Join-Path $TestDrive ([guid]::NewGuid().ToString('n').Substring(0, 12))
        Copy-FixtureTree -Source (Join-Path $repoRoot 'template') -Destination $lower
        Remove-Item -LiteralPath (Join-Path $lower 'skeletons' 'README.md')
        Write-FixtureText -Path (Join-Path $lower 'skeletons' 'readme.md') -Text 'notes'
        Write-FixtureText -Path (Join-Path $lower 'rulesets' 'README.txt') -Text 'notes'
        (Get-FindingText (Test-Rulebook -RepositoryRoot $lower)) | Should-BeCollection @('C11 error rulesets/README.txt -', 'C11 error skeletons/readme.md -')
    }

    It 'checks skeletons/ when it exists' {
        $root = Copy-Fixture
        Write-FixtureText -Path (Join-Path $root 'skeletons' 'strict.ci.ruleset.json') -Text '{ "name": "Rulebook Strict / CI", "includedRuleSets": [ { "action": "Default", "path": "{BASEURL}/rulesets/strict.ci.ruleset.json" } ], "rules": [] }'
        $c11 = @(Test-Rulebook -RepositoryRoot $root | Where-Object Rule -EQ 'C11')
        $c11.Count | Should-Be 11
        @($c11 | Where-Object File -EQ 'skeletons/strict.default.ruleset.json').Count | Should-Be 1
    }
}

Describe 'C12 regeneration check' {
    It 'reports a stale endpoint (stale-endpoints)' {
        $findings = @(Test-Rulebook -RepositoryRoot (Copy-Fixture 'stale-endpoints'))
        (Get-FindingText $findings) | Should-BeCollection @('C12 error rulesets/recommended.ci.ruleset.json -')
        $findings[0].Message | Should-BeLikeString 'rulesets/recommended.ci.ruleset.json would be modified*'
    }

    It '<Name> reports C12 only before regeneration and nothing after' -ForEach @(@{ Name = 'custom-level' }, @{ Name = 'alias-level' }, @{ Name = 'twins-appsource' }, @{ Name = 'twins-pte' }) {
        $root = Copy-Fixture $Name
        $before = @(Test-Rulebook -RepositoryRoot $root)
        $before.Count | Should-BeGreaterThan 0
        (Get-RuleList $before) | Should-BeCollection @('C12')
        $null = Update-RulebookEndpoints -RepositoryRoot $root
        @(Test-Rulebook -RepositoryRoot $root).Count | Should-Be 0
    }

    It 'passes on endpoints with justifications, and reports C12 when the setting and the files disagree (#162)' {
        $root = Copy-Fixture
        $settings = Join-Path $root '.github' 'Rulebook-Settings.json'
        Edit-FixtureJson -Path $settings -Script { $_['endpoints'] = @{ includeJustifications = $true } }
        (Get-RuleList @(Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C12')
        $null = Update-RulebookEndpoints -RepositoryRoot $root
        @(Test-Rulebook -RepositoryRoot $root).Count | Should-Be 0
        Edit-FixtureJson -Path $settings -Script { $_['endpoints']['includeJustifications'] = $false }
        (Get-RuleList @(Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C12')
    }

    It 'uses the endpoint query, not the writer' {
        Mock Update-RulebookEndpoints -ModuleName Rulebook.Validate { throw 'the writer was called' }
        $findings = @(Test-Rulebook -RepositoryRoot (Copy-Fixture 'stale-endpoints'))
        (Get-FindingText $findings) | Should-BeCollection @('C12 error rulesets/recommended.ci.ruleset.json -')
        Should-Invoke Update-RulebookEndpoints -ModuleName Rulebook.Validate -Times 0 -Exactly
    }

    It 'reuses -Inputs without reading them again' {
        $root = Copy-Fixture 'stale-endpoints'
        $inputs = Read-RulebookInputs -RepositoryRoot $root
        Mock Read-RulebookInputs -ModuleName Rulebook.Generate { throw 'parsed twice' }
        $findings = @(Test-Rulebook -RepositoryRoot $root -Inputs $inputs)
        (Get-FindingText $findings) | Should-BeCollection @('C12 error rulesets/recommended.ci.ruleset.json -')
        Should-Invoke Read-RulebookInputs -ModuleName Rulebook.Generate -Times 0 -Exactly
    }

    It 'is skipped with one warning when the catalog is missing' {
        $root = Copy-Fixture
        Remove-Item -LiteralPath (Join-Path $root 'catalog' 'diagnostics.json')
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C12 warning - -', 'C14 error catalog/diagnostics.json -')
    }
}

Describe 'C13 quarantine housekeeping' {
    It 'reports a quarantined id a level file mentions' {
        $root = Copy-Fixture
        Edit-FixtureJson -Path (Join-Path $root 'quarantine.ci.json') -Script { $_.rules += @{ id = 'AL0200' } }
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C13 warning quarantine.ci.json AL0200')
    }
}

Describe 'C14 catalog and twins' {
    It 'reports <Case>' -ForEach @(
        @{ Case = 'a twins count that differs from the pairs'; File = 'base/twins.json'; Edit = { param($root) Edit-FixtureJson -Path (Join-Path $root 'base' 'twins.json') -Script { $_.count = 3 } } }
        @{ Case = 'a catalog entry without enabledByDefault'; File = 'catalog/diagnostics.json'; Edit = { param($root) Edit-FixtureJson -Path (Join-Path $root 'catalog' 'diagnostics.json') -Script { $_.diagnostics[0].Remove('enabledByDefault') } } }
        @{ Case = 'a missing twins file with twins appsource'; File = 'base/twins.json'; Edit = { param($root) Remove-Item -LiteralPath (Join-Path $root 'base' 'twins.json'); Edit-SettingsFile -Root $root -Script { $_.twins = 'appsource' } } }
    ) {
        $root = Copy-Fixture
        & $Edit $root
        $findings = @(Test-Rulebook -RepositoryRoot $root)
        (Get-FindingText ($findings | Where-Object Rule -EQ 'C14')) | Should-BeCollection @("C14 error $File -")
        ($findings | Where-Object Rule -EQ 'C12').Message | Should-BeLikeString $skipMessage
    }

    It 'accepts a twins file with exactly one pair' {
        $root = Copy-Fixture
        Edit-FixtureJson -Path (Join-Path $root 'base' 'twins.json') -Script { $_.pairs = @($_.pairs[0]); $_.count = 1 }
        $null = Update-RulebookEndpoints -RepositoryRoot $root
        @(Test-Rulebook -RepositoryRoot $root).Count | Should-Be 0
    }

    It 'reports a scan state that <Case>, not blocking' -ForEach @(
        @{ Case = 'is not JSON'; Text = '{ "version": 1,'; Message = 'catalog/scan-state.json is not valid JSON' }
        @{ Case = 'fails its schema'; Text = '{ "version": 1, "packages": { "alcops.analyzers": { "stable": { "version": "1.3.1" }, "prerelease": null } } }'; Message = '*rulebook-scan-state.schema.json*' }
    ) {
        $root = Copy-Fixture
        Write-FixtureText -Path (Join-Path $root 'catalog' 'scan-state.json') -Text $Text
        $findings = @(Test-Rulebook -RepositoryRoot $root)
        (Get-FindingText $findings) | Should-BeCollection @('C14 error catalog/scan-state.json -')
        $findings[0].Message | Should-BeLikeString $Message
    }

    It 'accepts a scan state the first scan writes' {
        $root = Copy-Fixture
        Copy-Item -LiteralPath (Join-Path $repoRoot 'tests' 'fixtures' 'schemas' 'valid' 'rulebook-scan-state' 'two-packages.json') -Destination (Join-Path $root 'catalog' 'scan-state.json')
        @(Test-Rulebook -RepositoryRoot $root).Count | Should-Be 0
    }

    It 'accepts a missing twins file with twins both' {
        $root = Copy-Fixture
        Remove-Item -LiteralPath (Join-Path $root 'base' 'twins.json')
        @(Test-Rulebook -RepositoryRoot $root).Count | Should-Be 0
    }
}

Describe 'C15 stage entry dead while quarantined' {
    It 'reports the stage entry and no C12 (quarantined-stage-entry)' {
        $findings = @(Test-Rulebook -RepositoryRoot (Copy-Fixture 'quarantined-stage-entry'))
        (Get-FindingText $findings) | Should-BeCollection @('C15 warning stages/ci.json LC0099')
        $findings[0].Message | Should-BeLikeString '*D41*'
    }

    It 'does not report it once a level file mentions the id' {
        $root = Copy-Fixture 'quarantined-stage-entry'
        Edit-FixtureJson -Path (Join-Path $root 'base' 'complete.ruleset.json') -Script { $_.rules += @{ id = 'LC0099'; action = 'Error' } }
        $null = Update-RulebookEndpoints -RepositoryRoot $root
        (Get-RuleList (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C13')
    }
}

Describe 'C16 quarantine file that names no stage' {
    It 'reports the file once as a warning (unknown-quarantine-stage)' {
        $findings = @(Test-Rulebook -RepositoryRoot (Copy-Fixture 'unknown-quarantine-stage'))
        (Get-FindingText $findings) | Should-BeCollection @('C16 warning quarantine.staging.json -')
        $findings[0].Message | Should-Be 'quarantine.staging.json names no stage of the settings, so its ids are not quarantined anywhere; rename it to a stage slug, remove it, or add the stage'
    }

    It 'still feeds C7 and C13 with the ids of the file' {
        $root = Copy-Fixture 'unknown-quarantine-stage'
        Edit-FixtureJson -Path (Join-Path $root 'quarantine.staging.json') -Script { $_.rules += @{ id = 'AL0200' }; $_.rules += @{ id = 'CM0999' } }
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @('C7 warning quarantine.staging.json CM0999', 'C13 warning quarantine.staging.json AL0200', 'C16 warning quarantine.staging.json -')
    }

    It 'reports quarantine.ci.json next to the other effects once the settings drop stage CI' {
        $root = Copy-Fixture
        Edit-SettingsFile -Root $root -Script { $_.stages = @($_.stages | Where-Object { $_.name -ne 'CI' }) }
        (Get-FindingText (Test-Rulebook -RepositoryRoot $root)) | Should-BeCollection @(
            'C9 warning stages/ci.json -'
            'C10 error overrides.json LC0029'
            'C12 error rulesets/complete.ci.ruleset.json -'
            'C12 error rulesets/essential.ci.ruleset.json -'
            'C12 error rulesets/recommended.ci.ruleset.json -'
            'C12 error rulesets/strict.ci.ruleset.json -'
            'C16 warning quarantine.ci.json -'
        )
    }

    It 'is not reported while the settings have C5 errors' {
        $root = Copy-Fixture 'unknown-quarantine-stage'
        Edit-SettingsFile -Root $root -Script { $_.baseUrl = 'https://contoso.github.io/rulebook/' }
        @(Test-Rulebook -RepositoryRoot $root | Where-Object Rule -EQ 'C16').Count | Should-Be 0
    }

    It 'reports nothing on valid-minimal and on the template' {
        @(Test-Rulebook -RepositoryRoot (Copy-Fixture) | Where-Object Rule -EQ 'C16').Count | Should-Be 0
        $root = Join-Path $TestDrive 'c16-template'
        Copy-FixtureTree -Source (Join-Path $repoRoot 'template') -Destination $root
        @(Test-Rulebook -RepositoryRoot $root | Where-Object Rule -EQ 'C16').Count | Should-Be 0
    }
}

Describe 'Files that are not JSON' {
    It 'reports <File> that is not JSON as <Expected>' -ForEach @(
        @{ File = '.github/Rulebook-Settings.json'; Expected = 'C5 error .github/Rulebook-Settings.json -'; Only = $true }
        @{ File = 'catalog/diagnostics.json'; Expected = 'C14 error catalog/diagnostics.json -'; Only = $false }
        @{ File = 'base/twins.json'; Expected = 'C14 error base/twins.json -'; Only = $false }
        @{ File = 'quarantine.ci.json'; Expected = 'C1 error quarantine.ci.json -'; Only = $false }
        @{ File = 'overrides.json'; Expected = 'C10 error overrides.json -'; Only = $false }
    ) {
        $root = Copy-Fixture
        Write-FixtureText -Path (Join-Path $root $File) -Text '{ "broken": '
        $texts = Get-FindingText (Test-Rulebook -RepositoryRoot $root)
        if ($Only) {
            # A settings file that is not JSON stops everything: it is the only finding.
            $texts | Should-BeCollection @($Expected)
        } else {
            $texts | Should-ContainCollection @($Expected)
            # The generator cannot run on it, so C12 is skipped with its warning.
            $texts | Should-ContainCollection @('C12 warning - -')
        }
    }
}

Describe 'C3 skeleton shape' {
    It 'reports a skeleton with a generalAction and an include that is not Default' {
        $root = Copy-Fixture
        Write-FixtureText -Path (Join-Path $root 'skeletons' 'strict.default.ruleset.json') -Text '{ "name": "Rulebook Strict", "generalAction": "Warning", "includedRuleSets": [ { "action": "Error", "path": "https://contoso.example/rulesets/strict.ruleset.json" } ], "rules": [] }'
        $messages = @(Test-Rulebook -RepositoryRoot $root | Where-Object { $_.Rule -eq 'C3' -and $_.File -eq 'skeletons/strict.default.ruleset.json' } | ForEach-Object Message)
        $messages | Should-ContainCollection @('a skeleton has no generalAction', 'the include of a skeleton has action Default')
    }
}
