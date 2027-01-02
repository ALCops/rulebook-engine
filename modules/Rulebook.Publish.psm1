#requires -Version 7.4
# Rulebook.Publish: stages what an organization publishes (the levels x stages endpoints of rulesets/, the skeletons
# with {BASEURL} rendered, rulebook.json, catalog/diagnostics.json, a plain index.html that the dashboard site replaces
# when it is built), explains a missing or misconfigured GitHub Pages site, pushes the staged folder to the dist
# repository of the dist-repo target in one commit, and checks after the deploy that every published URL serves the
# staged bytes. Publish is a gate and
# never commits (D42): the staging refuses endpoints that differ from what Rulebook.Generate produces.
# Contract: docs/ARCHITECTURE.md sections 7.2 and 9. Setup per target: docs/reference/publish-targets.md.

Set-StrictMode -Version 3.0
Import-Module (Join-Path $PSScriptRoot 'Rulebook.Common.psd1')
Import-Module (Join-Path $PSScriptRoot 'Rulebook.Generate.psd1')
Import-Module (Join-Path $PSScriptRoot 'Rulebook.Catalog.psd1')
Import-Module (Join-Path $PSScriptRoot 'Rulebook.Site.psd1')
Import-Module (Join-Path $PSScriptRoot 'Rulebook.GitHub.psd1')

$script:SettingsPath = '.github/Rulebook-Settings.json'
$script:CatalogPath = 'catalog/diagnostics.json'
# The manifest kinds the reachability check requests; every other kind is staged but not checked.
$script:CheckedKinds = @('endpoint', 'skeleton', 'manifest', 'catalog', 'index', 'page')
$script:Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
# https, a DNS host name (letters, digits and hyphens per label, dots between) with an optional numeric port and no
# user info, path segments without '.' or '..', no query, fragment, whitespace, control character, quote or
# backslash (the value is written into the skeleton JSON as it is), no trailing slash. The settings schema pattern
# of baseUrl says the same.
$script:BaseUrlPattern = '^https://[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*(:[0-9]{1,5})?(/(?!\.\.?(/|\z))[^\s/?#"\\\u0000-\u001F]+)*\z'
$script:Placeholder = '{BASEURL}'
# How long the reachability check waits per target: GitHub Pages serves with max-age=600, raw.githubusercontent.com
# with max-age=300 (spike a); one minute on top of each.
$script:CheckWindowSeconds = @{ 'pages' = 660; 'dist-repo' = 360 }
$script:RawHost = 'https://raw.githubusercontent.com'
# The init script the index page tells AL projects to download and the user page it links; both URLs are built at call
# time from the engine ref (D52, D53): v1 when Publish runs at @v1, main for the canary and in engine CI; the user page
# is on the template ref that engine ref maps to (main for v1, preview for main).
$script:SkeletonScriptName = 'Get-RulebookSkeletons.ps1'
$script:AlProjectDocsPage = 'al-project.md'
# The targets Publish implements; the dist-repo target is #55.
$script:ImplementedTargets = @('pages', 'dist-repo')
# The targets of the settings schema that are not implemented yet, with their backlog issues.
$script:PendingTargets = [ordered]@{
    'azure-blob' = 'https://github.com/ALCops/rulebook-engine/issues/56'
}
# The targets of the settings schema that will not be implemented and are deprecated, with their decision record (D62);
# the first release after the deprecation date removes the value from the schema and the entry here.
$script:DroppedTargets = [ordered]@{
    'gist' = 'https://github.com/ALCops/rulebook-engine/blob/main/docs/adr/0062-the-gist-publish-target-is-dropped-through-a-dated-deprecation.md'
}

#region Internal helpers

function Get-SettingValue {
    # A key of the settings dictionary, or a nested key ('site', 'enabled'); $null when absent (StrictMode safe).
    param($Settings, [Parameter(Mandatory)][string[]]$Path)
    $value = $Settings
    foreach ($key in $Path) {
        if ($value -isnot [System.Collections.IDictionary] -or -not $value.Contains($key)) { return $null }
        $value = $value[$key]
    }
    return $value
}

function Get-BaseUrlProposal {
    # https://<owner>.github.io/<repo>, lowercased; a repository named <owner>.github.io is served at the root.
    param([AllowNull()][AllowEmptyString()][string]$Repository)
    if ([string]::IsNullOrEmpty($Repository) -or $Repository -notmatch '^([^/\s]+)/([^/\s]+)$') {
        return 'https://<owner>.github.io/<repository>'
    }
    $owner = $Matches[1].ToLowerInvariant()
    $name = $Matches[2].ToLowerInvariant()
    if ($name -ceq "$owner.github.io") { return "https://$owner.github.io" }
    return "https://$owner.github.io/$name"
}

function ConvertTo-HtmlText {
    param([AllowNull()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    return [System.Net.WebUtility]::HtmlEncode($Text)
}

function Write-StagedFile {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][byte[]]$Bytes)
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) { [void][System.IO.Directory]::CreateDirectory($parent) }
    [System.IO.File]::WriteAllBytes($Path, $Bytes)
}

function Get-ResponseText {
    # The body of an Invoke-WebRequest response as UTF-8 text; Content is a string for text types, else bytes.
    param($Response)
    if ($null -eq $Response -or $null -eq $Response.PSObject.Properties['Content']) { return '' }
    # A direct assignment: an if expression would unroll a byte[] into object[].
    $content = $Response.Content
    if ($null -eq $content) { return '' }
    if ($content -is [byte[]]) { return $script:Utf8NoBom.GetString($content) }
    return [string]$content
}

function Get-ResponseHeader {
    # The first value of a response header, matched case-insensitively; $null when absent. Invoke-WebRequest returns
    # a Dictionary[string, IEnumerable[string]], which has no one-argument Contains, so the keys are enumerated.
    param($Response, [Parameter(Mandatory)][string]$Name)
    if ($null -eq $Response) { return $null }
    $property = $Response.PSObject.Properties['Headers']
    if ($null -eq $property -or $property.Value -isnot [System.Collections.IDictionary]) { return $null }
    foreach ($key in @($property.Value.Keys)) {
        if ([string]::Equals([string]$key, $Name, [System.StringComparison]::OrdinalIgnoreCase)) { return [string](@($property.Value[$key])[0]) }
    }
    return $null
}

function Test-TimeoutError {
    # Invoke-WebRequest -TimeoutSec ends with a TaskCanceledException whose inner exception is a TimeoutException
    # (.NET 5 and later); any other cancellation or an HttpRequestException is not a timeout.
    param([Parameter(Mandatory)][System.Exception]$Exception)
    for ($current = $Exception; $null -ne $current; $current = $current.InnerException) {
        if ($current -is [System.TimeoutException]) { return $true }
    }
    return $false
}

#endregion

#region Settings

function Resolve-RulebookPublishTarget {
    <#
    .SYNOPSIS
    The publish target: -Override when set, else settings.publish.target, else pages. Returns pages or dist-repo;
    throws for a target that is not implemented yet, with its backlog issue, and for the deprecated gist, with D62.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][AllowNull()]$Settings, [AllowNull()][AllowEmptyString()][string]$Override)
    $target = if (-not [string]::IsNullOrWhiteSpace($Override)) { $Override.Trim() } else { [string](Get-SettingValue $Settings 'publish', 'target') }
    if ([string]::IsNullOrEmpty($target)) { $target = 'pages' }
    if ($target -cin $script:ImplementedTargets) { return $target }
    if ($script:PendingTargets.Contains($target)) {
        throw "Publish target '$target' is not implemented yet; see $($script:PendingTargets[$target]). Use publish.target 'pages' in $($script:SettingsPath) until then."
    }
    if ($script:DroppedTargets.Contains($target)) {
        throw "Publish target '$target' is not implemented and is deprecated; see $($script:DroppedTargets[$target]). Use publish.target 'pages' or 'dist-repo' in $($script:SettingsPath)."
    }
    throw "Unknown publish target '$target'; allowed are pages, dist-repo, azure-blob and the deprecated gist (pages and dist-repo are implemented)."
}

function Get-RulebookPublishCheckWindow {
    <#
    .SYNOPSIS
    The default window of the reachability check for -Target in seconds: 660 for pages (max-age=600), 360 for
    dist-repo (raw.githubusercontent.com, max-age=300).
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param([Parameter(Mandatory)][string]$Target)
    if ($script:CheckWindowSeconds.ContainsKey($Target)) { return $script:CheckWindowSeconds[$Target] }
    return $script:CheckWindowSeconds['pages']
}

function Get-RulebookDistTarget {
    <#
    .SYNOPSIS
    The dist repository of the dist-repo target: { Repository, Branch, BaseUrl, RemoteUrl }.
    .DESCRIPTION
    Reads publish.repository (owner/name) and publish.branch of the settings. BaseUrl is
    https://raw.githubusercontent.com/<repository>/<branch>, the address the endpoints are served from; RemoteUrl is
    <ServerUrl>/<repository>.git. Throws when a field is missing or the repository is not owner/name (the settings
    schema requires both for dist-repo, but the target input can select dist-repo on settings that name another
    target), when the branch cannot be part of the raw URL (a space, '?', '#', a quote, a backslash or a '.' or
    '..' segment), and when the repository is -SourceRepository (the rulebook repository itself, compared
    case-insensitively): the push replaces the whole branch, so it would overwrite the rulebook with the staged files.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][AllowNull()]$Settings, [string]$ServerUrl = 'https://github.com', [AllowNull()][AllowEmptyString()][string]$SourceRepository)
    $repository = [string](Get-SettingValue $Settings 'publish', 'repository')
    $branch = [string](Get-SettingValue $Settings 'publish', 'branch')
    if ([string]::IsNullOrEmpty($repository) -or [string]::IsNullOrEmpty($branch)) {
        throw "Publish target 'dist-repo' needs publish.repository (owner/name of the public dist repository) and publish.branch in $($script:SettingsPath)."
    }
    if ($repository -cnotmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\z') { throw "publish.repository in $($script:SettingsPath) must be owner/name: '$repository'." }
    if (-not [string]::IsNullOrEmpty($SourceRepository) -and [string]::Equals($repository, $SourceRepository.Trim(), [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "publish.repository in $($script:SettingsPath) is this rulebook repository ($repository). The dist-repo target replaces the whole content of the dist repository's branch, so it must be a separate public repository; create one and name it there."
    }
    $baseUrl = "$($script:RawHost)/$repository/$branch"
    if ($baseUrl -cnotmatch $script:BaseUrlPattern) {
        throw "publish.branch '$branch' in $($script:SettingsPath) cannot be part of the raw URL $baseUrl (no spaces, '?', '#', quotes, backslashes, '.' or '..' segments, or a trailing slash)."
    }
    return [pscustomobject]@{ Repository = $repository; Branch = $branch; BaseUrl = $baseUrl; RemoteUrl = "$($ServerUrl.TrimEnd('/'))/$repository.git" }
}

function Resolve-RulebookBaseUrl {
    <#
    .SYNOPSIS
    The base URL the endpoints are served from: -Override when set, else settings.baseUrl.
    .DESCRIPTION
    An empty value throws with a proposal for GitHub Pages derived from -Repository (owner/name):
    https://<owner>.github.io/<repo>, lowercased, or https://<owner>.github.io for a repository named
    <owner>.github.io. A value that is not https or ends with a slash throws too (C5 checks the settings; this
    guards the override input). With -AllowEmpty an empty value returns '' instead of throwing: Publish with deploy
    then takes the address of the Pages site from the preflight (D57).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowNull()]$Settings,
        [AllowNull()][AllowEmptyString()][string]$Repository,
        [AllowNull()][AllowEmptyString()][string]$Override,
        [switch]$AllowEmpty
    )
    $fromOverride = -not [string]::IsNullOrWhiteSpace($Override)
    $value = if ($fromOverride) { $Override.Trim() } else { [string](Get-SettingValue $Settings 'baseUrl') }
    $where = if ($fromOverride) { 'The baseUrl input' } else { "baseUrl in $($script:SettingsPath)" }
    if ([string]::IsNullOrEmpty($value)) {
        if ($AllowEmpty) { return '' }
        $proposal = Get-BaseUrlProposal -Repository $Repository
        throw "baseUrl is empty. Set `"baseUrl`": `"$proposal`" in $($script:SettingsPath) (the GitHub Pages address of this repository; use your custom domain instead if the Pages site has one), commit it in a pull request and run Publish again."
    }
    if ($value.EndsWith('/')) { throw "$where ends with a slash: '$value'. Remove the trailing slash." }
    if ($value -cnotmatch $script:BaseUrlPattern) { throw "$where must be an https URL with a host name (no user info), without spaces, quotes, backslashes, a query (?), a fragment (#), '.' or '..' segments or a trailing slash: '$value'." }
    return $value
}

#endregion

#region Staging

function Get-RulebookSourceTime {
    <#
    .SYNOPSIS
    The committer time of HEAD of the repository that holds -RepositoryRoot: { Time, Reason }.
    .DESCRIPTION
    Publish writes it as generatedAt, so two runs of the same commit stage the same bytes and a dist-repo push has
    nothing to commit (#175). Time is in UTC; it is $null outside a git checkout, in a repository without a commit,
    when git refuses the folder (dubious ownership) and when git is not installed, and Reason then carries the error
    of git. The caller decides what to use instead (Publish uses the current time and logs Reason). A shallow checkout
    has the commit of HEAD, so it is enough. Files changed after the commit do not move the time.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][string]$RepositoryRoot)
    $root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($RepositoryRoot)
    try {
        $log = Invoke-Git -Root $root -Arguments @('log', '-1', '--no-show-signature', '--format=%ct', 'HEAD')
    } catch {
        return [pscustomobject]@{ Time = $null; Reason = "git cannot be started: $($_.Exception.Message)" }
    }
    $seconds = [long]0
    if ($log.ExitCode -ne 0 -or -not [long]::TryParse($log.Output.Trim(), [ref]$seconds)) {
        return [pscustomobject]@{ Time = $null; Reason = "git log failed: $(($log.Error + $log.Output).Trim())" }
    }
    return [pscustomobject]@{ Time = [System.DateTimeOffset]::FromUnixTimeSeconds($seconds).UtcDateTime; Reason = $null }
}

function ConvertTo-RulebookIndexHtml {
    <#
    .SYNOPSIS
    The static index.html of the published site: one table per stage, one row per level, in settings order.
    .DESCRIPTION
    Each row has the level's display name, the endpoint URL as a link (each endpoint URL appears exactly once as
    link text), the number of ids the endpoint lists and the skeleton download link. Before the tables, the section
    "Set up an AL project" (id al-project) shows the two commands of the init script scripts/Get-RulebookSkeletons.ps1
    with the first level as the example, the al.ruleSetPath and AL-Go rulesetFile lines, and links docs/al-project.md
    and rulebook.json. All text is HTML-encoded. No JavaScript. -Endpoints are Rulebook.Endpoint objects
    (Get-RulebookEndpoint) for every level x stage.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)]$Inputs, [Parameter(Mandatory)][string]$BaseUrl, [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Endpoints)
    $byKey = @{}
    foreach ($endpoint in $Endpoints) { $byKey[$endpoint.Key] = $endpoint }
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('<!DOCTYPE html>')
    $lines.Add('<html lang="en">')
    $lines.Add('<head>')
    $lines.Add('<meta charset="utf-8">')
    $lines.Add('<meta name="viewport" content="width=device-width, initial-scale=1">')
    $lines.Add('<title>Rulebook endpoints</title>')
    $lines.Add('<style>')
    $lines.Add('body { font-family: system-ui, sans-serif; margin: 2rem auto; max-width: 64rem; padding: 0 1rem; line-height: 1.5; }')
    $lines.Add('table { border-collapse: collapse; width: 100%; margin-bottom: 2rem; }')
    $lines.Add('th, td { border: 1px solid #ccc; padding: .4rem .6rem; text-align: left; vertical-align: top; }')
    $lines.Add('td.count { text-align: right; }')
    $lines.Add('code { word-break: break-all; }')
    $lines.Add('</style>')
    $lines.Add('</head>')
    $lines.Add('<body>')
    $lines.Add('<h1>Rulebook endpoints</h1>')
    $lines.Add('<p>Point <code>al.ruleSetPath</code>, the AL-Go <code>rulesetFile</code> or your compile task at an endpoint URL, or download a skeleton into your AL project to add project exceptions. An endpoint lists only the ids whose action differs from the analyzer default.</p>')
    $lines.Add('<h2>Levels</h2>')
    $lines.Add('<dl>')
    foreach ($level in $Inputs.Levels) {
        $lines.Add('<dt>' + (ConvertTo-HtmlText $level.Name) + '</dt>')
        $lines.Add('<dd>' + (ConvertTo-HtmlText $level.Description) + '</dd>')
    }
    $lines.Add('</dl>')
    # The init script in two commands rather than a download-and-execute one-liner: the file can be read before it
    # runs, and its #requires line is honoured. The first level is only the example.
    $levelSlugs = @($Inputs.Levels | ForEach-Object Slug)
    $exampleLevel = if ($levelSlugs.Count -gt 0) { $levelSlugs[0] } else { '<level>' }
    $manifestUrl = ConvertTo-HtmlText "$BaseUrl/rulebook.json"
    $lines.Add('<h2 id="al-project">Set up an AL project</h2>')
    $lines.Add('<p>An AL project keeps one file per stage in <code>.rulebook/</code>: the skeleton of its level, which includes the endpoint, with the project exceptions in its <code>rules</code>. The init script downloads the files of a level, for example:</p>')
    # One engine ref for the download and for -Ref; the script maps it to the template ref of its user page as
    # Get-RulebookDocsUrl does for the docs link below (v1 -> main, main -> preview, a commit sha -> main; D53).
    $engineRef = Get-RulebookEngineRef
    $lines.Add('<pre><code>Invoke-WebRequest ' + (ConvertTo-HtmlText (Get-RulebookScriptUrl -Name $script:SkeletonScriptName -Ref $engineRef)) + ' -OutFile Get-RulebookSkeletons.ps1')
    $lines.Add('./Get-RulebookSkeletons.ps1 -BaseUrl ' + (ConvertTo-HtmlText $BaseUrl) + ' -Level ' + (ConvertTo-HtmlText $exampleLevel) + ' -Ref ' + (ConvertTo-HtmlText $engineRef) + '</code></pre>')
    $lines.Add('<p>Then point VS Code at the default stage with <code>"al.ruleSetPath": ".rulebook/default.ruleset.json"</code> and AL-Go at the CI stage with <code>"rulesetFile": ".rulebook/ci.ruleset.json"</code>. Details: <a href="' + (ConvertTo-HtmlText (Get-RulebookDocsUrl -Page $script:AlProjectDocsPage -Ref $engineRef)) + '">docs/al-project.md</a>. The levels and stages of this site, machine-readable: <a href="' + $manifestUrl + '"><code>' + $manifestUrl + '</code></a>.</p>')
    foreach ($stage in $Inputs.Stages) {
        $lines.Add('<h2 id="stage-' + (ConvertTo-HtmlText $stage.Slug) + '">Stage ' + (ConvertTo-HtmlText $stage.Name) + '</h2>')
        if (-not [string]::IsNullOrEmpty($stage.Description)) { $lines.Add('<p>' + (ConvertTo-HtmlText $stage.Description) + '</p>') }
        $lines.Add('<table>')
        $lines.Add('<thead><tr><th>Level</th><th>Endpoint</th><th>Listed ids</th><th>Skeleton</th></tr></thead>')
        $lines.Add('<tbody>')
        foreach ($level in $Inputs.Levels) {
            $endpoint = $byKey["$($level.Slug).$($stage.Slug)"]
            if ($null -eq $endpoint) { throw "ConvertTo-RulebookIndexHtml: no endpoint for $($level.Slug).$($stage.Slug)" }
            $endpointUrl = ConvertTo-HtmlText "$BaseUrl/$($endpoint.File)"
            $skeleton = Get-SkeletonFileName -Level $level.Slug -Stage $stage.Slug
            $skeletonUrl = ConvertTo-HtmlText "$BaseUrl/skeletons/$skeleton"
            $skeletonName = ConvertTo-HtmlText $skeleton
            $row = '<tr><td>' + (ConvertTo-HtmlText $level.Name) + '</td>'
            $row += '<td><a href="' + $endpointUrl + '"><code>' + $endpointUrl + '</code></a></td>'
            $row += '<td class="count">' + @($endpoint.Entries).Count + '</td>'
            $row += '<td><a href="' + $skeletonUrl + '" download="' + $skeletonName + '">' + $skeletonName + '</a></td></tr>'
            $lines.Add($row)
        }
        $lines.Add('</tbody>')
        $lines.Add('</table>')
    }
    $lines.Add('</body>')
    $lines.Add('</html>')
    return ($lines -join "`n") + "`n"
}

function ConvertTo-RulebookManifestJson {
    <#
    .SYNOPSIS
    The minimal form of rulebook.json: the published levels and stages, machine-readable (D43).
    .DESCRIPTION
    Since WP14 New-RulebookPublishStage writes the full document (Get-RulebookSiteModel, ConvertTo-RulebookSiteDataJson),
    whose head is this text; this writer stays for callers that need only the levels and stages.
    The minimal form of the dashboard data contract (docs/dashboard.md section 5): generatedAt (UTC,
    yyyy-MM-ddTHH:mm:ssZ), repository (only when -Repository is set), baseUrl, levels (name, slug, basedOn as a slug
    when set, description when set) and stages (name, slug, description when set), in settings order. WP14 adds
    fields to the same file; a reader ignores keys it does not know. Hand-rolled like the ruleset writers: two-space
    indent, one level or stage per line, LF, one trailing LF, no BOM. -Inputs is a Read-RulebookInputs result.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]$Inputs,
        [Parameter(Mandatory)][string]$BaseUrl,
        [AllowNull()][AllowEmptyString()][string]$Repository,
        [datetime]$GeneratedAt = [datetime]::UtcNow
    )
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('{')
    $lines.Add('  "generatedAt": ' + (ConvertTo-JsonString $GeneratedAt.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)) + ',')
    if (-not [string]::IsNullOrEmpty($Repository)) { $lines.Add('  "repository": ' + (ConvertTo-JsonString $Repository) + ',') }
    $lines.Add('  "baseUrl": ' + (ConvertTo-JsonString $BaseUrl) + ',')
    foreach ($key in 'levels', 'stages') {
        $items = @(if ($key -ceq 'levels') { $Inputs.Levels } else { $Inputs.Stages })
        $last = $key -ceq 'stages'
        if ($items.Count -eq 0) { $lines.Add('  "' + $key + '": []' + $(if ($last) { '' } else { ',' })); continue }
        $lines.Add('  "' + $key + '": [')
        for ($i = 0; $i -lt $items.Count; $i++) {
            $item = $items[$i]
            $line = '    { "name": ' + (ConvertTo-JsonString ([string]$item.Name)) + ', "slug": ' + (ConvertTo-JsonString ([string]$item.Slug))
            $basedOn = if ($null -ne $item.PSObject.Properties['BasedOn']) { [string]$item.BasedOn } else { '' }
            if (-not [string]::IsNullOrEmpty($basedOn)) { $line += ', "basedOn": ' + (ConvertTo-JsonString $basedOn) }
            if (-not [string]::IsNullOrEmpty([string]$item.Description)) { $line += ', "description": ' + (ConvertTo-JsonString ([string]$item.Description)) }
            $line += ' }'
            if ($i -lt $items.Count - 1) { $line += ',' }
            $lines.Add($line)
        }
        $lines.Add($(if ($last) { '  ]' } else { '  ],' }))
    }
    $lines.Add('}')
    return ($lines -join "`n") + "`n"
}

function New-RulebookPublishStage {
    <#
    .SYNOPSIS
    Writes the folder Publish deploys: the levels x stages endpoints, the rendered skeletons, rulebook.json, catalog/diagnostics.json and index.html.
    .DESCRIPTION
    Clears and creates -OutputPath. Copies exactly the expected rulesets/<endpoint> files (never a folder glob, so
    a stray or removed file is not published) after checking that each equals what Update-RulebookEndpoints would
    write (Publish is a gate, D42); a missing or stale endpoint throws with the fix. Writes
    skeletons/<level>.<stage>.ruleset.json with {BASEURL} replaced by -BaseUrl (ordinal; the repository copy is
    untouched; a missing skeleton or one without the placeholder throws, and each rendered skeleton must parse as
    JSON), rulebook.json (the site data document of Get-RulebookSiteModel with -Repository and -GeneratedAt, D43,
    docs/dashboard.md section 5; site.includeJustifications decides the override and quarantine justifications, D36),
    catalog/diagnostics.json byte for byte, and the plain index.html. Both data files are staged whatever
    site.enabled says; the dashboard site, when Publish builds it, replaces only index.html. Nothing else in
    skeletons/ is staged, so skeletons/README.md is not published. Returns one manifest entry per file, endpoints
    and skeletons in settings order, then rulebook.json, catalog/diagnostics.json and index.html: Path (relative,
    '/'), Url, Kind (endpoint, skeleton, manifest, catalog, index) and StagedFile (full path). -Inputs reuses a
    Read-RulebookInputs result of the same repository; -SiteModel a Read-RulebookSiteModel result of the same
    repository and base URL (built here when absent). -OutputPath must not be the repository, a folder that
    contains it, or a drive root.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes only the staging folder the caller names; -WhatIf would stage nothing to check')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$BaseUrl,
        [Parameter(Mandatory)][string]$OutputPath,
        [AllowNull()]$Inputs,
        [AllowNull()][AllowEmptyString()][string]$Repository,
        [datetime]$GeneratedAt = [datetime]::UtcNow,
        [AllowNull()]$SiteModel
    )
    if ($BaseUrl -cnotmatch $script:BaseUrlPattern) { throw "BaseUrl must be an https URL with a host name, without quotes, backslashes, a query, a fragment, dot segments or a trailing slash: '$BaseUrl'" }
    $inputs = if ($null -ne $Inputs) { $Inputs } else { Read-RulebookInputs -RepositoryRoot $RepositoryRoot }
    # The output folder is deleted and recreated: never the repository, a folder above it or a drive root.
    $separator = [System.IO.Path]::DirectorySeparatorChar
    $outputFull = [System.IO.Path]::GetFullPath($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)).TrimEnd('\', '/')
    $rootFull = [System.IO.Path]::GetFullPath($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($RepositoryRoot)).TrimEnd('\', '/')
    $driveRoot = [System.IO.Path]::GetPathRoot($outputFull + $separator).TrimEnd('\', '/')
    if ([string]::Equals($outputFull, $driveRoot, [System.StringComparison]::OrdinalIgnoreCase) -or
        [string]::Equals($outputFull, $rootFull, [System.StringComparison]::OrdinalIgnoreCase) -or
        ($rootFull + $separator).StartsWith($outputFull + $separator, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "OutputPath '$OutputPath' is the repository, a folder that contains it, or a drive root; it is deleted before staging, so choose an empty folder elsewhere."
    }
    if (-not $inputs.SettingsPresent) { throw "Settings missing: $($script:SettingsPath) in $($inputs.Root)" }
    if ($inputs.Levels.Count -eq 0 -or $inputs.Stages.Count -eq 0) { throw "$($script:SettingsPath): levels and stages must each list at least one entry (C5)" }

    $endpoints = [System.Collections.Generic.List[object]]::new()
    # The committed bytes, read once: compared with the generator output here and staged below as they are.
    $committed = [System.Collections.Generic.Dictionary[string, byte[]]]::new([System.StringComparer]::Ordinal)
    $problems = [System.Collections.Generic.List[string]]::new()
    foreach ($level in $inputs.Levels) {
        foreach ($stage in $inputs.Stages) {
            $endpoint = Get-RulebookEndpoint -Inputs $inputs -Level $level.Slug -Stage $stage.Slug
            $endpoints.Add($endpoint)
            $source = Join-Path $inputs.Root $endpoint.File
            if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { $problems.Add("$($endpoint.File) is missing"); continue }
            # The same text and comparison as Update-RulebookEndpoints, which is check C12; a test pins the two together.
            $expected = $script:Utf8NoBom.GetBytes((ConvertTo-EndpointJson -Inputs $inputs -Endpoint $endpoint))
            $bytes = [System.IO.File]::ReadAllBytes($source)
            if (-not [System.Linq.Enumerable]::SequenceEqual($bytes, [byte[]]$expected)) {
                $problems.Add("$($endpoint.File) is stale")
            }
            $committed[$endpoint.File] = $bytes
        }
    }
    if ($problems.Count -gt 0) {
        throw ('The committed endpoints do not match their inputs (C12): {0}. Publish never commits (D42): regenerate rulesets/ with Update-RulebookEndpoints (or run the Validate workflow), commit the result in a pull request and publish after it is merged.' -f ($problems -join '; '))
    }

    $skeletonSources = [System.Collections.Generic.List[object]]::new()
    foreach ($level in $inputs.Levels) {
        foreach ($stage in $inputs.Stages) {
            $leaf = Get-SkeletonFileName -Level $level.Slug -Stage $stage.Slug
            $source = Join-Path $inputs.Root 'skeletons' $leaf
            if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
                throw "skeletons/$leaf is missing. The skeletons come with the template (New-RulebookSkeleton); restore the file from the template or the git history."
            }
            $text = [System.IO.File]::ReadAllText($source, $script:Utf8NoBom)
            if (-not $text.Contains($script:Placeholder)) {
                throw "skeletons/$leaf does not contain $($script:Placeholder), so its include would not point at baseUrl. Restore the file from the template (New-RulebookSkeleton writes {BASEURL}/rulesets/<endpoint>)."
            }
            $skeletonSources.Add([pscustomobject]@{ Leaf = $leaf; Text = $text })
        }
    }

    # The site data (Read-RulebookSiteModel throws when the catalog is missing), or the model the caller built for it.
    if ($null -ne $SiteModel -and $SiteModel.Document['baseUrl'] -cne $BaseUrl) {
        throw "The site model was built for baseUrl '$($SiteModel.Document['baseUrl'])', not '$BaseUrl'; build it with the same base URL (Read-RulebookSiteModel)."
    }
    if ($null -eq $SiteModel) { $SiteModel = Read-RulebookSiteModel -RepositoryRoot $inputs.Root -BaseUrl $BaseUrl -Inputs $inputs -Repository $Repository -GeneratedAt $GeneratedAt -EngineRef (Get-RulebookEngineRef) }
    $catalogBytes = [System.IO.File]::ReadAllBytes((Join-Path $inputs.Root $script:CatalogPath))

    if (Test-Path -LiteralPath $outputFull) { Remove-Item -LiteralPath $outputFull -Recurse -Force }
    $output = [System.IO.Directory]::CreateDirectory($outputFull).FullName
    $manifest = [System.Collections.Generic.List[object]]::new()
    foreach ($endpoint in $endpoints) {
        $staged = Join-Path $output $endpoint.File
        Write-StagedFile -Path $staged -Bytes $committed[$endpoint.File]
        $manifest.Add([pscustomobject]@{ Path = $endpoint.File; Url = "$BaseUrl/$($endpoint.File)"; Kind = 'endpoint'; StagedFile = $staged })
    }
    foreach ($skeleton in $skeletonSources) {
        $path = "skeletons/$($skeleton.Leaf)"
        $staged = Join-Path $output $path
        $rendered = $skeleton.Text.Replace($script:Placeholder, $BaseUrl, [System.StringComparison]::Ordinal)
        # A guard: the base URL pattern keeps the JSON valid, and the compiler discards an invalid file (AL1033).
        try { $null = $rendered | ConvertFrom-Json -ErrorAction Stop } catch { throw "skeletons/$($skeleton.Leaf) is not valid JSON after rendering the base URL: $($_.Exception.Message)" }
        Write-StagedFile -Path $staged -Bytes ($script:Utf8NoBom.GetBytes($rendered))
        $manifest.Add([pscustomobject]@{ Path = $path; Url = "$BaseUrl/$path"; Kind = 'skeleton'; StagedFile = $staged })
    }
    $rulebookJson = Join-Path $output 'rulebook.json'
    Write-StagedFile -Path $rulebookJson -Bytes ($script:Utf8NoBom.GetBytes((ConvertTo-RulebookSiteDataJson -Model $SiteModel)))
    $manifest.Add([pscustomobject]@{ Path = 'rulebook.json'; Url = "$BaseUrl/rulebook.json"; Kind = 'manifest'; StagedFile = $rulebookJson })
    $catalogStaged = Join-Path $output $script:CatalogPath
    Write-StagedFile -Path $catalogStaged -Bytes $catalogBytes
    $manifest.Add([pscustomobject]@{ Path = $script:CatalogPath; Url = "$BaseUrl/$($script:CatalogPath)"; Kind = 'catalog'; StagedFile = $catalogStaged })
    $index = Join-Path $output 'index.html'
    Write-StagedFile -Path $index -Bytes ($script:Utf8NoBom.GetBytes((ConvertTo-RulebookIndexHtml -Inputs $inputs -BaseUrl $BaseUrl -Endpoints $endpoints.ToArray())))
    $manifest.Add([pscustomobject]@{ Path = 'index.html'; Url = "$BaseUrl/"; Kind = 'index'; StagedFile = $index })
    return $manifest.ToArray()
}

#endregion

#region Pages and the reachability check

function Get-PagesPreflightResult {
    <#
    .SYNOPSIS
    Maps the answer of GET /repos/{owner}/{repo}/pages to Ok, Message, Warning, HtmlUrl and Private; never creates a site.
    .DESCRIPTION
    200 with build_type workflow is Ok. HtmlUrl is html_url without its trailing slash ($null when absent or when the
    answer is not Ok); Publish takes it as the base URL when baseUrl is empty (D57). Private is true when the answer
    has public false (a private site, the only kind an organization with Enterprise Managed Users can publish); the
    result stays Ok, with a warning that the AL compiler cannot fetch the endpoints from it. Warning is $null or an
    array of one or two texts: the private site, and html_url differing from -BaseUrl (the custom-domain case).
    Every other answer is not Ok, with a Message that says what to do: a legacy (branch) source, no site yet (404),
    the plan or organization policy gates of spike (d), and a token without pages permission.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][int]$StatusCode,
        [AllowNull()][AllowEmptyString()][string]$Body,
        [AllowNull()][AllowEmptyString()][string]$BaseUrl,
        [AllowNull()][AllowEmptyString()][string]$Repository,
        [AllowNull()][AllowEmptyString()][string]$RateLimitRemaining
    )
    $json = $null
    if (-not [string]::IsNullOrWhiteSpace($Body)) {
        try { $json = $Body | ConvertFrom-Json -AsHashtable -ErrorAction Stop } catch { $json = $null }
    }
    $apiMessage = [string](Get-SettingValue $json 'message')
    $settingsPage = if ([string]::IsNullOrEmpty($Repository)) { 'Settings > Pages' } else { "https://github.com/$Repository/settings/pages" }
    $result = {
        param($Ok, $Message, $Warning, $HtmlUrl = $null, $Private = $false)
        [pscustomobject]@{ Ok = $Ok; Message = $Message; Warning = $Warning; HtmlUrl = $HtmlUrl; Private = $Private }
    }

    if ($StatusCode -eq 200) {
        $buildType = [string](Get-SettingValue $json 'build_type')
        if ($buildType -cne 'workflow') {
            return & $result $false "The GitHub Pages site of this repository builds from a branch (build_type '$buildType'). Set Source to 'GitHub Actions' once in $settingsPage; Publish deploys with actions/deploy-pages." $null
        }
        $htmlUrl = ([string](Get-SettingValue $json 'html_url')).TrimEnd('/')
        if ([string]::IsNullOrEmpty($htmlUrl)) { $htmlUrl = $null }
        $public = Get-SettingValue $json 'public'
        $private = $public -is [bool] -and -not $public
        $warnings = [System.Collections.Generic.List[string]]::new()
        if ($private) {
            $where = if ($htmlUrl) { " at $htmlUrl" } else { '' }
            $warnings.Add("The Pages site is published privately$($where): only signed-in people with read access see it, and the AL compiler cannot fetch the endpoints from it. Make the site public under $settingsPage (GitHub Pages visibility), or publish the endpoints from a public host; with Enterprise Managed Users the site cannot be public (https://github.com/ALCops/rulebook-engine/issues/56).")
        }
        if (-not [string]::IsNullOrEmpty($BaseUrl) -and $htmlUrl -and -not [string]::Equals($htmlUrl, $BaseUrl, [System.StringComparison]::OrdinalIgnoreCase)) {
            $warnings.Add("The Pages site is served at $htmlUrl, but baseUrl is $BaseUrl. The skeletons and the reachability check use baseUrl; if the site has a custom domain, set baseUrl to it in $($script:SettingsPath), or leave baseUrl empty to use the address of the Pages site.")
        }
        $warning = if ($warnings.Count -gt 0) { , [string[]]$warnings.ToArray() } else { $null }
        return & $result $true 'GitHub Pages is enabled with Source GitHub Actions.' $warning $htmlUrl $private
    }
    if ($apiMessage -like '*current plan does not support GitHub Pages*') {
        return & $result $false 'The plan of this account does not support GitHub Pages for a private repository. Make the repository public, upgrade to GitHub Pro, Team or Enterprise Cloud, or publish from a separate public repository with publish.target dist-repo.' $null
    }
    if ($apiMessage -like '*administrators disabled Pages creation*') {
        return & $result $false 'An organization administrator has disabled Pages creation. Ask an owner to allow it under Organization settings > Member privileges > Pages creation (Public), then enable Pages for this repository once.' $null
    }
    if (($StatusCode -eq 403 -or $StatusCode -eq 429) -and ($RateLimitRemaining -eq '0' -or $apiMessage -like '*rate limit*')) {
        return & $result $false "The GitHub API rate limit is exhausted (HTTP $StatusCode$(if ($apiMessage) { ": $apiMessage" })). Run Publish again later." $null
    }
    if ($apiMessage -like '*Resource not accessible by integration*' -or $StatusCode -eq 403) {
        return & $result $false "The workflow token cannot read the Pages site (HTTP $StatusCode$(if ($apiMessage) { ": $apiMessage" })). Give the job 'pages: write' and 'id-token: write' permissions, and make sure Pages is enabled once in $settingsPage." $null
    }
    if ($StatusCode -eq 404) {
        return & $result $false "GitHub Pages is not enabled for this repository. Enable it once: $settingsPage, Source 'GitHub Actions'. On a Free organization the repository must be public and an organization owner must allow Pages creation (Member privileges). Publish never creates the site itself." $null
    }
    $detail = if ($apiMessage) { ": $apiMessage" } else { '' }
    return & $result $false "Reading the GitHub Pages site failed with HTTP $StatusCode$detail." $null
}

function Test-RulebookEndpoints {
    <#
    .SYNOPSIS
    GETs every URL of a staging manifest (endpoints, skeletons, rulebook.json, the catalog, index.html, the site pages) until each serves the staged bytes or the window ends.
    .DESCRIPTION
    The first pass requests every URL with -TimeoutSeconds per request (the compiler uses 15 s). A URL passes on
    HTTP 200 with a body equal to the staged file (both UTF-8 decoded, compared ordinally). Pending URLs are
    retried every -IntervalSeconds; the waits end at -WindowSeconds, and a pass that starts by then runs, but no
    request starts later than one -TimeoutSeconds after the window, so the run ends at most two request timeouts
    after it (GitHub Pages serves with max-age=600, hence 660 s).
    Requests are sequential so that Invoke-WebRequest and Start-Sleep can be mocked. Returns one result per URL:
    Path, Url, Kind, Status (HTTP status or 0), Reason (ok, missing, different, redirect, timeout, error; a redirect is
    not retried), Attempts, Seconds
    (elapsed when it passed or was last tried) and Detail (the exception message of a timeout or error). A staged
    file that cannot be read is an error with no request. Never throws; the caller decides the exit code.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Checks the whole published set')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Manifest,
        [ValidateRange(1, 300)][int]$TimeoutSeconds = 15,
        [ValidateRange(0, 3600)][int]$WindowSeconds = 660,
        [ValidateRange(1, 600)][int]$IntervalSeconds = 30
    )
    $results = [System.Collections.Generic.List[object]]::new()
    foreach ($entry in $Manifest) {
        if ($entry.Kind -cnotin $script:CheckedKinds) { continue }
        $item = [pscustomobject]@{
            Path = $entry.Path; Url = $entry.Url; Kind = $entry.Kind; Status = 0; Reason = 'pending'; Attempts = 0; Seconds = 0.0; Detail = $null
            Expected = $null
        }
        try {
            $item.Expected = [System.IO.File]::ReadAllText($entry.StagedFile, $script:Utf8NoBom)
        } catch {
            $item.Reason = 'error'
            $item.Detail = "the staged file cannot be read: $($_.Exception.Message)"
        }
        $results.Add($item)
    }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    # The pass limit keeps the loop finite when Start-Sleep is mocked; the clock ends it when requests are slow.
    $maxPasses = 1 + [math]::Floor($WindowSeconds / $IntervalSeconds)
    for ($pass = 1; $pass -le $maxPasses; $pass++) {
        # A redirect is final: the address is wrong, and waiting for the cache does not change that.
        $pending = @($results | Where-Object { $_.Reason -cnotin 'ok', 'redirect' -and $null -ne $_.Expected })
        if ($pending.Count -eq 0) { break }
        if ($pass -gt 1) {
            $left = $WindowSeconds - $clock.Elapsed.TotalSeconds
            if ($left -le 0) { break }
            Start-Sleep -Seconds ([math]::Max(1, [math]::Min($IntervalSeconds, [math]::Ceiling($left))))
        }
        foreach ($item in $pending) {
            if ($pass -gt 1 -and $clock.Elapsed.TotalSeconds -gt $WindowSeconds + $TimeoutSeconds) { break }
            $item.Attempts++
            $item.Detail = $null
            try {
                # The compiler does not follow redirects, so neither does the check. With -MaximumRedirection 0
                # Invoke-WebRequest returns the 3xx response and also writes an error; -ErrorAction Stop would turn
                # that into an exception, so the error is collected and rethrown only when there is no response.
                $requestErrors = $null
                $response = Invoke-WebRequest -Uri $item.Url -Method Get -TimeoutSec $TimeoutSeconds -MaximumRedirection 0 -SkipHttpErrorCheck -ErrorAction SilentlyContinue -ErrorVariable requestErrors
                if ($null -eq $response) {
                    if (@($requestErrors).Count -gt 0) { throw @($requestErrors)[0].Exception }
                    throw 'Invoke-WebRequest returned no response'
                }
                $item.Status = [int]$response.StatusCode
                if ($item.Status -ge 300 -and $item.Status -lt 400) {
                    $item.Reason = 'redirect'
                    $location = Get-ResponseHeader $response 'Location'
                    $item.Detail = if ($location) { "redirects to $location" } else { 'redirects' }
                } elseif ($item.Status -eq 200) {
                    $item.Reason = if ([string]::Equals((Get-ResponseText $response), $item.Expected, [System.StringComparison]::Ordinal)) { 'ok' } else { 'different' }
                } elseif ($item.Status -eq 404) {
                    $item.Reason = 'missing'
                } else {
                    $item.Reason = 'error'
                }
            } catch {
                $item.Status = 0
                $item.Reason = if (Test-TimeoutError $_.Exception) { 'timeout' } else { 'error' }
                $item.Detail = $_.Exception.Message
            }
            $item.Seconds = [math]::Round($clock.Elapsed.TotalSeconds, 1)
        }
    }
    foreach ($item in $results) {
        [pscustomobject]@{
            Path = $item.Path; Url = $item.Url; Kind = $item.Kind; Status = $item.Status; Reason = $item.Reason; Attempts = $item.Attempts; Seconds = $item.Seconds; Detail = $item.Detail
        }
    }
}

function Invoke-PagesPreflight {
    <#
    .SYNOPSIS
    Calls GET /repos/{owner}/{repo}/pages and maps the answer with Get-PagesPreflightResult.
    .DESCRIPTION
    Returns the result of Get-PagesPreflightResult plus StatusCode. A request that fails without an HTTP answer
    throws. Never creates the site.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$Repository,
        [string]$ApiUrl = 'https://api.github.com',
        [AllowNull()][AllowEmptyString()][string]$Token,
        [AllowNull()][AllowEmptyString()][string]$BaseUrl
    )
    $headers = @{ Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28' }
    if (-not [string]::IsNullOrEmpty($Token)) { $headers.Authorization = "Bearer $Token" }
    $response = Invoke-WebRequest -Uri "$($ApiUrl.TrimEnd('/'))/repos/$Repository/pages" -Headers $headers -TimeoutSec 30 -SkipHttpErrorCheck -ErrorAction Stop
    $status = [int]$response.StatusCode
    $remaining = Get-ResponseHeader $response 'X-RateLimit-Remaining'
    $result = Get-PagesPreflightResult -StatusCode $status -Body (Get-ResponseText $response) -BaseUrl $BaseUrl -Repository $Repository -RateLimitRemaining $remaining
    $result | Add-Member -NotePropertyName StatusCode -NotePropertyValue $status -PassThru
}

#endregion

#region Dist repository

function Publish-RulebookDistRepository {
    <#
    .SYNOPSIS
    Replaces the content of -Branch of the dist repository -RemoteUrl with the staging folder in one commit:
    { Pushed, Reason, Sha, BaseSha, Created, Added, Modified, Deleted }.
    .DESCRIPTION
    Initialises -WorkPath (it must not exist), adds -RemoteUrl (https or a local path) as origin and asks git
    ls-remote for -Branch. An existing branch is fetched with depth 1 and checked out, and every tracked file is
    removed (git rm -r); a missing branch (an empty repository) starts as an orphan branch, Created $true. Then the
    files of -StagingPath are copied in, staged with git add -A and, only when something changed, committed with
    -Message as -Actor (<actor>@users.noreply.github.com) and pushed to refs/heads/<Branch> without force, so a push
    someone made in between is rejected, never overwritten. A file that is no longer staged disappears in the same
    commit. Nothing changed gives Pushed $false and Reason no-changes; a push gives Reason pushed. Added, Modified and
    Deleted are the paths of the commit (git diff --cached --name-status), sorted ordinally. -Token reaches git as
    http.<server>/.extraheader through the per-process environment (Get-GitHubPushEnvironment); it is never in the
    URL or in git config. Any failed git call throws with its output.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Pushes what the caller staged; Publish -deploy false is the dry run')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$StagingPath,
        [Parameter(Mandatory)][string]$RemoteUrl,
        [Parameter(Mandatory)][string]$Branch,
        [Parameter(Mandatory)][string]$WorkPath,
        [Parameter(Mandatory)][string]$Message,
        [AllowNull()][AllowEmptyString()][string]$Token,
        [AllowNull()][AllowEmptyString()][string]$Actor
    )
    if (-not (Test-Path -LiteralPath $StagingPath -PathType Container)) { throw "The staging folder does not exist: $StagingPath (run -Phase Stage first)." }
    $staging = (Resolve-Path -LiteralPath $StagingPath).ProviderPath
    $work = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($WorkPath)
    if (Test-Path -LiteralPath $work) { throw "The work folder exists already: $work" }
    [void][System.IO.Directory]::CreateDirectory($work)
    $environment = Get-GitHubPushEnvironment -RemoteUrl $RemoteUrl -Token $Token
    $git = {
        param([string[]]$Arguments, [string]$What)
        $result = Invoke-Git -Root $work -Arguments $Arguments -Environment $environment
        if ($result.ExitCode -ne 0) { throw "$What failed: $(($result.Error + $result.Output).Trim())" }
        return $result
    }
    $name = if ([string]::IsNullOrWhiteSpace($Actor)) { 'github-actions[bot]' } else { $Actor }
    $null = & $git @('init', '--quiet') 'git init'
    $null = & $git @('config', 'core.autocrlf', 'false') 'git config core.autocrlf'
    $null = & $git @('config', 'core.safecrlf', 'false') 'git config core.safecrlf'
    $null = & $git @('config', 'commit.gpgsign', 'false') 'git config commit.gpgsign'
    $null = & $git @('config', 'user.name', $name) 'git config user.name'
    $null = & $git @('config', 'user.email', "$name@users.noreply.github.com") 'git config user.email'
    $null = & $git @('remote', 'add', 'origin', $RemoteUrl) 'git remote add'
    $remote = & $git @('ls-remote', '--heads', 'origin', "refs/heads/$Branch") "git ls-remote $RemoteUrl"
    $exists = $false
    foreach ($line in $remote.Output.Split("`n")) {
        $parts = @($line.Trim() -split '\s+')
        if ($parts.Count -ge 2 -and $parts[1] -ceq "refs/heads/$Branch") { $exists = $true }
    }
    $baseSha = $null
    if ($exists) {
        $null = & $git @('fetch', '--quiet', '--depth', '1', 'origin', "refs/heads/$Branch") "git fetch $Branch"
        $null = & $git @('checkout', '--quiet', '-B', $Branch, 'FETCH_HEAD') "git checkout $Branch"
        $baseSha = (& $git @('rev-parse', 'HEAD') 'git rev-parse').Output.Trim()
        # Everything goes, so an endpoint that is no longer staged disappears in this commit.
        $null = & $git @('rm', '-r', '--quiet', '--ignore-unmatch', '--', '.') 'git rm -r'
    } else {
        $null = & $git @('checkout', '--quiet', '--orphan', $Branch) "git checkout --orphan $Branch"
    }
    foreach ($item in Get-ChildItem -LiteralPath $staging -Force) {
        Copy-Item -LiteralPath $item.FullName -Destination $work -Recurse -Force
    }
    $null = & $git @('add', '-A') 'git add'
    $status = & $git @('status', '--porcelain=v1') 'git status'
    $added = [System.Collections.Generic.List[string]]::new()
    $modified = [System.Collections.Generic.List[string]]::new()
    $deleted = [System.Collections.Generic.List[string]]::new()
    if ([string]::IsNullOrWhiteSpace($status.Output)) {
        return [pscustomobject]@{ Pushed = $false; Reason = 'no-changes'; Sha = $baseSha; BaseSha = $baseSha; Created = $false; Added = @(); Modified = @(); Deleted = @() }
    }
    # -z keeps paths unquoted; --no-renames reports a move as a delete and an add.
    $diff = & $git @('diff', '--cached', '--name-status', '--no-renames', '-z') 'git diff --cached'
    $fields = @($diff.Output.Split([char]0) | Where-Object { $_ -ne '' })
    for ($i = 0; $i + 1 -lt $fields.Count; $i += 2) {
        switch -CaseSensitive ($fields[$i]) {
            'A' { $added.Add($fields[$i + 1]) }
            'D' { $deleted.Add($fields[$i + 1]) }
            default { $modified.Add($fields[$i + 1]) }
        }
    }
    foreach ($list in $added, $modified, $deleted) { $list.Sort([System.StringComparer]::Ordinal) }
    $null = & $git @('commit', '--quiet', '-m', $Message) 'git commit'
    $null = & $git @('push', '--quiet', 'origin', "HEAD:refs/heads/$Branch") "git push $Branch"
    $sha = (& $git @('rev-parse', 'HEAD') 'git rev-parse').Output.Trim()
    return [pscustomobject]@{
        Pushed   = $true
        Reason   = 'pushed'
        Sha      = $sha
        BaseSha  = $baseSha
        Created  = -not $exists
        Added    = [string[]]$added.ToArray()
        Modified = [string[]]$modified.ToArray()
        Deleted  = [string[]]$deleted.ToArray()
    }
}

#endregion

Export-ModuleMember -Function @(
    'ConvertTo-RulebookIndexHtml'
    'ConvertTo-RulebookManifestJson'
    'Get-PagesPreflightResult'
    'Get-RulebookDistTarget'
    'Get-RulebookPublishCheckWindow'
    'Get-RulebookSourceTime'
    'Invoke-PagesPreflight'
    'New-RulebookPublishStage'
    'Publish-RulebookDistRepository'
    'Resolve-RulebookBaseUrl'
    'Resolve-RulebookPublishTarget'
    'Test-RulebookEndpoints'
)
