#requires -Version 7.4
# Rulebook.Action: the helpers the entry scripts under actions/ share (#58). Workflow command escaping and the
# annotation lines, the run context (annotations, error messages, the first failure kind, the secrets to hide), the job
# summary and GITHUB_OUTPUT writers, path resolution against the PowerShell location, the settings reader with the
# secret name check (Get-RulebookActionSettings, #120), and the Markdown helpers for summaries and pull request bodies (Format-TableCell,
# ConvertTo-SingleLine, Get-EffectiveDiffBlock, Limit-SummaryText). A leaf module: it imports no other engine module, so
# every module and entry script can import it.

Set-StrictMode -Version 3.0

function Format-AnnotationText {
    <#
    .SYNOPSIS
    Workflow command escaping: the message part escapes %, CR and LF; a property value (-Property) also : and ,.
    .DESCRIPTION
    $null comes back as ''.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Position = 0)][AllowNull()][AllowEmptyString()][string]$Text, [switch]$Property)
    if ($null -eq $Text) { return '' }
    $escaped = $Text.Replace('%', '%25').Replace("`r", '%0D').Replace("`n", '%0A')
    if ($Property) { $escaped = $escaped.Replace(':', '%3A').Replace(',', '%2C') }
    return $escaped
}

function ConvertTo-SingleLine {
    <#
    .SYNOPSIS
    A message on one Markdown line (list item or paragraph): CR and LF become spaces; no table escaping.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Position = 0)][AllowNull()][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    return $Text.Replace("`r", ' ').Replace("`n", ' ')
}

function Format-TableCell {
    <#
    .SYNOPSIS
    Text for a Markdown table cell: | escaped, CR and LF become spaces.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Position = 0)][AllowNull()][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    return $Text.Replace('|', '\|').Replace("`r", ' ').Replace("`n", ' ')
}

function New-ActionContext {
    <#
    .SYNOPSIS
    The run context of an entry script: { Title, Annotations, ErrorMessages, Failure, Secrets }.
    .DESCRIPTION
    Title is the default annotation title (the action name). Annotations collects every workflow command line
    Add-Annotation writes, ErrorMessages the message of every error annotation (unescaped), and Failure holds the
    first failure kind Add-Failure records ($null until then). Publish lists ErrorMessages in its failure summary.
    Secrets holds the values Add-Secret records and Hide-Secret replaces.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Builds an object; changes no state')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][string]$Title)
    return [pscustomobject]@{
        Title         = $Title
        Annotations   = [System.Collections.Generic.List[string]]::new()
        ErrorMessages = [System.Collections.Generic.List[string]]::new()
        Failure       = $null
        Secrets       = [System.Collections.Generic.List[string]]::new()
    }
}

function Add-Secret {
    <#
    .SYNOPSIS
    Records a secret value in -Context, so that Hide-Secret and Add-Annotation replace it.
    .DESCRIPTION
    The value is recorded trimmed (a secret pasted with a line end may appear without it), and that also on one line
    (as ConvertTo-SingleLine writes it). A value below four characters is not recorded.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][pscustomobject]$Context, [Parameter(Mandatory)][AllowNull()][AllowEmptyString()][string]$Value)
    $trimmed = ([string]$Value).Trim()
    if ($trimmed.Length -lt 4) { return }
    foreach ($form in $trimmed, (ConvertTo-SingleLine $trimmed)) {
        if (-not $Context.Secrets.Contains($form)) { $Context.Secrets.Add($form) }
    }
}

function Hide-Secret {
    <#
    .SYNOPSIS
    The text with every secret of -Context replaced by ***: ::add-mask:: masks the log, not a comment or a summary.
    .DESCRIPTION
    Longer values are replaced first, so a secret that contains another one goes as a whole. $null comes back as ''.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][pscustomobject]$Context, [Parameter(Position = 0)][AllowNull()][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    foreach ($secret in @($Context.Secrets | Sort-Object -Property Length -Descending)) { $Text = $Text.Replace($secret, '***') }
    return $Text
}

function Add-Annotation {
    <#
    .SYNOPSIS
    Writes one workflow command, ::<command> [file=<file>,]title=<title>::<message>, and collects it in -Context.
    .DESCRIPTION
    -Title defaults to the title of the context. File and title are escaped as property values, the message as the
    message part, with the secrets of the context hidden (Hide-Secret). An error annotation also adds that message
    (unescaped) to Context.ErrorMessages. Returns nothing.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][pscustomobject]$Context,
        [ValidateSet('error', 'warning', 'notice')][string]$Command = 'error',
        [AllowNull()][AllowEmptyString()][string]$File,
        [AllowNull()][AllowEmptyString()][string]$Title,
        [Parameter(Mandatory)][AllowNull()][AllowEmptyString()][string]$Message
    )
    if (-not $PSBoundParameters.ContainsKey('Title')) { $Title = $Context.Title }
    $Message = Hide-Secret -Context $Context $Message
    $properties = "title=$(Format-AnnotationText $Title -Property)"
    if ($File) { $properties = "file=$(Format-AnnotationText $File -Property),$properties" }
    $line = "::$Command $properties::$(Format-AnnotationText $Message)"
    $Context.Annotations.Add($line)
    if ($Command -eq 'error') { $Context.ErrorMessages.Add($Message) }
    Write-Host $line
}

function Add-Failure {
    <#
    .SYNOPSIS
    Records the failure kind of the run in -Context; the first kind wins.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][pscustomobject]$Context, [Parameter(Mandatory)][string]$Kind)
    if ($null -eq $Context.Failure) { $Context.Failure = $Kind }
}

function Resolve-ActionPath {
    <#
    .SYNOPSIS
    A path made absolute against the PowerShell location ([System.IO.File] would resolve it against the process
    directory). An empty path comes back as it is; the path need not exist.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Position = 0)][AllowNull()][AllowEmptyString()][string]$Path)
    if ([string]::IsNullOrEmpty($Path)) { return $Path }
    return $PSCmdlet.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
}

function Write-Text {
    <#
    .SYNOPSIS
    Appends -Text to the file -Path (UTF-8 without BOM, CRLF written as LF); nothing when -Path is empty.
    #>
    [CmdletBinding()]
    param([AllowNull()][AllowEmptyString()][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Path)) { return }
    [System.IO.File]::AppendAllText((Resolve-ActionPath $Path), $Text.Replace("`r`n", "`n"), [System.Text.UTF8Encoding]::new($false))
}

function Write-ActionOutput {
    <#
    .SYNOPSIS
    Appends one key=value line per entry of -Outputs, in its order, to -Path (default GITHUB_OUTPUT).
    .DESCRIPTION
    A value is written as PowerShell interpolates it ($null as ''). A value with CR or LF is written in the
    heredoc form, key<<ghadelim_<guid>, the value, the delimiter, so it cannot forge another output line. Nothing
    is written when -Path is empty or -Outputs has no entry.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Outputs,
        [AllowNull()][AllowEmptyString()][string]$Path = $env:GITHUB_OUTPUT
    )
    if ([string]::IsNullOrEmpty($Path) -or $Outputs.Count -eq 0) { return }
    $text = [System.Text.StringBuilder]::new()
    foreach ($entry in $Outputs.GetEnumerator()) {
        $value = "$($entry.Value)"
        if ($value.Contains("`r") -or $value.Contains("`n")) {
            $delimiter = 'ghadelim_' + [guid]::NewGuid().ToString('n')
            [void]$text.Append("$($entry.Key)<<$delimiter`n$value`n$delimiter`n")
        } else {
            [void]$text.Append("$($entry.Key)=$value`n")
        }
    }
    Write-Text -Path $Path -Text $text.ToString()
}

function Get-SettingValue {
    <#
    .SYNOPSIS
    The value at -Path in the parsed settings; $null when a key on the way is missing or not an object.
    #>
    [CmdletBinding()]
    param([AllowNull()][object]$Settings, [Parameter(Mandatory)][string[]]$Path)
    $value = $Settings
    foreach ($key in $Path) {
        if ($value -isnot [System.Collections.IDictionary] -or -not $value.Contains($key)) { return $null }
        $value = $value[$key]
    }
    return $value
}

function Get-RulebookActionSettings {
    <#
    .SYNOPSIS
    The settings an entry script needs, read from .github/Rulebook-Settings.json under -RepositoryRoot.
    .DESCRIPTION
    Returns { Settings, SecretName, SecretNameReason, SecretNameError, Labels, CreatePullRequest, TemplateUrl,
    TemplateSha }:
    - Settings: the parsed file (hashtables); $null when it is missing or not JSON.
    - SecretName: ghTokenWorkflowSecretName, or GHTOKENWORKFLOW when the setting is absent, empty or invalid.
    - SecretNameReason and SecretNameError: $null, or for an invalid name the finding in short and the same with the
      naming rule. The caller decides when that is a failure, and appends its docs link.
    - Labels: the non-empty strings of commitOptions.pullRequestLabels.
    - CreatePullRequest: commitOptions.createPullRequest, $true when absent, read as the "Read the settings" step of
      the shipped workflows reads it.
    - TemplateUrl and TemplateSha: as text, '' when absent.
    With -Required a missing file or invalid JSON throws; without it the defaults come back, because Validate reports
    the file. Only the name of the secret is read, never its value.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Settings is the name of the file it reads')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][string]$RepositoryRoot, [switch]$Required)
    $settingsFile = Join-Path $RepositoryRoot '.github' 'Rulebook-Settings.json'
    $settings = $null
    if (Test-Path -LiteralPath $settingsFile -PathType Leaf) {
        try {
            $settings = Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json -AsHashtable -ErrorAction Stop
        } catch {
            if ($Required) { throw "Invalid JSON in .github/Rulebook-Settings.json: $($_.Exception.Message)" }
            $settings = $null
        }
    } elseif ($Required) {
        throw "Settings missing: .github/Rulebook-Settings.json in $RepositoryRoot"
    }

    $secretName = 'GHTOKENWORKFLOW'
    $reason = $null
    $name = [string](Get-SettingValue -Settings $settings -Path 'ghTokenWorkflowSecretName')
    if (-not [string]::IsNullOrEmpty($name)) {
        if ($name -cmatch '^[A-Za-z_][A-Za-z0-9_]*$' -and $name -inotmatch '^GITHUB_') {
            $secretName = $name
        } else {
            $reason = "ghTokenWorkflowSecretName '$name' in .github/Rulebook-Settings.json is not a valid secret name"
        }
    }
    $options = Get-SettingValue -Settings $settings -Path 'commitOptions'
    $createPullRequest = $true
    if ($options -is [System.Collections.IDictionary] -and $options.Contains('createPullRequest')) { $createPullRequest = [bool]$options['createPullRequest'] }

    return [pscustomobject]@{
        Settings          = $settings
        SecretName        = $secretName
        SecretNameReason  = $reason
        SecretNameError   = if ($null -ne $reason) { "$reason (letters, digits and underscores, not starting with a digit or GITHUB_)." } else { $null }
        Labels            = [string[]]@(Get-SettingValue -Settings $settings -Path 'commitOptions', 'pullRequestLabels' | Where-Object { $_ -is [string] -and $_ -ne '' })
        CreatePullRequest = $createPullRequest
        TemplateUrl       = [string](Get-SettingValue -Settings $settings -Path 'templateUrl')
        TemplateSha       = [string](Get-SettingValue -Settings $settings -Path 'templateSha')
    }
}

function Get-EffectiveDiffBlock {
    <#
    .SYNOPSIS
    One Markdown block per endpoint: a heading and a | Id | Before | After | Decided by | table.
    .DESCRIPTION
    The one rendering of the Compare-RulebookEndpoints rows: the job summary of Validate.ps1, the pull request
    bodies and job summaries of the update and scan actions and the job summary of the change actions use it.
    Endpoints in the order of -Diff (settings order). Lines end with the platform line ending; the callers
    normalize to LF.
    .NOTES
    The array is returned with a leading comma so that a one-element result stays an array. Callers assign it
    directly or to [string[]] and never wrap the call in @(), which would nest it and print System.String[] (#75).
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([AllowNull()][AllowEmptyCollection()][object[]]$Diff, [string]$Heading = '###')
    $blocks = [System.Collections.Generic.List[string]]::new()
    # Endpoints in the order of the diff (settings order); Group-Object would sort them by name.
    $groups = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::Ordinal)
    foreach ($row in @($Diff)) {
        if (-not $groups.Contains([string]$row.Endpoint)) { $groups[[string]$row.Endpoint] = [System.Collections.Generic.List[object]]::new() }
        $groups[[string]$row.Endpoint].Add($row)
    }
    foreach ($group in @($groups.Values | ForEach-Object { [pscustomobject]@{ Group = $_.ToArray() } })) {
        $first = $group.Group[0]
        $text = [System.Text.StringBuilder]::new()
        [void]$text.AppendLine(('{0} `{1}` (`{2}`)' -f $Heading, $first.Endpoint, $first.File)).AppendLine()
        [void]$text.AppendLine('| Id | Before | After | Decided by |').AppendLine('|---|---|---|---|')
        foreach ($row in $group.Group) {
            $before = if ($row.Before) { $row.Before } elseif ($row.BeforeSource) { '(unknown default)' } else { '(absent)' }
            $after = if ($row.After) { $row.After } elseif ($row.AfterSource) { '(unknown default)' } else { '(absent)' }
            $decidedBy = if (-not $row.AfterSource) { '' } elseif ($row.AfterDetail) { '{0}, "{1}"' -f $row.AfterSource, $row.AfterDetail } else { $row.AfterSource }
            if ($row.Change -eq 'listing') {
                $decidedBy += $(if ($row.ListedAfter) { ' (the analyzer default moved; now listed)' } else { ' (now the analyzer default; no longer listed)' })
            }
            [void]$text.AppendLine(('| {0} | {1} | {2} | {3} |' -f (Format-TableCell $row.Id), $before, $after, (Format-TableCell $decidedBy)))
        }
        [void]$text.AppendLine()
        $blocks.Add($text.ToString())
    }
    return , [string[]]$blocks.ToArray()
}

function Limit-SummaryText {
    <#
    .SYNOPSIS
    Markdown cut below -MaxBytes (UTF-8) at a line boundary, an open code fence closed, and -Footer as an italic line.
    .DESCRIPTION
    Text within the limit comes back as it is. Otherwise whole lines are kept from the start (the first line, a
    heading, always), an open ``` or ~~~ fence in the kept part is closed, and '_<Footer>_' ends the text. Used for
    the job summaries of the CheckForUpdates and Validate actions.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory)][int]$MaxBytes,
        [Parameter(Mandatory)][string]$Footer
    )
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    if ($utf8.GetByteCount($Text) -le $MaxBytes) { return $Text }
    $footerText = "`n_$($Footer)_`n"
    $lines = $Text.Split("`n")
    $kept = [System.Collections.Generic.List[string]]::new()
    $fence = $null
    $used = 0
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        # Room for this line, the footer and a fence closer of the current or a newly opened fence.
        $closer = if ($null -ne $fence) { $fence.Length + 1 } else { $line.Length + 1 }
        if ($i -gt 0 -and $used + $utf8.GetByteCount($line) + 1 + $closer + $utf8.GetByteCount($footerText) -gt $MaxBytes) { break }
        $kept.Add($line)
        $used += $utf8.GetByteCount($line) + 1
        $marker = [regex]::Match($line, '^[ ]{0,3}(`{3,}|~{3,})')
        if ($null -ne $fence) {
            if ($marker.Success -and $marker.Groups[1].Value[0] -ceq $fence[0] -and $marker.Groups[1].Value.Length -ge $fence.Length -and $line.Trim() -ceq $marker.Groups[1].Value) { $fence = $null }
        } elseif ($marker.Success) {
            $fence = $marker.Groups[1].Value
        }
    }
    $result = ($kept -join "`n") + "`n"
    if ($null -ne $fence) { $result += "$fence`n" }
    return $result + $footerText
}

Export-ModuleMember -Function @(
    'Add-Annotation'
    'Add-Failure'
    'Add-Secret'
    'ConvertTo-SingleLine'
    'Format-AnnotationText'
    'Format-TableCell'
    'Get-EffectiveDiffBlock'
    'Get-RulebookActionSettings'
    'Hide-Secret'
    'Limit-SummaryText'
    'New-ActionContext'
    'Resolve-ActionPath'
    'Write-ActionOutput'
    'Write-Text'
)
