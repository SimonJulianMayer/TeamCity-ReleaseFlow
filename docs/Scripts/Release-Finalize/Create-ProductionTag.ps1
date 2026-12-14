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
$productionBranch = '%git.branch.production%'
$releaseBranchPrefix = '%git.branch.releasePrefix%'.TrimEnd('/') + '/'

function Test-FeatureEnabled {
    param([string]$Name, [string]$Value)

    if ($Value -ceq 'true') { return $true }
    if ($Value -ceq 'false') { return $false }
    throw "Project feature parameter '$Name' must be exactly 'true' or 'false'."
}

$repositoryApi = "https://api.github.com/repos/$owner/$repository"
$branch = '%teamcity.build.branch%'
$revision = '%build.vcs.number%'

# Mutation steps remain disabled for unrelated main commits and failed validation.
Write-Host "##teamcity[setParameter name='production.mergeback.required' value='false']"
Write-Host "##teamcity[setParameter name='production.version' value='']"

if (-not (Test-FeatureEnabled -Name 'feature.release.Finalization.enabled' -Value '%feature.release.Finalization.enabled%')) {
    Write-Host 'Feature disabled: feature.release.Finalization.enabled'
    exit 0
}

Assert-ConfigurationValue -Name 'github.repository' -Value $repository -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'github.owner' -Value $owner -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'git.branch.production' -Value $productionBranch -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*$'
Assert-ConfigurationValue -Name 'git.branch.releasePrefix' -Value $releaseBranchPrefix -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*/$'

$productionMergeBackEnabled = Test-FeatureEnabled -Name 'feature.release.ProductionMergeBack.enabled' -Value '%feature.release.ProductionMergeBack.enabled%'

function Enable-ProductionMergeBack {
    param([string]$Version)

    Write-Host "##teamcity[setParameter name='production.version' value='$Version']"
    if ($productionMergeBackEnabled) {
        Write-Host "##teamcity[setParameter name='production.mergeback.required' value='true']"
    }
    else { Write-Host 'Feature disabled: feature.release.ProductionMergeBack.enabled' }
}

if ($branch -ne $productionBranch) {
    throw "This configuration must run on ${productionBranch}. Selected: $branch"
}

if ($env:BUILD_IS_PERSONAL -eq 'true') {
    throw 'Production tags must not be created by personal builds.'
}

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

    # Emit each GitHub result separately so empty lists produce no pipeline output.
    foreach ($record in (Invoke-RestMethod @request)) { $record }
}

function Get-ProductionTag {
    param([string]$Name)

    try {
        Invoke-GitHub -Path "git/ref/tags/$Name"
    }
    catch {
        if (
            $null -ne $_.Exception.Response -and
            [int]$_.Exception.Response.StatusCode -eq 404
        ) {
            return $null
        }

        throw
    }
}

# A build must process its selected revision, even if main has advanced.
# Do not derive the release from the current tip of a moving branch.
$associatedPullRequests = @()
$page = 1

do {
    $items = @(
        Invoke-GitHub -Path (
            "commits/$revision/pulls?per_page=100&page=$page"
        ) | Where-Object { $null -ne $_ }
    )

    $associatedPullRequests += $items
    $page++
}
while ($items.Count -eq 100)

$releasePattern = ('^' + [regex]::Escape($releaseBranchPrefix) + '(?<version>[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*))$')
$matchesForRelease = @(
    foreach ($pr in $associatedPullRequests) {
        if (
            $null -eq $pr.merged_at -or
            $pr.merge_commit_sha -ne $revision -or
            $pr.base.ref -ne $productionBranch -or
            $null -eq $pr.head.repo -or
            $pr.head.repo.full_name -ne "$owner/$repository"
        ) {
            continue
        }

        $sourceMatch = [regex]::Match($pr.head.ref, $releasePattern)

        if ($sourceMatch.Success) {
            [pscustomobject]@{
                PullRequest = $pr
                ReleaseVersion = $sourceMatch.Groups['version'].Value
            }
        }
    }
)

if ($matchesForRelease.Count -eq 0) {
    Write-Host "Not a release PR merge into ${productionBranch}. No production tag required."
    exit 0
}

if ($matchesForRelease.Count -ne 1) {
    throw "Multiple release PRs match the selected ${productionBranch} revision."
}

$releaseVersion = $matchesForRelease[0].ReleaseVersion
$pullRequest = Invoke-GitHub -Path (
    "pulls/$($matchesForRelease[0].PullRequest.number)"
)
$expectedTitle = "release: Merge $releaseVersion into $productionBranch"

if (
    $null -eq $pullRequest.merged_at -or
    $pullRequest.merge_commit_sha -ne $revision -or
    $pullRequest.title -ne $expectedTitle -or
    $pullRequest.base.ref -ne $productionBranch -or
    $pullRequest.head.ref -ne "$releaseBranchPrefix$releaseVersion" -or
    $null -eq $pullRequest.head.repo -or
    $pullRequest.head.repo.full_name -ne "$owner/$repository" -or
    $pullRequest.draft
) {
    throw 'Merged PR does not match the expected production release.'
}

# Require a merge commit. Squash/rebase would not preserve release ancestry.
$commit = Invoke-GitHub -Path "git/commits/$revision"
$parents = @($commit.parents)

if (
    $parents.Count -ne 2 -or
    $parents[1].sha -ne $pullRequest.head.sha
) {
    throw 'Expected a release merge commit with the PR head as its second parent.'
}

$mainRef = Invoke-GitHub -Path "git/ref/heads/$productionBranch"
$ancestry = Invoke-GitHub -Path (
    "compare/${revision}...$($mainRef.object.sha)"
)

if ($ancestry.status -notin @('identical', 'ahead')) {
    throw "Selected release merge commit is not an ancestor of current ${productionBranch}."
}

$productionVersion = "$releaseVersion.0"
$tagName = "v$productionVersion"
$existing = Get-ProductionTag -Name $tagName

if ($null -ne $existing) {
    if ($existing.object.type -ne 'commit' -or $existing.object.sha -ne $revision) {
        throw "Production tag $tagName already identifies another object. It will not be moved."
    }

    Write-Host "Production tag already exists: $tagName -> $revision"
    Enable-ProductionMergeBack -Version $productionVersion
    exit 0
}

try {
    $null = Invoke-GitHub -Path 'git/refs' -Method Post -Body @{
        ref = "refs/tags/$tagName"
        sha = $revision
    }
}
catch {
    # A concurrent run might have created the same tag. Only accept the
    # exact expected lightweight tag; every other API error remains fatal.
    if (
        $null -eq $_.Exception.Response -or
        [int]$_.Exception.Response.StatusCode -ne 422
    ) {
        throw
    }

    $existing = Get-ProductionTag -Name $tagName

    if (
        $null -eq $existing -or
        $existing.object.type -ne 'commit' -or
        $existing.object.sha -ne $revision
    ) {
        throw "Could not create production tag $tagName. Review the GitHub response and existing tag."
    }
}

$verified = Get-ProductionTag -Name $tagName

if (
    $null -eq $verified -or
    $verified.object.type -ne 'commit' -or
    $verified.object.sha -ne $revision
) {
    throw 'Production tag could not be verified after creation.'
}

Write-Host "Created production tag: $tagName -> $revision"
Write-Host "Release PR: $($pullRequest.html_url)"
Write-Host 'The existing Publish VCS trigger can now discover this tag.'

Enable-ProductionMergeBack -Version $productionVersion
