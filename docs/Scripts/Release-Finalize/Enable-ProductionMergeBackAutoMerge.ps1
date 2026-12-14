$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$mergeBackPrefix = '%git.branch.mergeBackPrefix%'.TrimEnd('/') + '/'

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

function Test-FeatureEnabled {
    param([string]$Name, [string]$Value)

    if ($Value -ceq 'true') { return $true }
    if ($Value -ceq 'false') { return $false }
    throw "Project feature parameter '$Name' must be exactly 'true' or 'false'."
}

if (-not (Test-FeatureEnabled -Name 'feature.release.Finalization.enabled' -Value '%feature.release.Finalization.enabled%')) {
    Write-Host 'Feature disabled: feature.release.Finalization.enabled'
    exit 0
}
if (-not (Test-FeatureEnabled -Name 'feature.release.ProductionMergeBack.enabled' -Value '%feature.release.ProductionMergeBack.enabled%')) {
    Write-Host 'Feature disabled: feature.release.ProductionMergeBack.enabled'
    exit 0
}
if (-not (Test-FeatureEnabled -Name 'feature.mergeback.AutoMerge.enabled' -Value '%feature.mergeback.AutoMerge.enabled%')) {
    Write-Host 'Feature disabled: feature.mergeback.AutoMerge.enabled'
    exit 0
}

Assert-ConfigurationValue -Name 'git.branch.mergeBackPrefix' -Value $mergeBackPrefix -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*/$'
Assert-ConfigurationValue -Name 'github.repository' -Value $repository -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'github.owner' -Value $owner -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'git.branch.production' -Value $productionBranch -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*$'
Assert-ConfigurationValue -Name 'git.branch.development' -Value $developmentBranch -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*$'
if ($productionBranch -ceq $developmentBranch) { throw 'Production and development branches must be distinct.' }

$repositoryApi = "https://api.github.com/repos/$owner/$repository"

$branch = '%teamcity.build.branch%'
$revision = '%build.vcs.number%'
$productionVersion = '%production.version%'

if ($branch -ne $productionBranch -or $env:BUILD_IS_PERSONAL -eq 'true') {
    throw "Select a non-personal ${productionBranch} build."
}
if ('%production.mergeback.required%' -ne 'true' -or $productionVersion -notmatch '^[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*)\.0$') {
    throw 'Run Create production tag successfully first.'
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

$tag = Invoke-GitHub -Path "git/ref/tags/v$productionVersion"

if ($tag.object.type -ne 'commit' -or $tag.object.sha -ne $revision) {
    throw 'Production tag does not identify the selected build revision.'
}

$devRef = Invoke-GitHub -Path "git/ref/heads/$developmentBranch"
$integration = Invoke-GitHub -Path (
    "compare/${revision}...$($devRef.object.sha)"
)

if ($integration.status -in @('identical', 'ahead')) {
    Write-Host "Production already integrated into ${developmentBranch}: $productionVersion"
    exit 0
}

$mergeBackBranch = "${mergeBackPrefix}$productionVersion"
$expectedTitle = "merge-back: Bring release $productionVersion changes into $developmentBranch"
$encodedHead = [Uri]::EscapeDataString("${owner}:$mergeBackBranch")

$pullRequests = @(
    Invoke-GitHub -Path (
        "pulls?state=open&head=$encodedHead&base=$developmentBranch&per_page=100"
    ) | Where-Object { $null -ne $_ }
)

if ($pullRequests.Count -ne 1) {
    throw 'Expected exactly one open production merge-back PR.'
}

$pullRequest = Invoke-GitHub -Path "pulls/$($pullRequests[0].number)"

if (
    $pullRequest.title -ne $expectedTitle -or
    $pullRequest.base.ref -ne $developmentBranch -or
    $pullRequest.head.ref -ne $mergeBackBranch -or
    $null -eq $pullRequest.head.repo -or
    $pullRequest.head.repo.full_name -ne "$owner/$repository"
) {
    throw 'Merge-back PR does not match the expected production and repository.'
}

if ($pullRequest.draft) {
    Write-Host "Merge-back PR is still a draft: $($pullRequest.html_url)"
    Write-Host 'Resolve any conflicts and rerun this build to enable auto-merge.'
    exit 0
}

$headRevision = $pullRequest.head.sha
$comparison = Invoke-GitHub -Path (
    "compare/${revision}...${headRevision}"
)

if ($comparison.status -notin @('identical', 'ahead')) {
    throw 'Merge-back PR no longer contains the selected production.'
}

if ($null -ne $pullRequest.auto_merge) {
    if ($pullRequest.auto_merge.merge_method -ne 'merge') {
        throw 'Existing auto-merge uses an unexpected merge method.'
    }

    Write-Host "Auto-merge already enabled: $($pullRequest.html_url)"
    exit 0
}

$commitTitle = "$expectedTitle (#$($pullRequest.number))"
$body = @{
    query = @'
mutation($input: EnablePullRequestAutoMergeInput!) {
  enablePullRequestAutoMerge(input: $input) {
    pullRequest {
      number
      autoMergeRequest {
        mergeMethod
      }
    }
  }
}
'@
    variables = @{
        input = @{
            pullRequestId = $pullRequest.node_id
            expectedHeadOid = $headRevision
            mergeMethod = 'MERGE'
            commitHeadline = $commitTitle
            commitBody = ''
        }
    }
}

$json = ConvertTo-Json -InputObject $body -Depth 10
$result = Invoke-RestMethod `
    -Uri 'https://api.github.com/graphql' `
    -Headers $headers `
    -Method Post `
    -ContentType 'application/json; charset=utf-8' `
    -Body ([System.Text.Encoding]::UTF8.GetBytes($json))

$errors = @()
$errorsProperty = $result.PSObject.Properties['errors']

if ($null -ne $errorsProperty) {
    $errors = @($errorsProperty.Value | Where-Object { $null -ne $_ })
}

if ($errors.Count -gt 0) {
    # GitHub rejects enabling auto-merge when the PR can already merge now.
    # Only that specific response permits a direct merge attempt. GitHub
    # still enforces the required checks and branch rules for this App.
    if (
        $errors.Count -eq 1 -and
        $errors[0].message -match '(?i)clean status'
    ) {
        $merge = Invoke-GitHub `
            -Path "pulls/$($pullRequest.number)/merge" `
            -Method Put `
            -Body @{
                sha = $headRevision
                merge_method = 'merge'
                commit_title = $commitTitle
                commit_message = ''
            }

        if (-not $merge.merged) {
            throw "Merge-back PR was not merged: $($merge.message)"
        }

        Write-Host "Merged production into ${developmentBranch}: $($pullRequest.html_url)"
        exit 0
    }

    $messages = @($errors | ForEach-Object { $_.message }) -join '; '
    throw "Could not enable merge-back auto-merge: $messages"
}

$autoMergeRequest = $result.data.enablePullRequestAutoMerge.pullRequest.autoMergeRequest

if ($null -eq $autoMergeRequest -or $autoMergeRequest.mergeMethod -ne 'MERGE') {
    throw 'GitHub did not confirm merge-back auto-merge.'
}

Write-Host "Auto-merge enabled: $($pullRequest.html_url)"
