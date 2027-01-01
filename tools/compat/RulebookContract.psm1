#requires -Version 7.4
# RulebookContract: the rules of docs/releasing.md section 4 as comparisons between two checkouts of the engine, a
# released one (the baseline) and a proposed one (the candidate). Every comparison returns findings
# { Surface, Item, Change }; only changes that break the promise are findings. A change that cannot be shown to be safe
# (another pattern, an unknown schema keyword) is a finding too, and something that cannot be read throws.
# Entry script: Compare-RulebookContract.ps1. Key convention of Item: docs/releasing.md section 5.

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

$script:SettingsSchema = 'rulebook-settings.schema.json'
$script:AnnotationKeywords = @('$schema', '$id', '$comment', '$defs', 'definitions', 'title', 'description', 'examples', 'deprecated', 'readOnly', 'writeOnly')
$script:SchemaMapKeywords = @('properties', 'patternProperties', 'dependentSchemas')
$script:SchemaListKeywords = @('allOf', 'anyOf', 'oneOf', 'prefixItems')
$script:SchemaKeywords = @('items', 'additionalProperties', 'contains', 'not', 'if', 'then', 'else', 'propertyNames', 'unevaluatedItems', 'unevaluatedProperties')
$script:LowerBounds = @('minimum', 'exclusiveMinimum', 'minLength', 'minItems', 'minProperties')
$script:UpperBounds = @('maximum', 'exclusiveMaximum', 'maxLength', 'maxItems', 'maxProperties')
# Keywords Compare-SchemaNode has a rule for; every other one goes through its last rule (equal or removed is safe).
$script:ComparedKeywords = @('default', 'type', 'enum', 'const', 'properties', 'patternProperties', 'additionalProperties', 'required', 'items', 'contains', 'uniqueItems', 'allOf', 'anyOf', 'oneOf', 'if', 'then', 'else') + $script:LowerBounds + $script:UpperBounds
$script:SeverityRank = @{ warning = 0; deprecation = 0; conditional = 1; error = 2 }

#region Helpers

function New-ContractFinding {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Builds an object; changes no state')]
    param([string]$Surface, [string]$Item, [string]$Change)
    return [pscustomobject]@{ PSTypeName = 'Rulebook.ContractFinding'; Surface = $Surface; Item = $Item; Change = $Change }
}

function New-OrdinalDictionary {
    # Ordered and case-sensitive. Keys are read with get_Keys(): a schema may have a property named 'keys' or 'count',
    # and PowerShell's member access would return that entry instead of the collection.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Builds an object; changes no state')]
    param()
    return [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::Ordinal)
}

function ConvertTo-CanonicalJson {
    # Compact JSON with the keys of every object in ordinal order, to compare two values.
    param([AllowNull()]$Value)
    if ($Value -is [System.Collections.IDictionary]) {
        $keys = [string[]]@($Value.get_Keys())
        [array]::Sort($keys, [System.StringComparer]::Ordinal)
        return '{' + (@(foreach ($key in $keys) { (ConvertTo-Json $key -Compress) + ':' + (ConvertTo-CanonicalJson $Value[$key]) }) -join ',') + '}'
    }
    if ($Value -is [System.Collections.IList]) { return '[' + (@(foreach ($item in $Value) { ConvertTo-CanonicalJson $item }) -join ',') + ']' }
    return ConvertTo-Json $Value -Compress
}

function Format-ContractValue {
    param([AllowNull()]$Value)
    if ($Value -is [string]) { return $Value }
    return ConvertTo-CanonicalJson $Value
}

function Invoke-InRunspace {
    # Runs Script in a runspace of its own, so the modules of two checkouts never share a session.
    param([Parameter(Mandatory)][scriptblock]$Script, [Parameter(Mandatory)][hashtable]$Parameters)
    $shell = [powershell]::Create()
    try {
        [void]$shell.AddScript($Script.ToString()).AddParameters($Parameters)
        $output = $shell.Invoke()
        if ($shell.Streams.Error.Count -gt 0) { throw "$($shell.Streams.Error[0])" }
        return $output
    } finally {
        $shell.Dispose()
    }
}

#endregion

#region Schemas and settings keys

function Resolve-SchemaNode {
    # The schema with every $ref replaced by its target and the annotations removed ('default' stays: it is behaviour).
    # Without this a renamed $defs entry would look like a change, and a change behind a $ref would not.
    param([Parameter(Mandatory)]$Set, [Parameter(Mandatory)][string]$File, [AllowNull()]$Node, [string[]]$Stack = @())
    if ($Node -is [bool]) {
        if ($Node) { return New-OrdinalDictionary }
        return $false
    }
    if ($Node -isnot [System.Collections.IDictionary]) { throw "${File}: a schema is an object or a boolean, not '$Node'" }
    $result = New-OrdinalDictionary
    foreach ($keyword in [string[]]@($Node.get_Keys())) {
        if ($keyword -cin $script:AnnotationKeywords -or $keyword -ceq '$ref') { continue }
        $value = $Node[$keyword]
        if ($keyword -cin $script:SchemaMapKeywords) {
            $map = New-OrdinalDictionary
            foreach ($name in [string[]]@($value.get_Keys())) { $map[$name] = Resolve-SchemaNode -Set $Set -File $File -Node $value[$name] -Stack $Stack }
            $result[$keyword] = $map
        } elseif ($keyword -cin $script:SchemaListKeywords) {
            $result[$keyword] = @(foreach ($item in $value) { Resolve-SchemaNode -Set $Set -File $File -Node $item -Stack $Stack })
        } elseif ($keyword -cin $script:SchemaKeywords) {
            $result[$keyword] = Resolve-SchemaNode -Set $Set -File $File -Node $value -Stack $Stack
        } else {
            $result[$keyword] = $value
        }
    }
    if (-not $Node.Contains('$ref')) { return $result }

    $parts = ([string]$Node['$ref']).Split('#', 2)
    $targetFile = if ($parts[0]) { $parts[0] } else { $File }
    $pointer = if ($parts.Count -eq 2) { $parts[1] } else { '' }
    $key = "$targetFile#$pointer"
    if ($key -cin $Stack) { throw "${File}: the `$ref '$key' is recursive, which the comparison does not support" }
    if (-not $Set.Contains($targetFile)) { throw "${File}: the `$ref '$key' names no schema file" }
    $target = $Set[$targetFile]
    if ($pointer -and -not $pointer.StartsWith('/')) { throw "${File}: the `$ref '$key' is not a JSON pointer" }
    foreach ($segment in @($pointer.Split('/') | Select-Object -Skip 1)) {
        $name = [uri]::UnescapeDataString($segment).Replace('~1', '/').Replace('~0', '~')
        if ($target -isnot [System.Collections.IDictionary] -or -not $target.Contains($name)) { throw "${File}: the `$ref '$key' does not resolve" }
        $target = $target[$name]
    }
    $resolved = Resolve-SchemaNode -Set $Set -File $targetFile -Node $target -Stack ($Stack + $key)
    if ($resolved -is [bool]) { return $resolved }
    $conflict = @($resolved.get_Keys() | Where-Object { $_ -cne 'default' -and $result.Contains($_) })
    if ($conflict.Count -gt 0) {
        # A keyword on both sides: both apply.
        $result['allOf'] = @(if ($result.Contains('allOf')) { $result['allOf'] }) + @(, $resolved)
        return $result
    }
    foreach ($keyword in [string[]]@($resolved.get_Keys())) { if (-not $result.Contains($keyword)) { $result[$keyword] = $resolved[$keyword] } }
    return $result
}

function Get-SubSchema {
    # The schema under a keyword; the empty schema (anything) when the keyword is absent.
    param([Parameter(Mandatory)]$Node, [Parameter(Mandatory)][string]$Keyword)
    if ($Node.Contains($Keyword)) { return $Node[$Keyword] }
    return New-OrdinalDictionary
}

function Get-PropertySchema {
    # Every schema a property must match: its own, the one of each matching pattern, and additionalProperties when
    # there is neither.
    param([Parameter(Mandatory)]$Node, [Parameter(Mandatory)][string]$Name)
    $schemas = [System.Collections.Generic.List[object]]::new()
    if ($Node.Contains('properties') -and $Node['properties'].Contains($Name)) { $schemas.Add($Node['properties'][$Name]) }
    if ($Node.Contains('patternProperties')) {
        foreach ($pattern in [string[]]@($Node['patternProperties'].get_Keys())) { if ([regex]::IsMatch($Name, $pattern)) { $schemas.Add($Node['patternProperties'][$pattern]) } }
    }
    if ($schemas.Count -eq 0) { $schemas.Add((Get-SubSchema $Node 'additionalProperties')) }
    return , $schemas.ToArray()
}

function Get-SchemaValue {
    # The values of enum or const as a list; $null when the schema has neither.
    param([Parameter(Mandatory)]$Node)
    if ($Node.Contains('const')) { return , @(, $Node['const']) }
    if ($Node.Contains('enum')) { return , @($Node['enum']) }
    return $null
}

function Get-SchemaType {
    # The types a schema accepts: its type, the types of its enum or const values, or every type.
    param([Parameter(Mandatory)]$Node)
    if ($Node.Contains('type')) { return [string[]]@($Node['type']) }
    $values = Get-SchemaValue $Node
    if ($null -eq $values) { return [string[]]@('null', 'boolean', 'object', 'array', 'number', 'string') }
    return [string[]]@($values | ForEach-Object {
            if ($null -eq $_) { 'null' }
            elseif ($_ -is [bool]) { 'boolean' }
            elseif ($_ -is [string]) { 'string' }
            elseif ($_ -is [System.Collections.IDictionary]) { 'object' }
            elseif ($_ -is [System.Collections.IList]) { 'array' }
            elseif ($_ -is [int] -or $_ -is [long]) { 'integer' }
            else { 'number' }
        } | Select-Object -Unique)
}

function Compare-SchemaBranch {
    # The findings of the pair that fits best; none when one pair has none. Branches with the same condition belong
    # together, however much their requirements differ; otherwise the pair with the fewest findings fits best.
    param([Parameter(Mandatory)][object[]]$Pairs, [switch]$IgnoreDefault)
    $best = $null
    foreach ($pair in $Pairs) {
        $findings = @(Compare-SchemaNode -Baseline $pair.Baseline -Candidate $pair.Candidate -Path $pair.Path | Where-Object { -not $IgnoreDefault -or -not $_.Item.EndsWith(':default') })
        if ($findings.Count -eq 0) { return }
        $conditions = @(foreach ($side in $pair.Baseline, $pair.Candidate) { if ($side -isnot [bool] -and $side.Contains('if')) { ConvertTo-CanonicalJson $side['if'] } })
        $same = $conditions.Count -eq 2 -and $conditions[0] -ceq $conditions[1]
        if ($null -eq $best -or ($same -and -not $best.Same) -or ($same -eq $best.Same -and $findings.Count -lt $best.Findings.Count)) { $best = @{ Same = $same; Findings = $findings } }
    }
    return $best.Findings
}

function Compare-SchemaNode {
    # { Item, Change } for everything that makes Candidate refuse a value Baseline accepts. Both are resolved schemas.
    # Two limits: the overlap of oneOf branches is not looked at, and a loosened pattern counts as a change.
    param([Parameter(Mandatory)]$Baseline, [Parameter(Mandatory)]$Candidate, [AllowEmptyString()][string]$Path = '')
    $report = { param($Item, $Change) [pscustomobject]@{ Item = $Item; Change = $Change } }
    $join = { param($Name) if ($Path) { "$Path.$Name" } else { $Name } }
    if ($Baseline -is [bool]) { return }
    if ($Candidate -is [bool]) { return & $report $Path 'is removed: a value that was accepted is now refused' }

    if ($Baseline.Contains('default')) {
        $was = Format-ContractValue $Baseline['default']
        $is = if ($Candidate.Contains('default')) { Format-ContractValue $Candidate['default'] } else { 'none' }
        if ($was -cne $is) { & $report "${Path}:default" "the default changed from $was to $is" }
    }

    # Values and types
    $newValues = Get-SchemaValue $Candidate
    if ($null -ne $newValues) {
        $oldValues = Get-SchemaValue $Baseline
        if ($null -eq $oldValues) {
            & $report "${Path}:enum" "only these values are accepted now: $(@($newValues | ForEach-Object { Format-ContractValue $_ }) -join ', ')"
        } else {
            $known = @($newValues | ForEach-Object { ConvertTo-CanonicalJson $_ })
            foreach ($value in $oldValues) {
                if ((ConvertTo-CanonicalJson $value) -cnotin $known) { & $report "$Path=$(Format-ContractValue $value)" 'the value is no longer accepted' }
            }
        }
    }
    if ($Candidate.Contains('type')) {
        $accepted = Get-SchemaType $Candidate
        $lost = @(Get-SchemaType $Baseline | Where-Object { $_ -cnotin $accepted -and -not ($_ -ceq 'integer' -and 'number' -cin $accepted) })
        if ($lost.Count -gt 0) { & $report "${Path}:type" "no longer accepts the type $($lost -join ', '), only $($accepted -join ', ')" }
    }

    # Bounds
    foreach ($keyword in $script:LowerBounds + $script:UpperBounds) {
        if (-not $Candidate.Contains($keyword)) { continue }
        $limit = $Candidate[$keyword]
        $was = if ($Baseline.Contains($keyword)) { $Baseline[$keyword] } else { $null }
        $tighter = if ($null -eq $was) { $true } elseif ($keyword -cin $script:LowerBounds) { $limit -gt $was } else { $limit -lt $was }
        if ($tighter) { & $report "${Path}:$keyword" "$keyword is now $limit (was $(if ($null -eq $was) { 'absent' } else { $was }))" }
    }
    if ($Candidate.Contains('uniqueItems') -and $Candidate['uniqueItems'] -and -not ($Baseline.Contains('uniqueItems') -and $Baseline['uniqueItems'])) {
        & $report "${Path}:uniqueItems" 'duplicate items are refused now'
    }

    # Objects
    $oldProperties = Get-SubSchema $Baseline 'properties'
    $newProperties = Get-SubSchema $Candidate 'properties'
    foreach ($name in [string[]]@(@($oldProperties.get_Keys()) + @($newProperties.get_Keys()) | Select-Object -Unique)) {
        $oldSchemas = Get-PropertySchema $Baseline $name
        $newSchemas = Get-PropertySchema $Candidate $name
        if ($oldSchemas.Count -eq 1 -and $newSchemas.Count -eq 1) { Compare-SchemaNode -Baseline $oldSchemas[0] -Candidate $newSchemas[0] -Path (& $join $name); continue }
        # A default is no constraint, so the pairs are judged without it: a pattern neither makes up for a changed
        # default nor has to repeat an unchanged one. The defaults come from the listed schemas (the first ones).
        foreach ($new in $newSchemas) {
            Compare-SchemaBranch -IgnoreDefault -Pairs @(foreach ($old in $oldSchemas) { @{ Baseline = $old; Candidate = $new; Path = (& $join $name) } })
        }
        Compare-SchemaNode -Baseline $oldSchemas[0] -Candidate $newSchemas[0] -Path (& $join $name) | Where-Object { $_.Item.EndsWith(':default') }
    }
    $oldPatterns = Get-SubSchema $Baseline 'patternProperties'
    $newPatterns = Get-SubSchema $Candidate 'patternProperties'
    foreach ($pattern in [string[]]@(@($oldPatterns.get_Keys()) + @($newPatterns.get_Keys()) | Select-Object -Unique)) {
        # A new pattern may overlap any old one, which cannot be told from the expressions, so it is held against all.
        $sources = @(if ($oldPatterns.Contains($pattern)) { $oldPatterns[$pattern] } else { Get-SubSchema $Baseline 'additionalProperties'; foreach ($key in [string[]]@($oldPatterns.get_Keys())) { $oldPatterns[$key] } })
        $new = if ($newPatterns.Contains($pattern)) { $newPatterns[$pattern] } else { Get-SubSchema $Candidate 'additionalProperties' }
        foreach ($old in $sources) { Compare-SchemaNode -Baseline $old -Candidate $new -Path (& $join "/$pattern/") }
    }
    $oldOther = Get-SubSchema $Baseline 'additionalProperties'
    $newOther = Get-SubSchema $Candidate 'additionalProperties'
    if ($oldOther -isnot [bool] -and $newOther -is [bool]) { & $report "${Path}:additionalProperties" 'unlisted properties are refused now' }
    elseif ($Candidate.Contains('additionalProperties')) { Compare-SchemaNode -Baseline $oldOther -Candidate $newOther -Path (& $join '*') }
    if ($Candidate.Contains('required')) {
        $required = @(if ($Baseline.Contains('required')) { $Baseline['required'] })
        foreach ($name in $Candidate['required']) { if ($name -cnotin $required) { & $report "$(& $join $name):required" 'is required now' } }
    }

    # Arrays
    if ($Candidate.Contains('items')) { Compare-SchemaNode -Baseline (Get-SubSchema $Baseline 'items') -Candidate $Candidate['items'] -Path "${Path}[]" }
    if ($Candidate.Contains('contains')) {
        if ($Baseline.Contains('contains')) { Compare-SchemaNode -Baseline $Baseline['contains'] -Candidate $Candidate['contains'] -Path "${Path}[contains]" }
        else { & $report "${Path}:contains" 'an item of a given form is required now' }
    }

    # Combinations
    if ($Candidate.Contains('allOf')) {
        $oldBranches = @(if ($Baseline.Contains('allOf')) { $Baseline['allOf'] }) + @(, $Baseline)
        for ($i = 0; $i -lt $Candidate['allOf'].Count; $i++) {
            $branch = $Candidate['allOf'][$i]
            Compare-SchemaBranch -Pairs @(foreach ($old in $oldBranches) { @{ Baseline = $old; Candidate = $branch; Path = "$Path.allOf[$i]".TrimStart('.') } })
        }
    }
    foreach ($keyword in 'anyOf', 'oneOf') {
        if (-not $Candidate.Contains($keyword)) { continue }
        $source = @('oneOf', 'anyOf' | Where-Object { $Baseline.Contains($_) -and ($keyword -ceq 'anyOf' -or $_ -ceq 'oneOf') })
        if ($source.Count -gt 0) {
            $oldBranches = @($Baseline[$source[0]])
            for ($i = 0; $i -lt $oldBranches.Count; $i++) {
                Compare-SchemaBranch -Pairs @(foreach ($new in $Candidate[$keyword]) { @{ Baseline = $oldBranches[$i]; Candidate = $new; Path = "$Path.$keyword[$i]".TrimStart('.') } })
            }
        } elseif (@(Compare-SchemaBranch -Pairs @(foreach ($new in $Candidate[$keyword]) { @{ Baseline = $Baseline; Candidate = $new; Path = $Path } })).Count -gt 0) {
            & $report "${Path}:$keyword" "a value must match one of the $keyword branches now"
        }
    }
    if ($Candidate.Contains('if') -and ($Candidate.Contains('then') -or $Candidate.Contains('else'))) {
        if ($Baseline.Contains('if') -and (ConvertTo-CanonicalJson $Baseline['if']) -ceq (ConvertTo-CanonicalJson $Candidate['if'])) {
            foreach ($keyword in 'then', 'else') { Compare-SchemaNode -Baseline (Get-SubSchema $Baseline $keyword) -Candidate (Get-SubSchema $Candidate $keyword) -Path (& $join $keyword) }
        } else {
            & $report "${Path}:if" "a conditional requirement was added or its condition changed: if $(ConvertTo-CanonicalJson $Candidate['if'])"
        }
    }

    # Everything else: only an equal or a removed keyword is known to be safe.
    foreach ($keyword in [string[]]@($Candidate.get_Keys())) {
        if ($keyword -cin $script:ComparedKeywords) { continue }
        if (-not $Baseline.Contains($keyword)) { & $report "${Path}:$keyword" "$keyword $(ConvertTo-CanonicalJson $Candidate[$keyword]) was added" }
        elseif ((ConvertTo-CanonicalJson $Baseline[$keyword]) -cne (ConvertTo-CanonicalJson $Candidate[$keyword])) { & $report "${Path}:$keyword" "$keyword changed from $(ConvertTo-CanonicalJson $Baseline[$keyword]) to $(ConvertTo-CanonicalJson $Candidate[$keyword]), which cannot be shown to be a loosening" }
    }
    if ($Baseline.Contains('minContains') -and -not $Candidate.Contains('minContains') -and $Candidate.Contains('contains')) { & $report "${Path}:minContains" 'minContains was removed, so it is 1 again' }
}

function Compare-ContractSchema {
    <#
    .SYNOPSIS
    The findings of two sets of schemas: a file that validated and no longer does.
    .DESCRIPTION
    -Baseline and -Candidate map a schema file name to its parsed JSON (Read-ContractSchema). Findings of the settings
    schema have the surface 'settings' and the key as Item (publish.gistId), the others 'schema' and <file>#<path>.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Baseline, [Parameter(Mandatory)][System.Collections.IDictionary]$Candidate)
    foreach ($file in [string[]]@($Baseline.get_Keys() | Sort-Object)) {
        if (-not $Candidate.Contains($file)) { New-ContractFinding 'schema' "$file#" 'the schema file is removed'; continue }
        $old = Resolve-SchemaNode -Set $Baseline -File $file -Node $Baseline[$file]
        $new = Resolve-SchemaNode -Set $Candidate -File $file -Node $Candidate[$file]
        foreach ($finding in @(Compare-SchemaNode -Baseline $old -Candidate $new)) {
            if ($file -ceq $script:SettingsSchema) { New-ContractFinding 'settings' $finding.Item $finding.Change }
            else { New-ContractFinding 'schema' "$file#$($finding.Item)" $finding.Change }
        }
    }
}

function Read-ContractSchema {
    <#
    .SYNOPSIS
    The schemas of a checkout: file name to parsed JSON. A checkout without schemas throws.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root)
    $set = New-OrdinalDictionary
    foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $Root 'schemas') -File -Filter '*.json' -ErrorAction Stop)) {
        $set[$file.Name] = [System.IO.File]::ReadAllText($file.FullName) | ConvertFrom-Json -AsHashtable -ErrorAction Stop
    }
    if (@($set.get_Keys()).Count -eq 0) { throw "No schemas under $Root" }
    return $set
}

#endregion

#region Validate checks

function Get-CommandArgument {
    # The named arguments of a command: name to AST, $null for a switch. A splat cannot be read, so it throws.
    param([Parameter(Mandatory)][System.Management.Automation.Language.CommandAst]$Command)
    $arguments = @{}
    $elements = $Command.CommandElements
    for ($i = 1; $i -lt $elements.Count; $i++) {
        $element = $elements[$i]
        if ($element -is [System.Management.Automation.Language.VariableExpressionAst] -and $element.Splatted) { throw "Line $($element.Extent.StartLineNumber): a splatted $($Command.GetCommandName()) cannot be compared" }
        if ($element -isnot [System.Management.Automation.Language.CommandParameterAst]) { continue }
        $value = $element.Argument
        if ($null -eq $value -and $i + 1 -lt $elements.Count -and $elements[$i + 1] -isnot [System.Management.Automation.Language.CommandParameterAst]) { $value = $elements[$i + 1]; $i++ }
        $arguments[$element.ParameterName] = $value
    }
    return $arguments
}

function Test-VariableName {
    param([AllowNull()]$Node, [Parameter(Mandatory)][string]$Name)
    return $Node -is [System.Management.Automation.Language.VariableExpressionAst] -and $Node.VariablePath.UserPath -ieq $Name
}

function Get-VariableAssignment {
    # Every statement of a function that gives a variable a value: assignments, typed or several at once, and foreach.
    param([Parameter(Mandatory)]$Function, [Parameter(Mandatory)][string]$Name)
    $wanted = $Name
    return @($Function.Body.FindAll({
                param($node)
                if ($node -is [System.Management.Automation.Language.ForEachStatementAst]) { return Test-VariableName $node.Variable $wanted }
                if ($node -isnot [System.Management.Automation.Language.AssignmentStatementAst]) { return $false }
                return @($node.Left.FindAll({ param($left) Test-VariableName $left $wanted }, $true)).Count -gt 0
            }, $true))
}

function Get-FindingSeverity {
    # { Kind, Text } of a -Severity argument: error, warning, deprecation (a warning until the date of a registry
    # entry) or conditional, with the expression. A variable takes the value of its one assignment in the function; with
    # several different ones it is conditional, wherever they stand.
    param([Parameter(Mandatory)]$Argument, [Parameter(Mandatory)]$Function)
    $expression = $Argument
    if ($Argument -is [System.Management.Automation.Language.VariableExpressionAst]) {
        $name = $Argument.VariablePath.UserPath
        $assignments = @(Get-VariableAssignment -Function $Function -Name $name)
        if ($assignments.Count -eq 0) { throw "Line $($Argument.Extent.StartLineNumber): the severity `$$name has no assignment in $($Function.Name)" }
        $texts = @($assignments | ForEach-Object { ($_.Extent.Text -replace '\s+', ' ').Trim() } | Select-Object -Unique)
        $plain = $assignments[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $assignments[0].Operator -eq [System.Management.Automation.Language.TokenKind]::Equals
        if ($texts.Count -gt 1 -or -not $plain) { return [pscustomobject]@{ Kind = 'conditional'; Text = $texts -join '; ' } }
        $expression = $assignments[0].Right
    }
    $text = ($expression.Extent.Text -replace '\s+', ' ').Trim()
    $kind = switch -Regex ($text) {
        "^['`"]?error['`"]?$" { 'error'; break }
        "^['`"]?warning['`"]?$" { 'warning'; break }
        "^if \(\`$\w+\.Expired\) \{ 'error' \} else \{ 'warning' \}$" { 'deprecation'; break }
        default { 'conditional' }
    }
    return [pscustomobject]@{ Kind = $kind; Text = $text }
}

function Get-ContractCheck {
    <#
    .SYNOPSIS
    The findings a Rulebook.Validate source can report: { Rule, Message, Severity, Text }, one per call.
    .DESCRIPTION
    Reads the source, never runs it: every Add-Finding call with a literal -Rule, and every call of a function that
    passes its own -Rule parameter on to Add-Finding (Test-SchemaFile), with the severity used there. A call the
    reader does not understand throws, so a check cannot drop out of the comparison unseen.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Source)
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Source, [ref]$null, [ref]$errors)
    if ($errors.Count -gt 0) { throw "The Validate module does not parse: $($errors[0].Message)" }
    $checks = [System.Collections.Generic.List[object]]::new()
    $wrappers = @{}
    $clean = { param($Text) ($Text -replace '\s+', ' ').Trim() -replace '^(["''])(.*)\1$', '$2' }
    $calls = @(foreach ($command in $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true)) {
            $function = $command.Parent
            while ($null -ne $function -and $function -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $function = $function.Parent }
            [pscustomobject]@{ Function = $function; Command = $command; Name = $command.GetCommandName() }
        })
    foreach ($call in $calls) {
        if ($call.Name -ine 'Add-Finding') { continue }
        if ($null -eq $call.Function) { throw "Line $($call.Command.Extent.StartLineNumber): Add-Finding outside a function" }
        $arguments = Get-CommandArgument $call.Command
        foreach ($name in 'Rule', 'Severity', 'Message') { if ($null -eq $arguments[$name]) { throw "Line $($call.Command.Extent.StartLineNumber): Add-Finding without a readable -$name" } }
        $severity = Get-FindingSeverity -Argument $arguments['Severity'] -Function $call.Function
        if ($arguments['Rule'] -is [System.Management.Automation.Language.VariableExpressionAst]) {
            $variable = $arguments['Rule'].VariablePath.UserPath
            $parameters = @($call.Function.Parameters) + @(if ($null -ne $call.Function.Body.ParamBlock) { $call.Function.Body.ParamBlock.Parameters })
            if ($variable -ine 'Rule' -or @($parameters | Where-Object { $null -ne $_ -and (Test-VariableName $_.Name 'Rule') }).Count -eq 0 -or @(Get-VariableAssignment -Function $call.Function -Name 'Rule').Count -gt 0) {
                throw "Line $($call.Command.Extent.StartLineNumber): -Rule `$$variable is not the unchanged -Rule parameter of $($call.Function.Name), so its checks cannot be compared"
            }
            if ($wrappers.ContainsKey($call.Function.Name)) { throw "$($call.Function.Name) has more than one Add-Finding with a variable -Rule" }
            $wrappers[$call.Function.Name] = $severity
        } else {
            $checks.Add([pscustomobject]@{ Rule = & $clean $arguments['Rule'].Extent.Text; Message = & $clean $arguments['Message'].Extent.Text; Severity = $severity.Kind; Text = $severity.Text })
        }
    }
    $called = @{}
    foreach ($call in $calls) {
        if ([string]::IsNullOrEmpty($call.Name) -or -not $wrappers.ContainsKey($call.Name)) { continue }
        $arguments = Get-CommandArgument $call.Command
        if ($arguments['Rule'] -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { throw "Line $($call.Command.Extent.StartLineNumber): $($call.Name) without a literal -Rule" }
        $called[$call.Name] = $true
        $message = @(foreach ($name in @($arguments.get_Keys() | Sort-Object)) { if ($name -cnotin 'Rule', 'Context', 'Blocking') { "-$name $($arguments[$name].Extent.Text)" } }) -join ' '
        $checks.Add([pscustomobject]@{ Rule = $arguments['Rule'].Value; Message = "$($call.Name) $message"; Severity = $wrappers[$call.Name].Kind; Text = $wrappers[$call.Name].Text })
    }
    foreach ($name in $wrappers.get_Keys()) { if (-not $called.ContainsKey($name)) { throw "$name passes its -Rule on to Add-Finding, but nothing calls it" } }
    if ($checks.Count -eq 0) { throw 'The Validate module has no Add-Finding call' }
    return $checks.ToArray()
}

function Get-TextSimilarity {
    # The share of words two messages have in common (0 to 1).
    param([string]$Left, [string]$Right)
    $a = [System.Collections.Generic.HashSet[string]]::new([string[]]@([regex]::Matches($Left, '\w+') | ForEach-Object Value))
    $b = [System.Collections.Generic.HashSet[string]]::new([string[]]@([regex]::Matches($Right, '\w+') | ForEach-Object Value))
    $common = @($a | Where-Object { $b.Contains($_) }).Count
    $all = $a.Count + $b.Count - $common
    if ($all -eq 0) { return 0.0 }
    return $common / $all
}

function Compare-ContractCheck {
    <#
    .SYNOPSIS
    The findings of two Rulebook.Validate sources: a check that became an error, or a new one that starts as one.
    .DESCRIPTION
    Checks are matched per rule on the message, then a reworded one on the most similar message (half the words or
    more). A deprecation (error only once a registry entry has expired) counts as a warning. An error whose condition
    widened under the same message is not visible here.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Baseline, [Parameter(Mandatory)][string]$Candidate)
    $old = [System.Collections.Generic.List[object]]::new(@(Get-ContractCheck -Source $Baseline))
    $open = [System.Collections.Generic.List[object]]::new()
    $pairs = [System.Collections.Generic.List[object]]::new()
    foreach ($check in @(Get-ContractCheck -Source $Candidate)) {
        # Of several checks with the same message the one with the same severity first.
        $match = $old | Where-Object { $_.Rule -ceq $check.Rule -and $_.Message -ceq $check.Message } | Sort-Object { $_.Text -cne $check.Text } -Stable | Select-Object -First 1
        if ($null -eq $match) { $open.Add($check); continue }
        [void]$old.Remove($match)
        $pairs.Add(@{ Old = $match; New = $check })
    }
    while ($true) {
        $best = $null
        foreach ($check in $open) {
            foreach ($candidateMatch in $old) {
                if ($candidateMatch.Rule -cne $check.Rule) { continue }
                $score = Get-TextSimilarity $candidateMatch.Message $check.Message
                if ($score -ge 0.5 -and ($null -eq $best -or $score -gt $best.Score)) { $best = @{ Score = $score; Old = $candidateMatch; New = $check } }
            }
        }
        if ($null -eq $best) { break }
        [void]$old.Remove($best.Old)
        [void]$open.Remove($best.New)
        $pairs.Add($best)
    }
    foreach ($pair in $pairs) {
        $was = $pair.Old
        $is = $pair.New
        $item = "$($is.Rule): $($is.Message)"
        if ($script:SeverityRank[$is.Severity] -gt $script:SeverityRank[$was.Severity]) {
            New-ContractFinding 'validate' $item "the severity went from $($was.Severity) to $($is.Severity)"
        } elseif ($is.Severity -ceq 'conditional' -and $was.Severity -ceq 'conditional' -and $is.Text -cne $was.Text) {
            New-ContractFinding 'validate' $item "the condition of the severity changed from '$($was.Text)' to '$($is.Text)'"
        }
    }
    foreach ($check in $open) {
        if ($script:SeverityRank[$check.Severity] -gt 0) { New-ContractFinding 'validate' "$($check.Rule): $($check.Message)" "a new check starts as $($check.Severity), not as a warning" }
    }
}

#endregion

#region Actions

function Get-ContractAction {
    <#
    .SYNOPSIS
    The inputs and outputs of an action.yaml: { Inputs (name to required), Outputs (names) }.
    .DESCRIPTION
    Reads the layout the engine's action files use (two spaces a level, one key a line); any other layout of the two
    blocks throws. GitHub matches input names without regard to case, so the maps do too.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Text)
    $blocks = @{ inputs = [ordered]@{}; outputs = [ordered]@{} }
    $block = $null
    $name = $null
    $number = 0
    foreach ($line in $Text.Replace("`r`n", "`n").Split("`n")) {
        $number++
        if ($line -match '^\s*(#.*)?$') { continue }
        if ($line -match '^\S') {
            $block = if ($line -cmatch '^(inputs|outputs):\s*(#.*)?$') { $Matches[1] } else { $null }
            if ($null -eq $block -and $line -cmatch '^[''"]?(inputs|outputs)\b') { throw "Line ${number}: '$line' is not a layout the comparison reads" }
            $name = $null
            continue
        }
        if ($null -eq $block) { continue }
        if ($line -match '^  ([''"]?)([A-Za-z_][A-Za-z0-9_-]*)\1:\s*(#.*)?$') {
            $name = $Matches[2]
            $blocks[$block][$name] = $false
        } elseif ($null -ne $name -and $line -match '^    ([A-Za-z]+):\s*(.*)$') {
            if ($Matches[1] -cne 'required') { continue }
            if ($Matches[2] -notmatch '^([''"]?)(true|false)\1\s*(#.*)?$') { throw "Line ${number}: '$line' is not a layout the comparison reads" }
            $blocks[$block][$name] = $Matches[2] -ieq 'true'
        } elseif ($null -eq $name -or $line -notmatch '^     ') {
            throw "Line ${number}: '$line' is not a layout the comparison reads"
        }
    }
    return [pscustomobject]@{ Inputs = $blocks['inputs']; Outputs = $blocks['outputs'] }
}

function Compare-ContractAction {
    <#
    .SYNOPSIS
    The findings of two sets of actions (name to the text of action.yaml): a removed action, input or output, and an
    input that is required now.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Baseline, [Parameter(Mandatory)][System.Collections.IDictionary]$Candidate)
    foreach ($action in [string[]]@($Baseline.get_Keys() | Sort-Object)) {
        if (-not $Candidate.Contains($action)) { New-ContractFinding 'action' $action 'the action is removed'; continue }
        $old = Get-ContractAction -Text $Baseline[$action]
        $new = Get-ContractAction -Text $Candidate[$action]
        foreach ($name in $old.Inputs.get_Keys()) { if (-not $new.Inputs.Contains($name)) { New-ContractFinding 'action' "$action.inputs.$name" 'the input is removed' } }
        foreach ($name in $new.Inputs.get_Keys()) {
            if ($new.Inputs[$name] -and -not ($old.Inputs.Contains($name) -and $old.Inputs[$name])) { New-ContractFinding 'action' "$action.inputs.${name}:required" 'the input is required now' }
        }
        foreach ($name in $old.Outputs.get_Keys()) { if (-not $new.Outputs.Contains($name)) { New-ContractFinding 'action' "$action.outputs.$name" 'the output is removed' } }
    }
}

function Read-ContractAction {
    <#
    .SYNOPSIS
    The actions of a checkout: folder name to the text of its action.yaml (or action.yml).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root)
    $set = New-OrdinalDictionary
    foreach ($folder in @(Get-ChildItem -LiteralPath (Join-Path $Root 'actions') -Directory -ErrorAction Stop)) {
        $file = @('action.yaml', 'action.yml' | ForEach-Object { Join-Path $folder.FullName $_ } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
        if ($file.Count -gt 0) { $set[$folder.Name] = [System.IO.File]::ReadAllText($file[0]) }
    }
    if (@($set.get_Keys()).Count -eq 0) { throw "No actions under $Root" }
    return $set
}

#endregion

#region File classes

function Get-ContractTemplatePath {
    <#
    .SYNOPSIS
    The files under template/ of a checkout, relative with '/'.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory)][string]$Root)
    $folder = [System.IO.Path]::GetFullPath((Join-Path $Root 'template'))
    return [string[]]@([System.IO.Directory]::EnumerateFiles($folder, '*', [System.IO.SearchOption]::AllDirectories) | ForEach-Object { [System.IO.Path]::GetRelativePath($folder, $_).Replace('\', '/') } | Sort-Object)
}

function Get-ContractFileClass {
    <#
    .SYNOPSIS
    The class Get-RulebookFileClass of a checkout gives each path: path to class, as if the template shipped the path.
    .DESCRIPTION
    With both updateMode settings at 'overwrite' the key is '<path> (updateMode overwrite)'.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string[]]$Path)
    $classes = New-OrdinalDictionary
    $output = Invoke-InRunspace -Parameters @{ Module = Join-Path $Root 'modules' 'Rulebook.Update.psd1'; Path = $Path } -Script {
        param([string]$Module, [string[]]$Path)
        $ErrorActionPreference = 'Stop'
        Import-Module $Module
        foreach ($mode in $null, 'overwrite') {
            $settings = if ($mode) { @{ site = @{ updateMode = $mode }; docs = @{ updateMode = $mode } } } else { @{} }
            foreach ($item in $Path) {
                $class = (Get-RulebookFileClass -Path $item -TemplatePaths @($item) -Settings $settings).Class
                [pscustomobject]@{ Key = if ($mode) { "$item (updateMode overwrite)" } else { $item }; Class = $class }
            }
        }
    }
    foreach ($entry in $output) { $classes[$entry.Key] = $entry.Class }
    return $classes
}

function Compare-ContractFileClass {
    <#
    .SYNOPSIS
    The findings of two class maps (Get-ContractFileClass over the same paths): a file that changed its class.
    .DESCRIPTION
    Item is <path>=<new class>. A move that also shows with updateMode 'overwrite' is one finding.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Baseline, [Parameter(Mandatory)][System.Collections.IDictionary]$Candidate)
    $suffix = ' (updateMode overwrite)'
    foreach ($key in [string[]]@($Baseline.get_Keys())) {
        $was = $Baseline[$key]
        $is = $Candidate[$key]
        if ($was -ceq $is) { continue }
        if ($key.EndsWith($suffix)) {
            $plain = $key.Substring(0, $key.Length - $suffix.Length)
            if ($Baseline[$plain] -ceq $was -and $Candidate[$plain] -ceq $is) { continue }
        }
        New-ContractFinding 'fileClass' "$key=$is" "the file class changed from $was to $is"
    }
}

#endregion

#region Deprecations and allowances

function Get-ContractDeprecation {
    <#
    .SYNOPSIS
    The deprecation registry of a checkout at a date: { Id, Date, Decision, Expired, Covers }; nothing when the
    checkout has no registry.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][datetime]$AsOf)
    Invoke-InRunspace -Parameters @{ Module = Join-Path $Root 'modules' 'Rulebook.Common.psd1'; AsOf = $AsOf } -Script {
        param([string]$Module, [datetime]$AsOf)
        $ErrorActionPreference = 'Stop'
        $common = Import-Module $Module -PassThru
        if (-not $common.ExportedFunctions.ContainsKey('Get-RulebookDeprecation')) { return }
        foreach ($entry in Get-RulebookDeprecation -Today $AsOf) {
            $covers = [string[]]@(if ($entry.PSObject.Properties['Covers']) { $entry.Covers })
            [pscustomobject]@{ Id = $entry.Id; Date = $entry.Date; Decision = $entry.Decision; Expired = $entry.Expired; Covers = $covers }
        }
    }
}

function Read-ContractAllowance {
    <#
    .SYNOPSIS
    The entries of allowed.json: { Key, Change, Reason, Decision, Date }. An incomplete entry throws.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $json = [System.IO.File]::ReadAllText($Path) | ConvertFrom-Json -AsHashtable -ErrorAction Stop
    foreach ($entry in $json['allowed']) {
        # ConvertFrom-Json makes a [datetime] of a date, and pwsh 7.4 has no -DateKind to stop it.
        if ($entry['date'] -is [datetime]) { $entry['date'] = $entry['date'].ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture) }
        foreach ($name in 'surface', 'item', 'change', 'reason', 'decision', 'date') {
            if ([string]::IsNullOrWhiteSpace([string]$entry[$name])) { throw "$(Split-Path -Leaf $Path): an entry has no $name" }
        }
        if ($entry['date'] -notmatch '^\d{4}-\d{2}-\d{2}$') { throw "$(Split-Path -Leaf $Path): '$($entry['date'])' is not a yyyy-MM-dd date" }
        [pscustomobject]@{ Key = "$($entry['surface']):$($entry['item'])"; Change = [string]$entry['change']; Reason = $entry['reason']; Decision = $entry['decision']; Date = $entry['date'] }
    }
}

function Resolve-ContractFinding {
    <#
    .SYNOPSIS
    The findings with Status ('breaking' or 'allowed') and AllowedBy.
    .DESCRIPTION
    A finding is allowed when its key <surface>:<item> is in Covers of an expired entry of -Deprecations (the registry
    of the baseline: published in an earlier release, date passed) or an entry of -Allowances has both that key and the
    Change, so a later and different change of the same item is not allowed by it.
    #>
    [CmdletBinding()]
    param([AllowEmptyCollection()][object[]]$Findings = @(), [AllowEmptyCollection()][object[]]$Deprecations = @(), [AllowEmptyCollection()][object[]]$Allowances = @())
    foreach ($finding in $Findings) {
        $key = "$($finding.Surface):$($finding.Item)"
        $covering = @($Deprecations | Where-Object { $_.Covers -ccontains $key })
        $expired = @($covering | Where-Object Expired)
        $allowance = @($Allowances | Where-Object { $_.Key -ceq $key -and $_.Change -ceq $finding.Change })
        $status = 'breaking'
        $by = ''
        if ($expired.Count -gt 0) {
            $status = 'allowed'
            $by = "deprecation $($expired[0].Id) ($($expired[0].Decision)), expired after $($expired[0].Date)"
        } elseif ($allowance.Count -gt 0) {
            $status = 'allowed'
            $by = "$($allowance[0].Decision) ($($allowance[0].Date)): $($allowance[0].Reason)"
        } elseif ($covering.Count -gt 0) {
            $by = "not yet: deprecation $($covering[0].Id) runs until $($covering[0].Date)"
        }
        [pscustomobject]@{ PSTypeName = 'Rulebook.ContractResult'; Surface = $finding.Surface; Item = $finding.Item; Change = $finding.Change; Status = $status; AllowedBy = $by }
    }
}

#endregion

Export-ModuleMember -Function @(
    'Compare-ContractAction', 'Compare-ContractCheck', 'Compare-ContractFileClass', 'Compare-ContractSchema', 'Get-ContractAction', 'Get-ContractCheck',
    'Get-ContractDeprecation', 'Get-ContractFileClass', 'Get-ContractTemplatePath', 'Read-ContractAction', 'Read-ContractAllowance', 'Read-ContractSchema',
    'Resolve-ContractFinding'
)
