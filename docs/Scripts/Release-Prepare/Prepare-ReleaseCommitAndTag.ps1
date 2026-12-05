$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Assert-ConfigurationValue {
    param([string]$Name, [string]$Value, [string]$Pattern = '.+')

    if ([string]::IsNullOrWhiteSpace($Value) -or $Value.Contains([char]37) -or $Value -notmatch $Pattern -or $Value -match '[\r\n]') {
        throw "Invalid project parameter: $Name"
    }
}

$repository = '%github.repository%'
$owner = '%github.owner%'
$releaseBranchPrefix = '%git.branch.releasePrefix%'.TrimEnd('/') + '/'
$unreleasedHeading = '%release.notes.placeholder%'

function Test-FeatureEnabled {
    param([string]$Name, [string]$Value)

    if ($Value -ceq 'true') { return $true }
    if ($Value -ceq 'false') { return $false }
    throw "Project feature parameter '$Name' must be exactly 'true' or 'false'."
}

if (-not (Test-FeatureEnabled -Name 'feature.release.Preparation.enabled' -Value '%feature.release.Preparation.enabled%')) {
    Write-Host 'Feature disabled: feature.release.Preparation.enabled'
    exit 0
}

Assert-ConfigurationValue -Name 'github.repository' -Value $repository -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'release.notes.path' -Value '%release.notes.path%' -Pattern '^[A-Za-z0-9._/-]+$'
if ('%release.notes.path%' -match '(^|/)\.{1,2}(/|$)' -or '%release.notes.path%' -match '^/') { throw 'release.notes.path must be repository-relative.' }
Assert-ConfigurationValue -Name 'github.owner' -Value $owner -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'git.branch.releasePrefix' -Value $releaseBranchPrefix -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*/$'
Assert-ConfigurationValue -Name 'release.notes.placeholder' -Value $unreleasedHeading -Pattern '.+'

$branch = '%teamcity.build.branch%'
$sourceRevision = '%build.vcs.number%'
$repositoryApi = "https://api.github.com/repos/$owner/$repository"
$notesPath = '%release.notes.path%'

if ($branch -notmatch ('^' + [regex]::Escape($releaseBranchPrefix) + '(?<version>[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*))$')) {
    throw "Invalid release branch: $branch"
}

$releaseVersion = $Matches['version']
$tagName = "v$releaseVersion-rc.1"
$commitMessage = "chore: Prepare release $releaseVersion"

if ([string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) {
    throw 'GitHub build-scoped token is missing.'
}

$headers = @{
    Authorization = "Bearer $env:GITHUB_TOKEN"
    Accept = 'application/vnd.github+json'
    'User-Agent' = "$repository-TeamCity"
    'X-GitHub-Api-Version' = '%github.apiVersion%'
}

function Invoke-GitHub {
    param(
        [string]$Path,
        [string]$Method = 'Get',
        [hashtable]$Body
    )

    $request = @{
        Uri = "$repositoryApi/$Path"
        Headers = $headers
        Method = $Method
    }

    if ($null -ne $Body) {
        $json = ConvertTo-Json -InputObject $Body -Depth 10
        $request.Body = [System.Text.Encoding]::UTF8.GetBytes($json)
        $request.ContentType = 'application/json; charset=utf-8'
    }

    Invoke-RestMethod @request
}

function Get-OptionalReference {
    param([string]$Reference)

    try {
        Invoke-GitHub -Path "git/ref/$Reference"
    }
    catch {
        if (
            $_.Exception -is [Microsoft.PowerShell.Commands.HttpResponseException] -and
            $_.Exception.Response.StatusCode -eq [System.Net.HttpStatusCode]::NotFound
        ) {
            return $null
        }

        throw
    }
}

# Work only on the revision selected for this build.
$branchRef = Invoke-GitHub -Path "git/ref/heads/$branch"

if ($branchRef.object.sha -ne $sourceRevision) {
    throw 'Release branch changed after this build was queued. Start a new build.'
}

$existingTag = Get-OptionalReference -Reference "tags/$tagName"

$notesFile = Invoke-GitHub -Path (
    "contents/${notesPath}?ref=$sourceRevision"
)

if ($notesFile.encoding -ne 'base64') {
    throw 'Unexpected release notes encoding returned by GitHub.'
}

$notesBytes = [Convert]::FromBase64String($notesFile.content)
$notes = [System.Text.Encoding]::UTF8.GetString($notesBytes)

$placeholderPattern = ('(?m)^## ' + [regex]::Escape($unreleasedHeading) + '[ \t]*(?=\r?$)')
$releasePattern = (
    '(?m)^## ' +
    [regex]::Escape($releaseVersion) +
    '[ \t]*(?=\r?$)'
)

$placeholderCount = [regex]::Matches(
    $notes,
    $placeholderPattern
).Count

$releaseHeadingExists = [regex]::IsMatch($notes, $releasePattern)

if ($placeholderCount -eq 1 -and -not $releaseHeadingExists) {
    if ($null -ne $existingTag) {
        throw "Tag already exists. It will not be moved: $tagName"
    }

    $updatedNotes = [regex]::Replace(
        $notes,
        $placeholderPattern,
        "## $releaseVersion"
    )

    $sourceCommit = Invoke-GitHub -Path "git/commits/$sourceRevision"

    $blob = Invoke-GitHub -Path 'git/blobs' -Method Post -Body @{
        content = [Convert]::ToBase64String(
            [System.Text.Encoding]::UTF8.GetBytes($updatedNotes)
        )
        encoding = 'base64'
    }

    $tree = Invoke-GitHub -Path 'git/trees' -Method Post -Body @{
        base_tree = $sourceCommit.tree.sha
        tree = @(
            @{
                path = $notesPath
                mode = '100644'
                type = 'blob'
                sha = $blob.sha
            }
        )
    }

$preparedCommit = Invoke-GitHub -Path 'git/commits' -Method Post -Body @{
    message = $commitMessage
    tree = $tree.sha
    parents = @($sourceRevision)
}

    # A concurrent branch update causes this fast-forward-only update to fail.
    $null = Invoke-GitHub `
        -Path "git/refs/heads/$branch" `
        -Method Patch `
        -Body @{
            sha = $preparedCommit.sha
            force = $false
        }

    $preparedRevision = $preparedCommit.sha
    Write-Host "Created preparation commit: $preparedRevision"
}
elseif ($placeholderCount -eq 0 -and $releaseHeadingExists) {
    # Resume safely after a previous preparation attempt.
    $currentCommit = Invoke-GitHub -Path "git/commits/$sourceRevision"

    if (
        $null -eq $existingTag -and
        $currentCommit.message.Trim() -ne $commitMessage
    ) {
        throw 'Release notes are finalized, but HEAD is not the expected preparation commit.'
    }

    $preparedRevision = $sourceRevision
    Write-Host "Release notes already prepared: $releaseVersion"
}
else {
    throw 'Unexpected release notes state. No changes were published.'
}

if ($null -ne $existingTag) {
    if (
        $existingTag.object.type -ne 'commit' -or
        $existingTag.object.sha -ne $preparedRevision
    ) {
        throw "Existing tag does not match the preparation commit: $tagName"
    }

    Write-Host "Matching tag already exists: $tagName"
}
else {
    $null = Invoke-GitHub -Path 'git/refs' -Method Post -Body @{
        ref = "refs/tags/$tagName"
        sha = $preparedRevision
    }

    Write-Host "Created tag: $tagName"
}

Write-Host "Release preparation completed: $preparedRevision"
