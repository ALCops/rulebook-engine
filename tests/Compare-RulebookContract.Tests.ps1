# Suite for tools/compat (#106): every rule of the comparison on small inputs in memory, the allowances, and the entry
# script on two mini checkouts in TestDrive and on this repository against itself.

BeforeAll {
    $script:root = Split-Path -Parent $PSScriptRoot
    $script:entry = Join-Path $root 'tools' 'compat' 'Compare-RulebookContract.ps1'
    Import-Module (Join-Path $root 'tools' 'compat' 'RulebookContract.psm1') -Force

    function Get-SchemaChange {
        # The items of the findings of two schemas, given as JSON.
        param([string]$Old, [string]$New)
        $read = { param($Json) @{ 'rulebook-settings.schema.json' = ($Json | ConvertFrom-Json -AsHashtable) } }
        return @(Compare-ContractSchema -Baseline (& $read $Old) -Candidate (& $read $New) | ForEach-Object Item)
    }

    function Get-CheckChange {
        param([string]$Old, [string]$New)
        $wrap = { param($Body) "function Test-It {`n`$severity = if (`$x) { 'error' } else { 'warning' }`n$Body`n}" }
        return @(Compare-ContractCheck -Baseline (& $wrap $Old) -Candidate (& $wrap $New))
    }

    function Initialize-MiniCheckout {
        # A checkout with one settings schema, one action, one Validate check, a file class function and a registry.
        param([string]$Schema = '{ "properties": { "a": {}, "b": {} }, "additionalProperties": false }', [string]$Class = 'org-owned', [string]$Covers = 'settings:b', [string]$Severity = 'warning')
        $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 12))
        $files = @{
            'schemas/rulebook-settings.schema.json' = $Schema
            'actions/Validate/action.yaml'          = "name: x`ninputs:`n  root:`n    required: false`nruns:`n  using: composite`n"
            'modules/Rulebook.Validate.psm1'        = "function Test-It { Add-Finding -Context `$c -Rule C1 -Severity $Severity -Message 'the check' }"
            'modules/Rulebook.Update.psd1'          = "@{ RootModule = 'Rulebook.Update.psm1'; ModuleVersion = '1.0'; FunctionsToExport = '*' }"
            'modules/Rulebook.Update.psm1'          = "function Get-RulebookFileClass { param(`$Path, `$TemplatePaths, `$Settings) [pscustomobject]@{ Class = '$Class' } }"
            'modules/Rulebook.Common.psd1'          = "@{ RootModule = 'Rulebook.Common.psm1'; ModuleVersion = '1.0'; FunctionsToExport = '*' }"
            'modules/Rulebook.Common.psm1'          = "function Get-RulebookDeprecation { param([datetime]`$Today) [pscustomobject]@{ Id = 'old-b'; Date = '2027-06-30'; Decision = 'D99'; Covers = @('$Covers'); Expired = `$Today.Date -gt [datetime]'2027-06-30' } }"
            'template/.editorconfig'                = ''
        }
        foreach ($path in $files.Keys) {
            $file = Join-Path $folder $path
            [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $file))
            [System.IO.File]::WriteAllText($file, $files[$path])
        }
        return $folder
    }

    function Invoke-Entry {
        param([hashtable]$Parameters)
        $summary = Join-Path $TestDrive "$([guid]::NewGuid().ToString('N')).md"
        $allowed = Join-Path $TestDrive 'allowed.json'
        if (-not $Parameters.ContainsKey('AllowedPath')) { [System.IO.File]::WriteAllText($allowed, '{ "allowed": [] }'); $Parameters['AllowedPath'] = $allowed }
        $output = @(& $script:entry @Parameters -SummaryPath $summary 6>&1)
        return [pscustomobject]@{
            ExitCode = $LASTEXITCODE
            Results  = @($output | Where-Object { $_ -isnot [System.Management.Automation.InformationRecord] })
            Lines    = @($output | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { "$_" })
            Summary  = [System.IO.File]::ReadAllText($summary)
        }
    }
}

AfterAll {
    Remove-Module RulebookContract, Rulebook.Action -Force -ErrorAction Ignore
}

Describe 'Compare-ContractSchema' {
    It 'reports <Name>' -ForEach @(
        @{ Name = 'a removed property of a closed object'; Old = '{"properties":{"a":{},"b":{}},"additionalProperties":false}'; New = '{"properties":{"a":{}},"additionalProperties":false}'; Items = @('b') }
        @{ Name = 'a property named count or keys that is removed'; Old = '{"properties":{"count":{},"keys":{}},"additionalProperties":false}'; New = '{"properties":{"count":{}},"additionalProperties":false}'; Items = @('keys') }
        @{ Name = 'a nested property by its dotted path'; Old = '{"properties":{"p":{"properties":{"x":{}},"additionalProperties":false}}}'; New = '{"properties":{"p":{"additionalProperties":false}}}'; Items = @('p.x') }
        @{ Name = 'a property set to false'; Old = '{"properties":{"a":{}}}'; New = '{"properties":{"a":false}}'; Items = @('a') }
        @{ Name = 'a new required property'; Old = '{"required":["a"]}'; New = '{"required":["a","b"]}'; Items = @('b:required') }
        @{ Name = 'a closed object that was open'; Old = '{"properties":{"a":{}}}'; New = '{"properties":{"a":{}},"additionalProperties":false}'; Items = @(':additionalProperties') }
        @{ Name = 'a typed property on an open object'; Old = '{}'; New = '{"properties":{"a":{"type":"string"}}}'; Items = @('a:type') }
        @{ Name = 'a narrowed patternProperties entry'; Old = '{"patternProperties":{"^a":{}}}'; New = '{"patternProperties":{"^a":{"type":"string"}}}'; Items = @('/^a/:type') }
        @{ Name = 'a new pattern that also covers a listed property'; Old = '{"properties":{"ab":{}},"additionalProperties":false}'; New = '{"properties":{"ab":{}},"patternProperties":{"^a":{"type":"string"}},"additionalProperties":false}'; Items = @('ab:type') }
        @{ Name = 'a new pattern that may overlap an old one'; Old = '{"patternProperties":{"^a":{}},"additionalProperties":false}'; New = '{"patternProperties":{"^a":{},"^ab":{"type":"string"}},"additionalProperties":false}'; Items = @('/^ab/:type') }
        @{ Name = 'each removed enum value'; Old = '{"enum":["a","b","c",null]}'; New = '{"enum":["a"]}'; Items = @('=b', '=c', '=null') }
        @{ Name = 'an enum where there was none'; Old = '{"type":"string"}'; New = '{"type":"string","enum":["a"]}'; Items = @(':enum') }
        @{ Name = 'a changed const'; Old = '{"const":1}'; New = '{"const":2}'; Items = @('=1') }
        @{ Name = 'a type that lost null'; Old = '{"type":["array","null"]}'; New = '{"type":"array"}'; Items = @(':type') }
        @{ Name = 'number narrowed to integer'; Old = '{"type":"number"}'; New = '{"type":"integer"}'; Items = @(':type') }
        @{ Name = 'a changed pattern'; Old = '{"pattern":"^a"}'; New = '{"pattern":"^b"}'; Items = @(':pattern') }
        @{ Name = 'an added pattern'; Old = '{}'; New = '{"pattern":"^b"}'; Items = @(':pattern') }
        @{ Name = 'a raised lower bound'; Old = '{"minLength":1}'; New = '{"minLength":2}'; Items = @(':minLength') }
        @{ Name = 'a new and a lowered upper bound'; Old = '{"maximum":5}'; New = '{"maximum":4,"maxItems":3}'; Items = @(':maximum', ':maxItems') }
        @{ Name = 'uniqueItems'; Old = '{"uniqueItems":false}'; New = '{"uniqueItems":true}'; Items = @(':uniqueItems') }
        @{ Name = 'narrowed items'; Old = '{"items":{"type":["string","null"]}}'; New = '{"items":{"type":"string"}}'; Items = @('[]:type') }
        @{ Name = 'an added contains'; Old = '{}'; New = '{"contains":{"const":1}}'; Items = @(':contains') }
        @{ Name = 'an unknown keyword'; Old = '{}'; New = '{"not":{"const":1}}'; Items = @(':not') }
        @{ Name = 'a changed default'; Old = '{"properties":{"a":{"default":"x"}}}'; New = '{"properties":{"a":{"default":"y"}}}'; Items = @('a:default') }
        @{ Name = 'a changed default under a pattern that matches too'; Old = '{"properties":{"ab":{"type":"string","default":"x"}},"patternProperties":{"^a":{"type":"string"}}}'; New = '{"properties":{"ab":{"type":"string","default":"y"}},"patternProperties":{"^a":{"type":"string"}}}'; Items = @('ab:default') }
        @{ Name = 'a removed default under a pattern that matches too'; Old = '{"properties":{"ab":{"default":"x"}},"patternProperties":{"^a":{}}}'; New = '{"properties":{"ab":{}},"patternProperties":{"^a":{}}}'; Items = @('ab:default') }
        @{ Name = 'a changed default once when the listed schema fits best'; Old = '{"properties":{"ab":{"default":"x","maxLength":9}},"patternProperties":{"^a":{}}}'; New = '{"properties":{"ab":{"default":"y","maxLength":9}},"patternProperties":{"^a":{}}}'; Items = @('ab:default') }
        @{ Name = 'a changed default next to a new bound that no pattern has'; Old = '{"properties":{"ab":{"default":"x"}},"patternProperties":{"^a":{"minLength":1}}}'; New = '{"properties":{"ab":{"default":"y","maxLength":9}},"patternProperties":{"^a":{"minLength":1}}}'; Items = @('ab:maxLength', 'ab:default') }
        @{ Name = 'a removed anyOf branch'; Old = '{"anyOf":[{"const":1},{"const":2}]}'; New = '{"anyOf":[{"const":1}]}'; Items = @('anyOf[1]=2') }
        @{ Name = 'an anyOf where there was none'; Old = '{}'; New = '{"anyOf":[{"const":1},{"const":2}]}'; Items = @(':anyOf') }
        @{ Name = 'anyOf turned into oneOf'; Old = '{"anyOf":[{"const":1}]}'; New = '{"oneOf":[{"const":1}]}'; Items = @(':oneOf') }
        @{ Name = 'an added allOf branch'; Old = '{"allOf":[{"minLength":1}]}'; New = '{"allOf":[{"minLength":1},{"maxLength":9}]}'; Items = @('allOf[1]:maxLength') }
        @{ Name = 'a new requirement under the same condition'; Old = '{"if":{"const":1},"then":{}}'; New = '{"if":{"const":1},"then":{"required":["a"]}}'; Items = @('then.a:required') }
        @{ Name = 'several new requirements against the branch with the same condition'; Old = '{"allOf":[{"if":{"const":1},"then":{"required":["a"]}},{"if":{"const":2},"then":{"required":["b"]}}]}'; New = '{"allOf":[{"if":{"const":1},"then":{"required":["a"]}},{"if":{"const":2},"then":{"required":["b","c","d"]}}]}'; Items = @('allOf[1].then.c:required', 'allOf[1].then.d:required') }
        @{ Name = 'an added condition'; Old = '{}'; New = '{"if":{"const":1},"then":{"required":["a"]}}'; Items = @(':if') }
        @{ Name = 'a change behind a $ref'; Old = '{"$defs":{"s":{"minLength":1}},"properties":{"a":{"$ref":"#/$defs/s"}}}'; New = '{"$defs":{"s":{"minLength":2}},"properties":{"a":{"$ref":"#/$defs/s"}}}'; Items = @('a:minLength') }
    ) {
        Get-SchemaChange $Old $New | Should-BeCollection $Items
    }

    It 'accepts <Name>' -ForEach @(
        @{ Name = 'an added optional property'; Old = '{"properties":{"a":{}},"additionalProperties":false}'; New = '{"properties":{"a":{},"b":{"type":"string","default":"x"}},"additionalProperties":false}' }
        @{ Name = 'an added enum value, type and wider bounds'; Old = '{"enum":["a"],"minLength":2,"maxLength":3}'; New = '{"enum":["a","b"],"type":["string","null"],"minLength":1,"maxLength":4}' }
        @{ Name = 'removed constraints'; Old = '{"required":["a"],"pattern":"x","not":{"const":1},"items":{"type":"string"},"additionalProperties":false,"contains":{},"uniqueItems":true}'; New = '{}' }
        @{ Name = 'integer widened to number'; Old = '{"type":"integer"}'; New = '{"type":"number"}' }
        @{ Name = 'a listed property moved under an equal pattern'; Old = '{"properties":{"ab":{"type":"string"}},"additionalProperties":false}'; New = '{"patternProperties":{"^a":{"type":"string"}},"additionalProperties":false}' }
        @{ Name = 'a new pattern that matches a listed property with an unchanged default'; Old = '{"properties":{"ab":{"default":"x"}}}'; New = '{"properties":{"ab":{"default":"x"}},"patternProperties":{"^a":{}}}' }
        @{ Name = 'changed descriptions and a deprecated mark'; Old = '{"properties":{"a":{"description":"x"}}}'; New = '{"properties":{"a":{"description":"y","deprecated":true}}}' }
        @{ Name = 'a renamed $defs entry'; Old = '{"$defs":{"s":{"minLength":1}},"items":{"$ref":"#/$defs/s"}}'; New = '{"$defs":{"t":{"minLength":1}},"items":{"$ref":"#/$defs/t"}}' }
        @{ Name = 'a schema wrapped in anyOf with another branch'; Old = '{"type":"string"}'; New = '{"anyOf":[{"type":"array"},{"type":"string"}]}' }
        @{ Name = 'reordered anyOf branches'; Old = '{"anyOf":[{"const":1},{"const":["*"]}]}'; New = '{"anyOf":[{"const":["*"]},{"const":1}]}' }
        @{ Name = 'a removed allOf condition in the middle'; Old = '{"allOf":[{"if":{"const":1},"then":{"required":["a"]}},{"if":{"const":2},"then":{"required":["b"]}}]}'; New = '{"allOf":[{"if":{"const":2},"then":{"required":["b"]}}]}' }
    ) {
        Get-SchemaChange $Old $New | Should-BeCollection @()
    }

    It 'names the file outside the settings schema and follows a $ref to a sibling file' {
        $old = @{ 'hub.json' = @{ '$defs' = @{ x = @{ type = @('string', 'null') } } }; 'leaf.json' = @{ '$ref' = 'hub.json#/$defs/x' }; 'gone.json' = @{} }
        $new = @{ 'hub.json' = @{ '$defs' = @{ x = @{ type = 'string' } } }; 'leaf.json' = @{ '$ref' = 'hub.json#/$defs/x' } }
        $findings = @(Compare-ContractSchema -Baseline $old -Candidate $new)
        @($findings | ForEach-Object { "$($_.Surface):$($_.Item)" }) | Should-BeCollection @('schema:gone.json#', 'schema:leaf.json#:type')
    }

    It 'throws on <Name>' -ForEach @(
        @{ Name = 'a recursive $ref'; Json = '{"items":{"$ref":"#"}}'; Message = '*recursive*' }
        @{ Name = 'a $ref that does not resolve'; Json = '{"$ref":"#/$defs/none"}'; Message = '*does not resolve*' }
    ) {
        { Get-SchemaChange $Json $Json } | Should-Throw -ExceptionMessage $Message
    }
}

Describe 'Compare-ContractCheck' {
    It 'reports <Name>' -ForEach @(
        @{ Name = 'a warning that became an error'; Old = "Add-Finding -Rule C9 -Severity warning -Message 'an entry does nothing'"; New = "Add-Finding -Rule C9 -Severity error -Message 'an entry does nothing'"; Change = 'the severity went from warning to error' }
        @{ Name = 'the same under a reworded message'; Old = "Add-Finding -Rule C9 -Severity warning -Message 'an entry does nothing'"; New = "Add-Finding -Rule C9 -Severity error -Message 'this entry does nothing'"; Change = 'the severity went from warning to error' }
        @{ Name = 'a warning that became conditional'; Old = "Add-Finding -Rule C9 -Severity warning -Message 'x'"; New = "Add-Finding -Rule C9 -Severity `$severity -Message 'x'"; Change = 'the severity went from warning to conditional' }
        @{ Name = 'a warning that is an error in one branch'; Old = "Add-Finding -Rule C9 -Severity warning -Message 'x'"; New = "if (`$a) { `$s = 'error' } else { `$s = 'warning' }; Add-Finding -Rule C9 -Severity `$s -Message 'x'"; Change = 'the severity went from warning to conditional' }
        @{ Name = 'an error that is only sometimes lowered again'; Old = "Add-Finding -Rule C9 -Severity warning -Message 'x'"; New = "[string]`$s = 'error'; if (`$a) { `$s = 'warning' }; Add-Finding -Rule C9 -Severity `$s -Message 'x'"; Change = 'the severity went from warning to conditional' }
        @{ Name = 'a new check that starts as an error'; Old = "Add-Finding -Rule C9 -Severity error -Message 'x'"; New = "Add-Finding -Rule C9 -Severity error -Message 'x'; Add-Finding -Rule C17 -Severity error -Message 'x'"; Change = 'a new check starts as error, not as a warning' }
        @{ Name = 'a deprecation that became a plain error'; Old = "`$s = if (`$d.Expired) { 'error' } else { 'warning' }; Add-Finding -Rule C5 -Severity `$s -Message 'x'"; New = "Add-Finding -Rule C5 -Severity error -Message 'x'"; Change = 'the severity went from deprecation to error' }
    ) {
        @(Get-CheckChange $Old $New | ForEach-Object Change) | Should-BeCollection @($Change)
    }

    It 'accepts <Name>' -ForEach @(
        @{ Name = 'a new warning'; New = "Add-Finding -Rule C9 -Severity error -Message 'x is wrong'; Add-Finding -Rule C17 -Severity warning -Message 'y'" }
        @{ Name = 'a new deprecation'; New = "Add-Finding -Rule C9 -Severity error -Message 'x is wrong'; `$s = if (`$d.Expired) { 'error' } else { 'warning' }; Add-Finding -Rule C5 -Severity `$s -Message 'y'" }
        @{ Name = 'an error that became a warning'; New = "Add-Finding -Rule C9 -Severity warning -Message 'x is wrong'" }
        @{ Name = 'a reworded error'; New = "Add-Finding -Rule C9 -Severity error -Message 'x is very wrong'" }
    ) {
        Get-CheckChange "Add-Finding -Rule C9 -Severity error -Message 'x is wrong'" $New | Should-BeCollection @()
    }

    It 'reads the calls of a function that passes its -Rule on' {
        $wrapper = "function Test-File { param(`$Rule) Add-Finding -Rule `$Rule -Severity error -Message 'no match' }; function Test-All { Test-File -Path 'z.json' -Rule C1"
        $findings = @(Compare-ContractCheck -Baseline "$wrapper }" -Candidate "$wrapper; Test-File -Path 'a.json' -Rule C2 }")
        @($findings | ForEach-Object Item) | Should-BeCollection @("C2: Test-File -Path 'a.json'")
    }

    It 'throws on a call it cannot read (<Message>): <Call>' -ForEach @(
        @{ Call = 'Add-Finding @splat'; Message = '*splatted*' }
        @{ Call = 'Add-Finding -Rule C1 -Severity $unknown -Message x'; Message = '*has no assignment*' }
        @{ Call = 'Add-Finding -Rule C1 -Message x'; Message = '*without a readable -Severity*' }
        @{ Call = "foreach (`$r in 'C17') { Add-Finding -Rule `$r -Severity error -Message 'brand new' }"; Message = '*not the unchanged -Rule parameter*' }
        @{ Call = 'param($Rule) $Rule = "C17"; Add-Finding -Rule $Rule -Severity error -Message x }; function Test-All { Test-It -Rule C1'; Message = '*not the unchanged -Rule parameter*' }
        @{ Call = 'param($Rule) Add-Finding -Rule $Rule -Severity error -Message x'; Message = '*nothing calls it*' }
        @{ Call = "}; Add-Finding -Rule C1 -Severity error -Message x; function Test-Other {"; Message = '*outside a function*' }
    ) {
        { Get-ContractCheck -Source "function Test-It { $Call }" } | Should-Throw -ExceptionMessage $Message
    }
}

Describe 'Compare-ContractAction' {
    BeforeAll {
        $script:action = @'
name: x
inputs:
  # a comment
  one:
    description: "text: with a colon"
    required: false
  two:
    description: >
      folded
    required: true
outputs:
  result:
    value: ${{ steps.x.outputs.result }}
runs:
  using: composite
'@
    }

    It 'reads inputs, required and outputs' {
        $read = Get-ContractAction -Text $script:action
        @($read.Inputs.Keys) | Should-BeCollection @('one', 'two')
        $read.Inputs['one'] | Should-BeFalse
        $read.Inputs['two'] | Should-BeTrue
        @($read.Outputs.Keys) | Should-BeCollection @('result')
    }

    It 'reports a removed input, a newly required one, a removed output and a removed action' {
        $new = $script:action.Replace('  two:', '  three:').Replace('required: false', "required: 'true'").Replace('  result:', '  outcome:')
        $findings = @(Compare-ContractAction -Baseline @{ A = $script:action; B = $script:action } -Candidate @{ A = $new })
        @($findings | ForEach-Object Item) | Should-BeCollection @('A.inputs.two', 'A.inputs.one:required', 'A.inputs.three:required', 'A.outputs.result', 'B')
    }

    It 'accepts a new optional input, output and action' {
        $new = $script:action.Replace("outputs:`n", "  four:`n    required: false`noutputs:`n  extra:`n    value: x`n").Replace("outputs:`r`n", "  four:`n    required: false`noutputs:`n  extra:`n    value: x`n")
        $new | Should-NotBe $script:action
        @(Compare-ContractAction -Baseline @{ A = $script:action } -Candidate @{ A = $new; B = $script:action }) | Should-BeCollection @()
    }

    It 'throws on a layout it does not read' {
        { Get-ContractAction -Text "inputs:`n  one: { required: true }" } | Should-Throw -ExceptionMessage '*Line 2*'
        { Get-ContractAction -Text 'inputs: { one: {} }' } | Should-Throw -ExceptionMessage '*Line 1*'
        { Get-ContractAction -Text "inputs:`n  one:`n    required:`n      true" } | Should-Throw -ExceptionMessage '*Line 3*'
    }
}

Describe 'Compare-ContractFileClass' {
    It 'reports a move once, and a move that only shows with updateMode overwrite' {
        $old = [ordered]@{ 'a' = 'org-owned'; 'b' = 'customizable'; 'c' = 'overwrite'; 'a (updateMode overwrite)' = 'org-owned'; 'b (updateMode overwrite)' = 'overwrite'; 'c (updateMode overwrite)' = 'overwrite' }
        $new = [ordered]@{ 'a' = 'overwrite'; 'b' = 'customizable'; 'c' = 'overwrite'; 'a (updateMode overwrite)' = 'overwrite'; 'b (updateMode overwrite)' = 'customizable'; 'c (updateMode overwrite)' = 'overwrite' }
        @(Compare-ContractFileClass -Baseline $old -Candidate $new | ForEach-Object Item) | Should-BeCollection @('a=overwrite', 'b (updateMode overwrite)=customizable')
    }
}

Describe 'Resolve-ContractFinding' {
    BeforeAll {
        $script:finding = [pscustomobject]@{ Surface = 'settings'; Item = 'publish.gistId'; Change = 'removed' }
    }

    It 'allows a finding an expired deprecation covers' {
        $result = Resolve-ContractFinding -Findings $script:finding -Deprecations ([pscustomobject]@{ Id = 'x'; Date = '2027-06-30'; Decision = 'D62'; Expired = $true; Covers = @('settings:publish.gistId') })
        $result.Status | Should-Be 'allowed'
        $result.AllowedBy | Should-Be 'deprecation x (D62), expired after 2027-06-30'
    }

    It 'keeps it breaking while the deprecation runs, and when it covers another item' {
        $running = Resolve-ContractFinding -Findings $script:finding -Deprecations ([pscustomobject]@{ Id = 'x'; Date = '2027-06-30'; Decision = 'D62'; Expired = $false; Covers = @('settings:publish.gistId') })
        $running.Status | Should-Be 'breaking'
        $running.AllowedBy | Should-Be 'not yet: deprecation x runs until 2027-06-30'
        (Resolve-ContractFinding -Findings $script:finding -Deprecations ([pscustomobject]@{ Id = 'x'; Date = '2027-06-30'; Decision = 'D62'; Expired = $true; Covers = @('settings:publish') })).Status | Should-Be 'breaking'
    }

    It 'allows a finding allowed.json lists' {
        (Resolve-ContractFinding -Findings $script:finding -Allowances ([pscustomobject]@{ Key = 'settings:publish.gistId'; Change = 'removed'; Reason = 'r'; Decision = '#1'; Date = '2027-01-01' })).Status | Should-Be 'allowed'
    }

    It 'does not stretch an allowance to another change of the same item' {
        (Resolve-ContractFinding -Findings $script:finding -Allowances ([pscustomobject]@{ Key = 'settings:publish.gistId'; Change = 'the default changed from a to b'; Reason = 'r'; Decision = '#1'; Date = '2027-01-01' })).Status | Should-Be 'breaking'
    }
}

Describe 'allowed.json' {
    It 'is complete' {
        @(Read-ContractAllowance -Path (Join-Path $script:root 'tools' 'compat' 'allowed.json')) | ForEach-Object { $_.Key | Should-MatchString '^(schema|settings|validate|action|fileClass):\S' }
    }

    It 'reads the date as text and uses no parameter that pwsh 7.4 lacks' {
        $file = Join-Path $TestDrive 'dated.json'
        [System.IO.File]::WriteAllText($file, '{ "allowed": [ { "surface": "schema", "item": "x", "change": "c", "reason": "r", "decision": "#1", "date": "2027-01-02" } ] }')
        (Read-ContractAllowance -Path $file).Date | Should-Be '2027-01-02'
        foreach ($name in 'RulebookContract.psm1', 'Compare-RulebookContract.ps1') {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:root 'tools' 'compat' $name), [ref]$null, [ref]$null)
            @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandParameterAst] -and $node.ParameterName -ieq 'DateKind' }, $true)).Count | Should-Be 0
        }
    }

    It 'throws on an entry without a reason' {
        $file = Join-Path $TestDrive 'incomplete.json'
        [System.IO.File]::WriteAllText($file, '{ "allowed": [ { "surface": "schema", "item": "x", "change": "c", "decision": "#1", "date": "2027-01-01" } ] }')
        { Read-ContractAllowance -Path $file } | Should-Throw -ExceptionMessage '*no reason*'
    }
}

Describe 'Compare-RulebookContract.ps1' {
    It 'passes on this repository against itself' {
        $run = Invoke-Entry @{ Baseline = $script:root; Candidate = $script:root }
        $run.Results.Count | Should-Be 0
        $run.ExitCode | Should-Be 0
        $run.Summary | Should-MatchString '0 breaking and 0 allowed'
    }

    It 'reads every Validate check of this repository' {
        $rules = @(Get-ContractCheck -Source ([System.IO.File]::ReadAllText((Join-Path $script:root 'modules' 'Rulebook.Validate.psm1'))) | ForEach-Object Rule | Select-Object -Unique | Sort-Object { [int]$_.Substring(1) })
        $rules | Should-BeCollection @(1..16 | ForEach-Object { "C$_" })
    }

    It 'fails on a breaking change on every surface, with an annotation and a summary row each' {
        $run = Invoke-Entry @{ Baseline = Initialize-MiniCheckout; Candidate = Initialize-MiniCheckout -Schema '{ "properties": { "a": {} }, "additionalProperties": false }' -Class 'overwrite' -Severity 'error'; AsOf = [datetime]'2027-06-30' }
        $run.ExitCode | Should-Be 1
        @($run.Results | ForEach-Object { "$($_.Status) $($_.Surface):$($_.Item)" }) | Should-BeCollection @('breaking settings:b', 'breaking validate:C1: the check', 'breaking fileClass:.editorconfig=overwrite')
        @($run.Lines | Where-Object { $_ -like '::error*' }).Count | Should-Be 3
        [regex]::Matches($run.Summary, '(?m)^\| breaking \|').Count | Should-Be 3
    }

    It 'passes a removal once the deprecation of the baseline has expired' {
        $run = Invoke-Entry @{ Baseline = Initialize-MiniCheckout; Candidate = Initialize-MiniCheckout -Schema '{ "properties": { "a": {} }, "additionalProperties": false }'; AsOf = [datetime]'2027-07-01' }
        $run.ExitCode | Should-Be 0
        $run.Results[0].Status | Should-Be 'allowed'
    }

    It 'does not take a deprecation the candidate adds itself' {
        $run = Invoke-Entry @{ Baseline = Initialize-MiniCheckout -Covers 'settings:other'; Candidate = Initialize-MiniCheckout -Schema '{ "properties": { "a": {} }, "additionalProperties": false }'; AsOf = [datetime]'2027-07-01' }
        $run.ExitCode | Should-Be 1
    }

    It 'names an allowance no finding uses' {
        $file = Join-Path $TestDrive 'unused.json'
        [System.IO.File]::WriteAllText($file, '{ "allowed": [ { "surface": "schema", "item": "x", "change": "c", "reason": "r", "decision": "#1", "date": "2027-01-01" } ] }')
        $run = Invoke-Entry @{ Baseline = Initialize-MiniCheckout; Candidate = Initialize-MiniCheckout; AllowedPath = $file }
        $run.ExitCode | Should-Be 0
        $run.Lines | Should-ContainCollection @('No longer needed in unused.json: schema:x')
        $run.Summary | Should-MatchString '(?m)^- schema:x$'
    }
}
