# Suite for tools/rulebook/Extract-Inventory.ps1 (#157, #71): the ALCops side of the inventory comes from the release
# tag -AnalyzersTag of the Analyzers clone, never from what is checked out there. The sources are written to TestDrive:
# a compiler with one warning and four empty Microsoft cops, and an Analyzers git repository with one id per cop at
# tag v1.0.0, whose main moved on afterwards (title, severity, enablement and a new id of ApplicationCop).

BeforeDiscovery {
    $script:gitMissing = $null -eq (Get-Command git -ErrorAction SilentlyContinue)
}

BeforeAll {
    $script:repoRoot = Split-Path -Parent $PSScriptRoot
    $script:entry = Join-Path $repoRoot 'tools' 'rulebook' 'Extract-Inventory.ps1'
    . (Join-Path $PSScriptRoot 'Helpers' 'RepoFixture.ps1')

    function ConvertTo-ResxText {
        param([Parameter(Mandatory)][System.Collections.IDictionary]$Data)
        return '<?xml version="1.0" encoding="utf-8"?><root>' + (-join @($Data.GetEnumerator() | ForEach-Object { "<data name=`"$($_.Key)`"><value>$($_.Value)</value></data>" })) + '</root>'
    }

    function Write-Cop {
        # The three files of one ALCops cop; Rules are { Id, Symbol, Title, Severity, Enabled }.
        param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][object[]]$Rules)
        $folder = Join-Path $Root 'src' "ALCops.$Name"
        $ids = @($Rules | ForEach-Object { "    public static readonly string $($_.Symbol) = `"$($_.Id)`";" }) -join "`n"
        $descriptors = @($Rules | ForEach-Object {
                "    public static readonly DiagnosticDescriptor $($_.Symbol) = new(id: DiagnosticIds.$($_.Symbol), title: Texts.$($_.Symbol)Title, category: Category.Design, defaultSeverity: DiagnosticSeverity.$($_.Severity), isEnabledByDefault: $($_.Enabled), helpLinkUri: GetHelpUri(DiagnosticIds.$($_.Symbol)));"
            }) -join "`n"
        $titles = [ordered]@{}
        foreach ($rule in $Rules) { $titles["$($rule.Symbol)Title"] = $rule.Title }
        Write-FixtureText -Path (Join-Path $folder 'DiagnosticIds.cs') -Text $ids
        Write-FixtureText -Path (Join-Path $folder 'DiagnosticDescriptors.cs') -Text "$descriptors`nstring.Format(CultureInfo.InvariantCulture, `"https://alcops.dev/docs/analyzers/$($Name.Substring(0, 1).ToLowerInvariant())$($Name.Substring(1))/{0}/`", id)"
        Write-FixtureText -Path (Join-Path $folder "ALCops.$($Name)Analyzers.resx") -Text (ConvertTo-ResxText $titles)
    }
}

AfterAll {
    # The script imports both into the session.
    Remove-Module Rulebook.Generate, Rulebook.Common -ErrorAction SilentlyContinue
}

Describe 'Extract-Inventory.ps1' -Skip:$gitMissing {
    BeforeAll {
        # In the Describe, not at the root: Pester removes what a Describe adds with -Force, and git objects are read-only.
        $script:sdk = Join-Path $TestDrive 'sdk'
        $compiler = Join-Path $sdk 'Microsoft.Dynamics.Nav.CodeAnalysis' 'net10.0'
        Write-FixtureText -Path (Join-Path $compiler 'Microsoft.Dynamics.Nav.CodeAnalysis' 'ErrorCode.cs') -Text "    WRN_Sample = 200,"
        Write-FixtureText -Path (Join-Path $compiler 'Microsoft.Dynamics.Nav.CodeAnalysis' 'ErrorFacts.cs') -Text '// empty'
        Write-FixtureText -Path (Join-Path $compiler 'Microsoft.Dynamics.Nav.CodeAnalysis.CompilerDiagnosticsResources.resx') -Text (ConvertTo-ResxText @{ WRN_Sample = 'Sample' })
        foreach ($cop in @(@('CodeCop', 'CodeCop'), @('UICop', 'UICop'), @('PerTenantExtensionCop', 'PerTenantExtension'), @('AppSourceCop', 'AppSourceCop'))) {
            $project = "Microsoft.Dynamics.Nav.$($cop[0])"
            Write-FixtureText -Path (Join-Path $sdk $project 'net10.0' $project 'DiagnosticDescriptors.cs') -Text '// empty'
            Write-FixtureText -Path (Join-Path $sdk $project 'net10.0' "$project.$($cop[1])Analyzers.resx") -Text (ConvertTo-ResxText @{})
        }

        $script:analyzers = Join-Path $TestDrive 'Analyzers'
        foreach ($cop in @(@('PC', 'PlatformCop'), @('AC', 'ApplicationCop'), @('LC', 'LinterCop'), @('DC', 'DocumentationCop'), @('FC', 'FormattingCop'), @('TA', 'TestAutomationCop'), @('CM', 'Common'))) {
            Write-Cop -Root $analyzers -Name $cop[1] -Rules @(@{ Id = "$($cop[0])0001"; Symbol = 'First'; Title = "Released $([char]0x2264) title"; Severity = 'Warning'; Enabled = 'true' })
        }
        $null = New-FixtureGitRepo -Root $analyzers -Message 'release'
        $null = Invoke-FixtureGit -Root $analyzers -Arguments @('tag', 'v1.0.0')
        Write-Cop -Root $analyzers -Name 'ApplicationCop' -Rules @(
            @{ Id = 'AC0001'; Symbol = 'First'; Title = 'Title of main'; Severity = 'Info'; Enabled = 'false' }
            @{ Id = 'AC0002'; Symbol = 'Second'; Title = 'Only on main'; Severity = 'Warning'; Enabled = 'true' }
        )
        $null = New-FixtureGitRepo -Root $analyzers -Message 'after the release'
    }

    It 'reads the ALCops cops at the release tag and not from the working tree' {
        $out = Join-Path $TestDrive 'released'
        & $entry -SdkRoot $sdk -AnalyzersRoot $analyzers -OutDir $out -AnalyzersTag 'v1.0.0' 6>$null
        $rows = @(Get-Content -Raw -LiteralPath (Join-Path $out 'inventory.json') | ConvertFrom-Json)
        @($rows | ForEach-Object id) | Should-BeCollection @('AL0200', 'PC0001', 'AC0001', 'LC0001', 'DC0001', 'FC0001', 'TA0001', 'CM0001')
        $row = @($rows | Where-Object id -EQ 'AC0001')[0]
        # The non-ASCII character survives whatever the console code page is.
        $row.title | Should-Be "Released $([char]0x2264) title"
        $row.default | Should-Be 'Warning'
        $row.enabled | Should-BeTrue
        $row.docs | Should-Be 'https://alcops.dev/docs/analyzers/applicationcop/ac0001/'
    }

    It 'stops before it writes an inventory when the clone does not have the tag' {
        $out = Join-Path $TestDrive 'missing'
        { & $entry -SdkRoot $sdk -AnalyzersRoot $analyzers -OutDir $out -AnalyzersTag 'v9.9.9' 6>$null } | Should-Throw -ExceptionMessage '*Cannot read tag v9.9.9 of *fetch its tags*git: fatal:*'
        Test-Path -LiteralPath (Join-Path $out 'inventory.json') | Should-BeFalse
    }
}
