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

function Test-FeatureEnabled {
    param([string]$Name, [string]$Value)

    if ($Value -ceq 'true') { return $true }
    if ($Value -ceq 'false') { return $false }
    throw "Project feature parameter '$Name' must be exactly 'true' or 'false'."
}

$branch = '%teamcity.build.branch%'
$revision = '%build.vcs.number%'
$repositoryApi = "https://api.github.com/repos/$owner/$repository"

Write-Host "##teamcity[setParameter name='candidate.mergeback.required' value='false']"

if (-not (Test-FeatureEnabled -Name 'feature.release.CandidatePreparation.enabled' -Value '%feature.release.CandidatePreparation.enabled%')) {
    Write-Host 'Feature disabled: feature.release.CandidatePreparation.enabled'
    exit 0
}

Assert-ConfigurationValue -Name 'github.repository' -Value $repository -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'github.owner' -Value $owner -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'git.branch.releasePrefix' -Value $releaseBranchPrefix -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*/$'

# Production backports have their own finalizer and must never create release PRs or RCs.
if ($branch -match ('^' + [regex]::Escape($releaseBranchPrefix) + '[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*)\.[1-9]\d*$')) {
    Write-Host 'Four-component hotfix backport branch: skip normal release preparation.'
    exit 0
}

if ($branch -notmatch ('^' + [regex]::Escape($releaseBranchPrefix) + '(?<version>[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*))$')) {
    throw "Invalid release branch: $branch"
}

$releaseVersion = $Matches['version']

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

# Only explicit PR merge commits can designate subsequent candidates.
$commit = Invoke-GitHub -Path "git/commits/$revision"

if (@($commit.parents).Count -lt 2) {
    Write-Host 'Not a merge commit. No candidate required.'
    exit 0
}

$associatedPullRequests = Invoke-GitHub -Path (
    "commits/$revision/pulls?per_page=100"
)

$matchingPullRequests = @(
    $associatedPullRequests | Where-Object {
        $null -ne $_ -and
        $null -ne $_.merged_at -and
        $_.merge_commit_sha -eq $revision -and
        $_.base.ref -eq $branch
    }
)

if ($matchingPullRequests.Count -eq 0) {
    Write-Host 'No merged PR targeting this release branch. No candidate required.'
    exit 0
}

if ($matchingPullRequests.Count -ne 1) {
    throw 'Multiple matching merged PRs found.'
}

Write-Host "Release PR: #$($matchingPullRequests[0].number)"

# Ensure this revision belongs to the current release history.
$branchRef = Invoke-GitHub -Path "git/ref/heads/$branch"
$branchHead = $branchRef.object.sha

$membership = Invoke-GitHub -Path (
    "compare/${revision}...${branchHead}"
)

if ($membership.status -notin @('identical', 'ahead')) {
    throw 'Selected revision is not part of the current release branch history.'
}

# Do not continue stabilization after production publication.
$productionRefs = Invoke-GitHub -Path (
    "git/matching-refs/tags/v$releaseVersion."
)

$productionPattern = (
    '^refs/tags/v' +
    [regex]::Escape($releaseVersion) +
    '\.(?:0|[1-9]\d*)$'
)

foreach ($reference in $productionRefs) {
    if ($reference.ref -match $productionPattern) {
        throw "Release already has a production tag: $($reference.ref)"
    }
}

# Read and numerically sort the candidates of this release.
$references = Invoke-GitHub -Path (
    "git/matching-refs/tags/v$releaseVersion-rc."
)

$candidatePattern = (
    '^refs/tags/v' +
    [regex]::Escape($releaseVersion) +
    '-rc\.(?<number>[1-9]\d*)$'
)

$candidates = @(
    foreach ($reference in $references) {
        if ($reference.ref -match $candidatePattern) {
            $number = [long]::Parse($Matches['number'])

            if ($reference.object.type -ne 'commit') {
                throw "Expected a lightweight candidate tag: $($reference.ref)"
            }

            [PSCustomObject]@{
                Number = $number
                Sha = $reference.object.sha
                Tag = $reference.ref -replace '^refs/tags/', ''
            }
        }
    }
)

if (@($candidates | Where-Object { $_.Number -eq 1 }).Count -ne 1) {
    throw 'Initial rc.1 tag is missing. Complete release preparation first.'
}

$existingCandidates = @(
    $candidates | Where-Object { $_.Sha -eq $revision }
)

if ($existingCandidates.Count -gt 1) {
    throw 'Multiple RC tags identify this commit. Review the release tags.'
}

if ($existingCandidates.Count -eq 1) {
    $tagName = $existingCandidates[0].Tag
    Write-Host "Candidate already exists: $tagName"
}
else {
    $latestCandidate = $candidates |
        Sort-Object Number -Descending |
        Select-Object -First 1

    # Prevent an older queued merge from receiving a newer RC number.
    $progress = Invoke-GitHub -Path (
        "compare/$($latestCandidate.Sha)...$revision"
    )

    if ($progress.status -ne 'ahead') {
        throw 'Selected merge does not advance the latest candidate. Review the queued revision.'
    }

    if ($latestCandidate.Number -eq [long]::MaxValue) {
        throw 'Candidate counter limit reached.'
    }

    $nextNumber = $latestCandidate.Number + 1
    $tagName = "v$releaseVersion-rc.$nextNumber"

    $null = Invoke-GitHub -Path 'git/refs' -Method Post -Body @{
        ref = "refs/tags/$tagName"
        sha = $revision
    }

    Write-Host "Created candidate tag: $tagName"
}

$candidateVersion = $tagName.Substring(1)

Write-Host "Candidate commit: $revision"
Write-Host "##teamcity[setParameter name='candidate.version' value='$candidateVersion']"
Write-Host "##teamcity[setParameter name='candidate.mergeback.required' value='true']"
