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
$hotfixBranchPrefix = '%git.branch.hotfixPrefix%'.TrimEnd('/') + '/'
$unreleasedHeading = '%release.notes.placeholder%'

function Test-FeatureEnabled {
    param([string]$Name, [string]$Value)

    if ($Value -ceq 'true') { return $true }
    if ($Value -ceq 'false') { return $false }
    throw "Project feature parameter '$Name' must be exactly 'true' or 'false'."
}

$branch = '%teamcity.build.branch%'
$revision = '%build.vcs.number%'
$repositoryName = "$owner/$repository"
$api = "https://api.github.com/repos/$repositoryName"
$notesPath = '%release.notes.path%'

Write-Host "##teamcity[setParameter name='hotfix.required' value='false']"
Write-Host "##teamcity[setParameter name='hotfix.version' value='']"
if (-not (Test-FeatureEnabled -Name 'feature.hotfix.Finalization.enabled' -Value '%feature.hotfix.Finalization.enabled%')) {
    Write-Host 'Feature disabled: feature.hotfix.Finalization.enabled'
    exit 0
}

Assert-ConfigurationValue -Name 'github.repository' -Value $repository -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'release.notes.path' -Value '%release.notes.path%' -Pattern '^[A-Za-z0-9._/-]+$'
if ('%release.notes.path%' -match '(^|/)\.{1,2}(/|$)' -or '%release.notes.path%' -match '^/') { throw 'release.notes.path must be repository-relative.' }
Assert-ConfigurationValue -Name 'github.owner' -Value $owner -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'git.branch.production' -Value $productionBranch -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*$'
Assert-ConfigurationValue -Name 'git.branch.hotfixPrefix' -Value $hotfixBranchPrefix -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*/$'
Assert-ConfigurationValue -Name 'release.notes.placeholder' -Value $unreleasedHeading -Pattern '.+'

if ($env:BUILD_IS_PERSONAL -eq 'true') { throw 'Personal hotfix builds are not supported.' }
if ([string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) { throw 'GitHub build-scoped token is missing.' }
$headers = @{
    Authorization = "Bearer $env:GITHUB_TOKEN"
    Accept = 'application/vnd.github+json'
    'User-Agent' = "$repository-TeamCity"
    'X-GitHub-Api-Version' = '%github.apiVersion%'
}
function Get-GitHub([string]$Path) {
    # Emit each GitHub result separately so empty lists produce no pipeline output.
    foreach ($record in (Invoke-RestMethod -Uri "$api/$Path" -Headers $headers -Method Get)) { $record }
}
function Get-OptionalRef([string]$Name) {
    try { Get-GitHub "git/ref/tags/$Name" }
    catch {
        if ($null -ne $_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404) { return $null }
        throw
    }
}
function Assert-Contains([string]$Ancestor, [string]$Descendant) {
    $comparison = Get-GitHub "compare/${Ancestor}...${Descendant}"
    if ($comparison.status -notin @('identical', 'ahead')) {
        throw "Required ancestry is missing: $Ancestor -> $Descendant"
    }
}
function Get-Notes([string]$Sha) {
    $file = Get-GitHub "contents/${notesPath}?ref=$Sha"
    if ($file.encoding -ne 'base64') { throw 'Unexpected release notes encoding.' }
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($file.content))
}

# Inspect only the selected production merge; pre-merge PR validation is separate.
if ($branch -ne $productionBranch) { throw "Hotfix finalization must run on ${productionBranch}." }
$associated = @()
$page = 1
do {
    $items = @(Get-GitHub "commits/$revision/pulls?per_page=100&page=$page" | Where-Object { $null -ne $_ })
    $associated += $items
    $page++
} while ($items.Count -eq 100)
$matching = @($associated | Where-Object {
    $null -ne $_.merged_at -and $_.merge_commit_sha -eq $revision -and
    $_.base.ref -eq $productionBranch -and $_.head.ref -like "$hotfixBranchPrefix*"
})
if ($matching.Count -eq 0) {
    Write-Host "Not a hotfix PR merge into ${productionBranch}. No hotfix required."
    exit 0
}
if ($matching.Count -ne 1) { throw 'Multiple matching hotfix PRs.' }
$pr = Get-GitHub "pulls/$($matching[0].number)"
if ($null -eq $pr.merged_at -or $pr.merge_commit_sha -ne $revision -or $pr.draft -or $pr.base.ref -ne $productionBranch) {
    throw "PR no longer matches the selected ${productionBranch} merge."
}
$commit = Get-GitHub "git/commits/$revision"
$parents = @($commit.parents)
if ($parents.Count -ne 2 -or $parents[1].sha -ne $pr.head.sha) {
    throw 'Use Create a merge commit; expected the PR head as the second parent.'
}
$baseRevision = $parents[0].sha
$notesRevision = $revision
Assert-Contains $baseRevision $pr.head.sha
Assert-Contains $revision (Get-GitHub "git/ref/heads/$productionBranch").object.sha

if ($null -eq $pr.head.repo -or $pr.head.repo.full_name -ne $repositoryName -or
    $pr.head.ref -notmatch ('^' + [regex]::Escape($hotfixBranchPrefix) + '.+') -or $pr.title -notmatch '^hotfix(?:\([^()\s][^()\r\n]*\))?: \S.+$') {
    throw 'Use a same-repository hotfix/* branch and start the PR title with hotfix: or hotfix(<scope>): followed by a description or issue ID.'
}

# The previous production commit, not a mutable Latest label, determines the patch.
$productionPattern = '^refs/tags/v(?<base>[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*))\.(?<patch>0|[1-9]\d*)$'
$previousTags = @(
    foreach ($reference in (Get-GitHub 'git/matching-refs/tags/v')) {
        $match = [regex]::Match($reference.ref, $productionPattern)
        if ($match.Success -and $reference.object.type -eq 'commit' -and $reference.object.sha -eq $baseRevision) {
            [pscustomobject]@{ Base = $match.Groups['base'].Value; Patch = [long]::Parse($match.Groups['patch'].Value); Ref = $reference.ref }
        }
    }
)
if ($previousTags.Count -ne 1) {
    throw "The preceding ${productionBranch} commit must have exactly one lightweight production tag. Finish the previous production finalization first."
}
$previous = $previousTags[0]
if ($previous.Patch -ge 65535) { throw 'Patch counter exceeds the .NET version component limit.' }
$version = "$($previous.Base).$($previous.Patch + 1)"
$tagName = "v$version"
$existingTag = Get-OptionalRef $tagName
if ($null -ne $existingTag -and ($existingTag.object.type -ne 'commit' -or $existingTag.object.sha -ne $revision)) {
    throw "The next production tag is already occupied: $tagName"
}

$notes = Get-Notes $notesRevision
if ([regex]::IsMatch($notes, ('(?m)^## ' + [regex]::Escape($unreleasedHeading) + '[ \t]*\r?$'))) { throw 'Production notes must not contain the development placeholder.' }
$basePattern = '(?m)^## ' + [regex]::Escape($previous.Base) + '[ \t]*\r?$'
$baseHeadings = [regex]::Matches($notes, $basePattern)
if ($baseHeadings.Count -ne 1) { throw 'Expected exactly one release base heading in release notes.' }
$rest = $notes.Substring($baseHeadings[0].Index + $baseHeadings[0].Length)
$nextBase = [regex]::Match($rest, '(?m)^## ')
$section = if ($nextBase.Success) { $rest.Substring(0, $nextBase.Index) } else { $rest }
$hotfixPattern = '(?m)^### Hotfix ' + [regex]::Escape($version) + '(?: \((?<date>\d{4}-\d{2}-\d{2})\))?[ \t]*\r?$'
$hotfixHeadings = [regex]::Matches($section, $hotfixPattern)
if ($hotfixHeadings.Count -ne 1) { throw "Expected one heading: ### Hotfix $version under ## $($previous.Base)" }
if ($hotfixHeadings[0].Groups['date'].Success) {
    $null = [DateOnly]::ParseExact($hotfixHeadings[0].Groups['date'].Value, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
}
$body = $section.Substring($hotfixHeadings[0].Index + $hotfixHeadings[0].Length)
$nextSection = [regex]::Match($body, '(?m)^#{2,3} ')
if ($nextSection.Success) { $body = $body.Substring(0, $nextSection.Index) }
if (-not [regex]::IsMatch($body, '(?m)^[-*] \S')) { throw 'The hotfix notes must contain at least one bullet describing the fix.' }
if ([regex]::IsMatch((Get-Notes $baseRevision), $hotfixPattern)) { throw 'The new hotfix heading already exists in the preceding production commit.' }

Write-Host "Previous production: $($previous.Ref)"
Write-Host "Hotfix version: $version"
Write-Host "Selected revision: $revision"
Write-Host "##teamcity[setParameter name='hotfix.version' value='$version']"
Write-Host "##teamcity[setParameter name='hotfix.required' value='true']"
