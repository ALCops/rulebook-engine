@{
    RootModule           = 'Rulebook.Common.psm1'
    ModuleVersion        = '0.1.0'
    GUID                 = 'f8f36d8b-0cab-4908-bd04-15a398840d95'
    Author               = 'ALCops'
    CompanyName          = 'ALCops'
    Copyright            = '(c) ALCops. MIT License.'
    Description          = 'Rulebook common helpers: the git runner with UTF-8 output and a per-process environment, the ordinal (case-sensitive) map and set several engine modules share, the System.Text.Json readers that keep strings as strings, the JSON schema evaluator (JsonSchema.Net inside pwsh, one parsed schema per file per session, D56), and the engine ref (GITHUB_ACTION_REF, else the ref folder of GITHUB_ACTION_PATH, else main) with the schema, script and docs URL builders. Imports nothing.'
    PowerShellVersion    = '7.4'
    CompatiblePSEditions = @('Core')
    FunctionsToExport    = @(
        'ConvertFrom-JsonElement'
        'ConvertFrom-RulebookJsonText'
        'Get-OrdinalMap'
        'Get-OrdinalSet'
        'Get-RulebookDeprecation'
        'Get-RulebookDocsUrl'
        'Get-RulebookEngineRef'
        'Get-RulebookSchemaUrl'
        'Get-RulebookScriptUrl'
        'Invoke-Git'
        'Test-RulebookSchema'
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        PSData = @{
            Tags       = @('ALCops', 'Rulebook', 'AL', 'BusinessCentral', 'ruleset')
            LicenseUri = 'https://github.com/ALCops/rulebook-engine/blob/main/LICENSE'
            ProjectUri = 'https://github.com/ALCops/rulebook-engine'
        }
    }
}
