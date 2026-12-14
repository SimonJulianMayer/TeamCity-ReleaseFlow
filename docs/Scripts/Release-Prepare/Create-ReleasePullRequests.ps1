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

if (-not (Test-FeatureEnabled -Name 'feature.release.Preparation.enabled' -Value '%feature.release.Preparation.enabled%')) {
    Write-Host 'Feature disabled: feature.release.Preparation.enabled'
    exit 0
}

Assert-ConfigurationValue -Name 'github.repository' -Value $repository -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'github.owner' -Value $owner -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'git.branch.production' -Value $productionBranch -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*$'
Assert-ConfigurationValue -Name 'git.branch.development' -Value $developmentBranch -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*$'
Assert-ConfigurationValue -Name 'git.branch.releasePrefix' -Value $releaseBranchPrefix -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*/$'
Assert-ConfigurationValue -Name 'git.branch.mergeBackPrefix' -Value $mergeBackPrefix -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*/$'
if ($productionBranch -ceq $developmentBranch) { throw 'Production and development branches must be distinct.' }

$candidateMergeBackEnabled = Test-FeatureEnabled -Name 'feature.release.CandidateMergeBack.enabled' -Value '%feature.release.CandidateMergeBack.enabled%'

$repositoryApi = "https://api.github.com/repos/$owner/$repository"

$branch = '%teamcity.build.branch%'

if ($branch -notmatch ('^' + [regex]::Escape($releaseBranchPrefix) + '(?<version>[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*))$')) {
    throw "Invalid release branch: $branch"
}

$releaseVersion = $Matches['version']

$candidateVersion = "$releaseVersion-rc.1"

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

    # Emit one object per result so an empty PR list produces no pipeline output.
    foreach ($item in (Invoke-RestMethod @request)) { $item }
}

function Get-GitHubRef {
    param([string]$Path)

    try {
        Invoke-GitHub -Path $Path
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

function Get-MatchingPullRequests {
    param(
        [string]$State,
        [string]$EncodedHead
    )

    $page = 1

    do {
        $items = @(
            Invoke-GitHub -Path (
                "pulls?state=$State&head=$EncodedHead" +
                "&base=$developmentBranch&per_page=100&page=$page"
            ) | Where-Object { $null -ne $_ }
        )

        foreach ($item in $items) {
            $item
        }

        $page++
    }
    while ($items.Count -eq 100)
}

function Set-PullRequestReady {
    param([string]$NodeId)

    $body = @{
        query = @'
mutation($pullRequestId: ID!) {
  markPullRequestReadyForReview(
    input: { pullRequestId: $pullRequestId }
  ) {
    pullRequest {
      isDraft
      url
    }
  }
}
'@
        variables = @{
            pullRequestId = $NodeId
        }
    }

    $json = ConvertTo-Json -InputObject $body -Depth 10

    $result = Invoke-RestMethod `
        -Uri 'https://api.github.com/graphql' `
        -Headers $headers `
        -Method Post `
        -ContentType 'application/json; charset=utf-8' `
        -Body ([System.Text.Encoding]::UTF8.GetBytes($json))

    $errorsProperty = $result.PSObject.Properties['errors']

    if (
        $null -ne $errorsProperty -and
        @($errorsProperty.Value).Count -gt 0
    ) {
        $messages = @(
            $errorsProperty.Value | ForEach-Object { $_.message }
        ) -join '; '

        throw "Could not mark merge-back PR ready: $messages"
    }

    if ($result.data.markPullRequestReadyForReview.pullRequest.isDraft) {
        throw 'Merge-back PR is still a draft.'
    }
}

# Step 2 may have created a commit after TeamCity selected the build
# revision. Therefore the immutable RC1 tag supplies the candidate SHA.
$tag = Invoke-GitHub -Path "git/ref/tags/v$candidateVersion"

if ($tag.object.type -ne 'commit') {
    throw 'Initial candidate tag must identify a commit directly.'
}

$revision = $tag.object.sha
$releaseRef = Invoke-GitHub -Path "git/ref/heads/$branch"

if ($releaseRef.object.sha -ne $revision) {
    throw 'Release branch no longer matches the initial candidate. Review before creating PRs.'
}

# Keep the production PR separate: release branch -> main, initially draft.
$mainTitle = "release: Merge $releaseVersion into $productionBranch"
$mainDescription = "Prepares production release $releaseVersion."
$mainHead = [Uri]::EscapeDataString("${owner}:$branch")
$mainPullRequests = @(
    Invoke-GitHub -Path (
        "pulls?state=open&head=$mainHead&base=$productionBranch&per_page=100"
    ) | Where-Object { $null -ne $_ }
)

if ($mainPullRequests.Count -gt 1) {
    throw 'Multiple open production release PRs found.'
}

if ($mainPullRequests.Count -eq 1) {
    $mainPr = $mainPullRequests[0]

    if ($mainPr.title -ne $mainTitle -or $mainPr.head.sha -ne $revision) {
        throw 'Existing production release PR does not match the initial candidate.'
    }

    # Preserve its current draft state when rerunning preparation.
    Write-Host "Existing PR to ${productionBranch}: $($mainPr.html_url)"
}
else {
    $matchingClosed = @()
    $page = 1

    do {
        $closed = @(
            Invoke-GitHub -Path (
                "pulls?state=closed&head=$mainHead&base=$productionBranch&per_page=100&page=$page"
            ) | Where-Object { $null -ne $_ }
        )

        $matchingClosed += @($closed | Where-Object {
            $_.title -eq $mainTitle -and $_.head.sha -eq $revision
        })

        $page++
    }
    while ($closed.Count -eq 100)

    $alreadyMerged = @($matchingClosed | Where-Object {
        $null -ne $_.merged_at
    })

    if ($alreadyMerged.Count -gt 0) {
        Write-Host 'Production release PR has already been merged.'
    }
    elseif ($matchingClosed.Count -gt 0) {
        throw 'Production release PR was closed without merging. Review it manually.'
    }
    else {
        $mainPr = Invoke-GitHub -Path 'pulls' -Method Post -Body @{
            title = $mainTitle
            head = $branch
            base = $productionBranch
            body = $mainDescription
            draft = $true
        }

        if ($mainPr.head.sha -ne $revision) {
            throw 'Release branch changed while the production PR was created.'
        }

        Write-Host "Created draft PR to ${productionBranch}: $($mainPr.html_url)"
    }
}

if (-not $candidateMergeBackEnabled) {
    Write-Host 'Feature disabled: feature.release.CandidateMergeBack.enabled'
    exit 0
}

# Nothing to do if dev already contains this candidate.
$devRef = Invoke-GitHub -Path "git/ref/heads/$developmentBranch"
$devRevision = $devRef.object.sha

$integration = Invoke-GitHub -Path (
    "compare/${revision}...${devRevision}"
)

if ($integration.status -in @('identical', 'ahead')) {
    Write-Host "Candidate already integrated into ${developmentBranch}: $candidateVersion"
    exit 0
}

$mergeBackBranch = "$mergeBackPrefix$candidateVersion"
$title = "merge-back: Bring release $candidateVersion changes into $developmentBranch"
$description = "Synchronizes release $candidateVersion changes into $developmentBranch."

$encodedHead = [Uri]::EscapeDataString(
    "${owner}:$mergeBackBranch"
)

# Check existing PRs before creating or changing the branch.
$openPullRequests = @(
    Get-MatchingPullRequests `
        -State 'open' `
        -EncodedHead $encodedHead
)

if ($openPullRequests.Count -gt 1) {
    throw 'Multiple open candidate merge-back PRs found.'
}

if ($openPullRequests.Count -eq 0) {
    $closedPullRequests = @(
        Get-MatchingPullRequests `
            -State 'closed' `
            -EncodedHead $encodedHead
    )

    if ($closedPullRequests.Count -gt 0) {
        throw (
            'A merge-back PR for this candidate was already closed. ' +
            'Review or reopen it manually.'
        )
    }
}

# Create the branch from the candidate, or preserve an existing branch.
$mergeBackRef = Get-GitHubRef -Path (
    "git/ref/heads/$mergeBackBranch"
)

if ($null -eq $mergeBackRef) {
    if ($openPullRequests.Count -gt 0) {
        throw 'Existing merge-back PR has no source branch. Review it manually.'
    }

    $null = Invoke-GitHub -Path 'git/refs' -Method Post -Body @{
        ref = "refs/heads/$mergeBackBranch"
        sha = $revision
    }

    Write-Host "Created branch: $mergeBackBranch"

    $mergeBackRef = Invoke-GitHub -Path (
        "git/ref/heads/$mergeBackBranch"
    )
}

# A rerun must preserve previous merges and manual conflict resolutions.
$mergeBackRevision = $mergeBackRef.object.sha

$candidateInBranch = Invoke-GitHub -Path (
    "compare/${revision}...${mergeBackRevision}"
)

if ($candidateInBranch.status -notin @('identical', 'ahead')) {
    throw 'Merge-back branch no longer contains the selected candidate.'
}

if ($openPullRequests.Count -eq 1) {
    $pullRequest = $openPullRequests[0]

    if ($pullRequest.title -ne $title) {
        throw 'Existing merge-back PR has an unexpected title. Review it manually.'
    }

    Write-Host "Using merge-back PR: $($pullRequest.html_url)"
}
else {
    # Draft prevents tests from starting before dev is integrated.
    $pullRequest = Invoke-GitHub -Path 'pulls' -Method Post -Body @{
        title = $title
        head = $mergeBackBranch
        base = $developmentBranch
        body = $description
        draft = $true
    }

    Write-Host "Created draft merge-back PR: $($pullRequest.html_url)"
}

# Read dev again so the merge uses its current revision.
$devRef = Invoke-GitHub -Path "git/ref/heads/$developmentBranch"
$devRevision = $devRef.object.sha

try {
    $null = Invoke-GitHub -Path 'merges' -Method Post -Body @{
        base = $mergeBackBranch
        head = $devRevision
        commit_message = "merge: Bring $developmentBranch into $mergeBackBranch"
    }
}
catch {
    if (
        $null -ne $_.Exception.Response -and
        [int]$_.Exception.Response.StatusCode -eq 409
    ) {
        Write-Host "Merge conflict in branch: $mergeBackBranch"
        Write-Host "Resolve the conflict and push to this branch."
        Write-Host "Then rerun this build or mark the PR ready manually."
        Write-Host "PR: $($pullRequest.html_url)"
        Write-Host "##teamcity[message text='Merge-back requires manual conflict resolution. See the PR linked in the build log.' status='WARNING']"
        exit 0
    }

    throw
}

# Verify both histories are present after the merge.
$mergeBackRef = Invoke-GitHub -Path (
    "git/ref/heads/$mergeBackBranch"
)

$mergeBackRevision = $mergeBackRef.object.sha

foreach ($requiredRevision in @($revision, $devRevision)) {
    $comparison = Invoke-GitHub -Path (
        "compare/${requiredRevision}...${mergeBackRevision}"
    )

    if ($comparison.status -notin @('identical', 'ahead')) {
        throw "Merge-back branch does not contain both candidate and ${developmentBranch}."
    }
}

$pullRequest = Invoke-GitHub -Path (
    "pulls/$($pullRequest.number)"
)

if ($pullRequest.state -ne 'open') {
    throw 'Merge-back PR was closed during preparation. Review it manually.'
}

if ($pullRequest.head.sha -ne $mergeBackRevision) {
    throw 'Merge-back branch changed during verification. Rerun the build.'
}

if ($pullRequest.draft) {
    Set-PullRequestReady -NodeId $pullRequest.node_id
    Write-Host 'Merge-back PR marked ready for review.'
}

Write-Host "Prepared merge-back branch: $mergeBackBranch"
Write-Host "Merge-back PR: $($pullRequest.html_url)"
