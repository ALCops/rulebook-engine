# Publish suite for WP05 (#7): modules/Rulebook.Publish on a copy of the engine's template/ and the repository
# fixtures (tests/Helpers/RepoFixture.ps1). The HTTP side of the reachability check is mocked; the live run is in
# docs/reference/publish-targets.md.

BeforeAll {
    # The docs, schema and script URLs follow the engine ref: clear what a runner step would set, restore it in AfterAll.
    . (Join-Path $PSScriptRoot 'Helpers' 'EngineRef.ps1')
    $script:savedEngineRef = Clear-EngineRefEnvironment
    $script:repoRoot = Split-Path -Parent $PSScriptRoot
    $script:templateDir = Join-Path $repoRoot 'template'
    . (Join-Path $PSScriptRoot 'Helpers' 'RepoFixture.ps1')
    Import-Module (Join-Path $repoRoot 'modules' 'Rulebook.Generate.psd1') -Force
    Import-Module (Join-Path $repoRoot 'modules' 'Rulebook.Publish.psd1') -Force
    Import-Module (Join-Path $repoRoot 'modules' 'Rulebook.Site.psd1') -Force
    $script:baseUrl = 'https://contoso.github.io/rulebook'
    $script:utf8 = [System.Text.UTF8Encoding]::new($false)

    function Get-TestFolder {
        return Join-Path $TestDrive ([guid]::NewGuid().ToString('n').Substring(0, 12))
    }

    # Staging costs seconds per run on the 634 ids of template/, so only the first Describe stages template/ itself;
    # the tests that change a copy, or stage once more, use a small one (#234). AA0072 is the id of the override.
    $script:smallTemplate = New-SmallTemplate -Destination (Join-Path $TestDrive 'small-template') -Id 'AA0072'

    function Copy-Template {
        # A copy of the small template, or of template/ with -Full.
        param([switch]$Full)
        $destination = Get-TestFolder
        Copy-FixtureTree -Source $(if ($Full) { $script:templateDir } else { $script:smallTemplate }) -Destination $destination
        return (Resolve-Path -LiteralPath $destination).ProviderPath
    }

    function Get-RelativeFileList {
        param([string]$Root)
        $files = @(Get-ChildItem -LiteralPath $Root -Recurse -File | ForEach-Object { [System.IO.Path]::GetRelativePath($Root, $_.FullName).Replace('\', '/') })
        [System.Array]::Sort($files, [System.StringComparer]::Ordinal)
        return $files
    }

    function New-TestManifest {
        # Staged files and manifest entries for the reachability check; Bodies maps a relative path to its text.
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Test helper; writes only to TestDrive')]
        param([System.Collections.IDictionary]$Bodies)
        $folder = Get-TestFolder
        foreach ($path in $Bodies.Keys) {
            $file = Join-Path $folder $path
            [void](New-Item -ItemType Directory -Path (Split-Path -Parent $file) -Force)
            [System.IO.File]::WriteAllText($file, $Bodies[$path], $script:utf8)
            $kind = if ($path -like 'skeletons/*') { 'skeleton' } elseif ($path -eq 'index.html') { 'index' } elseif ($path -eq 'rulebook.json') { 'manifest' } elseif ($path -like 'catalog/*') { 'catalog' } elseif ($path -like '*/index.html') { 'page' } else { 'endpoint' }
            $url = if ($kind -eq 'page') { "$script:baseUrl/$($path.Substring(0, $path.Length - 'index.html'.Length))" } else { "$script:baseUrl/$path" }
            [pscustomobject]@{ Path = $path; Url = $url; Kind = $kind; StagedFile = $file }
        }
    }
}

AfterAll {
    Restore-EngineRefEnvironment -Saved $script:savedEngineRef
    Remove-Module Rulebook.Publish, Rulebook.Site, Rulebook.Levels, Rulebook.Catalog, Rulebook.Generate, Rulebook.GitHub, Rulebook.Common -ErrorAction SilentlyContinue
}

Describe 'New-RulebookPublishStage on template/' {
    BeforeAll {
        $script:stageRoot = Copy-Template -Full
        $script:output = Get-TestFolder
        $script:manifest = @(New-RulebookPublishStage -RepositoryRoot $stageRoot -BaseUrl $baseUrl -OutputPath $output)
    }

    It 'stages exactly the 12 endpoints, the 12 skeletons, rulebook.json, catalog/diagnostics.json and index.html' {
        $files = Get-RelativeFileList -Root $output
        $files.Count | Should-Be 27
        @($files | Where-Object { $_ -like 'rulesets/*' }).Count | Should-Be 12
        @($files | Where-Object { $_ -like 'skeletons/*' }).Count | Should-Be 12
        foreach ($file in 'index.html', 'rulebook.json', 'catalog/diagnostics.json', 'rulesets/strict.ruleset.json', 'rulesets/strict.ci.ruleset.json', 'skeletons/strict.default.ruleset.json') { $files -ccontains $file | Should-BeTrue }
        @($files | Where-Object { ($_ -match '^(base|catalog|site|stages)/' -and $_ -cne 'catalog/diagnostics.json') -or $_ -like '.github/*' }).Count | Should-Be 0
        # The template ships skeletons/README.md; staging copies by expected name, so it is not published.
        Test-Path -LiteralPath (Join-Path $stageRoot 'skeletons' 'README.md') -PathType Leaf | Should-BeTrue
        $files -ccontains 'skeletons/README.md' | Should-BeFalse
    }

    It 'returns a manifest in settings order with URLs under the base URL' {
        $manifest.Count | Should-Be 27
        @($manifest | Where-Object Kind -EQ 'endpoint').Count | Should-Be 12
        @($manifest | Where-Object Kind -EQ 'skeleton').Count | Should-Be 12
        $manifest[0].Path | Should-Be 'rulesets/essential.ruleset.json'
        $manifest[1].Path | Should-Be 'rulesets/essential.ci.ruleset.json'
        $manifest[0].Url | Should-Be "$baseUrl/rulesets/essential.ruleset.json"
        $manifest[12].Path | Should-Be 'skeletons/essential.default.ruleset.json'
        $manifest[-3].Kind | Should-Be 'manifest'
        $manifest[-3].Path | Should-Be 'rulebook.json'
        $manifest[-3].Url | Should-Be "$baseUrl/rulebook.json"
        $manifest[-2].Kind | Should-Be 'catalog'
        $manifest[-2].Path | Should-Be 'catalog/diagnostics.json'
        $manifest[-2].Url | Should-Be "$baseUrl/catalog/diagnostics.json"
        $manifest[-1].Kind | Should-Be 'index'
        $manifest[-1].Url | Should-Be "$baseUrl/"
        foreach ($entry in $manifest) { Test-Path -LiteralPath $entry.StagedFile -PathType Leaf | Should-BeTrue }
    }

    It 'copies the endpoints byte for byte' {
        foreach ($entry in $manifest | Where-Object Kind -EQ 'endpoint') {
            $source = [System.IO.File]::ReadAllBytes((Join-Path $stageRoot $entry.Path))
            [System.Linq.Enumerable]::SequenceEqual([byte[]][System.IO.File]::ReadAllBytes($entry.StagedFile), [byte[]]$source) | Should-BeTrue
        }
    }

    It 'copies catalog/diagnostics.json byte for byte' {
        $source = [System.IO.File]::ReadAllBytes((Join-Path $stageRoot 'catalog' 'diagnostics.json'))
        [System.Linq.Enumerable]::SequenceEqual([byte[]][System.IO.File]::ReadAllBytes((Join-Path $output 'catalog' 'diagnostics.json')), [byte[]]$source) | Should-BeTrue
    }

    It 'writes the full site data document, whose head is the minimal form of ConvertTo-RulebookManifestJson' {
        $text = [System.IO.File]::ReadAllText((Join-Path $output 'rulebook.json'), $utf8)
        $json = $text | ConvertFrom-Json -AsHashtable
        @($json.Keys) | Should-BeCollection @('generatedAt', 'baseUrl', 'issueTemplate', 'docsUrl', 'initScriptUrl', 'engineRef', 'alProjectDocsUrl', 'docs', 'levels', 'stages', 'rules', 'overrides', 'quarantine')
        $json['issueTemplate'] | Should-Be 'rulebook-change.yml'
        $json['docsUrl'] | Should-Be 'https://github.com/ALCops/rulebook/blob/preview/docs/dashboard.md'
        $json['docs']['dashboard'] | Should-Be $json['docsUrl']
        @($json['rules']).Count | Should-Be 634
        @($json['rules'][0]['cells'].Keys).Count | Should-Be 12
        # The levels and stages carry the keys of the minimal form first, with the same values.
        $minimal = ConvertTo-RulebookManifestJson -Inputs (Read-RulebookInputs -RepositoryRoot $stageRoot) -BaseUrl $baseUrl | ConvertFrom-Json -AsHashtable
        foreach ($key in 'levels', 'stages') {
            for ($i = 0; $i -lt @($minimal[$key]).Count; $i++) {
                $short = $minimal[$key][$i]
                @($json[$key][$i].Keys)[0..($short.Count - 1)] | Should-BeCollection @($short.Keys)
                foreach ($name in $short.Keys) { $json[$key][$i][$name] | Should-Be $short[$name] }
            }
        }
        # No override or quarantine justification without site.includeJustifications (D36).
        foreach ($override in $json['overrides']) { $override.Contains('justification') | Should-BeFalse }
    }

    It 'writes the override justifications with site.includeJustifications true' {
        $root = Copy-Template
        Edit-FixtureJson -Path (Join-Path $root '.github' 'Rulebook-Settings.json') -Script { $_['site']['includeJustifications'] = $true }
        Copy-Item -LiteralPath (Join-Path $repoRoot 'tests' 'fixtures' 'repos' 'valid-minimal' 'overrides.json') -Destination (Join-Path $root 'overrides.json') -Force
        $null = Update-RulebookEndpoints -RepositoryRoot $root
        $folder = Get-TestFolder
        $null = New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath $folder -GeneratedAt ([datetime]'2026-10-17T00:00:00Z')
        $text = [System.IO.File]::ReadAllText((Join-Path $folder 'rulebook.json'), $utf8)
        $text | Should-MatchString ([regex]::Escape('{ "id": "AA0072", "action": "Info", "levels": ["*"], "stages": ["*"], "justification": "House style" }'))
        $text | Should-MatchString '\A\{
  "generatedAt": "2026-10-17T00:00:00Z",
'
    }

    It 'refuses a site model built for another base URL' {
        $model = Read-RulebookSiteModel -RepositoryRoot $smallTemplate -BaseUrl 'https://other.example.com/rulebook'
        { New-RulebookPublishStage -RepositoryRoot $smallTemplate -BaseUrl $baseUrl -OutputPath (Get-TestFolder) -SiteModel $model } | Should-Throw -ExceptionMessage "The site model was built for baseUrl 'https://other.example.com/rulebook', not '$baseUrl'*"
    }

    It 'refuses a repository without catalog/diagnostics.json' {
        $root = Copy-Template
        $inputs = Read-RulebookInputs -RepositoryRoot $root
        Remove-Item -LiteralPath (Join-Path $root 'catalog' 'diagnostics.json')
        { New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath (Get-TestFolder) -Inputs $inputs } | Should-Throw -ExceptionMessage 'catalog/diagnostics.json is missing*'
    }

    It 'renders the base URL into the staged skeletons and leaves the repository copy alone' {
        $staged = [System.IO.File]::ReadAllText((Join-Path $output 'skeletons' 'strict.ci.ruleset.json'), $utf8)
        $staged | Should-MatchString ([regex]::Escape('"path": "https://contoso.github.io/rulebook/rulesets/strict.ci.ruleset.json"'))
        $staged.Contains('{BASEURL}') | Should-BeFalse
        $repo = [System.IO.File]::ReadAllText((Join-Path $stageRoot 'skeletons' 'strict.ci.ruleset.json'), $utf8)
        $repo.Contains('{BASEURL}/rulesets/strict.ci.ruleset.json') | Should-BeTrue
        $staged | Should-Be $repo.Replace('{BASEURL}', $baseUrl)
        $default = [System.IO.File]::ReadAllText((Join-Path $output 'skeletons' 'strict.default.ruleset.json'), $utf8)
        $default.Contains("$baseUrl/rulesets/strict.ruleset.json") | Should-BeTrue
    }

    It 'writes rulebook.json with the levels and stages in settings order and no repository without -Repository' {
        $json = [System.IO.File]::ReadAllText((Join-Path $output 'rulebook.json'), $utf8) | ConvertFrom-Json -AsHashtable
        $json['baseUrl'] | Should-Be $baseUrl
        # ConvertFrom-Json turns the date into a DateTime, so the text is checked.
        [System.IO.File]::ReadAllText((Join-Path $output 'rulebook.json'), $utf8) | Should-MatchString '(?m)^  "generatedAt": "\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z",$'
        $json.Contains('repository') | Should-BeFalse
        @($json['levels'] | ForEach-Object { $_['slug'] }) | Should-BeCollection @('essential', 'recommended', 'strict', 'complete')
        @($json['levels'] | ForEach-Object { $_['name'] }) | Should-BeCollection @('Essential', 'Recommended', 'Strict', 'Complete')
        $json['levels'][0].Contains('basedOn') | Should-BeFalse
        @($json['levels'] | Select-Object -Skip 1 | ForEach-Object { $_['basedOn'] }) | Should-BeCollection @('essential', 'recommended', 'strict')
        @($json['stages'] | ForEach-Object { $_['slug'] }) | Should-BeCollection @('default', 'ci', 'vnext')
        @($json['stages'] | ForEach-Object { $_['name'] }) | Should-BeCollection @('default', 'CI', 'vNext')
        $json['stages'][1]['description'] | Should-BeLikeString 'Pull request and release builds*'
    }

    It 'writes the repository into rulebook.json with -Repository' {
        $folder = Get-TestFolder
        $null = New-RulebookPublishStage -RepositoryRoot $smallTemplate -BaseUrl $baseUrl -OutputPath $folder -Repository 'Contoso/Rulebook'
        ([System.IO.File]::ReadAllText((Join-Path $folder 'rulebook.json'), $utf8) | ConvertFrom-Json -AsHashtable)['repository'] | Should-Be 'Contoso/Rulebook'
    }

    It 'writes LF and no BOM' {
        foreach ($entry in $manifest) {
            $bytes = [System.IO.File]::ReadAllBytes($entry.StagedFile)
            ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should-BeFalse
            $utf8.GetString($bytes).Contains("`r") | Should-BeFalse
        }
    }

    It 'clears the output folder of an earlier run' {
        $folder = Get-TestFolder
        [void](New-Item -ItemType Directory -Path (Join-Path $folder 'rulesets') -Force)
        Set-Content -LiteralPath (Join-Path $folder 'rulesets' 'removed.vnext.ruleset.json') -Value '{}'
        $null = New-RulebookPublishStage -RepositoryRoot $smallTemplate -BaseUrl $baseUrl -OutputPath $folder
        Test-Path -LiteralPath (Join-Path $folder 'rulesets' 'removed.vnext.ruleset.json') | Should-BeFalse
        (Get-RelativeFileList -Root $folder).Count | Should-Be 27
    }
}

Describe 'New-RulebookPublishStage guards' {
    It 'does not stage a stray file in rulesets/' {
        $root = Copy-Template
        Write-FixtureText -Path (Join-Path $root 'rulesets' 'old.ruleset.json') -Text '{ "name": "old", "rules": [] }'
        $output = Get-TestFolder
        $manifest = @(New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath $output)
        Test-Path -LiteralPath (Join-Path $output 'rulesets' 'old.ruleset.json') | Should-BeFalse
        @($manifest | Where-Object Path -Like '*old*').Count | Should-Be 0
    }

    It 'stages only the remaining stage after a stage is removed from the settings' {
        $root = Copy-Template
        Edit-FixtureJson -Path (Join-Path $root '.github' 'Rulebook-Settings.json') -Script { $_.stages = @($_.stages | Where-Object { $_.name -ne 'vNext' }) }
        Remove-Item -LiteralPath (Join-Path $root 'stages' 'vnext.json'), (Join-Path $root 'quarantine.vnext.json')
        $null = Update-RulebookEndpoints -RepositoryRoot $root
        $output = Get-TestFolder
        $manifest = @(New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath $output)
        @($manifest | Where-Object Path -Like '*vnext*').Count | Should-Be 0
        @($manifest | Where-Object Kind -EQ 'endpoint').Count | Should-Be 8
    }

    It 'stages endpoints with justifications, and the site data stays the same and keeps its own switch (#162)' {
        $root = Copy-Template
        Copy-Item -LiteralPath (Join-Path $repoRoot 'tests' 'fixtures' 'repos' 'valid-minimal' 'overrides.json') -Destination (Join-Path $root 'overrides.json') -Force
        $null = Update-RulebookEndpoints -RepositoryRoot $root
        $plain = Get-TestFolder
        $null = New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath $plain -GeneratedAt ([datetime]'2026-10-17T00:00:00Z')

        Edit-FixtureJson -Path (Join-Path $root '.github' 'Rulebook-Settings.json') -Script { $_['endpoints']['includeJustifications'] = $true }
        { New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath (Get-TestFolder) } | Should-Throw -ExceptionMessage '*rulesets/strict.ci.ruleset.json is stale*'
        $null = Update-RulebookEndpoints -RepositoryRoot $root
        $output = Get-TestFolder
        $null = New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath $output -GeneratedAt ([datetime]'2026-10-17T00:00:00Z')
        [System.IO.File]::ReadAllText((Join-Path $output 'rulesets' 'strict.ci.ruleset.json'), $utf8) | Should-MatchString ([regex]::Escape('{ "id": "AA0072", "action": "Info", "justification": "House style" }'))
        [System.IO.File]::ReadAllText((Join-Path $output 'rulebook.json'), $utf8) | Should-Be ([System.IO.File]::ReadAllText((Join-Path $plain 'rulebook.json'), $utf8))

        # A change of only a justification makes the committed endpoints stale: it is a change to publish.
        Edit-FixtureJson -Path (Join-Path $root 'overrides.json') -Script { $_['rules'][0]['justification'] = 'New text' }
        { New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath (Get-TestFolder) } | Should-Throw -ExceptionMessage '*rulesets/strict.ci.ruleset.json is stale*'
    }

    It 'refuses a stale endpoint and names it (D42)' {
        $root = Copy-Template
        $file = Join-Path $root 'rulesets' 'strict.ci.ruleset.json'
        Write-FixtureText -Path $file -Text ((Get-Content -LiteralPath $file -Raw).Replace('"Info"', '"Warning"'))
        $output = Get-TestFolder
        { New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath $output } | Should-Throw -ExceptionMessage '*rulesets/strict.ci.ruleset.json is stale*Publish never commits*'
        Test-Path -LiteralPath $output | Should-BeFalse
    }

    It 'names the same stale and missing endpoints as Update-RulebookEndpoints -WhatIf (C12) on <Name>' -ForEach @(
        @{ Name = 'stale-endpoints'; Mutate = $false }
        @{ Name = 'a template copy with one edited and one deleted endpoint'; Mutate = $true }
    ) {
        if ($Mutate) {
            $root = Copy-Template
            $file = Join-Path $root 'rulesets' 'recommended.vnext.ruleset.json'
            Write-FixtureText -Path $file -Text ((Get-Content -LiteralPath $file -Raw).Replace('"name": "Rulebook ', '"name": "Edited '))
            Remove-Item -LiteralPath (Join-Path $root 'rulesets' 'essential.ruleset.json')
        } else {
            $root = New-FixtureRepo -Name 'stale-endpoints' -Destination (Get-TestFolder)
        }
        # Deletions are strays, which Publish never stages; created and modified are what both must refuse.
        $c12 = @(Update-RulebookEndpoints -RepositoryRoot $root -WhatIf | Where-Object Change -CIn 'created', 'modified' | ForEach-Object File)
        $c12.Count | Should-BeGreaterThan 0
        $message = $null
        try { $null = New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath (Get-TestFolder) } catch { $message = $_.Exception.Message }
        $refused = @([regex]::Matches([string]$message, '(rulesets/[a-z0-9.-]+\.ruleset\.json) is (stale|missing)') | ForEach-Object { $_.Groups[1].Value })
        [System.Array]::Sort($c12, [System.StringComparer]::Ordinal)
        [System.Array]::Sort($refused, [System.StringComparer]::Ordinal)
        $refused | Should-BeCollection $c12
    }

    It 'refuses a missing endpoint' {
        $root = Copy-Template
        Remove-Item -LiteralPath (Join-Path $root 'rulesets' 'complete.vnext.ruleset.json')
        { New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath (Get-TestFolder) } | Should-Throw -ExceptionMessage '*rulesets/complete.vnext.ruleset.json is missing*'
    }

    It 'refuses a skeleton without {BASEURL}' {
        $root = Copy-Template
        $file = Join-Path $root 'skeletons' 'strict.ci.ruleset.json'
        Write-FixtureText -Path $file -Text ((Get-Content -LiteralPath $file -Raw).Replace('{BASEURL}', 'https://hardcoded.example.com'))
        { New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath (Get-TestFolder) } | Should-Throw -ExceptionMessage '*skeletons/strict.ci.ruleset.json does not contain {BASEURL}*'
    }

    It 'refuses a skeleton that is not valid JSON after rendering' {
        $root = Copy-Template
        Write-FixtureText -Path (Join-Path $root 'skeletons' 'strict.ci.ruleset.json') -Text '{ "includedRuleSets": [ { "path": "{BASEURL}/rulesets/strict.ci.ruleset.json" } ]'
        { New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath (Get-TestFolder) } | Should-Throw -ExceptionMessage '*skeletons/strict.ci.ruleset.json is not valid JSON after rendering*'
    }

    It 'refuses an output folder that is the repository or contains it' {
        $root = Copy-Template
        { New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath $root } | Should-Throw -ExceptionMessage '*is the repository, a folder that contains it, or a drive root*'
        { New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath (Split-Path -Parent $root) } | Should-Throw -ExceptionMessage '*folder that contains it*'
        { New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath ([System.IO.Path]::GetPathRoot($root)) } | Should-Throw -ExceptionMessage '*drive root*'
        Test-Path -LiteralPath (Join-Path $root '.github' 'Rulebook-Settings.json') | Should-BeTrue
        # A sibling whose name starts with the repository's name is not a parent.
        $output = "$root-stage"
        @(New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath $output).Count | Should-Be 27
    }

    It 'resolves a relative output path against the current location' {
        $root = Copy-Template
        Push-Location -LiteralPath $root
        try {
            { New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath '.' } | Should-Throw -ExceptionMessage '*is the repository*'
            { New-RulebookPublishStage -RepositoryRoot '.' -BaseUrl $baseUrl -OutputPath '..' } | Should-Throw -ExceptionMessage '*folder that contains it*'
            $manifest = @(New-RulebookPublishStage -RepositoryRoot '.' -BaseUrl $baseUrl -OutputPath '../relative-stage')
        } finally {
            Pop-Location
        }
        $manifest.Count | Should-Be 27
        $expected = Join-Path (Split-Path -Parent $root) 'relative-stage'
        Test-Path -LiteralPath (Join-Path $expected 'index.html') | Should-BeTrue
        $manifest[0].StagedFile | Should-BeLikeString "$expected*"
        Test-Path -LiteralPath (Join-Path $root '.github' 'Rulebook-Settings.json') | Should-BeTrue
    }

    It 'reuses -Inputs' {
        $root = Copy-Template
        $inputs = Read-RulebookInputs -RepositoryRoot $root
        Mock Read-RulebookInputs -ModuleName Rulebook.Publish { throw 'read again' }
        @(New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath (Get-TestFolder) -Inputs $inputs).Count | Should-Be 27
    }

    It 'refuses a missing skeleton' {
        $root = Copy-Template
        Remove-Item -LiteralPath (Join-Path $root 'skeletons' 'essential.vnext.ruleset.json')
        { New-RulebookPublishStage -RepositoryRoot $root -BaseUrl $baseUrl -OutputPath (Get-TestFolder) } | Should-Throw -ExceptionMessage '*skeletons/essential.vnext.ruleset.json is missing*'
    }

    It 'refuses a base URL with a trailing slash' {
        { New-RulebookPublishStage -RepositoryRoot (Copy-Template) -BaseUrl "$baseUrl/" -OutputPath (Get-TestFolder) } | Should-Throw -ExceptionMessage '*trailing slash*'
    }
}

Describe 'Resolve-RulebookBaseUrl' {
    It 'returns the setting' {
        Resolve-RulebookBaseUrl -Settings @{ baseUrl = $baseUrl } -Repository 'Contoso/Rulebook' | Should-Be $baseUrl
    }

    It 'accepts a port and an uppercase host' {
        Resolve-RulebookBaseUrl -Settings @{ baseUrl = 'https://Rules.Contoso.com:8443/rulebook' } | Should-Be 'https://Rules.Contoso.com:8443/rulebook'
    }

    It 'accepts dots inside a segment' {
        Resolve-RulebookBaseUrl -Settings @{ baseUrl = 'https://rules.contoso.com/v1.2/..rulebook' } | Should-Be 'https://rules.contoso.com/v1.2/..rulebook'
    }

    It 'lets the override win' {
        Resolve-RulebookBaseUrl -Settings @{ baseUrl = $baseUrl } -Override 'https://rules.contoso.com' | Should-Be 'https://rules.contoso.com'
    }

    It 'proposes <Proposal> for <Repository> when baseUrl is empty' -ForEach @(
        @{ Repository = 'Contoso/Rulebook'; Proposal = 'https://contoso.github.io/rulebook' }
        @{ Repository = 'Contoso/Contoso.github.io'; Proposal = 'https://contoso.github.io' }
        @{ Repository = 'Arthurvdv/rulebook-e2e-publish'; Proposal = 'https://arthurvdv.github.io/rulebook-e2e-publish' }
        @{ Repository = ''; Proposal = 'https://<owner>.github.io/<repository>' }
    ) {
        $message = $null
        try { Resolve-RulebookBaseUrl -Settings @{ baseUrl = '' } -Repository $Repository } catch { $message = $_.Exception.Message }
        $message | Should-BeLikeString "baseUrl is empty*`"baseUrl`": `"$Proposal`"*.github/Rulebook-Settings.json*"
    }

    It 'rejects <Value>' -ForEach @(
        @{ Value = 'https://contoso.github.io/rulebook/'; Message = '*ends with a slash*' }
        @{ Value = 'http://contoso.github.io/rulebook'; Message = '*must be an https URL*' }
        @{ Value = 'https://contoso.github.io/rule book'; Message = '*must be an https URL*' }
        @{ Value = 'https://contoso.github.io/rulebook?v=1'; Message = '*must be an https URL*query*' }
        @{ Value = 'https://contoso.github.io/rulebook#top'; Message = '*must be an https URL*fragment*' }
        @{ Value = 'https://contoso.github.io/./rulebook'; Message = '*must be an https URL*segments*' }
        @{ Value = 'https://contoso.github.io/rulebook/..'; Message = '*must be an https URL*segments*' }
        @{ Value = 'https://contoso.github.io/rule"book'; Message = '*must be an https URL*quotes*' }
        @{ Value = 'https://contoso.github.io/rule\book'; Message = '*must be an https URL*backslashes*' }
        # {BEL} stands for the control character U+0007 in the test name, which the NUnit XML report cannot hold.
        @{ Value = 'https://contoso.github.io/rule{BEL}book'; Message = '*must be an https URL*' }
        @{ Value = 'https://..'; Message = '*must be an https URL with a host name*' }
        @{ Value = 'https://user:secret@contoso.github.io/rulebook'; Message = '*must be an https URL with a host name*' }
        @{ Value = 'https://contoso.github.io:abc/rulebook'; Message = '*must be an https URL with a host name*' }
        @{ Value = 'https://-contoso.github.io'; Message = '*must be an https URL with a host name*' }
    ) {
        $Value = $Value.Replace('{BEL}', [string][char]0x7)
        { Resolve-RulebookBaseUrl -Settings @{ baseUrl = $Value } -Repository 'Contoso/Rulebook' } | Should-Throw -ExceptionMessage $Message
        { Resolve-RulebookBaseUrl -Settings @{ baseUrl = $baseUrl } -Override $Value } | Should-Throw -ExceptionMessage $Message
        { Resolve-RulebookBaseUrl -Settings @{ baseUrl = $Value } -AllowEmpty } | Should-Throw -ExceptionMessage $Message
    }

    It 'returns an empty string for an empty value with -AllowEmpty (D57)' {
        Resolve-RulebookBaseUrl -Settings @{ baseUrl = '' } -Repository 'Contoso/Rulebook' -AllowEmpty | Should-Be ''
        Resolve-RulebookBaseUrl -Settings @{} -AllowEmpty | Should-Be ''
        Resolve-RulebookBaseUrl -Settings @{ baseUrl = $baseUrl } -AllowEmpty | Should-Be $baseUrl
        Resolve-RulebookBaseUrl -Settings @{ baseUrl = '' } -Override 'https://rules.contoso.com' -AllowEmpty | Should-Be 'https://rules.contoso.com'
    }
}

Describe 'Get-SkeletonFileName' {
    It 'always writes the stage, default included' {
        Get-SkeletonFileName -Level 'strict' -Stage 'default' | Should-Be 'strict.default.ruleset.json'
        Get-SkeletonFileName -Level 'strict' -Stage 'ci' | Should-Be 'strict.ci.ruleset.json'
        Get-EndpointFileName -Level 'strict' -Stage 'default' | Should-Be 'strict.ruleset.json'
    }
}

Describe 'Resolve-RulebookPublishTarget' {
    It 'returns pages from the settings, the override or the default' {
        Resolve-RulebookPublishTarget -Settings @{ publish = @{ target = 'pages' } } | Should-Be 'pages'
        Resolve-RulebookPublishTarget -Settings @{ publish = @{ target = 'gist' } } -Override 'pages' | Should-Be 'pages'
        Resolve-RulebookPublishTarget -Settings @{} | Should-Be 'pages'
    }

    It 'returns dist-repo from the settings or the override (#55)' {
        Resolve-RulebookPublishTarget -Settings @{ publish = @{ target = 'dist-repo' } } | Should-Be 'dist-repo'
        Resolve-RulebookPublishTarget -Settings @{ publish = @{ target = 'pages' } } -Override 'dist-repo' | Should-Be 'dist-repo'
    }

    It 'fails azure-blob as not implemented yet with issue 56' {
        { Resolve-RulebookPublishTarget -Settings @{ publish = @{ target = 'azure-blob' } } } | Should-Throw -ExceptionMessage "*'azure-blob' is not implemented yet*issues/56*"
    }

    It 'fails gist as not implemented and deprecated, with D62 and the replacements' {
        { Resolve-RulebookPublishTarget -Settings @{ publish = @{ target = 'gist' } } } | Should-Throw -ExceptionMessage "*'gist' is not implemented and is deprecated; see *docs/adr/0062-*. Use publish.target 'pages' or 'dist-repo'*"
    }

    It 'fails an unknown target' {
        { Resolve-RulebookPublishTarget -Settings @{} -Override 'ftp' } | Should-Throw -ExceptionMessage "*Unknown publish target 'ftp'*pages and dist-repo are implemented*"
    }
}

Describe 'Get-RulebookDistTarget' {
    It 'gives the raw address and the remote of the dist repository' {
        $dist = Get-RulebookDistTarget -Settings @{ publish = @{ target = 'dist-repo'; repository = 'Contoso/rulebook-dist'; branch = 'main' } }
        $dist.Repository | Should-Be 'Contoso/rulebook-dist'
        $dist.Branch | Should-Be 'main'
        $dist.BaseUrl | Should-Be 'https://raw.githubusercontent.com/Contoso/rulebook-dist/main'
        $dist.RemoteUrl | Should-Be 'https://github.com/Contoso/rulebook-dist.git'
    }

    It 'builds the remote from -ServerUrl and keeps a branch with a slash' {
        $dist = Get-RulebookDistTarget -Settings @{ publish = @{ repository = 'contoso/dist'; branch = 'release/v1' } } -ServerUrl 'https://github.example.com/'
        $dist.RemoteUrl | Should-Be 'https://github.example.com/contoso/dist.git'
        $dist.BaseUrl | Should-Be 'https://raw.githubusercontent.com/contoso/dist/release/v1'
    }

    It 'fails settings without <Missing>' -ForEach @(
        @{ Missing = 'repository'; Publish = @{ target = 'dist-repo'; branch = 'main' } }
        @{ Missing = 'branch'; Publish = @{ target = 'dist-repo'; repository = 'contoso/dist' } }
    ) {
        { Get-RulebookDistTarget -Settings @{ publish = $Publish } } | Should-Throw -ExceptionMessage "*'dist-repo' needs publish.repository*and publish.branch*"
    }

    It 'fails the rulebook repository itself as the dist repository, case-insensitively' {
        { Get-RulebookDistTarget -Settings @{ publish = @{ repository = 'Contoso/Rulebook'; branch = 'main' } } -SourceRepository 'contoso/rulebook' } | Should-Throw -ExceptionMessage '*is this rulebook repository (Contoso/Rulebook)*separate public repository*'
        (Get-RulebookDistTarget -Settings @{ publish = @{ repository = 'Contoso/rulebook-dist'; branch = 'main' } } -SourceRepository 'Contoso/Rulebook').Repository | Should-Be 'Contoso/rulebook-dist'
    }

    It 'fails a repository that is not owner/name' {
        { Get-RulebookDistTarget -Settings @{ publish = @{ repository = 'dist'; branch = 'main' } } } | Should-Throw -ExceptionMessage '*must be owner/name*'
    }

    It 'fails a branch that cannot be part of the raw URL: <Branch>' -ForEach @(
        @{ Branch = 'a b' }
        @{ Branch = 'a#b' }
        @{ Branch = 'main/' }
        @{ Branch = 'a/../b' }
    ) {
        { Get-RulebookDistTarget -Settings @{ publish = @{ repository = 'contoso/dist'; branch = $Branch } } } | Should-Throw -ExceptionMessage "*publish.branch '$Branch'*cannot be part of the raw URL*"
    }
}

Describe 'Get-RulebookPublishCheckWindow' {
    It 'waits <Seconds> s for <Target>' -ForEach @(
        @{ Target = 'pages'; Seconds = 660 }
        @{ Target = 'dist-repo'; Seconds = 360 }
    ) {
        Get-RulebookPublishCheckWindow -Target $Target | Should-Be $Seconds
    }
}

Describe 'Get-RulebookSourceTime' -Skip:($null -eq (Get-Command git -ErrorAction SilentlyContinue)) {
    It 'gives the committer time of HEAD in UTC, also for a subfolder' {
        $root = Get-TestFolder
        [void](New-Item -ItemType Directory -Path (Join-Path $root 'sub') -Force)
        $saved = $env:GIT_COMMITTER_DATE
        $env:GIT_COMMITTER_DATE = '2026-10-17T10:30:05+02:00'
        try { $null = New-FixtureGitRepo -Root $root } finally { $env:GIT_COMMITTER_DATE = $saved }
        foreach ($folder in $root, (Join-Path $root 'sub')) {
            $source = Get-RulebookSourceTime -RepositoryRoot $folder
            $source.Reason | Should-BeNull
            $time = $source.Time
            $time.Kind | Should-Be ([System.DateTimeKind]::Utc)
            $time.ToString('yyyy-MM-ddTHH:mm:ss', [cultureinfo]::InvariantCulture) | Should-Be '2026-10-17T08:30:05'
        }
    }

    It 'gives no time and the error of git for a folder that is no git checkout and for a repository without a commit' {
        $root = Get-TestFolder
        [void](New-Item -ItemType Directory -Path $root -Force)
        foreach ($step in 'no checkout', 'no commit') {
            if ($step -eq 'no commit') { $null = Invoke-FixtureGit -Root $root -Arguments @('init', '-q') }
            $source = Get-RulebookSourceTime -RepositoryRoot $root
            $source.Time | Should-BeNull
            $source.Reason | Should-MatchString '\Agit log failed: fatal: .+'
        }
    }

    It 'gives no time and the reason when git cannot be started' {
        Mock -ModuleName Rulebook.Publish Invoke-Git { throw 'git is not installed' }
        $source = Get-RulebookSourceTime -RepositoryRoot $TestDrive
        $source.Time | Should-BeNull
        $source.Reason | Should-Be 'git cannot be started: git is not installed'
    }
}

Describe 'Publish-RulebookDistRepository' -Skip:($null -eq (Get-Command git -ErrorAction SilentlyContinue)) {
    BeforeAll {
        function New-Staging {
            # A staging folder with the given relative paths and texts.
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Test helper; writes only to TestDrive')]
            param([System.Collections.IDictionary]$Files)
            $folder = Get-TestFolder
            foreach ($path in $Files.Keys) {
                $file = Join-Path $folder $path
                [void](New-Item -ItemType Directory -Path (Split-Path -Parent $file) -Force)
                [System.IO.File]::WriteAllText($file, $Files[$path], $script:utf8)
            }
            return $folder
        }

        function New-EmptyBare {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Test helper; writes only to TestDrive')]
            param()
            $bare = Join-Path (Get-TestFolder) 'dist.git'
            [void](New-Item -ItemType Directory -Path $bare -Force)
            $null = Invoke-FixtureGit -Root $bare -Arguments @('init', '-q', '--bare')
            return $bare
        }

        function Get-BareFile {
            # The files of refs/heads/<Branch> of the bare repository, sorted ordinally.
            param([string]$Bare, [string]$Branch = 'main')
            $files = @(Invoke-FixtureGit -Root $Bare -Arguments @('ls-tree', '-r', '--name-only', "refs/heads/$Branch") | ForEach-Object { [string]$_ })
            [System.Array]::Sort($files, [System.StringComparer]::Ordinal)
            return , $files
        }

        function Invoke-DistPush {
            param([string]$Staging, [string]$Bare, [string]$Message = 'Publish', [string]$Token, [string]$WorkPath = (Get-TestFolder))
            Publish-RulebookDistRepository -StagingPath $Staging -RemoteUrl $Bare -Branch 'main' -WorkPath $WorkPath -Message $Message -Token $Token -Actor 'octocat'
        }
    }

    It 'creates the branch of an empty repository with the staged files in one commit' {
        $bare = New-EmptyBare
        $staging = New-Staging @{ 'index.html' = '<html></html>'; 'rulesets/strict.ruleset.json' = '{"a":1}'; 'skeletons/strict.default.ruleset.json' = '{"b":2}' }
        $result = Invoke-DistPush -Staging $staging -Bare $bare -Message 'Publish Contoso/Rulebook at abc'
        $result.Pushed | Should-BeTrue
        $result.Reason | Should-Be 'pushed'
        $result.Created | Should-BeTrue
        $result.BaseSha | Should-BeNull
        $result.Added | Should-BeCollection @('index.html', 'rulesets/strict.ruleset.json', 'skeletons/strict.default.ruleset.json')
        (Get-BareFile $bare) | Should-BeCollection @('index.html', 'rulesets/strict.ruleset.json', 'skeletons/strict.default.ruleset.json')
        (Invoke-FixtureGit -Root $bare -Arguments @('rev-parse', 'refs/heads/main')) | Should-Be $result.Sha
        (Invoke-FixtureGit -Root $bare -Arguments @('log', '-1', '--format=%s|%an|%ae', 'refs/heads/main')) | Should-Be 'Publish Contoso/Rulebook at abc|octocat|octocat@users.noreply.github.com'
        (Invoke-FixtureGit -Root $bare -Arguments @('show', 'refs/heads/main:rulesets/strict.ruleset.json')) | Should-Be '{"a":1}'
    }

    It 'removes a file that is no longer staged and changes a changed one in the next commit' {
        $bare = New-EmptyBare
        $first = Invoke-DistPush -Staging (New-Staging @{ 'index.html' = 'one'; 'rulesets/strict.ruleset.json' = 'a'; 'rulesets/strict.vnext.ruleset.json' = 'v' }) -Bare $bare
        $second = Invoke-DistPush -Staging (New-Staging @{ 'index.html' = 'two'; 'rulesets/strict.ruleset.json' = 'a' }) -Bare $bare
        $second.Pushed | Should-BeTrue
        $second.Created | Should-BeFalse
        $second.BaseSha | Should-Be $first.Sha
        $second.Deleted | Should-BeCollection @('rulesets/strict.vnext.ruleset.json')
        $second.Modified | Should-BeCollection @('index.html')
        @($second.Added).Count | Should-Be 0
        (Get-BareFile $bare) | Should-BeCollection @('index.html', 'rulesets/strict.ruleset.json')
        (Invoke-FixtureGit -Root $bare -Arguments @('rev-parse', "$($second.Sha)~1")) | Should-Be $first.Sha
    }

    It 'replaces content it did not write, a README and a .gitattributes included' {
        $source = New-Staging @{ 'README.md' = 'hand-written'; '.gitattributes' = '* text=auto'; 'old/file.txt' = 'x' }
        $bare = New-BareFixtureRepo -Source $source -Destination (Join-Path (Get-TestFolder) 'dist.git')
        $result = Invoke-DistPush -Staging (New-Staging @{ 'index.html' = "line`r`nend" }) -Bare $bare
        $result.Deleted | Should-BeCollection @('.gitattributes', 'README.md', 'old/file.txt')
        (Get-BareFile $bare) | Should-BeCollection @('index.html')
        # Byte for byte: core.autocrlf false in the work folder keeps the CRLF of the staged file.
        $blob = Invoke-FixtureGit -Root $bare -Arguments @('cat-file', '-s', 'refs/heads/main:index.html')
        $blob | Should-Be '9'
    }

    It 'commits nothing when the dist repository holds the staged files already' {
        $bare = New-EmptyBare
        $files = @{ 'index.html' = 'same'; 'rulesets/strict.ruleset.json' = 'a' }
        $first = Invoke-DistPush -Staging (New-Staging $files) -Bare $bare
        $again = Invoke-DistPush -Staging (New-Staging $files) -Bare $bare
        $again.Pushed | Should-BeFalse
        $again.Reason | Should-Be 'no-changes'
        $again.Sha | Should-Be $first.Sha
        (Invoke-FixtureGit -Root $bare -Arguments @('rev-list', '--count', 'refs/heads/main')) | Should-Be '1'
    }

    It 'throws with the git output when the push is refused, and never overwrites' {
        $bare = New-EmptyBare
        $first = Invoke-DistPush -Staging (New-Staging @{ 'a.json' = '1' }) -Bare $bare
        Add-RejectPushHook -BarePath $bare
        { Invoke-DistPush -Staging (New-Staging @{ 'a.json' = '2' }) -Bare $bare } | Should-Throw -ExceptionMessage '*git push main failed*main is protected*'
        (Invoke-FixtureGit -Root $bare -Arguments @('rev-parse', 'refs/heads/main')) | Should-Be $first.Sha
    }

    It 'keeps the token out of the git config of the work folder' {
        $bare = New-EmptyBare
        $work = Get-TestFolder
        $null = Invoke-DistPush -Staging (New-Staging @{ 'a.json' = '1' }) -Bare $bare -Token 'ghs_secret_token' -WorkPath $work
        Get-Content -LiteralPath (Join-Path $work '.git' 'config') -Raw | Should-NotMatchString 'ghs_secret_token'
    }

    It 'refuses a staging folder that does not exist and a work folder that exists' {
        $bare = New-EmptyBare
        { Invoke-DistPush -Staging (Join-Path $TestDrive 'no-stage') -Bare $bare } | Should-Throw -ExceptionMessage '*staging folder does not exist*'
        $work = Get-TestFolder
        [void](New-Item -ItemType Directory -Path $work)
        { Invoke-DistPush -Staging (New-Staging @{ 'a' = '1' }) -Bare $bare -WorkPath $work } | Should-Throw -ExceptionMessage '*work folder exists already*'
    }
}

Describe 'ConvertTo-RulebookIndexHtml' {
    BeforeAll {
        $script:inputs = Read-RulebookInputs -RepositoryRoot $templateDir
        $script:endpoints = foreach ($level in $inputs.Levels) { foreach ($stage in $inputs.Stages) { Get-RulebookEndpoint -Inputs $inputs -Level $level.Slug -Stage $stage.Slug } }
        $script:html = ConvertTo-RulebookIndexHtml -Inputs $inputs -BaseUrl $baseUrl -Endpoints @($endpoints)
    }

    It 'shows every endpoint URL exactly once as link text, with its count of listed ids' {
        foreach ($endpoint in $endpoints) {
            $url = "$baseUrl/$($endpoint.File)"
            [regex]::Matches($html, '<code>' + [regex]::Escape($url) + '</code>').Count | Should-Be 1
            $html | Should-MatchString ('<code>' + [regex]::Escape($url) + '</code></a></td><td class="count">' + @($endpoint.Entries).Count + '</td>')
        }
    }

    It 'links every skeleton' {
        foreach ($level in $inputs.Levels) {
            foreach ($stage in $inputs.Stages) {
                $html | Should-MatchString ([regex]::Escape("href=`"$baseUrl/skeletons/$($level.Slug).$($stage.Slug).ruleset.json`""))
            }
        }
    }

    It 'has no script and declares UTF-8' {
        $html | Should-NotMatchString '<script'
        $html | Should-MatchString '<meta charset="utf-8">'
    }

    It 'has the AL project section before the stage tables, with the init script, the settings and the links' {
        $section = $html.IndexOf('<h2 id="al-project">Set up an AL project</h2>')
        $section | Should-BeGreaterThan $html.IndexOf('</dl>')
        $section | Should-BeLessThan $html.IndexOf('<h2 id="stage-default">')
        $html | Should-MatchString ([regex]::Escape('<pre><code>Invoke-WebRequest https://raw.githubusercontent.com/ALCops/rulebook-engine/main/scripts/Get-RulebookSkeletons.ps1 -OutFile Get-RulebookSkeletons.ps1'))
        $html | Should-MatchString ([regex]::Escape("./Get-RulebookSkeletons.ps1 -BaseUrl $baseUrl -Level essential -Ref main</code></pre>"))
        $html | Should-MatchString ([regex]::Escape('<code>"al.ruleSetPath": ".rulebook/default.ruleset.json"</code>'))
        $html | Should-MatchString ([regex]::Escape('<code>"rulesetFile": ".rulebook/ci.ruleset.json"</code>'))
        $html | Should-MatchString ([regex]::Escape('<a href="https://github.com/ALCops/rulebook/blob/preview/docs/al-project.md">'))
        $html | Should-MatchString ([regex]::Escape("<a href=`"$baseUrl/rulebook.json`"><code>$baseUrl/rulebook.json</code></a>"))
    }

    It 'names the init script and the user page on the branch Publish runs from (GITHUB_ACTION_REF v1)' {
        $saved = $env:GITHUB_ACTION_REF
        try {
            $env:GITHUB_ACTION_REF = 'v1'
            $v1Html = ConvertTo-RulebookIndexHtml -Inputs $inputs -BaseUrl $baseUrl -Endpoints @($endpoints)
        } finally {
            $env:GITHUB_ACTION_REF = $saved
        }
        $v1Html | Should-MatchString ([regex]::Escape('<pre><code>Invoke-WebRequest https://raw.githubusercontent.com/ALCops/rulebook-engine/v1/scripts/Get-RulebookSkeletons.ps1 -OutFile Get-RulebookSkeletons.ps1'))
        $v1Html | Should-MatchString ([regex]::Escape("./Get-RulebookSkeletons.ps1 -BaseUrl $baseUrl -Level essential -Ref v1</code></pre>"))
        $v1Html | Should-MatchString ([regex]::Escape('<a href="https://github.com/ALCops/rulebook/blob/main/docs/al-project.md">'))
    }

    It 'downloads the init script at a commit sha and passes the sha as -Ref; the docs link falls back to main (the template repository has no engine sha)' {
        $sha = '0123456789abcdef0123456789abcdef01234567'
        $saved = $env:GITHUB_ACTION_REF
        try {
            $env:GITHUB_ACTION_REF = $sha
            $shaHtml = ConvertTo-RulebookIndexHtml -Inputs $inputs -BaseUrl $baseUrl -Endpoints @($endpoints)
        } finally {
            $env:GITHUB_ACTION_REF = $saved
        }
        $shaHtml | Should-MatchString ([regex]::Escape("https://raw.githubusercontent.com/ALCops/rulebook-engine/$sha/scripts/Get-RulebookSkeletons.ps1"))
        $shaHtml | Should-MatchString ([regex]::Escape("./Get-RulebookSkeletons.ps1 -BaseUrl $baseUrl -Level essential -Ref $sha</code></pre>"))
        $shaHtml | Should-MatchString ([regex]::Escape('<a href="https://github.com/ALCops/rulebook/blob/main/docs/al-project.md">'))
    }

    It 'encodes the base URL and the level in the AL project section' {
        $custom = Read-RulebookInputs -RepositoryRoot $templateDir
        $page = ConvertTo-RulebookIndexHtml -Inputs $custom -BaseUrl 'https://contoso.github.io/a&b' -Endpoints @($endpoints)
        $page | Should-MatchString ([regex]::Escape('-BaseUrl https://contoso.github.io/a&amp;b -Level essential'))
        $page | Should-MatchString ([regex]::Escape('href="https://contoso.github.io/a&amp;b/rulebook.json"'))
        $page.Contains('a&b') | Should-BeFalse
    }

    It 'encodes text and keeps a custom level and stage in settings order' {
        $root = New-FixtureRepo -Name 'custom-level' -Destination (Get-TestFolder)
        Edit-FixtureJson -Path (Join-Path $root '.github' 'Rulebook-Settings.json') -Script {
            $_.levels[2].description = 'House <rules> & more'
            $_.stages = @($_.stages[0], @{ name = 'Nightly'; description = 'Nightly "builds"' }, $_.stages[1], $_.stages[2])
        }
        Copy-Item -LiteralPath (Join-Path $root 'stages' 'ci.json') -Destination (Join-Path $root 'stages' 'nightly.json')
        $custom = Read-RulebookInputs -RepositoryRoot $root
        $list = foreach ($level in $custom.Levels) { foreach ($stage in $custom.Stages) { Get-RulebookEndpoint -Inputs $custom -Level $level.Slug -Stage $stage.Slug } }
        $page = ConvertTo-RulebookIndexHtml -Inputs $custom -BaseUrl $baseUrl -Endpoints @($list)
        $page | Should-MatchString ([regex]::Escape('House &lt;rules&gt; &amp; more'))
        $page | Should-MatchString ([regex]::Escape('Nightly &quot;builds&quot;'))
        $page.Contains('<rules>') | Should-BeFalse
        $stages = @([regex]::Matches($page, '<h2 id="stage-([a-z0-9-]+)">') | ForEach-Object { $_.Groups[1].Value })
        $stages | Should-BeCollection @('default', 'nightly', 'ci', 'vnext')
        $rows = @([regex]::Matches($page, '<tr><td>([^<]+)</td><td><a href="[^"]+/rulesets/[a-z-]+\.nightly\.ruleset\.json"') | ForEach-Object { $_.Groups[1].Value })
        $rows | Should-BeCollection @('Essential', 'Recommended', 'Custom', 'Strict', 'Complete')
    }
}

Describe 'ConvertTo-RulebookManifestJson' {
    BeforeAll {
        $script:inputs = Read-RulebookInputs -RepositoryRoot $templateDir
        $script:pinned = [datetime]::new(2026, 10, 6, 12, 0, 0, [System.DateTimeKind]::Utc)
    }

    It 'writes the same bytes for the same inputs and time' {
        $first = ConvertTo-RulebookManifestJson -Inputs $inputs -BaseUrl $baseUrl -Repository 'Contoso/Rulebook' -GeneratedAt $pinned
        $second = ConvertTo-RulebookManifestJson -Inputs $inputs -BaseUrl $baseUrl -Repository 'Contoso/Rulebook' -GeneratedAt $pinned
        $second | Should-Be $first
        $lines = $first.Split("`n")
        $lines[0..3] | Should-BeCollection @('{', '  "generatedAt": "2026-10-06T12:00:00Z",', '  "repository": "Contoso/Rulebook",', "  `"baseUrl`": `"$baseUrl`",")
        $lines | Should-ContainCollection @('    { "name": "Recommended", "slug": "recommended", "basedOn": "essential", "description": "What a healthy project runs, each rule placed on its own merit; marketplace checks join here." },')
        $first.EndsWith("}`n") | Should-BeTrue
        $first.Contains("`r") | Should-BeFalse
        $first.Contains("`n`n") | Should-BeFalse
        $utf8.GetBytes($first)[0] | Should-Be ([byte][char]'{')
    }

    It 'writes generatedAt in UTC and leaves out an empty repository' {
        $local = [datetime]::new(2026, 10, 6, 14, 30, 5, [System.DateTimeKind]::Utc).ToLocalTime()
        $text = ConvertTo-RulebookManifestJson -Inputs $inputs -BaseUrl $baseUrl -Repository '' -GeneratedAt $local
        $json = $text | ConvertFrom-Json -AsHashtable
        $text | Should-MatchString '(?m)^  "generatedAt": "2026-10-06T14:30:05Z",$'
        $json.Contains('repository') | Should-BeFalse
    }

    It 'escapes quotes and backslashes and keeps a custom level and stage in settings order' {
        $root = New-FixtureRepo -Name 'custom-level' -Destination (Get-TestFolder)
        Edit-FixtureJson -Path (Join-Path $root '.github' 'Rulebook-Settings.json') -Script {
            $_.levels[2].description = 'House "rules" in C:\rules & <more>'
            $_.stages = @($_.stages[0], @{ name = 'Nightly' }, $_.stages[1], $_.stages[2])
        }
        Copy-Item -LiteralPath (Join-Path $root 'stages' 'ci.json') -Destination (Join-Path $root 'stages' 'nightly.json')
        $custom = Read-RulebookInputs -RepositoryRoot $root
        $text = ConvertTo-RulebookManifestJson -Inputs $custom -BaseUrl $baseUrl -GeneratedAt $pinned
        $text | Should-MatchString ([regex]::Escape('"description": "House \"rules\" in C:\\rules & <more>"'))
        $json = $text | ConvertFrom-Json -AsHashtable
        $json['levels'][2]['description'] | Should-Be 'House "rules" in C:\rules & <more>'
        @($json['levels'] | ForEach-Object { $_['slug'] }) | Should-BeCollection @('essential', 'recommended', 'custom', 'strict', 'complete')
        @($json['stages'] | ForEach-Object { $_['slug'] }) | Should-BeCollection @('default', 'nightly', 'ci', 'vnext')
        $json['stages'][1].Contains('description') | Should-BeFalse
    }
}

Describe 'Test-RulebookEndpoints' {
    BeforeAll {
        $script:bodies = [ordered]@{
            'rulesets/strict.ruleset.json'           = "{`n  `"name`": `"Rulebook Strict / default`",`n  `"rules`": []`n}`n"
            'rulesets/strict.ci.ruleset.json'        = "{`n  `"name`": `"Rulebook Strict / CI`",`n  `"rules`": []`n}`n"
            'skeletons/strict.ci.ruleset.json'       = "{ `"name`": `"skeleton`" }`n"
            'rulebook.json'                          = "{`n  `"baseUrl`": `"https://contoso.github.io/rulebook`"`n}`n"
            'index.html'                             = "<html></html>`n"
        }
    }

    BeforeEach {
        $script:served = @{}
        foreach ($path in $bodies.Keys) { $script:served["$baseUrl/$path"] = $bodies[$path] }
        $script:calls = @{}
        Mock Start-Sleep -ModuleName Rulebook.Publish { }
        Mock Invoke-WebRequest -ModuleName Rulebook.Publish {
            $script:calls[$Uri] = 1 + $(if ($script:calls.ContainsKey($Uri)) { $script:calls[$Uri] } else { 0 })
            $body = $script:served[[string]$Uri]
            if ($body -is [scriptblock]) { $body = & $body $script:calls[$Uri] }
            if ($null -eq $body) { return [pscustomobject]@{ StatusCode = 404; Content = 'Not Found' } }
            if ($body -is [System.Exception]) { throw $body }
            return [pscustomobject]@{ StatusCode = 200; Content = $body }
        }
    }

    It 'passes every endpoint, skeleton, rulebook.json and index.html on the first pass' {
        $results = @(Test-RulebookEndpoints -Manifest @(New-TestManifest -Bodies $bodies))
        $results.Count | Should-Be 5
        @($results | Where-Object Reason -NE 'ok').Count | Should-Be 0
        @($results | ForEach-Object Attempts) | Should-BeCollection @(1, 1, 1, 1, 1)
        ($results | Where-Object Kind -EQ 'index').Url | Should-Be "$baseUrl/index.html"
        ($results | Where-Object Kind -EQ 'manifest').Url | Should-Be "$baseUrl/rulebook.json"
        $results[0].Status | Should-Be 200
        Should-Invoke Start-Sleep -ModuleName Rulebook.Publish -Times 0 -Exactly
    }

    It 'checks the catalog and the site pages (kinds catalog and page) at their URLs' {
        $extra = [ordered]@{ 'catalog/diagnostics.json' = "{ `"diagnostics`": [] }`n"; 'stages/ci/index.html' = "<section data-rulebook-matrix=`"ci`"></section>`n" }
        $script:served["$baseUrl/catalog/diagnostics.json"] = $extra['catalog/diagnostics.json']
        $script:served["$baseUrl/stages/ci/"] = $extra['stages/ci/index.html']
        $manifest = @(New-TestManifest -Bodies $extra)
        @($manifest | ForEach-Object Kind) | Should-BeCollection @('catalog', 'page')
        $results = @(Test-RulebookEndpoints -Manifest $manifest -WindowSeconds 0)
        @($results | ForEach-Object { "$($_.Kind) $($_.Url) $($_.Reason)" }) | Should-BeCollection @("catalog $baseUrl/catalog/diagnostics.json ok", "page $baseUrl/stages/ci/ ok")
    }

    It 'skips an entry of another kind' {
        $manifest = @(New-TestManifest -Bodies $bodies) + [pscustomobject]@{ Path = 'notes.txt'; Url = "$baseUrl/notes.txt"; Kind = 'other'; StagedFile = (Join-Path $TestDrive 'notes.txt') }
        @(Test-RulebookEndpoints -Manifest $manifest -WindowSeconds 0).Count | Should-Be 5
        Should-Invoke Invoke-WebRequest -ModuleName Rulebook.Publish -Times 0 -Exactly -ParameterFilter { $Uri -eq "$baseUrl/notes.txt" }
    }

    It 'reports an endpoint that stays 404 as missing and names its URL' {
        $script:served.Remove("$baseUrl/rulesets/strict.ci.ruleset.json")
        $results = @(Test-RulebookEndpoints -Manifest @(New-TestManifest -Bodies $bodies) -WindowSeconds 90 -IntervalSeconds 30)
        $failed = @($results | Where-Object Reason -NE 'ok')
        $failed.Count | Should-Be 1
        $failed[0].Url | Should-Be "$baseUrl/rulesets/strict.ci.ruleset.json"
        $failed[0].Reason | Should-Be 'missing'
        $failed[0].Status | Should-Be 404
        $failed[0].Attempts | Should-Be 4
        Should-Invoke Start-Sleep -ModuleName Rulebook.Publish -Times 3 -Exactly
    }

    It 'reports a body that differs from the staged file as different' {
        $script:served["$baseUrl/rulesets/strict.ruleset.json"] = "{`n  `"name`": `"Rulebook Strict / default`",`n  `"rules`": [ { `"id`": `"AA0001`", `"action`": `"None`" } ]`n}`n"
        $results = @(Test-RulebookEndpoints -Manifest @(New-TestManifest -Bodies $bodies) -WindowSeconds 0)
        ($results | Where-Object Path -EQ 'rulesets/strict.ruleset.json').Reason | Should-Be 'different'
        ($results | Where-Object Path -EQ 'rulesets/strict.ruleset.json').Attempts | Should-Be 1
    }

    It 'compares a CRLF body as different (LF is preserved)' {
        $script:served["$baseUrl/rulesets/strict.ruleset.json"] = $bodies['rulesets/strict.ruleset.json'].Replace("`n", "`r`n")
        $results = @(Test-RulebookEndpoints -Manifest @(New-TestManifest -Bodies $bodies) -WindowSeconds 0)
        ($results | Where-Object Path -EQ 'rulesets/strict.ruleset.json').Reason | Should-Be 'different'
    }

    It 'accepts a byte body' {
        $script:served["$baseUrl/rulesets/strict.ruleset.json"] = [byte[]]$utf8.GetBytes($bodies['rulesets/strict.ruleset.json'])
        $results = @(Test-RulebookEndpoints -Manifest @(New-TestManifest -Bodies $bodies) -WindowSeconds 0)
        ($results | Where-Object Path -EQ 'rulesets/strict.ruleset.json').Reason | Should-Be 'ok'
    }

    It 'passes a URL that serves the new body on the second attempt' {
        $old = "{ `"name`": `"old`" }`n"
        $new = $bodies['rulesets/strict.ci.ruleset.json']
        $script:served["$baseUrl/rulesets/strict.ci.ruleset.json"] = { param($attempt) if ($attempt -lt 2) { $old } else { $new } }.GetNewClosure()
        $results = @(Test-RulebookEndpoints -Manifest @(New-TestManifest -Bodies $bodies) -IntervalSeconds 30)
        @($results | Where-Object Reason -NE 'ok').Count | Should-Be 0
        ($results | Where-Object Path -EQ 'rulesets/strict.ci.ruleset.json').Attempts | Should-Be 2
        ($results | Where-Object Path -EQ 'rulesets/strict.ruleset.json').Attempts | Should-Be 1
        Should-Invoke Start-Sleep -ModuleName Rulebook.Publish -Times 1 -Exactly -ParameterFilter { $Seconds -eq 30 }
    }

    It 'classifies the exception by type: a timeout, a cancellation and a connection failure' {
        # Invoke-WebRequest -TimeoutSec throws a TaskCanceledException whose inner exception is a TimeoutException.
        $script:served["$baseUrl/rulesets/strict.ruleset.json"] = [System.Threading.Tasks.TaskCanceledException]::new('The request was canceled due to the configured HttpClient.Timeout of 15 seconds elapsing.', [System.TimeoutException]::new('A task was canceled.'))
        $script:served["$baseUrl/rulesets/strict.ci.ruleset.json"] = [System.Net.Http.HttpRequestException]::new('No such host is known.')
        $script:served["$baseUrl/skeletons/strict.ci.ruleset.json"] = [System.Threading.Tasks.TaskCanceledException]::new('A timeout word in a plain cancellation')
        $results = @(Test-RulebookEndpoints -Manifest @(New-TestManifest -Bodies $bodies) -WindowSeconds 0)
        ($results | Where-Object Path -EQ 'rulesets/strict.ruleset.json').Reason | Should-Be 'timeout'
        ($results | Where-Object Path -EQ 'rulesets/strict.ruleset.json').Detail | Should-BeLikeString '*HttpClient.Timeout*'
        ($results | Where-Object Path -EQ 'rulesets/strict.ci.ruleset.json').Reason | Should-Be 'error'
        ($results | Where-Object Path -EQ 'rulesets/strict.ci.ruleset.json').Status | Should-Be 0
        ($results | Where-Object Path -EQ 'rulesets/strict.ci.ruleset.json').Detail | Should-Be 'No such host is known.'
        ($results | Where-Object Path -EQ 'skeletons/strict.ci.ruleset.json').Reason | Should-Be 'error'
    }

    It 'starts no request after the window once the first pass is done' {
        # rulesets/strict.ruleset.json takes 1.6 s and both endpoints stay 404: pass 1 takes them both, pass 2 starts
        # inside the 2 s window and its first request ends at 3.2 s, past window plus timeout (3 s), so the second
        # endpoint is not requested again.
        $script:served.Remove("$baseUrl/rulesets/strict.ruleset.json")
        $script:served.Remove("$baseUrl/rulesets/strict.ci.ruleset.json")
        $slow = "$baseUrl/rulesets/strict.ruleset.json"
        Mock Invoke-WebRequest -ModuleName Rulebook.Publish -ParameterFilter { $Uri -eq $slow } { [System.Threading.Thread]::Sleep(1600); [pscustomobject]@{ StatusCode = 404; Content = 'Not Found' } }
        $manifest = @(New-TestManifest -Bodies ([ordered]@{ 'rulesets/strict.ruleset.json' = 'a'; 'rulesets/strict.ci.ruleset.json' = 'b' }))
        $results = @(Test-RulebookEndpoints -Manifest $manifest -WindowSeconds 2 -IntervalSeconds 1 -TimeoutSeconds 1)
        ($results | Where-Object Path -EQ 'rulesets/strict.ruleset.json').Attempts | Should-Be 2
        ($results | Where-Object Path -EQ 'rulesets/strict.ci.ruleset.json').Attempts | Should-Be 1
        @($results | ForEach-Object Reason) | Should-BeCollection @('missing', 'missing')
    }

    It 'reports a redirect as redirect with its target and never follows it' {
        Mock Invoke-WebRequest -ModuleName Rulebook.Publish -ParameterFilter { $Uri -eq "$baseUrl/rulesets/strict.ruleset.json" } {
            $headers = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.IEnumerable[string]]]::new()
            $headers['Location'] = [string[]]@('https://rules.contoso.com/rulesets/strict.ruleset.json')
            [pscustomobject]@{ StatusCode = 301; Content = ''; Headers = $headers }
        }
        $results = @(Test-RulebookEndpoints -Manifest @(New-TestManifest -Bodies $bodies) -WindowSeconds 0)
        $redirect = $results | Where-Object Path -EQ 'rulesets/strict.ruleset.json'
        $redirect.Attempts | Should-Be 1
        $redirect.Reason | Should-Be 'redirect'
        $redirect.Status | Should-Be 301
        $redirect.Detail | Should-Be 'redirects to https://rules.contoso.com/rulesets/strict.ruleset.json'
        Should-Invoke Invoke-WebRequest -ModuleName Rulebook.Publish -Times 5 -Exactly -ParameterFilter { $MaximumRedirection -eq 0 }
    }

    It 'does not retry a redirect' {
        Mock Invoke-WebRequest -ModuleName Rulebook.Publish {
            $headers = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.IEnumerable[string]]]::new()
            $headers['Location'] = [string[]]@('https://rules.contoso.com/')
            [pscustomobject]@{ StatusCode = 301; Content = ''; Headers = $headers }
        }
        $results = @(Test-RulebookEndpoints -Manifest @(New-TestManifest -Bodies $bodies) -WindowSeconds 660 -IntervalSeconds 30)
        @($results | ForEach-Object Reason) | Should-BeCollection @('redirect', 'redirect', 'redirect', 'redirect', 'redirect')
        @($results | ForEach-Object Attempts) | Should-BeCollection @(1, 1, 1, 1, 1)
        Should-Invoke Start-Sleep -ModuleName Rulebook.Publish -Times 0 -Exactly
    }

    It 'runs the last pass that starts when the waits reach the window' {
        # Real waits: pass 1 at 0 s, pass 2 after 1 s, pass 3 after the wait that ends at the 2 s window.
        Mock Start-Sleep -ModuleName Rulebook.Publish { [System.Threading.Thread]::Sleep([int]($Seconds * 1000)) }
        $script:served.Remove("$baseUrl/rulesets/strict.ruleset.json")
        $results = @(Test-RulebookEndpoints -Manifest @(New-TestManifest -Bodies ([ordered]@{ 'rulesets/strict.ruleset.json' = 'a' })) -WindowSeconds 2 -IntervalSeconds 1)
        $results[0].Reason | Should-Be 'missing'
        $results[0].Attempts | Should-Be 3
        $results[0].Seconds | Should-BeGreaterThanOrEqual 2
    }

    It 'reports a staged file that cannot be read without requesting its URL' {
        $manifest = @(New-TestManifest -Bodies $bodies)
        $manifest[0].StagedFile = Join-Path $TestDrive 'gone' 'strict.ruleset.json'
        $results = @(Test-RulebookEndpoints -Manifest $manifest -WindowSeconds 0)
        $results[0].Reason | Should-Be 'error'
        $results[0].Attempts | Should-Be 0
        $results[0].Detail | Should-BeLikeString 'the staged file cannot be read*'
        @($results | Where-Object Reason -EQ 'ok').Count | Should-Be 4
        Should-Invoke Invoke-WebRequest -ModuleName Rulebook.Publish -Times 0 -Exactly -ParameterFilter { $Uri -eq "$baseUrl/rulesets/strict.ruleset.json" }
    }

    It 'requests with the compiler timeout of 15 s by default' {
        $null = Test-RulebookEndpoints -Manifest @(New-TestManifest -Bodies $bodies)
        Should-Invoke Invoke-WebRequest -ModuleName Rulebook.Publish -Times 5 -Exactly -ParameterFilter { $TimeoutSec -eq 15 -and $SkipHttpErrorCheck }
    }
}

Describe 'Invoke-PagesPreflight rate limit' {
    It 'reads X-RateLimit-Remaining 0 on a 403 as the rate limit' {
        # The header type of Invoke-WebRequest: a generic dictionary without a one-argument Contains.
        Mock Invoke-WebRequest -ModuleName Rulebook.Publish {
            $headers = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.IEnumerable[string]]]::new()
            $headers['x-ratelimit-remaining'] = [string[]]@('0')
            [pscustomobject]@{ StatusCode = 403; Content = '{"message":"Forbidden"}'; Headers = $headers }
        }
        $result = Invoke-PagesPreflight -Repository 'Contoso/Rulebook' -BaseUrl $baseUrl
        $result.Ok | Should-BeFalse
        $result.Message | Should-BeLikeString '*rate limit is exhausted*'
    }
}

Describe 'Invoke-PagesPreflight' {
    It 'calls GET /repos/{owner}/{repo}/pages with the token and maps the answer' {
        Mock Invoke-WebRequest -ModuleName Rulebook.Publish {
            $headers = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.IEnumerable[string]]]::new()
            $headers['X-RateLimit-Remaining'] = [string[]]@('4999')
            [pscustomobject]@{ StatusCode = 404; Content = [System.Text.Encoding]::UTF8.GetBytes('{"message":"Not Found","status":"404"}'); Headers = $headers }
        }
        $result = Invoke-PagesPreflight -Repository 'Contoso/Rulebook' -ApiUrl 'https://api.example.com/' -Token 'secret' -BaseUrl $baseUrl
        $result.Ok | Should-BeFalse
        $result.StatusCode | Should-Be 404
        $result.Message | Should-BeLikeString '*not enabled*'
        Should-Invoke Invoke-WebRequest -ModuleName Rulebook.Publish -Times 1 -Exactly -ParameterFilter {
            $Uri -eq 'https://api.example.com/repos/Contoso/Rulebook/pages' -and $Headers.Authorization -eq 'Bearer secret' -and $SkipHttpErrorCheck
        }
    }
}

Describe 'Get-PagesPreflightResult' {
    It 'accepts a workflow site at the base URL' {
        $result = Get-PagesPreflightResult -StatusCode 200 -Body '{"build_type":"workflow","html_url":"https://contoso.github.io/rulebook/"}' -BaseUrl $baseUrl
        $result.Ok | Should-BeTrue
        $result.Warning | Should-BeNull
    }

    It 'warns when the site is served elsewhere (custom domain)' {
        $result = Get-PagesPreflightResult -StatusCode 200 -Body '{"build_type":"workflow","html_url":"https://rules.contoso.com/"}' -BaseUrl $baseUrl
        $result.Ok | Should-BeTrue
        $result.Warning | Should-BeLikeString '*served at https://rules.contoso.com, but baseUrl is https://contoso.github.io/rulebook*custom domain*'
        $result.HtmlUrl | Should-Be 'https://rules.contoso.com'
    }

    It 'returns html_url without its trailing slash, and no warning without a base URL' {
        $result = Get-PagesPreflightResult -StatusCode 200 -Body '{"build_type":"workflow","html_url":"https://contoso.github.io/rulebook/","public":true}'
        $result.Ok | Should-BeTrue
        $result.HtmlUrl | Should-Be 'https://contoso.github.io/rulebook'
        $result.Private | Should-BeFalse
        $result.Warning | Should-BeNull
    }

    It 'gives Private false for public <Public>' -ForEach @(
        @{ Public = 'true'; Body = '{"build_type":"workflow","html_url":"https://contoso.github.io/rulebook/","public":true}' }
        @{ Public = 'missing'; Body = '{"build_type":"workflow","html_url":"https://contoso.github.io/rulebook/"}' }
        @{ Public = '"false" (a string)'; Body = '{"build_type":"workflow","html_url":"https://contoso.github.io/rulebook/","public":"false"}' }
    ) {
        $result = Get-PagesPreflightResult -StatusCode 200 -Body $Body -BaseUrl $baseUrl
        $result.Ok | Should-BeTrue
        $result.Private | Should-BeFalse
        $result.Warning | Should-BeNull
    }

    It 'accepts a private site (public false) with a warning that names the private host' {
        $result = Get-PagesPreflightResult -StatusCode 200 -Body '{"build_type":"workflow","html_url":"https://upgraded-fiesta-x1.pages.github.io/","public":false}' -Repository 'Contoso/Rulebook'
        $result.Ok | Should-BeTrue
        $result.Private | Should-BeTrue
        $result.HtmlUrl | Should-Be 'https://upgraded-fiesta-x1.pages.github.io'
        @($result.Warning).Count | Should-Be 1
        $result.Warning | Should-BeLikeString 'The Pages site is published privately at https://upgraded-fiesta-x1.pages.github.io: only signed-in people with read access*AL compiler cannot fetch the endpoints*https://github.com/Contoso/Rulebook/settings/pages (GitHub Pages visibility)*public host*Enterprise Managed Users*https://github.com/ALCops/rulebook-engine/issues/56*'
    }

    It 'warns twice for a private site served away from the base URL' {
        $result = Get-PagesPreflightResult -StatusCode 200 -Body '{"build_type":"workflow","html_url":"https://upgraded-fiesta-x1.pages.github.io/","public":false}' -BaseUrl $baseUrl
        $result.Ok | Should-BeTrue
        $result.Private | Should-BeTrue
        $warnings = @($result.Warning)
        $warnings.Count | Should-Be 2
        $warnings[0] | Should-BeLikeString '*published privately*Settings > Pages (GitHub Pages visibility)*'
        $warnings[1] | Should-BeLikeString '*served at https://upgraded-fiesta-x1.pages.github.io, but baseUrl is https://contoso.github.io/rulebook*'
    }

    It 'gives HtmlUrl null for an answer without html_url and for a failed answer' {
        (Get-PagesPreflightResult -StatusCode 200 -Body '{"build_type":"workflow"}' -BaseUrl $baseUrl).HtmlUrl | Should-BeNull
        $failed = Get-PagesPreflightResult -StatusCode 404 -Body '{"message":"Not Found"}'
        $failed.HtmlUrl | Should-BeNull
        $failed.Private | Should-BeFalse
    }

    It 'maps <Name>' -ForEach @(
        @{ Name = 'a branch-built site'; Status = 200; Body = '{"build_type":"legacy","html_url":"https://contoso.github.io/rulebook/"}'; Message = "*build_type 'legacy'*Source to 'GitHub Actions'*https://github.com/Contoso/Rulebook/settings/pages*" }
        @{ Name = 'no site (404)'; Status = 404; Body = '{"message":"Not Found","status":"404"}'; Message = "*not enabled*Source 'GitHub Actions'*must be public*Pages creation*never creates*" }
        @{ Name = 'the plan gate'; Status = 422; Body = '{"message":"Your current plan does not support GitHub Pages for this repository.","status":"422"}'; Message = '*Make the repository public*upgrade*publish.target dist-repo.' }
        @{ Name = 'the organization policy'; Status = 422; Body = '{"message":"GitHub organization administrators disabled Pages creation.","status":"422"}'; Message = '*organization administrator*Member privileges > Pages creation*' }
        @{ Name = 'an exhausted rate limit (message)'; Status = 403; Body = '{"message":"API rate limit exceeded for installation.","status":"403"}'; Message = '*rate limit is exhausted*again later*' }
        @{ Name = 'a secondary rate limit (429)'; Status = 429; Body = '{"message":"You have exceeded a secondary rate limit."}'; Message = '*rate limit is exhausted*' }
        @{ Name = 'a token without pages permission'; Status = 403; Body = '{"message":"Resource not accessible by integration","status":"403"}'; Message = "*pages: write*id-token: write*" }
        @{ Name = 'any other status'; Status = 500; Body = 'oops'; Message = '*HTTP 500*' }
    ) {
        $result = Get-PagesPreflightResult -StatusCode $Status -Body $Body -BaseUrl $baseUrl -Repository 'Contoso/Rulebook'
        $result.Ok | Should-BeFalse
        $result.Message | Should-BeLikeString $Message
    }
}
