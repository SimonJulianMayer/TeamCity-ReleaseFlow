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

$branch = '%teamcity.build.branch%'
$sourceRevision = '%build.vcs.number%'
$repositoryApi = "https://api.github.com/repos/$owner/$repository"
$notesPath = Join-Path (Get-Location).Path '%release.notes.path%'

Write-Host "##teamcity[setParameter name='release.prepare.required' value='false']"
Write-Host "##teamcity[setParameter name='release.pr.required' value='false']"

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

# Production backports have their own finalizer and must never create release PRs or RCs.
if ($branch -match ('^' + [regex]::Escape($releaseBranchPrefix) + '[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*)\.[1-9]\d*$')) {
    Write-Host 'Four-component hotfix backport branch: skip normal release preparation.'
    exit 0
}

if ($branch -notmatch ('^' + [regex]::Escape($releaseBranchPrefix) + '(?<version>[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*))$')) {
    throw "Invalid release branch: $branch"
}

$releaseVersion = $Matches['version']
$tagName = "v$releaseVersion-rc.1"

if ([string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) {
    throw 'GitHub build-scoped token is missing.'
}

$headers = @{
    Authorization = "Bearer $env:GITHUB_TOKEN"
    Accept = 'application/vnd.github+json'
    'User-Agent' = "$repository-TeamCity"
    'X-GitHub-Api-Version' = '%github.apiVersion%'
}

function Get-GitHub {
    param([string]$Path)

    Invoke-RestMethod `
        -Uri "$repositoryApi/$Path" `
        -Headers $headers `
        -Method Get
}

# Avoid preparing a revision that is no longer the branch tip.
$branchRef = Get-GitHub -Path "git/ref/heads/$branch"

if ($branchRef.object.sha -ne $sourceRevision) {
    throw 'Release branch changed after this build was queued. Start a new build.'
}

$tag = $null

try {
    $tag = Get-GitHub -Path "git/ref/tags/$tagName"
}
catch {
    if (-not (
        $_.Exception -is [Microsoft.PowerShell.Commands.HttpResponseException] -and
        $_.Exception.Response.StatusCode -eq [System.Net.HttpStatusCode]::NotFound
    )) {
        throw
    }
}

if ($null -ne $tag) {
    if ($tag.object.type -ne 'commit') {
        throw "Expected a lightweight candidate tag: $tagName"
    }

    $tagRevision = $tag.object.sha

    $comparison = Get-GitHub -Path (
        "compare/${tagRevision}...${sourceRevision}"
    )

    if ($comparison.status -notin @('identical', 'ahead')) {
        throw "Candidate tag does not belong to this release branch: $tagName"
    }

    Write-Host "Release already prepared: $tagName"
    Write-Host 'Preparation commit and tag creation will be skipped.'

    if ($tagRevision -eq $sourceRevision) {
        # Allow recovery if the previous run created the tag
        # but failed before creating both PRs.
        Write-Host "##teamcity[setParameter name='release.pr.required' value='true']"
        Write-Host 'Initial candidate is still HEAD; ensure both PRs exist.'
    }
    else {
        Write-Host 'Release has advanced beyond rc.1; initial PR setup will be skipped.'
    }

    exit 0
}

if (-not (Test-Path -LiteralPath $notesPath -PathType Leaf)) {
    throw "Release notes not found: $notesPath"
}

$notes = [System.IO.File]::ReadAllText($notesPath)

$placeholderCount = [regex]::Matches(
    $notes,
    ('(?m)^## ' + [regex]::Escape($unreleasedHeading) + '[ \t]*\r?$')
).Count

$releaseHeadingExists = [regex]::IsMatch(
    $notes,
    '(?m)^## ' +
    [regex]::Escape($releaseVersion) +
    '[ \t]*\r?$'
)

if ($placeholderCount -ne 1 -and -not (
    $placeholderCount -eq 0 -and $releaseHeadingExists
)) {
    throw 'Expected exactly one unreleased heading, or an already prepared release.'
}

if ($placeholderCount -eq 1 -and $releaseHeadingExists) {
    throw "Release heading already exists alongside the placeholder: $releaseVersion"
}

Write-Host "Release branch: $branch"
Write-Host "Initial candidate: $tagName"

Write-Host "##teamcity[setParameter name='release.prepare.required' value='true']"
Write-Host "##teamcity[setParameter name='release.pr.required' value='true']"
