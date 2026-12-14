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
    if (-not (Test-FeatureEnabled $flag.Name $flag.Value)) { Write-Host "Feature disabled: $($flag.Name)"; exit 0 }
}
$owner = '%github.owner%'
$repository = '%github.repository%'
$productionBranch = '%git.branch.production%'
$releasePrefix = '%git.branch.releasePrefix%'.TrimEnd('/') + '/'
$helperPrefix = '%git.branch.hotfixSyncPrefix%'.TrimEnd('/') + '/'
$notesPath = '%release.notes.path%'
$placeholder = '%release.notes.placeholder%'
$branch = '%teamcity.build.branch%'
$revision = '%build.vcs.number%'
$basePattern = '[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*)'
foreach ($value in @($owner, $repository, $productionBranch, $releasePrefix, $helperPrefix, $notesPath, $placeholder)) {
    if ([string]::IsNullOrWhiteSpace($value) -or $value.Contains([char]37) -or $value -match '[\r\n]') { throw 'Invalid or unresolved project configuration.' }
}
if ($owner -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$' -or $repository -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { throw 'Invalid GitHub repository identity.' }
$branchMatch = [regex]::Match($branch, '^' + [regex]::Escape($releasePrefix) + "(?<version>(?<base>$basePattern)\.(?<patch>[1-9]\d*))`$")
if (-not $branchMatch.Success) { Write-Host 'Not a four-component hotfix backport branch. No tag required.'; exit 0 }
if ($env:BUILD_IS_PERSONAL -eq 'true') { throw 'Personal backport finalization is not allowed.' }
if ([string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) { throw 'GitHub build-scoped token is missing.' }
$version = $branchMatch.Groups['version'].Value
$base = $branchMatch.Groups['base'].Value
$patch = [long]::Parse($branchMatch.Groups['patch'].Value)
if ($patch -gt 65535) { throw 'Patch counter exceeds the .NET version component limit.' }
$api = "https://api.github.com/repos/$owner/$repository"
$headers = @{
    Authorization = "Bearer $env:GITHUB_TOKEN"
    Accept = 'application/vnd.github+json'
    'User-Agent' = "$repository-TeamCity"
    'X-GitHub-Api-Version' = '%github.apiVersion%'
}
function Invoke-GitHub([string]$Path, [string]$Method = 'Get', [hashtable]$Body) {
    $request = @{ Uri = "$api/$Path"; Headers = $headers; Method = $Method }
    if ($null -ne $Body) { $request.Body = [Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Depth 10)); $request.ContentType = 'application/json; charset=utf-8' }
    # Emit each GitHub result separately so empty lists produce no pipeline output.
    foreach ($record in (Invoke-RestMethod @request)) { $record }
}
function Get-OptionalTag([string]$Name) {
    try { Invoke-GitHub "git/ref/tags/$Name" }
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
$associated = @()
$page = 1
do {
    $items = @(Invoke-GitHub "commits/$revision/pulls?per_page=100&page=$page" | Where-Object { $null -ne $_ })
    $associated += $items
    $page++
} while ($items.Count -eq 100)
$matching = @($associated | Where-Object { $null -ne $_.merged_at -and $_.merge_commit_sha -eq $revision -and $_.base.ref -eq $branch })
if ($matching.Count -eq 0) { Write-Host 'Not a merged backport PR. No production tag created.'; exit 0 }
if ($matching.Count -ne 1) { throw 'Multiple matching merged backport PRs.' }
$pr = Invoke-GitHub "pulls/$($matching[0].number)"
$headPattern = '^' + [regex]::Escape($helperPrefix) + "(?<source>(?<sourceBase>$basePattern)\.[1-9]\d*)-to-" + [regex]::Escape($version) + '$'
$sourceMatch = [regex]::Match([string]$pr.head.ref, $headPattern)
if ($null -eq $pr.merged_at -or $pr.merge_commit_sha -ne $revision -or $pr.base.ref -ne $branch -or $pr.draft -or
    $null -eq $pr.head.repo -or $pr.head.repo.full_name -ne "$owner/$repository" -or -not $sourceMatch.Success) { throw 'Selected PR is not the expected same-repository backport merge.' }
$sourceVersion = $sourceMatch.Groups['source'].Value
if ([version]$base -ge [version]$sourceMatch.Groups['sourceBase'].Value) { throw 'Backport must target an older production line.' }
if ($pr.title -cne "hotfix: Backport $sourceVersion to $version") { throw 'Unexpected backport PR title.' }
$commit = Invoke-GitHub "git/commits/$revision"
$parents = @($commit.parents)
if ($parents.Count -ne 2 -or $parents[1].sha -ne $pr.head.sha) { throw 'Use Create a merge commit for the reviewed backport PR.' }
$previousTagName = "v$base.$($patch - 1)"
$previousTag = Invoke-GitHub "git/ref/tags/$previousTagName"
if ($previousTag.object.type -ne 'commit' -or $previousTag.object.sha -ne $parents[0].sha) { throw 'The target merge must start from the previous production tag.' }
$sourceTag = Invoke-GitHub "git/ref/tags/v$sourceVersion"
if ($sourceTag.object.type -ne 'commit') { throw 'Source hotfix tag must be lightweight.' }
$sourceCommit = Invoke-GitHub "git/commits/$($sourceTag.object.sha)"
$productionHead = (Invoke-GitHub "git/ref/heads/$productionBranch").object.sha
if (@($sourceCommit.parents).Count -ne 2 -or (Invoke-GitHub "compare/$($sourceTag.object.sha)...$productionHead").status -notin @('identical', 'ahead')) { throw 'Source hotfix is not a production merge in main history.' }
$marker = "Hotfix-Commit: $($sourceTag.object.sha)"
$history = Invoke-GitHub "compare/$($previousTag.object.sha)...$($pr.head.sha)"
$historyCommits = @($history.commits)
if ($history.status -ne 'ahead' -or $history.total_commits -gt 250 -or $historyCommits.Count -ne $history.total_commits) { throw 'Backport helper history cannot be verified completely.' }
$provenance = @($historyCommits | Where-Object {
    $_.commit.message -match ('(?m)^' + [regex]::Escape($marker) + '\r?$') -and
    $_.commit.message -match ('(?m)^Backport-Base: ' + [regex]::Escape($previousTagName) + '\r?$')
})
if ($provenance.Count -eq 0) { throw 'Backport history is missing source/base provenance trailers.' }
if ((Invoke-GitHub "compare/$($sourceTag.object.sha)...$revision").status -in @('identical', 'ahead')) { throw 'Backport must cherry-pick the fix, not merge newer production history.' }
$branchHead = (Invoke-GitHub "git/ref/heads/$branch").object.sha
if ((Invoke-GitHub "compare/${revision}...$branchHead").status -notin @('identical', 'ahead')) { throw 'Selected merge no longer belongs to the target branch.' }
$notes = Read-Notes $revision
if ([regex]::IsMatch($notes, '(?m)^## ' + [regex]::Escape($placeholder) + '[ \t]*\r?$')) { throw 'Production notes contain an unreleased placeholder.' }
$baseHeadings = [regex]::Matches($notes, '(?m)^## ' + [regex]::Escape($base) + '[ \t]*\r?$')
if ($baseHeadings.Count -ne 1) { throw 'Expected one target release-notes section.' }
$section = $notes.Substring($baseHeadings[0].Index + $baseHeadings[0].Length)
$next = [regex]::Match($section, '(?m)^## ')
if ($next.Success) { $section = $section.Substring(0, $next.Index) }
$pattern = '(?m)^### Hotfix ' + [regex]::Escape($version) + '(?: \((?<date>\d{4}-\d{2}-\d{2})\))?[ \t]*\r?$'
$headings = [regex]::Matches($section, $pattern)
if ($headings.Count -ne 1) { throw 'Expected one new matching backport hotfix-notes subsection.' }
if ($headings[0].Groups['date'].Success) {
    $null = [DateOnly]::ParseExact($headings[0].Groups['date'].Value, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
}
$body = $section.Substring($headings[0].Index + $headings[0].Length)
$next = [regex]::Match($body, '(?m)^#{2,3} ')
if ($next.Success) { $body = $body.Substring(0, $next.Index) }
if ($body -notmatch '(?m)^[-*] \S') { throw 'Backport hotfix notes need change bullets.' }
if ([regex]::IsMatch((Read-Notes $previousTag.object.sha), $pattern)) { throw 'Backport notes already existed in the previous production.' }
$tagName = "v$version"
$existingTag = Get-OptionalTag $tagName
if ($null -ne $existingTag) {
    if ($existingTag.object.type -ne 'commit' -or $existingTag.object.sha -ne $revision) { throw 'Existing backport tag identifies another revision.' }
    Write-Host "Matching backport tag already exists: $tagName"
    exit 0
}
$patches = @(foreach ($ref in @(Invoke-GitHub "git/matching-refs/tags/v$base.")) {
    $m = [regex]::Match($ref.ref, '^refs/tags/v' + [regex]::Escape($base) + '\.(?<patch>0|[1-9]\d*)$')
    if ($m.Success) { [long]::Parse($m.Groups['patch'].Value) }
})
if ($patches.Count -eq 0 -or ($patches | Measure-Object -Maximum).Maximum -ne ($patch - 1)) { throw 'Another production patch occupied or advanced this line.' }
# Only an immutable tag is written here: no PR, main update, or dev merge-back.
$null = Invoke-GitHub 'git/refs' 'Post' @{ ref = "refs/tags/$tagName"; sha = $revision }
Write-Host "Created production backport tag: $tagName at $revision"
