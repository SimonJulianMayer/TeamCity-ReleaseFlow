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

function Test-FeatureEnabled {
    param([string]$Name, [string]$Value)

    if ($Value -ceq 'true') { return $true }
    if ($Value -ceq 'false') { return $false }
    throw "Project feature parameter '$Name' must be exactly 'true' or 'false'."
}

if (-not (Test-FeatureEnabled -Name 'feature.hotfix.Finalization.enabled' -Value '%feature.hotfix.Finalization.enabled%')) {
    Write-Host 'Feature disabled: feature.hotfix.Finalization.enabled'
    exit 0
}

Assert-ConfigurationValue -Name 'github.repository' -Value $repository -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'github.owner' -Value $owner -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'git.branch.production' -Value $productionBranch -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*$'

$branch = '%teamcity.build.branch%'
$revision = '%build.vcs.number%'
$version = '%hotfix.version%'
if ('%hotfix.required%' -ne 'true') { throw 'Run Inspect hotfix successfully first.' }
if ($branch -ne $productionBranch -or $env:BUILD_IS_PERSONAL -eq 'true') { throw "Select a non-personal ${productionBranch} build." }
if ($version -notmatch '^(?<base>[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*))\.(?<patch>[1-9]\d*)$') { throw 'Invalid hotfix version.' }
$base = $Matches['base']
$patch = [long]::Parse($Matches['patch'])
if ($patch -gt 65535) { throw 'Patch counter exceeds the .NET version component limit.' }
if ([string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) { throw 'GitHub build-scoped token is missing.' }
$api = "https://api.github.com/repos/$owner/$repository"
$headers = @{
    Authorization = "Bearer $env:GITHUB_TOKEN"
    Accept = 'application/vnd.github+json'
    'User-Agent' = "$repository-TeamCity"
    'X-GitHub-Api-Version' = '%github.apiVersion%'
}
function Get-Tag([string]$Name) {
    try { Invoke-RestMethod -Uri "$api/git/ref/tags/$Name" -Headers $headers -Method Get }
    catch {
        if ($null -ne $_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404) { return $null }
        throw
    }
}
$commit = Invoke-RestMethod -Uri "$api/git/commits/$revision" -Headers $headers -Method Get
$parents = @($commit.parents)
$previousTag = Get-Tag "v$base.$($patch - 1)"
if ($parents.Count -ne 2 -or $null -eq $previousTag -or $previousTag.object.type -ne 'commit' -or
    $previousTag.object.sha -ne $parents[0].sha) { throw 'Previous production tag does not identify the first parent of this merge.' }
$tagName = "v$version"
$existing = Get-Tag $tagName
if ($null -eq $existing) {
    try {
        $body = @{ ref = "refs/tags/$tagName"; sha = $revision } | ConvertTo-Json
        $null = Invoke-RestMethod -Uri "$api/git/refs" -Headers $headers -Method Post -ContentType 'application/json' -Body $body
    }
    catch {
        if ($null -eq $_.Exception.Response -or [int]$_.Exception.Response.StatusCode -ne 422) { throw }
        # A racing creator is accepted only if it produced the same immutable tag.
    }
    $existing = Get-Tag $tagName
}
if ($null -eq $existing -or $existing.object.type -ne 'commit' -or $existing.object.sha -ne $revision) {
    throw "Tag does not identify the selected hotfix merge; it will not be moved: $tagName"
}
Write-Host "Hotfix tag ready: $tagName -> $revision"
