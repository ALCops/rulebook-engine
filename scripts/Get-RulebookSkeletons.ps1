#requires -Version 7
<#
.SYNOPSIS
Downloads the published skeletons of one Rulebook level into an AL project, one ruleset file per stage.

.DESCRIPTION
Reads <BaseUrl>/rulebook.json, the list of the levels and stages a Rulebook site publishes, checks that -Level is
one of them, and downloads <BaseUrl>/skeletons/<level>.<stage>.ruleset.json for every stage into
<OutputPath>/<stage>.ruleset.json: .rulebook/default.ruleset.json, .rulebook/ci.ruleset.json and so on. Each file
includes the endpoint of its stage; the project's own exceptions go into its rules. The files are written exactly as
the site serves them, so they are the same files a manual download gives.

With -RefreshInclude an existing file keeps everything but its includedRuleSets: the value of that one key is replaced
by the includedRuleSets of the downloaded skeleton, as the skeleton spells it, and the rest of the file (rules, name,
description, any other key, their order, the formatting, the line ends and a byte order mark) stays byte for byte. Use
it after a level change or a new baseUrl. A file that does not exist yet, or holds only an empty object, is written as
a plain download. A file whose include already has the action and path of the skeleton is not written, however it is
formatted. A file without includedRuleSets gets it as its first key. An existing file that is not UTF-8 or not valid
JSON, whose root is not an object, that spells the key in another case, or whose includedRuleSets is not an array of
at most one entry stops the run before anything is written: -RefreshInclude replaces one include and never guesses
which of several to keep.

Nothing is written until every download and check has succeeded; the files are then written one by one next to their
targets (<file>.tmp) and moved into place. The manifest is read and -Level is resolved before any skeleton is
requested, an existing target file stops the script unless -Force or -RefreshInclude is set, every skeleton is
downloaded and checked (one include, of the endpoint of its level and stage), and the output folder and every existing
target are checked for writing before the first file is written. Redirects are not followed, because the AL compiler
does not follow them either: -BaseUrl must be the final address of the site. Every failure throws, so 'pwsh -File'
exits with 1.

-WhatIf runs every read and check, downloads included, and lists each file it would write with the skeleton URL, without
writing a file or creating the output folder; -Confirm asks per file.

The script is self-contained (PowerShell 7, no module) and only downloads: it does not change any settings file. It
prints the settings that point VS Code and AL-Go at the files, with paths relative to the current folder: run it from
the AL project root, the folder with app.json. The details are on the user page docs/al-project.md in the
ALCops/rulebook repository (written with WP06), linked below, on the branch -Ref names.

.PARAMETER BaseUrl
The address of the published Rulebook site, the baseUrl of the organization's rulebook repository, for example
https://contoso.github.io/rulebook. A trailing slash is ignored. https is required; http is accepted only for a
loopback host (127.0.0.1, localhost, [::1]), for a site served locally.

.PARAMETER Level
The level to download, by its slug (strict) or its name (Strict, any casing).

.PARAMETER OutputPath
The folder that receives one <stage>.ruleset.json per stage, relative to the current location. Default: .rulebook

.PARAMETER Force
Overwrites existing files. Without it the script stops when any target file exists, because a downloaded skeleton
replaces the project exceptions in the existing file's rules. Cannot be combined with -RefreshInclude.

.PARAMETER RefreshInclude
Rewrites only includedRuleSets of existing files and keeps their rules and every other key; writes missing files as
plain downloads. Cannot be combined with -Force.

.PARAMETER Ref
The engine ref the closing hint links the user page for: v1, the floating release branch every organization follows,
links the template's release (main); main, the development branch, links preview (D53). The default is the current
major and is raised by hand only if the engine's action contract ever gets a new major.

.EXAMPLE
./Get-RulebookSkeletons.ps1 -BaseUrl https://contoso.github.io/rulebook -Level strict

Writes .rulebook/default.ruleset.json, .rulebook/ci.ruleset.json and .rulebook/vnext.ruleset.json in the current
folder, each including the strict endpoint of its stage.

.EXAMPLE
Set-Location ./MyApp
./Get-RulebookSkeletons.ps1 -BaseUrl https://contoso.github.io/rulebook -Level Recommended -Force

Replaces the files in .rulebook/ of the AL project in ./MyApp with the skeletons of the Recommended level. The
settings it prints are relative to ./MyApp, for example "al.ruleSetPath": ".rulebook/default.ruleset.json".

.EXAMPLE
./Get-RulebookSkeletons.ps1 -BaseUrl https://rules.contoso.com -Level recommended -RefreshInclude -WhatIf

Lists which files in .rulebook/ would get the include of the recommended level on the new address, and which would be
created; writes nothing. Without -WhatIf it rewrites includedRuleSets of each file and keeps the project exceptions
in rules.

.LINK
https://github.com/ALCops/rulebook/blob/main/docs/al-project.md
#>
[CmdletBinding(PositionalBinding = $false, SupportsShouldProcess, DefaultParameterSetName = 'Download')]
param(
    [Parameter(Mandatory)][string]$BaseUrl,
    [Parameter(Mandatory)][string]$Level,
    [string]$OutputPath = '.rulebook',
    [Parameter(ParameterSetName = 'Download')][switch]$Force,
    [Parameter(ParameterSetName = 'RefreshInclude')][switch]$RefreshInclude,
    [ValidatePattern('^(?!.*\.\.)[A-Za-z0-9][A-Za-z0-9._/-]*\z')][string]$Ref = 'v1'
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

# The user docs live in ALCops/rulebook, whose branches differ from the engine's (D53): the engine ref is mapped as
# Get-RulebookDocsUrl of Rulebook.Common does it (v<n> -> main, main -> preview, a release tag -> the same tag, a
# commit sha -> main, anything else -> preview).
$templateRef = 'preview'
if ($Ref -cmatch '^v\d+\z' -or $Ref -match '^[0-9a-fA-F]{40}\z') { $templateRef = 'main' }
if ($Ref -cmatch '^v\d+\.\d+\.\d+(?:-[0-9A-Za-z]+(?:\.[0-9A-Za-z]+)*)?\z') { $templateRef = $Ref }
$docsUrl = 'https://github.com/ALCops/rulebook/blob/{0}/docs/al-project.md' -f $templateRef
$utf8 = [System.Text.UTF8Encoding]::new($false)
# Reads an existing file for -RefreshInclude: throws on bytes that are not UTF-8, so no byte is silently replaced.
$strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)

function Get-RulebookResponse {
    # GET without following redirects: { Status, Bytes, Location }. With -MaximumRedirection 0 Invoke-WebRequest
    # returns the 3xx response and also writes an error; -ErrorAction Stop would turn that into an exception without
    # the response, so the error is collected and rethrown only when there is no response at all.
    # A refused connection, a DNS or a TLS failure terminates the statement despite SilentlyContinue, hence the catch.
    param([Parameter(Mandatory)][string]$Uri)
    $requestErrors = $null
    try {
        $response = Invoke-WebRequest -Uri $Uri -Method Get -TimeoutSec 15 -MaximumRedirection 0 -SkipHttpErrorCheck -ErrorAction SilentlyContinue -ErrorVariable requestErrors
    } catch {
        throw "Cannot read ${Uri}: $($_.Exception.Message)"
    }
    if ($null -eq $response) {
        $reason = if (@($requestErrors).Count -gt 0) { @($requestErrors)[0].Exception.Message } else { 'no response' }
        throw "Cannot read ${Uri}: $reason"
    }
    # The bytes as served: RawContentStream on a real response (Content is a decoded string for text types), else
    # Content as bytes or as text (a test double). Direct assignments: an if expression would unroll a byte[].
    [byte[]]$bytes = @()
    $stream = $response.PSObject.Properties['RawContentStream']
    $content = $response.PSObject.Properties['Content']
    if ($null -ne $stream -and $stream.Value -is [System.IO.MemoryStream]) {
        $bytes = $stream.Value.ToArray()
    } elseif ($null -ne $content -and $content.Value -is [byte[]]) {
        $bytes = $content.Value
    } elseif ($null -ne $content -and $null -ne $content.Value) {
        $bytes = $utf8.GetBytes([string]$content.Value)
    }
    # Headers is a Dictionary[string, IEnumerable[string]] on a real response; matched case-insensitively.
    $location = $null
    $headers = $response.PSObject.Properties['Headers']
    if ($null -ne $headers -and $headers.Value -is [System.Collections.IDictionary]) {
        foreach ($key in @($headers.Value.Keys)) {
            if ([string]::Equals([string]$key, 'Location', [System.StringComparison]::OrdinalIgnoreCase)) { $location = [string](@($headers.Value[$key])[0]) }
        }
    }
    return [pscustomobject]@{ Status = [int]$response.StatusCode; Bytes = $bytes; Location = $location }
}

function ConvertTo-UrlKey {
    # A URL with its scheme and host (and port) lowercased and its path as it is, for comparing addresses.
    param([Parameter(Mandatory)][string]$Url)
    if ($Url -match '^([A-Za-z][A-Za-z0-9+.-]*://[^/]*)(.*)\z') { return $Matches[1].ToLowerInvariant() + $Matches[2] }
    return $Url
}

function Get-ResponseFailure {
    # The reason a response is not a 200, as a sentence about Uri; $null for a 200.
    param([Parameter(Mandatory)]$Response, [Parameter(Mandatory)][string]$Uri)
    if ($Response.Status -eq 200) { return $null }
    if ($Response.Status -ge 300 -and $Response.Status -lt 400) {
        $target = if ($Response.Location) { " to $($Response.Location)" } else { '' }
        return "$Uri answers with a redirect (HTTP $($Response.Status))$target; the AL compiler does not follow redirects, so use the final address as -BaseUrl."
    }
    return "$Uri answers with HTTP $($Response.Status)."
}

function ConvertFrom-ResponseJson {
    # The body parsed as JSON into hashtables; a UTF-8 byte order mark is skipped for parsing only.
    param([Parameter(Mandatory)][AllowEmptyCollection()][byte[]]$Bytes)
    $text = $utf8.GetString($Bytes)
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    return ConvertFrom-Json -InputObject $text -AsHashtable -NoEnumerate -ErrorAction Stop
}

function Get-ManifestEntry {
    # The levels or stages of the manifest as { Name, Slug }; throws with the reason when the shape is wrong. Slugs
    # become file names and URL segments, so anything but ^[a-z0-9-]+$ is refused. Unknown keys are ignored.
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Manifest, [Parameter(Mandatory)][string]$Key)
    if (-not $Manifest.Contains($Key) -or $Manifest[$Key] -isnot [System.Collections.IList] -or $Manifest[$Key].Count -eq 0) {
        throw "'$Key' is missing or not a non-empty array"
    }
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($item in $Manifest[$Key]) {
        if ($item -isnot [System.Collections.IDictionary] -or $item['name'] -isnot [string] -or $item['slug'] -isnot [string]) {
            throw "every entry of '$Key' needs a name and a slug"
        }
        if ($item['slug'] -cnotmatch '^[a-z0-9-]+\z') { throw "'$Key' has the slug '$($item['slug'])', which is not ^[a-z0-9-]+$" }
        if (-not $seen.Add($item['slug'])) { throw "'$Key' lists the slug '$($item['slug'])' twice" }
        [pscustomobject]@{ Name = $item['name']; Slug = $item['slug'] }
    }
}

# A scanner for the text of a JSON object, so -RefreshInclude can replace the value of one key and keep every other
# character of the file. It runs only on text ConvertFrom-Json has accepted, which also allows comments and a trailing
# comma; anything it does not understand throws with the reason.
function Get-JsonChar {
    # The character at Index, or [char]0 past the end (StrictMode refuses an index out of range).
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text, [Parameter(Mandatory)][int]$Index)
    if ($Index -lt $Text.Length) { return $Text[$Index] }
    return [char]0
}

function Skip-JsonSpace {
    # The index of the first character at or after Index that is not whitespace, a byte order mark or a comment.
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text, [Parameter(Mandatory)][int]$Index)
    while ($Index -lt $Text.Length) {
        $c = $Text[$Index]
        if ($c -eq [char]' ' -or $c -eq [char]"`t" -or $c -eq [char]"`r" -or $c -eq [char]"`n" -or $c -eq [char]0xFEFF) { $Index++; continue }
        $next = Get-JsonChar $Text ($Index + 1)
        if ($c -eq [char]'/' -and $next -eq [char]'/') {
            $end = $Text.IndexOf("`n", $Index)
            $Index = if ($end -lt 0) { $Text.Length } else { $end + 1 }
            continue
        }
        if ($c -eq [char]'/' -and $next -eq [char]'*') {
            $end = $Text.IndexOf('*/', $Index + 2)
            if ($end -lt 0) { throw 'a comment is not closed' }
            $Index = $end + 2
            continue
        }
        break
    }
    return $Index
}

function Skip-JsonString {
    # The index after the string that starts with the double quote at Index.
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)][int]$Index)
    $i = $Index + 1
    while ($i -lt $Text.Length) {
        $c = $Text[$i]
        if ($c -eq [char]'\') { $i += 2; continue }
        if ($c -eq [char]'"') { return $i + 1 }
        $i++
    }
    throw 'a string is not closed'
}

function Skip-JsonValue {
    # The index after the value that starts at Index: a string, an object or array (nested, strings and comments
    # skipped), or a number, true, false or null.
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)][int]$Index)
    $c = Get-JsonChar $Text $Index
    if ($c -eq [char]'"') { return Skip-JsonString $Text $Index }
    if ($c -eq [char]'{' -or $c -eq [char]'[') {
        $depth = 0
        $i = $Index
        while ($i -lt $Text.Length) {
            $c = $Text[$i]
            if ($c -eq [char]'"') { $i = Skip-JsonString $Text $i; continue }
            if ($c -eq [char]'/') {
                $after = Skip-JsonSpace $Text $i
                if ($after -gt $i) { $i = $after; continue }
            }
            if ($c -eq [char]'{' -or $c -eq [char]'[') {
                $depth++
            } elseif ($c -eq [char]'}' -or $c -eq [char]']') {
                $depth--
                if ($depth -eq 0) { return $i + 1 }
            }
            $i++
        }
        throw 'an object or array is not closed'
    }
    $i = $Index
    while ($i -lt $Text.Length -and [string]$Text[$i] -cnotmatch '[\s,}\]/]') { $i++ }
    if ($i -eq $Index) { throw "a value is expected at character $Index" }
    return $i
}

function Find-JsonMember {
    # Where the top-level key Name of the JSON object in Text sits: { First (index of the first member, or of the
    # closing brace of an empty object), Leading (the text between the opening brace and First), Count (members),
    # ValueStart, ValueEnd (the value of Name as [ValueStart, ValueEnd), -1 when the key is absent) }. Keys compare
    # ordinally, as ConvertFrom-Json -AsHashtable keys them.
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text, [Parameter(Mandatory)][string]$Name)
    $i = Skip-JsonSpace $Text 0
    if ((Get-JsonChar $Text $i) -ne [char]'{') { throw 'the root is not an object' }
    $open = $i + 1
    $i = Skip-JsonSpace $Text $open
    $found = [ordered]@{ First = $i; Leading = $Text.Substring($open, $i - $open); Count = 0; ValueStart = -1; ValueEnd = -1 }
    while ((Get-JsonChar $Text $i) -ne [char]'}') {
        if ((Get-JsonChar $Text $i) -ne [char]'"') { throw "a key is expected at character $i" }
        $keyEnd = Skip-JsonString $Text $i
        $key = $Text.Substring($i + 1, $keyEnd - $i - 2)
        # A key spelled with a JSON escape (\u0052) is compared decoded, as the parser sees it.
        if ($key.Contains('\')) { $key = [string](ConvertFrom-Json -InputObject ('"' + $key + '"')) }
        $i = Skip-JsonSpace $Text $keyEnd
        if ((Get-JsonChar $Text $i) -ne [char]':') { throw "a colon is expected at character $i" }
        $i = Skip-JsonSpace $Text ($i + 1)
        $valueStart = $i
        $i = Skip-JsonValue $Text $i
        $found.Count++
        if ($key -ceq $Name) {
            if ($found.ValueStart -ge 0) { throw "the key $Name appears twice" }
            $found.ValueStart = $valueStart
            $found.ValueEnd = $i
        }
        $i = Skip-JsonSpace $Text $i
        $c = Get-JsonChar $Text $i
        if ($c -eq [char]',') { $i = Skip-JsonSpace $Text ($i + 1); continue }
        if ($c -ne [char]'}') { throw "a comma or a closing brace is expected at character $i" }
    }
    return [pscustomobject]$found
}

function Get-RefreshedText {
    # The text of an existing file with the value of its includedRuleSets replaced by Include (the value text of the
    # skeleton), in the line ends of the file. A file without the key gets it as its first member, indented as the
    # member after it, or as its only member before the comments of an object without keys. A file with nothing but an
    # empty object and whitespace returns $null: there is nothing to keep, so the plain skeleton is written.
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)][string]$Include)
    $member = Find-JsonMember -Text $Text -Name 'includedRuleSets'
    $value = if ($Text.Contains("`r`n")) { $Include -replace '\r?\n', "`r`n" } else { $Include.Replace("`r`n", "`n") }
    if ($member.ValueStart -ge 0) {
        return $Text.Substring(0, $member.ValueStart) + $value + $Text.Substring($member.ValueEnd)
    }
    if ($member.Count -eq 0) {
        # The whole file, not only the braces: a comment before or after the object is kept too.
        if ($Text.TrimStart([char]0xFEFF) -match '^\s*\{\s*\}\s*\z') { return $null }
        $open = $member.First - $member.Leading.Length
        $separator = if ($member.Leading -match '^\s*?(\r?\n[ \t]*)(?=\S)') { $Matches[1] } else { ' ' }
        return $Text.Substring(0, $open) + $separator + '"includedRuleSets": ' + $value + $Text.Substring($open)
    }
    $separator = ' '
    if ($member.Leading -match '(\r?\n[ \t]*)\z') { $separator = $Matches[1] } elseif ($member.Leading -match '^[ \t]+\z') { $separator = $member.Leading }
    return $Text.Substring(0, $member.First) + '"includedRuleSets": ' + $value + ',' + $separator + $Text.Substring($member.First)
}

# 1. The base URL: https, or http for a loopback host only (a site served locally, as the engine CI does); a host, no
#    query, fragment, whitespace, quote or backslash; one trailing slash dropped.
$BaseUrl = $BaseUrl.Trim()
if ($BaseUrl.EndsWith('/')) { $BaseUrl = $BaseUrl.Substring(0, $BaseUrl.Length - 1) }
$baseUrlError = "-BaseUrl must be the address of the published Rulebook site, for example https://contoso.github.io/rulebook (https; http only for 127.0.0.1, localhost or [::1]; no query or fragment): '$BaseUrl'"
if ($BaseUrl -notmatch '^(https?)://([^\s/?#"\\]+)(/[^\s?#"\\]+)*\z') { throw $baseUrlError }
if ($Matches[1] -eq 'http') {
    $authority = $Matches[2]
    $hostName = if ($authority.StartsWith('[')) { $authority.Substring(0, $authority.IndexOf(']') + 1) } else { $authority.Split(':')[0] }
    if ($hostName -notin '127.0.0.1', 'localhost', '[::1]') { throw $baseUrlError }
}

# 2. The manifest.
$manifestUrl = "$BaseUrl/rulebook.json"
$response = Get-RulebookResponse -Uri $manifestUrl
if ($response.Status -eq 404) {
    throw "$manifestUrl is missing: the site was published before rulebook.json existed, or -BaseUrl is wrong. Check -BaseUrl against the baseUrl of the rulebook repository; if it is right, run its Publish workflow once with an engine that publishes rulebook.json."
}
$failure = Get-ResponseFailure -Response $response -Uri $manifestUrl
if ($failure) { throw $failure }

# 3. Its shape.
try {
    $manifest = ConvertFrom-ResponseJson -Bytes $response.Bytes
    if ($manifest -isnot [System.Collections.IDictionary]) { throw 'the root is not an object' }
    $levels = @(Get-ManifestEntry -Manifest $manifest -Key 'levels')
    $stages = @(Get-ManifestEntry -Manifest $manifest -Key 'stages')
} catch {
    throw "$manifestUrl is not a Rulebook manifest: $($_.Exception.Message)"
}
$publishedBaseUrl = if ($manifest['baseUrl'] -is [string]) { $manifest['baseUrl'] } else { $null }

# 4. The level, by slug or by name, before any skeleton is requested.
$wanted = $Level.Trim()
$selected = @($levels | Where-Object { [string]::Equals($_.Slug, $wanted, [System.StringComparison]::Ordinal) })
if ($selected.Count -eq 0) { $selected = @($levels | Where-Object { [string]::Equals($_.Name, $wanted, [System.StringComparison]::OrdinalIgnoreCase) }) }
if ($selected.Count -eq 0) {
    throw "Level '$Level' is not published at $BaseUrl. Published levels: $(($levels | ForEach-Object { $_.Slug }) -join ', ') (use the slug or the name)."
}
$levelSlug = $selected[0].Slug

# 5. The targets, relative to the PowerShell location ([System.IO.File] would resolve against the process folder).
$outputFull = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath).TrimEnd('\', '/')
$here = (Get-Location).ProviderPath
$targets = foreach ($stage in $stages) {
    $file = Join-Path $outputFull "$($stage.Slug).ruleset.json"
    # The written file is shown relative to the current location, or as the full path when outside it.
    $display = [System.IO.Path]::GetRelativePath($here, $file).Replace('\', '/')
    if ($display.StartsWith('../', [System.StringComparison]::Ordinal) -or [System.IO.Path]::IsPathRooted($display)) { $display = $file }
    # The endpoint the skeleton must include: the default stage has no suffix (as Get-EndpointFileName in the engine).
    $endpoint = if ($stage.Slug -ceq 'default') { "rulesets/$levelSlug.ruleset.json" } else { "rulesets/$levelSlug.$($stage.Slug).ruleset.json" }
    [pscustomobject]@{
        Stage    = $stage.Slug
        Url      = "$BaseUrl/skeletons/$levelSlug.$($stage.Slug).ruleset.json"
        File     = $file
        Display  = $display
        # The path in the settings: relative to the current folder, which the output asks to be the AL project root.
        Setting  = [System.IO.Path]::GetRelativePath($here, $file).Replace('\', '/')
        Endpoint = $endpoint
        # -RefreshInclude: the text, bytes and include entry of the existing file, read and checked before any download.
        Existing = $null
        # Written (a download), Refreshed (only includedRuleSets replaced) or Unchanged (nothing to write).
        Action   = 'Written'
        Bytes    = $null
    }
}

# 6. Existing files stop the run before any download, unless -Force overwrites them or -RefreshInclude reads them:
#    with -RefreshInclude every existing file must be UTF-8 JSON with an object root and at most one include. A folder
#    in the place of a file stops the run in every mode.
foreach ($target in $targets) {
    if (Test-Path -LiteralPath $target.File -PathType Container) { throw "No file was written. $($target.Display) is a folder, not a file." }
}
$existing = @($targets | Where-Object { Test-Path -LiteralPath $_.File })
if ($existing.Count -gt 0 -and -not $Force -and -not $RefreshInclude) {
    throw "These files exist already: $(($existing | ForEach-Object { $_.Display }) -join ', '). Use -RefreshInclude to rewrite only their includedRuleSets and keep your rules, or -Force to overwrite them (your project exceptions in rules would be lost; copy them first)."
}
if ($RefreshInclude) {
    foreach ($target in $existing) {
        $refuse = "Nothing was written. $($target.Display) cannot be refreshed"
        try {
            $bytes = [System.IO.File]::ReadAllBytes($target.File)
            $text = $strictUtf8.GetString($bytes)
        } catch {
            throw "${refuse}: it cannot be read as UTF-8 text ($($_.Exception.Message))."
        }
        try {
            $parsed = ConvertFrom-ResponseJson -Bytes $bytes
        } catch {
            throw "${refuse}: it is not valid JSON ($($_.Exception.Message)). Fix the file, or move it away and run the script again."
        }
        if ($parsed -isnot [System.Collections.IDictionary]) { throw "${refuse}: its root is not a JSON object." }
        $misspelled = @($parsed.Keys | Where-Object { $_ -cne 'includedRuleSets' -and [string]::Equals($_, 'includedRuleSets', [System.StringComparison]::OrdinalIgnoreCase) })
        if ($misspelled.Count -gt 0) { throw "${refuse}: it has the key $($misspelled[0]); rename it to includedRuleSets." }
        $entry = $null
        if ($parsed.Contains('includedRuleSets')) {
            $current = $parsed['includedRuleSets']
            if ($current -isnot [System.Collections.IList]) { throw "${refuse}: its includedRuleSets is not an array." }
            if ($current.Count -gt 1) { throw "${refuse}: it has $($current.Count) entries in includedRuleSets, and -RefreshInclude replaces the one include of a skeleton. Edit the include by hand." }
            if ($current.Count -eq 1) { $entry = $current[0] }
        }
        try {
            $null = Find-JsonMember -Text $text -Name 'includedRuleSets'
        } catch {
            throw "${refuse}: its JSON is not in a form the script can edit ($($_.Exception.Message))."
        }
        $target.Existing = [pscustomobject]@{ Text = $text; Bytes = $bytes; Entry = $entry }
    }
}

# 7. Every skeleton into memory and checked, before the first write.
foreach ($target in $targets) {
    $response = Get-RulebookResponse -Uri $target.Url
    $failure = Get-ResponseFailure -Response $response -Uri $target.Url
    if ($failure) { throw "Nothing was written. $failure" }
    try {
        $skeleton = ConvertFrom-ResponseJson -Bytes $response.Bytes
    } catch {
        throw "Nothing was written. $($target.Url) is not JSON: $($_.Exception.Message)"
    }
    # A direct assignment: an if expression would unroll a one-entry array into the entry.
    $includes = $null
    if ($skeleton -is [System.Collections.IDictionary] -and $skeleton.Contains('includedRuleSets')) { $includes = $skeleton['includedRuleSets'] }
    if ($includes -isnot [System.Collections.IList] -or $includes.Count -ne 1 -or $includes[0] -isnot [System.Collections.IDictionary] -or $includes[0]['path'] -isnot [string]) {
        throw "Nothing was written. $($target.Url) is not a Rulebook skeleton: it needs exactly one entry in includedRuleSets with a path."
    }
    $include = $includes[0]['path']
    # The include must be the endpoint of this level and stage under the base URL the site was published with or under
    # -BaseUrl. An include under neither points at another site; one with another path is a wrong or stale skeleton.
    # Scheme and host compare case-insensitively, the path ordinally.
    $includeBase = if ($publishedBaseUrl) { $publishedBaseUrl } else { $BaseUrl }
    $includeKey = ConvertTo-UrlKey $include
    $prefix = $null
    foreach ($candidate in $includeBase, $BaseUrl) {
        $key = (ConvertTo-UrlKey $candidate) + '/'
        if ($includeKey.StartsWith($key, [System.StringComparison]::Ordinal)) { $prefix = $key; break }
    }
    if ($null -eq $prefix) {
        throw "Nothing was written. $($target.Url) includes $include, which points at another site than $includeBase; the skeleton was not written."
    }
    if ($includeKey.Substring($prefix.Length) -cne $target.Endpoint) {
        throw "Nothing was written. $($target.Url) includes $include, but the skeleton of level $levelSlug and stage $($target.Stage) must include $includeBase/$($target.Endpoint): the site serves a wrong or stale skeleton."
    }
    # A site read through another address than its baseUrl (a local copy, a proxy) still includes the published URL.
    if ($publishedBaseUrl -and (ConvertTo-UrlKey $publishedBaseUrl) -cne (ConvertTo-UrlKey $BaseUrl)) {
        Write-Warning "$($target.Display): the site was published with baseUrl $publishedBaseUrl, not $BaseUrl; the compiler will fetch $include."
    }
    $target.Bytes = $response.Bytes
    # -RefreshInclude: the value of includedRuleSets as the skeleton spells it replaces the value in the existing file.
    # An entry that already has the same action and path, and no other key, stays as the file spells it.
    if ($null -ne $target.Existing) {
        $entry = $target.Existing.Entry
        # The type checks matter: -ceq with an array on its left filters instead of comparing.
        $sameEntry = $entry -is [System.Collections.IDictionary] -and $entry.Count -eq $includes[0].Count -and
            $entry['path'] -is [string] -and $entry['path'] -ceq $include -and
            $entry['action'] -is [string] -and $entry['action'] -ceq $includes[0]['action']
        if ($sameEntry) {
            $target.Bytes = $target.Existing.Bytes
            $target.Action = 'Unchanged'
            continue
        }
        $skeletonText = $utf8.GetString($response.Bytes)
        try {
            $member = Find-JsonMember -Text $skeletonText -Name 'includedRuleSets'
        } catch {
            throw "Nothing was written. $($target.Url) is not JSON the script can edit: $($_.Exception.Message)"
        }
        $refreshed = Get-RefreshedText -Text $target.Existing.Text -Include $skeletonText.Substring($member.ValueStart, $member.ValueEnd - $member.ValueStart)
        if ($null -eq $refreshed) { continue }
        $target.Bytes = $utf8.GetBytes($refreshed)
        $target.Action = 'Refreshed'
    }
}

# 8. The files after a check that each can be written: first every file as <file>.tmp next to its target, then moved
#    into place. A download is written byte for byte as served. Leftover .tmp files are removed when writing fails.
#    -WhatIf lists the files and stops here; -Confirm asks per file and writes the ones confirmed.
foreach ($target in $targets | Where-Object Action -CNE 'Unchanged') {
    $item = Get-Item -LiteralPath $target.File -Force -ErrorAction SilentlyContinue
    if ($null -ne $item -and $item.IsReadOnly) { throw "No file was written. $($target.Display) is read-only." }
}
foreach ($target in $targets | Where-Object Action -CEQ 'Unchanged') {
    Write-Host "$($target.Display): includedRuleSets is already the one of $($target.Url); not written"
}
$writes = @(foreach ($target in $targets) {
        if ($target.Action -ceq 'Unchanged') { continue }
        $operation = if ($target.Action -ceq 'Refreshed') { "Replace includedRuleSets with the one of $($target.Url), keep the other keys" } else { "Write $($target.Url)" }
        if ($PSCmdlet.ShouldProcess($target.Display, $operation)) { $target } else { $target.Action = 'Skipped' }
    })
if ($WhatIfPreference) { return }
if ($writes.Count -gt 0) {
    try {
        [void][System.IO.Directory]::CreateDirectory($outputFull)
    } catch {
        throw "No file was written. The folder $outputFull cannot be created: $($_.Exception.Message)"
    }
}
$replaced = [System.Collections.Generic.List[string]]::new()
try {
    foreach ($target in $writes) { [System.IO.File]::WriteAllBytes("$($target.File).tmp", $target.Bytes) }
    foreach ($target in $writes) {
        [System.IO.File]::Move("$($target.File).tmp", $target.File, $true)
        $replaced.Add($target.Display)
        if ($target.Action -ceq 'Refreshed') {
            Write-Host "$($target.Display): includedRuleSets <- $($target.Url) (rules and the other keys kept)"
        } else {
            Write-Host "$($target.Display) <- $($target.Url)"
        }
    }
} catch {
    foreach ($target in $writes) { Remove-Item -LiteralPath "$($target.File).tmp" -Force -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false }
    $untouched = @($writes | Where-Object { $_.Display -cnotin $replaced } | ForEach-Object { $_.Display })
    $done = if ($replaced.Count -gt 0) { $replaced -join ', ' } else { 'none' }
    $left = if ($untouched.Count -gt 0) { $untouched -join ', ' } else { 'none' }
    throw "Writing the files failed: $($_.Exception.Message). Written: $done. Left untouched: $left."
}

# 9. The settings that use the files, and one result per file (not for a file -Confirm skipped).
Write-Host ''
Write-Host 'Settings paths are relative to the current folder; run the script from the AL project root (the folder with app.json).'
foreach ($target in $targets) {
    # No setting for a file that -Confirm skipped and that does not exist.
    if ($target.Action -ceq 'Skipped' -and -not (Test-Path -LiteralPath $target.File)) { continue }
    switch -CaseSensitive ($target.Stage) {
        'default' { Write-Host "VS Code, .vscode/settings.json: `"al.ruleSetPath`": `"$($target.Setting)`"" }
        'ci' { Write-Host "AL-Go, .AL-Go/settings.json: `"rulesetFile`": `"$($target.Setting)`", `"enableExternalRulesets`": true" }
        'vnext' { Write-Host "AL-Go next major, .github/NextMajor.settings.json: `"rulesetFile`": `"$($target.Setting)`"" }
        default { Write-Host "Stage $($target.Stage): point the build of that stage at $($target.Setting)" }
    }
}
Write-Host 'Exceptions go into rules of each file. Reload the VS Code window after changing a file.'
Write-Host "Details: the user page docs/al-project.md in the ALCops/rulebook repository (written with WP06), $docsUrl"
foreach ($target in $targets | Where-Object Action -CNE 'Skipped') {
    [pscustomobject]@{ Stage = $target.Stage; File = $target.File; Url = $target.Url; Bytes = $target.Bytes.Length; Action = $target.Action }
}
