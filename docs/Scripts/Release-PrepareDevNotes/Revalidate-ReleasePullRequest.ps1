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
$developmentBranch = '%git.branch.development%'
$releaseBranchPrefix = '%git.branch.releasePrefix%'.TrimEnd('/') + '/'
$mergeBackPrefix = '%git.branch.mergeBackPrefix%'.TrimEnd('/') + '/'

function Test-FeatureEnabled {
    param([string]$Name, [string]$Value)

    if ($Value -ceq 'true') { return $true }
    if ($Value -ceq 'false') { return $false }
    throw "Project feature parameter '$Name' must be exactly 'true' or 'false'."
}

if (-not (Test-FeatureEnabled -Name 'feature.release.Revalidation.enabled' -Value '%feature.release.Revalidation.enabled%')) {
    Write-Host 'Feature disabled: feature.release.Revalidation.enabled'
    exit 0
}

Assert-ConfigurationValue -Name 'github.repository' -Value $repository -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'github.owner' -Value $owner -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'git.branch.production' -Value $productionBranch -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*$'
Assert-ConfigurationValue -Name 'git.branch.development' -Value $developmentBranch -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*$'
Assert-ConfigurationValue -Name 'git.branch.releasePrefix' -Value $releaseBranchPrefix -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*/$'
Assert-ConfigurationValue -Name 'git.branch.mergeBackPrefix' -Value $mergeBackPrefix -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*/$'
if ($productionBranch -ceq $developmentBranch) { throw 'Production and development branches must be distinct.' }

$repositoryApi = "https://api.github.com/repos/$owner/$repository"
$branch = '%teamcity.build.branch%'
$triggerRevision = '%build.vcs.number%'
$teamCityUrl = '%teamcity.serverUrl%'
$validationBuildTypeId = '%release.validation.buildTypeId%'

if ($branch -notin @($developmentBranch, '<default>')) {
    throw "Merge-back revalidation must run on ${developmentBranch}. Selected: $branch"
}

if ($env:BUILD_IS_PERSONAL -eq 'true') {
    throw 'Personal builds must not trigger release validation.'
}

if ([string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) {
    throw 'GitHub build-scoped token is missing.'
}

$githubHeaders = @{
    Authorization = "Bearer $env:GITHUB_TOKEN"
    Accept = 'application/vnd.github+json'
    'User-Agent' = "$repository-TeamCity"
    'X-GitHub-Api-Version' = '%github.apiVersion%'
}

function Invoke-GitHub {
    param([string]$Path)

    # Emit one record per PR so empty pages have zero items.
    foreach ($record in (Invoke-RestMethod -Uri "$repositoryApi/$Path" -Headers $githubHeaders -Method Get)) { $record }
}

$releaseVersionPattern = '[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*)'
$mergeBackPattern = ('^' + [regex]::Escape($mergeBackPrefix) + '(?<candidate>(?<version>') + $releaseVersionPattern + ')-rc\.[1-9]\d*)$'
$legacyPattern = ('^' + [regex]::Escape($releaseBranchPrefix) + '(?<version>') + $releaseVersionPattern + ')$'
$associatedPullRequests = @()
$page = 1

do {
    $items = @(
        Invoke-GitHub -Path "commits/$triggerRevision/pulls?per_page=100&page=$page" |
            Where-Object { $null -ne $_ }
    )
    $associatedPullRequests += $items
    $page++
}
while ($items.Count -eq 100)

$mergeBacks = @(
    foreach ($pr in $associatedPullRequests) {
        if (
            $null -eq $pr.merged_at -or
            $pr.merge_commit_sha -ne $triggerRevision -or
            $pr.base.ref -ne $developmentBranch -or
            $null -eq $pr.head.repo -or
            $pr.head.repo.full_name -ne "$owner/$repository"
        ) {
            continue
        }

        $sourceMatch = [regex]::Match($pr.head.ref, $mergeBackPattern)

        if ($sourceMatch.Success) {
            $version = $sourceMatch.Groups['version'].Value
            $candidate = $sourceMatch.Groups['candidate'].Value
        }
        else {
            $sourceMatch = [regex]::Match($pr.head.ref, $legacyPattern)

            if (-not $sourceMatch.Success) {
                continue
            }

            $version = $sourceMatch.Groups['version'].Value
            $titleMatch = [regex]::Match(
                $pr.title,
                '^merge-back: Bring release (?<candidate>' + [regex]::Escape($version) + '-rc\.[1-9]\d*) changes into ' + [regex]::Escape($developmentBranch) + '$'
            )

            if (-not $titleMatch.Success) {
                continue
            }

            $candidate = $titleMatch.Groups['candidate'].Value
        }

        if ($pr.title -cne "merge-back: Bring release $candidate changes into $developmentBranch") {
            continue
        }

        [pscustomobject]@{
            ReleaseVersion = $version
            CandidateVersion = $candidate
        }
    }
)

if ($mergeBacks.Count -eq 0) {
    Write-Host 'Not a release merge-back commit. No validation needs to be triggered.'
    exit 0
}

if ($mergeBacks.Count -ne 1) {
    throw "Multiple release merge-backs match this ${developmentBranch} commit."
}

$releaseVersion = $mergeBacks[0].ReleaseVersion
$candidateVersion = $mergeBacks[0].CandidateVersion
$tag = Invoke-GitHub -Path "git/ref/tags/v$candidateVersion"

if ($tag.object.type -ne 'commit') {
    throw 'Merge-back candidate tag must identify a commit directly.'
}

$candidateInMerge = Invoke-GitHub -Path (
    "compare/$($tag.object.sha)...${triggerRevision}"
)

if ($candidateInMerge.status -notin @('identical', 'ahead')) {
    throw 'The merge-back commit does not contain its declared candidate.'
}

$devRef = Invoke-GitHub -Path "git/ref/heads/$developmentBranch"
$devRevision = $devRef.object.sha
$ancestry = Invoke-GitHub -Path "compare/${triggerRevision}...${devRevision}"

if ($ancestry.status -notin @('identical', 'ahead')) {
    throw "The triggering merge-back commit is not an ancestor of current ${developmentBranch}."
}

$encodedHead = [Uri]::EscapeDataString("${owner}:$releaseBranchPrefix$releaseVersion")
$releasePullRequests = @(
    Invoke-GitHub -Path "pulls?state=open&head=$encodedHead&base=$productionBranch&per_page=100" |
        Where-Object { $null -ne $_ }
)

if ($releasePullRequests.Count -eq 0) {
    Write-Host "No open ${productionBranch} PR for release $releaseVersion. No validation required."
    exit 0
}

if ($releasePullRequests.Count -ne 1) {
    throw 'Multiple open production release PRs found.'
}

$releasePr = Invoke-GitHub -Path "pulls/$($releasePullRequests[0].number)"

if (
    $releasePr.state -ne 'open' -or
    $releasePr.base.ref -ne $productionBranch -or
    $releasePr.head.ref -cne "$releaseBranchPrefix$releaseVersion" -or
    $null -eq $releasePr.head.repo -or
    $releasePr.head.repo.full_name -ne "$owner/$repository"
) {
    throw 'Production release PR identity changed during revalidation preparation.'
}

if ($releasePr.draft) {
    Write-Host 'Production release PR is still a draft. Its PR trigger will validate it when ready.'
    exit 0
}

# If an even newer release revision is already pending, its own merge-back
# event will queue the validation once that newer revision has reached dev.
$headInDev = Invoke-GitHub -Path "compare/$($releasePr.head.sha)...${devRevision}"

if ($headInDev.status -notin @('identical', 'ahead')) {
    Write-Host "The ${productionBranch} PR already has a newer head that is not in ${developmentBranch}. Waiting for its merge-back."
    exit 0
}

if (
    [string]::IsNullOrWhiteSpace($validationBuildTypeId) -or
    $validationBuildTypeId -notmatch '^[A-Za-z0-9_]+$'
) {
    throw 'release.validation.buildTypeId must contain the TeamCity ID of Release - Validate.'
}

if ([string]::IsNullOrWhiteSpace($env:RELEASE_TEAMCITY_TOKEN)) {
    throw 'TeamCity API token is missing from env.RELEASE_TEAMCITY_TOKEN.'
}

$serverUri = $null

if (
    -not [Uri]::TryCreate($teamCityUrl, [UriKind]::Absolute, [ref]$serverUri) -or
    $serverUri.Scheme -ne 'https'
) {
    throw 'The TeamCity server URL must use HTTPS for bearer-token authentication.'
}

$teamCityApi = $teamCityUrl.TrimEnd('/') + '/app/rest'
$teamCityHeaders = @{
    Authorization = "Bearer $env:RELEASE_TEAMCITY_TOKEN"
    Accept = 'application/json'
}

$validationBranch = "pull/$($releasePr.number)"
$requestBody = @{
    buildType = @{ id = $validationBuildTypeId }
    branchName = $validationBranch
    personal = $false
    comment = @{
        text = "Revalidate release $releaseVersion after merge-back $candidateVersion into $developmentBranch ($triggerRevision)."
    }
}

$json = ConvertTo-Json -InputObject $requestBody -Depth 10
$queuedBuild = Invoke-RestMethod `
    -Uri "$teamCityApi/buildQueue" `
    -Headers $teamCityHeaders `
    -Method Post `
    -ContentType 'application/json; charset=utf-8' `
    -Body ([System.Text.Encoding]::UTF8.GetBytes($json))

if ($queuedBuild.buildTypeId -ne $validationBuildTypeId) {
    throw 'TeamCity did not confirm the expected validation build configuration.'
}

Write-Host "Queued Release - Validate for $validationBranch after $candidateVersion merge-back."
Write-Host "TeamCity build ID: $($queuedBuild.id)"
