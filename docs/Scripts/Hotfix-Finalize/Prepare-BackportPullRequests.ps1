$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Test-FeatureEnabled([string]$Name, [string]$Value) {
    if ($Value -ceq 'true') { return $true }
    if ($Value -ceq 'false') { return $false }
    throw "Project feature parameter '$Name' must be exactly 'true' or 'false'."
}
foreach ($flag in @(
    @{ Name = 'feature.hotfix.Finalization.enabled'; Value = '%feature.hotfix.Finalization.enabled%' }
    @{ Name = 'feature.hotfix.ReleasePropagation.enabled'; Value = '%feature.hotfix.ReleasePropagation.enabled%' }
)) {
    if (-not (Test-FeatureEnabled $flag.Name $flag.Value)) {
        Write-Host "Feature disabled: $($flag.Name)"
        exit 0
    }
}

$owner = '%github.owner%'
$repository = '%github.repository%'
$productionBranch = '%git.branch.production%'
$releasePrefix = '%git.branch.releasePrefix%'.TrimEnd('/') + '/'
$helperPrefix = '%git.branch.hotfixSyncPrefix%'.TrimEnd('/') + '/'
$notesPath = '%release.notes.path%'
$placeholder = '%release.notes.placeholder%'
$revision = '%build.vcs.number%'
$sourceVersion = '%hotfix.version%'
$basePattern = '[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*)'
$versionPattern = "(?<base>$basePattern)\.(?<patch>[1-9]\d*)"

foreach ($value in @($owner, $repository, $productionBranch, $releasePrefix, $helperPrefix, $notesPath, $placeholder)) {
    if ([string]::IsNullOrWhiteSpace($value) -or $value.Contains([char]37) -or $value -match '[\r\n]') { throw 'Invalid or unresolved project configuration.' }
}
if ($owner -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$' -or $repository -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { throw 'Invalid GitHub repository identity.' }
foreach ($prefix in @($productionBranch, $releasePrefix, $helperPrefix)) {
    if ($prefix -notmatch '^[A-Za-z0-9][A-Za-z0-9._/-]*$' -or $prefix -match '(^|/)\.{1,2}(/|$)') { throw 'Invalid branch name or prefix.' }
}
if ($notesPath -notmatch '^[A-Za-z0-9._/-]+$' -or $notesPath -match '^/|(^|/)(\.{1,2}|\.git)(/|$)') { throw 'Invalid repository-relative release notes path.' }
if ('%teamcity.build.branch%' -ne $productionBranch -or '%hotfix.required%' -ne 'true' -or $env:BUILD_IS_PERSONAL -eq 'true') { throw 'Run this step after successful production hotfix inspection.' }
$sourceMatch = [regex]::Match($sourceVersion, "^$versionPattern`$")
if (-not $sourceMatch.Success) { throw 'Invalid source hotfix version.' }
$sourceBase = $sourceMatch.Groups['base'].Value
$targetsJson = @'
%hotfix.activeReleaseBranches%
'@
if ($targetsJson.Trim() -notmatch '^\[') { throw 'hotfix.activeReleaseBranches must be a JSON array.' }
$targets = $targetsJson | ConvertFrom-Json -NoEnumerate
$seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($target in $targets) {
    if ($target -isnot [string] -or $target -notmatch ('\A' + $basePattern + '\z') -or -not $seen.Add($target)) {
        throw 'hotfix.activeReleaseBranches must contain unique three-part versions, for example ["2026.11.1", "2026.10.0"].'
    }
}
if ($targets.Count -eq 0) { Write-Host 'No production backports selected.'; exit 0 }
if ([string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) { throw 'GitHub build-scoped token is missing.' }

$api = "https://api.github.com/repos/$owner/$repository"
$headers = @{
    Authorization = "Bearer $env:GITHUB_TOKEN"
    Accept = 'application/vnd.github+json'
    'User-Agent' = "$repository-TeamCity"
    'X-GitHub-Api-Version' = '%github.apiVersion%'
}
function Invoke-GitHub([string]$Path, [string]$Method = 'Get', [hashtable]$Body) {
    $request = @{ Uri = "$api/$Path"; Headers = $headers; Method = $Method }
    if ($null -ne $Body) {
        $request.Body = [Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Depth 10))
        $request.ContentType = 'application/json; charset=utf-8'
    }
    # Emit each GitHub result separately so empty lists produce no pipeline output.
    foreach ($record in (Invoke-RestMethod @request)) { $record }
}
function Get-BackportCommitter {
    $body = @{ query = 'query BackportCommitter { viewer { login databaseId } }' } | ConvertTo-Json -Compress
    try {
        $result = Invoke-RestMethod -Uri 'https://api.github.com/graphql' -Method Post -Headers $headers -ContentType 'application/json' -Body $body
    }
    catch {
        throw 'GitHub GraphQL request for the backport committer failed. Check the build-scoped GitHub App token and network access.'
    }
    if ($null -eq $result -or $result.PSObject.Properties['errors'] -or
        -not $result.PSObject.Properties['data'] -or $null -eq $result.data -or
        -not $result.data.PSObject.Properties['viewer'] -or $null -eq $result.data.viewer) {
        throw 'GitHub GraphQL did not return a valid viewer. Check the build-scoped GitHub App token.'
    }
    $viewer = $result.data.viewer
    if (-not $viewer.PSObject.Properties['login'] -or -not $viewer.PSObject.Properties['databaseId'] -or
        $viewer.login -isnot [string] -or $viewer.login -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9_-]*\[bot\]\z' -or
        [string]$viewer.databaseId -notmatch '\A[1-9][0-9]*\z') {
        throw 'Expected a GitHub App bot login ending in [bot] and a positive numeric bot ID. Check the build-scoped token.'
    }
    @{
        Name = $viewer.login
        Email = "$($viewer.databaseId)+$($viewer.login)@users.noreply.github.com"
    }
}
function Get-OptionalRef([string]$Reference) {
    try { Invoke-GitHub "git/ref/$Reference" }
    catch {
        if ($null -ne $_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404) { return $null }
        throw
    }
}
function Read-Notes([string]$Sha) {
    $file = Invoke-GitHub "contents/${notesPath}?ref=$Sha"
    if ($file.encoding -ne 'base64') { throw 'Unexpected release notes encoding.' }
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($file.content))
}
function Get-HotfixSection([string]$Notes, [string]$Base, [string]$Version) {
    $headings = [regex]::Matches($Notes, '(?m)^## ' + [regex]::Escape($Base) + '[ \t]*\r?$')
    if ($headings.Count -ne 1) { throw "Expected one notes heading for $Base." }
    $section = $Notes.Substring($headings[0].Index + $headings[0].Length)
    $next = [regex]::Match($section, '(?m)^## ')
    if ($next.Success) { $section = $section.Substring(0, $next.Index) }
    $hotfix = [regex]::Matches($section, '(?m)^### Hotfix ' + [regex]::Escape($Version) + '(?: \((?<date>\d{4}-\d{2}-\d{2})\))?[ \t]*\r?$')
    if ($hotfix.Count -ne 1) { throw "Expected one hotfix notes section for $Version." }
    if ($hotfix[0].Groups['date'].Success) {
        $null = [DateOnly]::ParseExact($hotfix[0].Groups['date'].Value, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    }
    $body = $section.Substring($hotfix[0].Index + $hotfix[0].Length)
    $next = [regex]::Match($body, '(?m)^#{2,3} ')
    if ($next.Success) { $body = $body.Substring(0, $next.Index) }
    if ($body -notmatch '(?m)^[-*] \S') { throw 'Hotfix notes must contain change bullets.' }
    return $body.Trim()
}
$PSNativeCommandUseErrorActionPreference = $false
function Invoke-Git([string[]]$Arguments) {
    $output = @(& git @Arguments 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "Git command failed ($($Arguments[0])): $($output -join [Environment]::NewLine)" }
    ($output | ForEach-Object { "$_" }) -join "`n"
}
$sourceTag = Invoke-GitHub "git/ref/tags/v$sourceVersion"
if ($sourceTag.object.type -ne 'commit' -or $sourceTag.object.sha -ne $revision) { throw 'Source hotfix tag does not match this build.' }
$sourceCommit = Invoke-GitHub "git/commits/$revision"
if (@($sourceCommit.parents).Count -ne 2) { throw 'Expected a production hotfix merge commit.' }
$mainHead = (Invoke-GitHub "git/ref/heads/$productionBranch").object.sha
if ((Invoke-GitHub "compare/${revision}...$mainHead").status -notin @('identical', 'ahead')) { throw 'Source hotfix is not in production history.' }
$sourceNotes = Get-HotfixSection (Read-Notes $revision) $sourceBase $sourceVersion
$marker = "Hotfix-Commit: $revision"

# Resolve the bot once before creating any backport branches.
$committer = Get-BackportCommitter
# Restore the agent's Git environment even if a cherry-pick conflicts.
$gitEnvironment = @{
    GIT_COMMITTER_NAME = $committer.Name
    GIT_COMMITTER_EMAIL = $committer.Email
    GIT_CONFIG_COUNT = '1'
    GIT_CONFIG_KEY_0 = 'http.https://github.com/.extraheader'
    GIT_CONFIG_VALUE_0 = 'Authorization: Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("x-access-token:$env:GITHUB_TOKEN"))
    GIT_TERMINAL_PROMPT = '0'
}
$savedEnvironment = @{}
$originalLocation = Get-Location
$workRoot = Join-Path '%system.teamcity.build.tempDir%' ('backport-' + [guid]::NewGuid().ToString('N'))
try {
    foreach ($name in $gitEnvironment.Keys) {
        $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
        [Environment]::SetEnvironmentVariable($name, $gitEnvironment[$name], 'Process')
    }
    New-Item -ItemType Directory -Path $workRoot | Out-Null
    foreach ($base in $targets) {
        if ($base -eq $sourceBase) { Write-Host "Source production line already handled: $base"; continue }
        if ([version]$base -gt [version]$sourceBase) { throw "Backport target must be an older published line: $base" }
        $tags = @(foreach ($ref in @(Invoke-GitHub "git/matching-refs/tags/v$base.")) {
            $m = [regex]::Match($ref.ref, '^refs/tags/v' + [regex]::Escape($base) + '\.(?<patch>0|[1-9]\d*)$')
            if ($m.Success) {
                if ($ref.object.type -ne 'commit') { throw 'Backport production tags must be lightweight.' }
                [pscustomobject]@{ Patch = [long]::Parse($m.Groups['patch'].Value); Sha = $ref.object.sha }
            }
        })
        if ($tags.Count -eq 0) { throw "No published production tag for $base. Backports do not prepare unreleased lines." }
        $latest = $tags | Sort-Object Patch -Descending | Select-Object -First 1

        # Search deterministic helper branches first, so retries reuse an already tagged patch.
        $helpers = @(Invoke-GitHub ('git/matching-refs/heads/' + $helperPrefix + $sourceVersion + '-to-' + $base + '.'))
        $existingHelpers = @($helpers | Where-Object { $_.ref -match ('^refs/heads/' + [regex]::Escape($helperPrefix + $sourceVersion + '-to-' + $base) + '\.[1-9]\d*$') })
        if ($existingHelpers.Count -gt 1) { throw "Multiple helpers for the same source hotfix and line: $base" }
        if ($existingHelpers.Count -eq 1) {
            $helper = $existingHelpers[0].ref.Substring('refs/heads/'.Length)
            $targetVersion = $helper.Substring(($helperPrefix + $sourceVersion + '-to-').Length)
            $patch = [long]::Parse($targetVersion.Split('.')[-1])
            $previous = @($tags | Where-Object Patch -eq ($patch - 1))
            if ($previous.Count -ne 1) { throw 'Backport helper has no unique previous production tag.' }
            $previousSha = $previous[0].Sha
        }
        else {
            if ($latest.Patch -ge 65535) { throw 'Patch counter exceeds the .NET version component limit.' }
            $targetVersion = "$base.$($latest.Patch + 1)"
            $previousSha = $latest.Sha
            $helper = "$helperPrefix$sourceVersion-to-$targetVersion"
        }
        $targetBranch = "$releasePrefix$targetVersion"
        $otherReservations = @(Invoke-GitHub ('git/matching-refs/heads/' + $helperPrefix) | Where-Object {
            $_.ref.EndsWith('-to-' + $targetVersion, [StringComparison]::Ordinal) -and $_.ref -ne "refs/heads/$helper"
        })
        if ($otherReservations.Count -gt 0) { throw "Another source hotfix already reserved $targetVersion. Finish that backport first." }
        $baseTag = 'v' + $base + '.' + ([long]::Parse($targetVersion.Split('.')[-1]) - 1)
        $existingTag = Get-OptionalRef "tags/v$targetVersion"
        if ($null -ne $existingTag) {
            $targetRef = Get-OptionalRef "heads/$targetBranch"
            if ($null -eq $targetRef -or $existingTag.object.type -ne 'commit' -or $existingTag.object.sha -ne $targetRef.object.sha) { throw 'Existing backport tag and branch disagree.' }
            Write-Host "Backport already tagged: v$targetVersion"
            continue
        }
        if ($latest.Sha -ne $previousSha) { throw 'Another patch advanced this line before the selected backport. Review the existing helper.' }
        $targetRef = Get-OptionalRef "heads/$targetBranch"
        if ($null -eq $targetRef) {
            $null = Invoke-GitHub 'git/refs' 'Post' @{ ref = "refs/heads/$targetBranch"; sha = $previousSha }
        }
        elseif ($targetRef.object.sha -ne $previousSha) { throw "Backport target changed or its PR is awaiting finalization: $targetBranch" }
        $helperRef = Get-OptionalRef "heads/$helper"
        if ($null -eq $helperRef) { $null = Invoke-GitHub 'git/refs' 'Post' @{ ref = "refs/heads/$helper"; sha = $previousSha } }

        $directory = Join-Path $workRoot $base
        New-Item -ItemType Directory -Path $directory | Out-Null
        Set-Location $directory
        $null = Invoke-Git @('init', '--quiet')
        $null = Invoke-Git @('config', 'user.name', $committer.Name)
        $null = Invoke-Git @('config', 'user.email', $committer.Email)
        $null = Invoke-Git @('remote', 'add', 'origin', "https://github.com/$owner/$repository.git")
        $null = Invoke-Git @('fetch', '--no-tags', 'origin', "refs/tags/v${sourceVersion}:refs/tags/source", "refs/tags/${baseTag}:refs/tags/base", "refs/heads/${helper}:refs/remotes/origin/helper")
        if ((Invoke-Git @('rev-parse', 'refs/tags/base')) -ne $previousSha -or (Invoke-Git @('rev-parse', 'refs/tags/source')) -ne $revision) { throw 'A production tag changed during preparation.' }
        $null = Invoke-Git @('checkout', '-b', 'work', 'refs/remotes/origin/helper')
        $helperHead = Invoke-Git @('rev-parse', 'HEAD')
        if ($helperHead -eq $previousSha) {
            $cherryOutput = @(& git cherry-pick --no-commit -m 1 $revision 2>&1)
            $cherryExit = $LASTEXITCODE
            $unmergedBefore = @(Invoke-Git @('diff', '--name-only', '--diff-filter=U')) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
            if ($cherryExit -ne 0 -and @($unmergedBefore).Count -eq 0) { throw "Cherry-pick failed: $($cherryOutput -join [Environment]::NewLine)" }
            # Notes describe a different version: restore the old line and insert only this fix.
            $null = Invoke-Git @('restore', '--source=HEAD', '--staged', '--worktree', '--', $notesPath)
            $unmerged = Invoke-Git @('diff', '--name-only', '--diff-filter=U')
            if (-not [string]::IsNullOrWhiteSpace($unmerged)) {
                throw "Backport conflicts need manual resolution. Helper: $helper; target: $targetBranch; source: $revision; base: $baseTag. No PR or tag was created."
            }
            $targetNotesFile = Join-Path $directory $notesPath
            $targetNotes = [IO.File]::ReadAllText($targetNotesFile)
            if ([regex]::IsMatch($targetNotes, '(?m)^## ' + [regex]::Escape($placeholder) + '[ \t]*\r?$')) { throw 'Published target notes contain a development placeholder.' }
            $headings = [regex]::Matches($targetNotes, '(?m)^## ' + [regex]::Escape($base) + '[ \t]*(?=\r?$)')
            if ($headings.Count -ne 1) { throw 'Expected one target release-notes heading.' }
            if ([regex]::IsMatch($targetNotes, '(?m)^### Hotfix ' + [regex]::Escape($targetVersion) + '(?=[ \t]|\r?$)')) { throw 'Target hotfix notes already exist.' }
            $newline = if ($targetNotes.Contains("`r`n")) { "`r`n" } else { "`n" }
            $body = $sourceNotes.Replace("`r`n", "`n").Replace("`n", $newline)
            $addition = "$newline$newline### Hotfix $targetVersion$newline$newline$body"
            $updated = $targetNotes.Insert($headings[0].Index + $headings[0].Length, $addition)
            [IO.File]::WriteAllText($targetNotesFile, $updated, [Text.UTF8Encoding]::new($false))
            $null = Invoke-Git @('add', '--', $notesPath)
            # Preserve the main merge author's name, email, and date. The App bot commits the backport.
            $null = Invoke-Git @('commit', '-C', $revision)
            $null = Invoke-Git @('commit', '--amend', '-m', "hotfix: Backport $sourceVersion to $targetVersion`n`n$marker`nBackport-Base: $baseTag")
            $null = Invoke-Git @('push', 'origin', "HEAD:refs/heads/$helper")
        }
        else {
            $messages = Invoke-Git @('log', '--format=%B', "$previousSha..HEAD")
            if ($messages -notmatch ('(?m)^' + [regex]::Escape($marker) + '$') -or $messages -notmatch ('(?m)^Backport-Base: ' + [regex]::Escape($baseTag) + '$')) { throw "Helper needs Hotfix-Commit and Backport-Base trailers before retry: $helper" }
            $null = Get-HotfixSection ([IO.File]::ReadAllText((Join-Path $directory $notesPath))) $base $targetVersion
        }
        $encodedHead = [Uri]::EscapeDataString("${owner}:$helper")
        $encodedBase = [Uri]::EscapeDataString($targetBranch)
        $prs = @(Invoke-GitHub "pulls?state=all&head=$encodedHead&base=$encodedBase&per_page=100" | Where-Object { $null -ne $_ })
        if ($prs.Count -gt 1) { throw 'Multiple backport PRs found.' }
        if ($prs.Count -eq 1) {
            if ($prs[0].state -eq 'closed' -and $null -eq $prs[0].merged_at) { throw 'Existing backport PR was closed without merging. Review or reopen it.' }
            Write-Host "Existing backport PR: $($prs[0].html_url)"
        }
        else {
            # Only the four-component release branch can ever be a PR target.
            $pr = Invoke-GitHub 'pulls' 'Post' @{
                title = "hotfix: Backport $sourceVersion to $targetVersion"
                head = $helper
                base = $targetBranch
                body = "Backport of v$sourceVersion ($revision) onto $baseTag. Review code and notes, then merge into $targetBranch with Create a merge commit. No main/dev integration is required."
                draft = $true
            }
            Write-Host "Draft backport PR: $($pr.html_url)"
        }
    }
}
finally {
    Set-Location $originalLocation
    foreach ($name in $savedEnvironment.Keys) {
        if ($null -eq $savedEnvironment[$name]) { Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue }
        else { [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process') }
    }
    if (Test-Path -LiteralPath $workRoot) { Remove-Item -LiteralPath $workRoot -Recurse -Force }
}
