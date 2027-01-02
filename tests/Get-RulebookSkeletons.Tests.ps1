# Init script suite for WP06 (#8): scripts/Get-RulebookSkeletons.ps1 run in-process against a site staged by
# New-RulebookPublishStage from a copy of template/. Invoke-WebRequest is mocked without -ModuleName: the script is
# invoked with & from this file, so it resolves the command in this session state and finds the mock. The real HTTP
# path is exercised by the publish-action job in ci.yml, which serves the staged site with python3 -m http.server and
# runs the script as a plain download and with -RefreshInclude.

BeforeAll {
    # The docs, schema and script URLs follow the engine ref: clear what a runner step would set, restore it in AfterAll.
    . (Join-Path $PSScriptRoot 'Helpers' 'EngineRef.ps1')
    $script:savedEngineRef = Clear-EngineRefEnvironment
    $script:repoRoot = Split-Path -Parent $PSScriptRoot
    $script:entry = Join-Path $script:repoRoot 'scripts' 'Get-RulebookSkeletons.ps1'
    . (Join-Path $PSScriptRoot 'Helpers' 'RepoFixture.ps1')
    Import-Module (Join-Path $script:repoRoot 'modules' 'Rulebook.Generate.psd1') -Force
    Import-Module (Join-Path $script:repoRoot 'modules' 'Rulebook.Publish.psd1') -Force
    $script:baseUrl = 'https://contoso.github.io/rulebook'
    $script:utf8 = [System.Text.UTF8Encoding]::new($false)

    function Get-TestFolder {
        return Join-Path $TestDrive ([guid]::NewGuid().ToString('n').Substring(0, 12))
    }

    # The served site: every staged file by its URL, as bytes.
    $template = Get-TestFolder
    Copy-FixtureTree -Source (Join-Path $script:repoRoot 'template') -Destination $template
    $script:stage = Get-TestFolder
    $script:served = @{}
    foreach ($item in New-RulebookPublishStage -RepositoryRoot $template -BaseUrl $script:baseUrl -OutputPath $script:stage -Repository 'Contoso/Rulebook') {
        $script:served[$item.Url] = [System.IO.File]::ReadAllBytes($item.StagedFile)
    }

    function Invoke-Script {
        # Runs the script in-process; returns the result objects, the console lines and the warnings. Throws what
        # the script throws.
        param([hashtable]$Parameters)
        $output = @(& $script:entry @Parameters 6>&1 3>&1)
        return [pscustomobject]@{
            Result   = @($output | Where-Object { $_ -isnot [System.Management.Automation.InformationRecord] -and $_ -isnot [System.Management.Automation.WarningRecord] })
            Lines    = @($output | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { [string]$_.MessageData })
            Warnings = @($output | Where-Object { $_ -is [System.Management.Automation.WarningRecord] } | ForEach-Object { [string]$_.Message })
        }
    }

    function Get-StagedContent {
        param([string]$Path)
        return [System.IO.File]::ReadAllBytes((Join-Path $script:stage $Path))
    }

    function Test-SameContent {
        param([byte[]]$Left, [byte[]]$Right)
        return [System.Linq.Enumerable]::SequenceEqual($Left, $Right)
    }

    function Write-RawText {
        # Writes Text as UTF-8 exactly (no line-end normalization), with a byte order mark when asked.
        param([string]$Path, [string]$Text, [switch]$Bom)
        $parent = Split-Path -Parent $Path
        if (-not (Test-Path -LiteralPath $parent)) { [void](New-Item -ItemType Directory -Path $parent -Force) }
        [byte[]]$bytes = $utf8.GetBytes($Text)
        if ($Bom) { $bytes = [byte[]](0xEF, 0xBB, 0xBF) + $bytes }
        [System.IO.File]::WriteAllBytes($Path, $bytes)
        return $bytes
    }

    function Get-ServedInclude {
        # The includedRuleSets value text of a served skeleton, as the site spells it.
        param([string]$Name)
        $text = $utf8.GetString((Get-StagedContent "skeletons/$Name"))
        $null = $text -match '"includedRuleSets": (\[[^\r\n]*\])'
        return $Matches[1]
    }
}

AfterAll {
    Restore-EngineRefEnvironment -Saved $script:savedEngineRef
    Remove-Module Rulebook.Publish, Rulebook.Generate, Rulebook.Common -ErrorAction SilentlyContinue
}

Describe 'Get-RulebookSkeletons.ps1' {
    BeforeEach {
        # A copy per test, so a test can remove or replace a URL.
        $script:siteResponses = @{}
        foreach ($url in $script:served.Keys) { $script:siteResponses[$url] = $script:served[$url] }
        # The mock body runs while the script runs, so $script: inside it is the script's own scope; it reads
        # $siteResponses unqualified, which dynamic scoping resolves to this file's variable (the script has none).
        Mock Invoke-WebRequest {
            $body = $siteResponses[[string]$Uri]
            if ($body -is [scriptblock]) { return & $body }
            if ($null -eq $body) { return [pscustomobject]@{ StatusCode = 404; Content = [byte[]][System.Text.Encoding]::UTF8.GetBytes('Not Found') } }
            return [pscustomobject]@{ StatusCode = 200; Content = [byte[]]$body }
        }
    }

    It 'reaches the mock from a script invoked with &' {
        $null = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = (Get-TestFolder) }
        Should-Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { [string]$Uri -eq "$baseUrl/rulebook.json" }
    }

    It 'writes one file per stage with the bytes of the published skeleton' {
        $folder = Get-TestFolder
        $null = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder }
        $names = @(Get-ChildItem -LiteralPath $folder -File | ForEach-Object Name)
        [System.Array]::Sort($names, [System.StringComparer]::Ordinal)
        $names | Should-BeCollection @('ci.ruleset.json', 'default.ruleset.json', 'vnext.ruleset.json')
        foreach ($stage in 'default', 'ci', 'vnext') {
            $written = [System.IO.File]::ReadAllBytes((Join-Path $folder "$stage.ruleset.json"))
            Test-SameContent $written (Get-StagedContent "skeletons/strict.$stage.ruleset.json") | Should-BeTrue -Because $stage
            $include = (ConvertFrom-Json -InputObject $utf8.GetString($written)).includedRuleSets[0].path
            $include | Should-BeLikeString "$baseUrl/rulesets/strict*"
        }
        ((ConvertFrom-Json -InputObject $utf8.GetString([System.IO.File]::ReadAllBytes((Join-Path $folder 'ci.ruleset.json')))).includedRuleSets[0].path) | Should-Be "$baseUrl/rulesets/strict.ci.ruleset.json"
    }

    It 'resolves the level <Level> by slug or name and accepts a trailing slash on the base URL' -ForEach @(
        @{ Level = 'Strict'; Base = 'https://contoso.github.io/rulebook' }
        @{ Level = 'STRICT'; Base = 'https://contoso.github.io/rulebook' }
        @{ Level = 'strict'; Base = 'https://contoso.github.io/rulebook/' }
    ) {
        $folder = Get-TestFolder
        $run = Invoke-Script @{ BaseUrl = $Base; Level = $Level; OutputPath = $folder }
        @($run.Result | ForEach-Object Url) | Should-BeCollection @("$baseUrl/skeletons/strict.default.ruleset.json", "$baseUrl/skeletons/strict.ci.ruleset.json", "$baseUrl/skeletons/strict.vnext.ruleset.json")
        $run.Warnings | Should-BeCollection @()
    }

    It 'rejects a level the site does not publish before any skeleton request' {
        $folder = Get-TestFolder
        { Invoke-Script @{ BaseUrl = $baseUrl; Level = 'paranoid'; OutputPath = $folder } } | Should-Throw -ExceptionMessage "Level 'paranoid' is not published at $baseUrl. Published levels: essential, recommended, strict, complete (use the slug or the name)."
        Should-Invoke Invoke-WebRequest -Times 1 -Exactly
        Should-Invoke Invoke-WebRequest -Times 0 -Exactly -ParameterFilter { [string]$Uri -like '*/skeletons/*' }
        Test-Path -LiteralPath $folder | Should-BeFalse
    }

    It 'explains a missing rulebook.json and requests no skeleton' {
        $script:siteResponses.Remove("$baseUrl/rulebook.json")
        { Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = (Get-TestFolder) } } | Should-Throw -ExceptionMessage "$baseUrl/rulebook.json is missing*Publish workflow*"
        Should-Invoke Invoke-WebRequest -Times 0 -Exactly -ParameterFilter { [string]$Uri -like '*/skeletons/*' }
    }

    It 'refuses a redirect of the manifest and names its target' {
        $script:siteResponses["$baseUrl/rulebook.json"] = {
            $headers = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.IEnumerable[string]]]::new()
            $headers['Location'] = [string[]]@('https://rules.contoso.com/rulebook.json')
            [pscustomobject]@{ StatusCode = 301; Content = ''; Headers = $headers }
        }
        { Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = (Get-TestFolder) } } | Should-Throw -ExceptionMessage '*redirect (HTTP 301) to https://rules.contoso.com/rulebook.json*does not follow redirects*'
        Should-Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $MaximumRedirection -eq 0 -and $SkipHttpErrorCheck -and $TimeoutSec -eq 15 }
    }

    It 'refuses to overwrite an existing file without -Force and overwrites all with it' {
        $folder = Get-TestFolder
        $existing = Join-Path $folder 'ci.ruleset.json'
        Write-FixtureText -Path $existing -Text '{ "name": "mine", "rules": [ { "id": "AA0137", "action": "None" } ] }'
        $before = [System.IO.File]::ReadAllBytes($existing)
        { Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder } } | Should-Throw -ExceptionMessage '*ci.ruleset.json*Use -RefreshInclude*keep your rules, or -Force to overwrite them (your project exceptions*'
        Test-SameContent ([System.IO.File]::ReadAllBytes($existing)) $before | Should-BeTrue
        @(Get-ChildItem -LiteralPath $folder -File).Count | Should-Be 1
        Should-Invoke Invoke-WebRequest -Times 0 -Exactly -ParameterFilter { [string]$Uri -like '*/skeletons/*' }
        $null = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; Force = $true }
        @(Get-ChildItem -LiteralPath $folder -File).Count | Should-Be 3
        Test-SameContent ([System.IO.File]::ReadAllBytes($existing)) (Get-StagedContent 'skeletons/strict.ci.ruleset.json') | Should-BeTrue
    }

    It 'writes nothing when one skeleton is missing' {
        $script:siteResponses.Remove("$baseUrl/skeletons/strict.vnext.ruleset.json")
        $folder = Get-TestFolder
        { Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder } } | Should-Throw -ExceptionMessage "Nothing was written. $baseUrl/skeletons/strict.vnext.ruleset.json answers with HTTP 404."
        Test-Path -LiteralPath $folder | Should-BeFalse
    }

    It 'writes the bytes as served: byte order mark, CRLF and non-ASCII text included' {
        $script:siteResponses["$baseUrl/rulebook.json"] = $utf8.GetBytes('{ "baseUrl": "' + $baseUrl + '", "levels": [ { "name": "Strict", "slug": "strict" } ], "stages": [ { "name": "default", "slug": "default" } ], "rules": [] }')
        $name = 'Rulebook Stra' + [char]0x00DF + 'e / default'
        $text = "{`r`n  `"name`": `"$name`",`r`n  `"includedRuleSets`": [ { `"action`": `"Default`", `"path`": `"$baseUrl/rulesets/strict.ruleset.json`" } ],`r`n  `"rules`": []`r`n}`r`n"
        [byte[]]$body = [byte[]](0xEF, 0xBB, 0xBF) + $utf8.GetBytes($text)
        $script:siteResponses["$baseUrl/skeletons/strict.default.ruleset.json"] = $body
        $folder = Get-TestFolder
        $run = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder }
        Test-SameContent ([System.IO.File]::ReadAllBytes((Join-Path $folder 'default.ruleset.json'))) $body | Should-BeTrue
        $run.Result[0].Bytes | Should-Be $body.Length
    }

    It 'writes a skeleton without rules, as the engine publishes it, and one with the empty rules array of older sites (#65)' {
        $current = ConvertFrom-Json -InputObject $utf8.GetString((Get-StagedContent 'skeletons/strict.ci.ruleset.json')) -AsHashtable
        $current.Contains('rules') | Should-BeFalse
        $older = "{ `"name`": `"Rulebook Strict / default`", `"includedRuleSets`": [ { `"action`": `"Default`", `"path`": `"$baseUrl/rulesets/strict.ruleset.json`" } ], `"rules`": [] }`n"
        $script:siteResponses["$baseUrl/skeletons/strict.default.ruleset.json"] = $utf8.GetBytes($older)
        $folder = Get-TestFolder
        $run = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder }
        $run.Result.Count | Should-Be 3
        Test-SameContent ([System.IO.File]::ReadAllBytes((Join-Path $folder 'ci.ruleset.json'))) (Get-StagedContent 'skeletons/strict.ci.ruleset.json') | Should-BeTrue
        [System.IO.File]::ReadAllText((Join-Path $folder 'default.ruleset.json')) | Should-Be $older
    }

    It 'warns when the site was published with another baseUrl and still writes the files' {
        $folder = Get-TestFolder
        $local = 'http://127.0.0.1:8787'
        foreach ($url in @($script:served.Keys)) { $script:siteResponses[$url.Replace($baseUrl, $local)] = $script:served[$url] }
        $run = Invoke-Script @{ BaseUrl = $local; Level = 'strict'; OutputPath = $folder }
        $run.Warnings.Count | Should-Be 3
        $run.Warnings[0] | Should-BeLikeString "*published with baseUrl $baseUrl, not $local*compiler will fetch $baseUrl/rulesets/strict.ruleset.json*"
        @(Get-ChildItem -LiteralPath $folder -File).Count | Should-Be 3
    }

    It 'prints the settings relative to the current folder, run from the AL project root <Name>' -ForEach @(
        @{ Name = 'MyApp with the default output'; OutputPath = $null; Setting = '.rulebook/default.ruleset.json' }
        @{ Name = 'MyApp with -OutputPath .'; OutputPath = '.'; Setting = 'default.ruleset.json' }
        @{ Name = 'MyApp with -OutputPath tools/.rulebook'; OutputPath = 'tools/.rulebook'; Setting = 'tools/.rulebook/default.ruleset.json' }
    ) {
        $project = Join-Path (Get-TestFolder) 'MyApp'
        [void](New-Item -ItemType Directory -Path $project)
        $parameters = @{ BaseUrl = $baseUrl; Level = 'strict' }
        if ($OutputPath) { $parameters.OutputPath = $OutputPath }
        Push-Location -LiteralPath $project
        try {
            $run = Invoke-Script $parameters
        } finally {
            Pop-Location
        }
        $text = $run.Lines -join "`n"
        $text | Should-MatchString ([regex]::Escape('Settings paths are relative to the current folder; run the script from the AL project root (the folder with app.json).'))
        $text | Should-MatchString ([regex]::Escape("`"al.ruleSetPath`": `"$Setting`""))
        $text | Should-NotMatchString '\\'
        @(Get-ChildItem -LiteralPath $project -Recurse -Filter '*.tmp').Count | Should-Be 0
    }

    It 'names the URL when the connection fails' {
        $script:siteResponses["$baseUrl/rulebook.json"] = { throw [System.Net.Http.HttpRequestException]::new('No connection could be made because the target machine actively refused it.') }
        { Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = (Get-TestFolder) } } | Should-Throw -ExceptionMessage "Cannot read $baseUrl/rulebook.json: No connection could be made*"
    }

    It 'refuses a skeleton whose include is not the endpoint of its level and stage' {
        $text = $utf8.GetString($script:served["$baseUrl/skeletons/strict.ci.ruleset.json"]).Replace('rulesets/strict.ci.ruleset.json', 'rulesets/recommended.ci.ruleset.json')
        $script:siteResponses["$baseUrl/skeletons/strict.ci.ruleset.json"] = $utf8.GetBytes($text)
        $folder = Get-TestFolder
        { Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder } } | Should-Throw -ExceptionMessage "Nothing was written. $baseUrl/skeletons/strict.ci.ruleset.json includes $baseUrl/rulesets/recommended.ci.ruleset.json, but the skeleton of level strict and stage ci must include $baseUrl/rulesets/strict.ci.ruleset.json*wrong or stale*"
        Test-Path -LiteralPath $folder | Should-BeFalse
    }

    It 'compares the scheme and host of the base URL case-insensitively and does not warn' {
        $run = Invoke-Script @{ BaseUrl = 'HTTPS://Contoso.GitHub.io/rulebook'; Level = 'strict'; OutputPath = (Get-TestFolder) }
        $run.Warnings | Should-BeCollection @()
        $run.Result.Count | Should-Be 3
    }

    It 'still warns when the path of the base URL differs in case' {
        $local = 'https://contoso.github.io/Rulebook'
        foreach ($url in @($script:served.Keys)) { $script:siteResponses[$url.Replace($baseUrl, $local)] = $script:served[$url] }
        $run = Invoke-Script @{ BaseUrl = $local; Level = 'strict'; OutputPath = (Get-TestFolder) }
        $run.Warnings.Count | Should-Be 3
    }

    It 'refuses with -Force a target that is <Name> before writing any file' -ForEach @(
        @{ Name = 'a folder'; Message = '*No file was written.*ci.ruleset.json is a folder, not a file.' }
        @{ Name = 'read-only'; Message = '*No file was written.*ci.ruleset.json is read-only.' }
    ) {
        $folder = Get-TestFolder
        $target = Join-Path $folder 'ci.ruleset.json'
        if ($Name -eq 'a folder') {
            [void](New-Item -ItemType Directory -Path $target -Force)
        } else {
            Write-FixtureText -Path $target -Text '{}'
            (Get-Item -LiteralPath $target).IsReadOnly = $true
        }
        try {
            { Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; Force = $true } } | Should-Throw -ExceptionMessage $Message
            Test-Path -LiteralPath (Join-Path $folder 'default.ruleset.json') | Should-BeFalse
        } finally {
            if ($Name -eq 'read-only') { (Get-Item -LiteralPath $target).IsReadOnly = $false }
        }
    }

    It 'refuses an include that points at another site' {
        $text = $utf8.GetString($script:served["$baseUrl/skeletons/strict.ci.ruleset.json"]).Replace("$baseUrl/rulesets/", 'https://elsewhere.example.com/rulesets/')
        $script:siteResponses["$baseUrl/skeletons/strict.ci.ruleset.json"] = $utf8.GetBytes($text)
        $folder = Get-TestFolder
        { Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder } } | Should-Throw -ExceptionMessage "Nothing was written. $baseUrl/skeletons/strict.ci.ruleset.json includes https://elsewhere.example.com/rulesets/strict.ci.ruleset.json, which points at another site than $baseUrl; the skeleton was not written."
        Test-Path -LiteralPath $folder | Should-BeFalse
    }

    It 'accepts the include Get-EndpointFileName of the engine names, for every level and stage of the template' {
        # The script keeps its own copy of the endpoint name rule; this pins it to Rulebook.Generate.
        $inputs = Read-RulebookInputs -RepositoryRoot (Join-Path $repoRoot 'template')
        foreach ($level in $inputs.Levels) {
            foreach ($stage in $inputs.Stages) {
                $endpoint = "$baseUrl/rulesets/$(Get-EndpointFileName -Level $level.Slug -Stage $stage.Slug)"
                $body = "{ `"name`": `"x`", `"includedRuleSets`": [ { `"action`": `"Default`", `"path`": `"$endpoint`" } ], `"rules`": [] }`n"
                $script:siteResponses["$baseUrl/skeletons/$($level.Slug).$($stage.Slug).ruleset.json"] = $utf8.GetBytes($body)
            }
            $run = Invoke-Script @{ BaseUrl = $baseUrl; Level = $level.Slug; OutputPath = (Get-TestFolder) }
            $run.Result.Count | Should-Be $inputs.Stages.Count -Because $level.Slug
        }
    }

    It 'refuses a manifest whose <Name>' -ForEach @(
        @{ Name = 'stage slug is a path'; Json = '{ "levels": [ { "name": "Strict", "slug": "strict" } ], "stages": [ { "name": "x", "slug": "../x" } ] }'; Message = "*is not a Rulebook manifest: 'stages' has the slug '../x'*" }
        @{ Name = 'levels are missing'; Json = '{ "stages": [ { "name": "default", "slug": "default" } ] }'; Message = "*is not a Rulebook manifest: 'levels' is missing*" }
        @{ Name = 'entry has no slug'; Json = '{ "levels": [ { "name": "Strict" } ], "stages": [ { "name": "default", "slug": "default" } ] }'; Message = "*is not a Rulebook manifest: every entry of 'levels' needs a name and a slug*" }
        @{ Name = 'body is not JSON'; Json = '<html></html>'; Message = '*is not a Rulebook manifest*' }
    ) {
        $script:siteResponses["$baseUrl/rulebook.json"] = $utf8.GetBytes($Json)
        $folder = Get-TestFolder
        { Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder } } | Should-Throw -ExceptionMessage $Message
        Test-Path -LiteralPath $folder | Should-BeFalse
        Should-Invoke Invoke-WebRequest -Times 0 -Exactly -ParameterFilter { [string]$Uri -like '*/skeletons/*' }
    }

    It 'writes .rulebook/ in the current location by default and prints the settings for each stage' {
        $project = Get-TestFolder
        [void](New-Item -ItemType Directory -Path $project)
        Push-Location -LiteralPath $project
        try {
            $run = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'recommended' }
        } finally {
            Pop-Location
        }
        foreach ($stage in 'default', 'ci', 'vnext') { Test-Path -LiteralPath (Join-Path $project '.rulebook' "$stage.ruleset.json") -PathType Leaf | Should-BeTrue }
        @($run.Result | ForEach-Object Stage) | Should-BeCollection @('default', 'ci', 'vnext')
        $run.Result[1].File | Should-Be (Join-Path $project '.rulebook' 'ci.ruleset.json')
        $run.Result[1].Url | Should-Be "$baseUrl/skeletons/recommended.ci.ruleset.json"
        $text = $run.Lines -join "`n"
        $text | Should-MatchString ([regex]::Escape(".rulebook/ci.ruleset.json <- $baseUrl/skeletons/recommended.ci.ruleset.json"))
        $text | Should-MatchString ([regex]::Escape('"al.ruleSetPath": ".rulebook/default.ruleset.json"'))
        $text | Should-MatchString ([regex]::Escape('"rulesetFile": ".rulebook/ci.ruleset.json", "enableExternalRulesets": true'))
        $text | Should-MatchString ([regex]::Escape('.github/NextMajor.settings.json: "rulesetFile": ".rulebook/vnext.ruleset.json"'))
        $text | Should-MatchString ([regex]::Escape('https://github.com/ALCops/rulebook/blob/main/docs/al-project.md'))
    }

    It 'links the user page on the template ref of -Ref <Ref>: <Expected>' -ForEach @(
        @{ Ref = 'main'; Expected = 'preview' }
        @{ Ref = 'v2'; Expected = 'main' }
        @{ Ref = 'v1.0.0-beta.3'; Expected = 'v1.0.0-beta.3' }
        @{ Ref = '0123456789abcdef0123456789abcdef01234567'; Expected = 'main' }
    ) {
        $run = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = (Get-TestFolder); Ref = $Ref }
        $text = $run.Lines -join "`n"
        $text | Should-MatchString ([regex]::Escape("https://github.com/ALCops/rulebook/blob/$Expected/docs/al-project.md"))
    }

    It 'defaults -Ref to the major of the top heading of RELEASENOTES.md' {
        # The default is the literal current major (D52), raised by hand at a major: this guard fails until it is.
        $heading = @(Get-Content -LiteralPath (Join-Path $script:repoRoot 'RELEASENOTES.md') | Where-Object { $_ -like '## *' })[0]
        $heading | Should-MatchString '^## v(\d+)\.\d+\.\d+'
        $null = $heading -match '^## v(\d+)\.'
        $major = 'v' + $Matches[1]
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:entry, [ref]$tokens, [ref]$parseErrors)
        $parameter = @($ast.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'Ref' })
        $parameter.Count | Should-Be 1
        $parameter[0].DefaultValue.Value | Should-Be $major
    }

    It 'accepts http for the loopback host <Value>' -ForEach @(
        @{ Value = 'http://127.0.0.1:8787' }
        @{ Value = 'http://localhost:8787/site' }
        @{ Value = 'http://[::1]:8787' }
    ) {
        foreach ($url in @($script:served.Keys)) { $script:siteResponses[$url.Replace($baseUrl, $Value)] = $script:served[$url] }
        $run = Invoke-Script @{ BaseUrl = $Value; Level = 'strict'; OutputPath = (Get-TestFolder) }
        $run.Result.Count | Should-Be 3
    }

    It 'rejects the base URL <Value> before any request' -ForEach @(
        @{ Value = 'http://contoso.github.io/rulebook' }
        @{ Value = 'http://127.0.0.2/rulebook' }
        @{ Value = 'ftp://contoso.github.io/rulebook' }
        @{ Value = 'contoso.github.io/rulebook' }
        @{ Value = 'https://contoso.github.io/rulebook?v=1' }
        @{ Value = 'https://contoso.github.io/rule book' }
    ) {
        { Invoke-Script @{ BaseUrl = $Value; Level = 'strict'; OutputPath = (Get-TestFolder) } } | Should-Throw -ExceptionMessage '-BaseUrl must be the address of the published Rulebook site, for example https://contoso.github.io/rulebook (https; http only for 127.0.0.1, localhost or [[]::1]; no query or fragment)*'
        Should-Invoke Invoke-WebRequest -Times 0 -Exactly
    }

    Context '-RefreshInclude (#64)' {
        It 'replaces only includedRuleSets and keeps the rules, the key order, the formatting, CRLF and the byte order mark' {
            $folder = Get-TestFolder
            $old = '[ { "action": "Default", "path": "https://old.example.com/rulebook/rulesets/recommended.ci.ruleset.json" } ]'
            $before = "{`r`n    `"name`": `"My app / CI`",`r`n    `"rules`": [`r`n        { `"id`": `"AA0137`", `"action`": `"None`", `"justification`": `"Stra" + [char]0x00DF + "e`" }`r`n    ],`r`n    `"includedRuleSets`": $old,`r`n    `"x-team`": true`r`n}`r`n"
            $null = Write-RawText -Path (Join-Path $folder 'ci.ruleset.json') -Text $before -Bom
            $run = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; RefreshInclude = $true }
            $expected = [byte[]](0xEF, 0xBB, 0xBF) + $utf8.GetBytes($before.Replace($old, (Get-ServedInclude 'strict.ci.ruleset.json')))
            $written = [System.IO.File]::ReadAllBytes((Join-Path $folder 'ci.ruleset.json'))
            Test-SameContent $written $expected | Should-BeTrue
            $utf8.GetString($written) | Should-MatchString ([regex]::Escape("`"path`": `"$baseUrl/rulesets/strict.ci.ruleset.json`""))
            @($run.Result | ForEach-Object Action) | Should-BeCollection @('Written', 'Refreshed', 'Written')
            $run.Result[1].Bytes | Should-Be $expected.Length
            ($run.Lines -join "`n") | Should-MatchString ([regex]::Escape("ci.ruleset.json: includedRuleSets <- $baseUrl/skeletons/strict.ci.ruleset.json (rules and the other keys kept)"))
            # The files that did not exist are plain downloads.
            Test-SameContent ([System.IO.File]::ReadAllBytes((Join-Path $folder 'default.ruleset.json'))) (Get-StagedContent 'skeletons/strict.default.ruleset.json') | Should-BeTrue
            @(Get-ChildItem -LiteralPath $folder -Filter '*.tmp').Count | Should-Be 0
        }

        It 'does not write a file whose include is already the one of the skeleton' {
            $folder = Get-TestFolder
            foreach ($stage in 'default', 'ci', 'vnext') {
                $text = $utf8.GetString((Get-StagedContent "skeletons/strict.$stage.ruleset.json")).Replace("`n}", ",`n  `"rules`": [ { `"id`": `"AA0137`", `"action`": `"None`" } ]`n}")
                $null = Write-RawText -Path (Join-Path $folder "$stage.ruleset.json") -Text $text
            }
            $stamp = [datetime]::new(2020, 1, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
            foreach ($file in Get-ChildItem -LiteralPath $folder -File) { $file.LastWriteTimeUtc = $stamp }
            $run = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; RefreshInclude = $true }
            @($run.Result | ForEach-Object Action) | Should-BeCollection @('Unchanged', 'Unchanged', 'Unchanged')
            foreach ($file in Get-ChildItem -LiteralPath $folder -File) { $file.LastWriteTimeUtc | Should-Be $stamp }
            ($run.Lines -join "`n") | Should-MatchString ([regex]::Escape("default.ruleset.json: includedRuleSets is already the one of $baseUrl/skeletons/strict.default.ruleset.json; not written"))
        }

        It 'adds includedRuleSets as the first key of a file without one and keeps comments and a trailing comma' {
            $folder = Get-TestFolder
            $before = "{`n  // our exceptions`n  `"rules`": [ { `"id`": `"AA0137`", `"action`": `"None`" }, ],`n}`n"
            $null = Write-RawText -Path (Join-Path $folder 'vnext.ruleset.json') -Text $before
            $null = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; RefreshInclude = $true }
            $expected = "{`n  // our exceptions`n  `"includedRuleSets`": $(Get-ServedInclude 'strict.vnext.ruleset.json'),`n  `"rules`": [ { `"id`": `"AA0137`", `"action`": `"None`" }, ],`n}`n"
            [System.IO.File]::ReadAllText((Join-Path $folder 'vnext.ruleset.json')) | Should-Be $expected
        }

        It 'keeps the comments, the line ends and the byte order mark of an object without keys (<Name>)' -ForEach @(
            @{ Name = 'on their own line'; Before = "{`r`n  // `"rules`": [ { `"id`": `"AA0137`" } ]`r`n}`r`n"; Head = "{`r`n  "; Tail = "`r`n  // `"rules`": [ { `"id`": `"AA0137`" } ]`r`n}`r`n" }
            @{ Name = 'after the brace'; Before = "{ /* later */ }"; Head = '{ '; Tail = ' /* later */ }' }
            @{ Name = 'before the object'; Before = "// header comment`n{}`n"; Head = "// header comment`n{ "; Tail = "}`n" }
            @{ Name = 'after the object'; Before = "{} // old exceptions: AA0137`n"; Head = '{ '; Tail = "} // old exceptions: AA0137`n" }
        ) {
            $folder = Get-TestFolder
            $path = Join-Path $folder 'ci.ruleset.json'
            $null = Write-RawText -Path $path -Text $Before -Bom
            $run = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; RefreshInclude = $true }
            $run.Result[1].Action | Should-Be 'Refreshed'
            $expected = [byte[]](0xEF, 0xBB, 0xBF) + $utf8.GetBytes($Head + '"includedRuleSets": ' + (Get-ServedInclude 'strict.ci.ruleset.json') + $Tail)
            $written = [System.IO.File]::ReadAllBytes($path)
            Test-SameContent $written $expected | Should-BeTrue
            (ConvertFrom-Json -InputObject $utf8.GetString($written, 3, $written.Length - 3) -AsHashtable).Count | Should-Be 1
        }

        It 'does not write a file whose include is right but spread over several lines' {
            $folder = Get-TestFolder
            $path = Join-Path $folder 'ci.ruleset.json'
            $before = Write-RawText -Path $path -Text "{`n  `"includedRuleSets`": [`n    {`n      `"path`": `"$baseUrl/rulesets/strict.ci.ruleset.json`",`n      `"action`": `"Default`"`n    }`n  ]`n}`n"
            $run = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; RefreshInclude = $true }
            $run.Result[1].Action | Should-Be 'Unchanged'
            $run.Result[1].Bytes | Should-Be $before.Length
            Test-SameContent ([System.IO.File]::ReadAllBytes($path)) $before | Should-BeTrue
        }

        It 'refreshes an include whose <Key> is an array with the right value' -ForEach @(
            @{ Key = 'path' }
            @{ Key = 'action' }
        ) {
            $folder = Get-TestFolder
            $path = Join-Path $folder 'ci.ruleset.json'
            $right = Get-ServedInclude 'strict.ci.ruleset.json'
            $null = Write-RawText -Path $path -Text ('{ "includedRuleSets": ' + ($right -replace "(`"$Key`": )(`"[^`"]*`")", '$1[ $2 ]') + ' }')
            $run = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; RefreshInclude = $true }
            $run.Result[1].Action | Should-Be 'Refreshed'
            [System.IO.File]::ReadAllText($path) | Should-Be ('{ "includedRuleSets": ' + $right + ' }')
        }

        It 'finds the include in a file with <Name>' -ForEach @(
            @{ Name = 'quotes, brackets and backslashes inside strings'; Key = 'includedRuleSets'; Rules = '[ { "id": "AA0137", "action": "None", "justification": "a \"quoted\" ] } , [ { // no comment C:\\" } ]' }
            @{ Name = 'a nested key and a value of the same name'; Key = 'includedRuleSets'; Rules = '[ { "id": "includedRuleSets", "includedRuleSets": [ 1, 2 ] } ]' }
            @{ Name = 'the key spelled with a JSON escape'; Key = 'included\u0052uleSets'; Rules = '[ { "id": "AA0137", "action": "None" } ]' }
        ) {
            $folder = Get-TestFolder
            $path = Join-Path $folder 'ci.ruleset.json'
            $head = "{`n  `"name`": `"includedRuleSets`",`n  `"rules`": $Rules,`n  `"$Key`": "
            $null = Write-RawText -Path $path -Text ($head + "[ { `"action`": `"Default`", `"path`": `"https://old.example.com/a].json`" } ]`n}`n")
            $null = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; RefreshInclude = $true }
            [System.IO.File]::ReadAllText($path) | Should-Be ($head + (Get-ServedInclude 'strict.ci.ruleset.json') + "`n}`n")
        }

        It 'writes a multi-line include of the site in the line ends of the file (<Name>)' -ForEach @(
            @{ Name = 'LF site, CRLF file'; Site = "`n"; File = "`r`n" }
            @{ Name = 'CRLF site, LF file'; Site = "`r`n"; File = "`n" }
        ) {
            $include = "[`n    { `"action`": `"Default`", `"path`": `"$baseUrl/rulesets/strict.ci.ruleset.json`" }`n  ]"
            $script:siteResponses["$baseUrl/skeletons/strict.ci.ruleset.json"] = $utf8.GetBytes("{`n  `"name`": `"x`",`n  `"includedRuleSets`": $include`n}`n".Replace("`n", $Site))
            $folder = Get-TestFolder
            $path = Join-Path $folder 'ci.ruleset.json'
            $before = "{`n  `"includedRuleSets`": [],`n  `"rules`": [ { `"id`": `"AA0137`", `"action`": `"None`" } ]`n}`n"
            $null = Write-RawText -Path $path -Text $before.Replace("`n", $File)
            $null = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; RefreshInclude = $true }
            [System.IO.File]::ReadAllText($path) | Should-Be $before.Replace('[],', "$include,").Replace("`n", $File)
        }

        It 'refuses a folder in the place of a file before any skeleton request (<Name>)' -ForEach @(
            @{ Name = 'with -RefreshInclude'; Switches = @{ RefreshInclude = $true } }
            @{ Name = 'with -Force'; Switches = @{ Force = $true } }
            @{ Name = 'without a switch'; Switches = @{} }
        ) {
            $folder = Get-TestFolder
            [void](New-Item -ItemType Directory -Path (Join-Path $folder 'ci.ruleset.json') -Force)
            { Invoke-Script (@{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder } + $Switches) } | Should-Throw -ExceptionMessage 'No file was written. *ci.ruleset.json is a folder, not a file.'
            Should-Invoke Invoke-WebRequest -Times 0 -Exactly -ParameterFilter { [string]$Uri -like '*/skeletons/*' }
        }

        It 'writes the skeleton over an empty object and replaces an empty include array' {
            $folder = Get-TestFolder
            $null = Write-RawText -Path (Join-Path $folder 'default.ruleset.json') -Text "{ }`n"
            $null = Write-RawText -Path (Join-Path $folder 'ci.ruleset.json') -Text "{`"includedRuleSets`":[],`"rules`":[{`"id`":`"AA0137`",`"action`":`"None`"}]}"
            $run = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; RefreshInclude = $true }
            Test-SameContent ([System.IO.File]::ReadAllBytes((Join-Path $folder 'default.ruleset.json'))) (Get-StagedContent 'skeletons/strict.default.ruleset.json') | Should-BeTrue
            $run.Result[0].Action | Should-Be 'Written'
            [System.IO.File]::ReadAllText((Join-Path $folder 'ci.ruleset.json')) | Should-Be "{`"includedRuleSets`":$(Get-ServedInclude 'strict.ci.ruleset.json'),`"rules`":[{`"id`":`"AA0137`",`"action`":`"None`"}]}"
        }

        It 'refuses an existing file that <Name> before any skeleton request and writes nothing' -ForEach @(
            @{ Name = 'is not JSON'; Text = '{ "rules": [ '; Message = '*ci.ruleset.json cannot be refreshed: it is not valid JSON*Fix the file*' }
            @{ Name = 'has an array root'; Text = '[ ]'; Message = '*ci.ruleset.json cannot be refreshed: its root is not a JSON object.' }
            @{ Name = 'has two includes'; Text = '{ "includedRuleSets": [ { "action": "Default", "path": "a.ruleset.json" }, { "action": "Default", "path": "b.ruleset.json" } ] }'; Message = '*ci.ruleset.json cannot be refreshed: it has 2 entries in includedRuleSets*Edit the include by hand.' }
            @{ Name = 'has an include that is not an array'; Text = '{ "includedRuleSets": "x" }'; Message = '*ci.ruleset.json cannot be refreshed: its includedRuleSets is not an array.' }
            @{ Name = 'spells the key in another case'; Text = '{ "IncludedRuleSets": [] }'; Message = '*ci.ruleset.json cannot be refreshed: it has the key IncludedRuleSets; rename it to includedRuleSets.' }
            @{ Name = 'is not UTF-8'; Text = $null; Message = '*ci.ruleset.json cannot be refreshed: it cannot be read as UTF-8 text*' }
        ) {
            $folder = Get-TestFolder
            $path = Join-Path $folder 'ci.ruleset.json'
            [void](New-Item -ItemType Directory -Path $folder)
            if ($null -eq $Text) { [System.IO.File]::WriteAllBytes($path, [byte[]](0x7B, 0x22, 0xFF, 0x22, 0x3A, 0x31, 0x7D)) } else { $null = Write-RawText -Path $path -Text $Text }
            $before = [System.IO.File]::ReadAllBytes($path)
            { Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; RefreshInclude = $true } } | Should-Throw -ExceptionMessage "Nothing was written. $Message"
            Test-SameContent ([System.IO.File]::ReadAllBytes($path)) $before | Should-BeTrue
            @(Get-ChildItem -LiteralPath $folder).Count | Should-Be 1
            Should-Invoke Invoke-WebRequest -Times 0 -Exactly -ParameterFilter { [string]$Uri -like '*/skeletons/*' }
        }

        It 'writes nothing when a skeleton fails, also with existing files to refresh' {
            $folder = Get-TestFolder
            $before = Write-RawText -Path (Join-Path $folder 'ci.ruleset.json') -Text "{ `"includedRuleSets`": [], `"rules`": [ { `"id`": `"AA0137`", `"action`": `"None`" } ] }`n"
            $script:siteResponses.Remove("$baseUrl/skeletons/strict.vnext.ruleset.json")
            { Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; RefreshInclude = $true } } | Should-Throw -ExceptionMessage "Nothing was written. $baseUrl/skeletons/strict.vnext.ruleset.json answers with HTTP 404."
            Test-SameContent ([System.IO.File]::ReadAllBytes((Join-Path $folder 'ci.ruleset.json'))) $before | Should-BeTrue
            @(Get-ChildItem -LiteralPath $folder).Count | Should-Be 1
        }
    }

    Context '-WhatIf (#64)' {
        It 'downloads and checks every skeleton, lists each file it would write and writes nothing' {
            $folder = Join-Path (Get-TestFolder) '.rulebook'
            $transcript = Join-Path $TestDrive "whatif-$([guid]::NewGuid().ToString('n')).txt"
            $null = Start-Transcript -LiteralPath $transcript
            try {
                $run = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; WhatIf = $true }
            } finally {
                $null = Stop-Transcript
            }
            Test-Path -LiteralPath $folder | Should-BeFalse
            Test-Path -LiteralPath (Split-Path -Parent $folder) | Should-BeFalse
            $run.Result | Should-BeCollection @()
            Should-Invoke Invoke-WebRequest -Times 3 -Exactly -ParameterFilter { [string]$Uri -like '*/skeletons/*' }
            $text = Get-Content -LiteralPath $transcript -Raw
            foreach ($stage in 'default', 'ci', 'vnext') {
                $text | Should-MatchString ([regex]::Escape("What if: Performing the operation `"Write $baseUrl/skeletons/strict.$stage.ruleset.json`" on target `"")) -Because $stage
            }
        }

        It 'lists the refresh of an existing file and leaves it as it is' {
            $folder = Get-TestFolder
            $before = Write-RawText -Path (Join-Path $folder 'ci.ruleset.json') -Text "{ `"includedRuleSets`": [], `"rules`": [ { `"id`": `"AA0137`", `"action`": `"None`" } ] }`n"
            $transcript = Join-Path $TestDrive "whatif-$([guid]::NewGuid().ToString('n')).txt"
            $null = Start-Transcript -LiteralPath $transcript
            try {
                $run = Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; RefreshInclude = $true; WhatIf = $true }
            } finally {
                $null = Stop-Transcript
            }
            $run.Result | Should-BeCollection @()
            Test-SameContent ([System.IO.File]::ReadAllBytes((Join-Path $folder 'ci.ruleset.json'))) $before | Should-BeTrue
            @(Get-ChildItem -LiteralPath $folder).Count | Should-Be 1
            (Get-Content -LiteralPath $transcript -Raw) | Should-MatchString ([regex]::Escape("What if: Performing the operation `"Replace includedRuleSets with the one of $baseUrl/skeletons/strict.ci.ruleset.json, keep the other keys`""))
        }

        It 'still refuses existing files without -Force or -RefreshInclude' {
            $folder = Get-TestFolder
            $null = Write-RawText -Path (Join-Path $folder 'ci.ruleset.json') -Text '{}'
            { Invoke-Script @{ BaseUrl = $baseUrl; Level = 'strict'; OutputPath = $folder; WhatIf = $true } } | Should-Throw -ExceptionMessage '*These files exist already: *ci.ruleset.json. Use -RefreshInclude*'
        }
    }
}

Describe 'Get-RulebookSkeletons.ps1 source' {
    BeforeAll {
        $script:bytes = [System.IO.File]::ReadAllBytes($entry)
        $script:source = $utf8.GetString($bytes)
    }

    It 'requires PowerShell 7 and imports no module' {
        $source | Should-MatchString '(?m)\A#requires -Version 7\n'
        $source | Should-NotMatchString 'Import-Module'
    }

    It 'is ASCII with LF line ends and never calls exit' {
        @($bytes | Where-Object { $_ -gt 0x7F }).Count | Should-Be 0
        $source.Contains("`r") | Should-BeFalse
        $source | Should-NotMatchString '(?m)^\s*exit\b'
    }
}

Describe 'Get-RulebookSkeletons.ps1 parameter binding' {
    It 'rejects a stray positional value' {
        # PositionalBinding = $false (#61): every caller binds by name, so a stray value fails before the script runs.
        { & $script:entry -BaseUrl 'https://127.0.0.1:9/rulebook' -Level strict -OutputPath $TestDrive 'stray' } | Should-Throw -ExceptionType ([System.Management.Automation.ParameterBindingException]) -ExceptionMessage '*positional parameter*stray*'
    }

    It 'rejects -Force together with -RefreshInclude' {
        { & $script:entry -BaseUrl 'https://127.0.0.1:9/rulebook' -Level strict -OutputPath $TestDrive -Force -RefreshInclude } | Should-Throw -ExceptionType ([System.Management.Automation.ParameterBindingException]) -ExceptionMessage '*Parameter set cannot be resolved*'
    }

    It 'rejects a -Ref with ..' {
        { & $script:entry -BaseUrl 'https://127.0.0.1:9/rulebook' -Level strict -OutputPath $TestDrive -Ref 'v1/../main' } | Should-Throw -ExceptionType ([System.Management.Automation.ParameterBindingException]) -ExceptionMessage '*Ref*'
    }
}
