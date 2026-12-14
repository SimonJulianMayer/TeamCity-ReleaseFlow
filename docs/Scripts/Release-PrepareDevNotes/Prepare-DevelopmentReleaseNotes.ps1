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
$developmentBranch = '%git.branch.development%'
$releaseBranchPrefix = '%git.branch.releasePrefix%'.TrimEnd('/') + '/'
$mergeBackPrefix = '%git.branch.mergeBackPrefix%'.TrimEnd('/') + '/'
$unreleasedHeading = '%release.notes.placeholder%'

function Get-TestSkipPaths {
    param([string]$Json)

    if ([string]::IsNullOrWhiteSpace($Json) -or $Json.Trim() -notmatch '^\[') {
        throw 'tests.skipPaths must be a JSON array of repository-relative file or directory paths.'
    }
    $values = @($Json | ConvertFrom-Json)
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($value in $values) {
        if ($value -isnot [string] -or [string]::IsNullOrWhiteSpace($value) -or
            $value -cne $value.Trim() -or $value.StartsWith('/') -or
            $value.Contains('\') -or $value.Contains(':') -or $value.Contains([char]37) -or
            $value -match '[\r\n*?\[\]]' -or $value -match '(^|/)\.{1,2}(/|$)') {
            throw 'tests.skipPaths entries must be literal repository-relative paths, without wildcards or parent-directory segments.'
        }
        $path = ($value -replace '/+', '/').TrimEnd('/')
        if ([string]::IsNullOrWhiteSpace($path)) { throw 'tests.skipPaths cannot contain a repository-root entry.' }
        if ($seen.Add($path)) { Write-Output $path }
    }
}

function Test-SkippablePath {
    param([string]$Path, [string[]]$SkipPaths)

    foreach ($skipPath in $SkipPaths) {
        if ([string]::Equals($Path, $skipPath, [StringComparison]::Ordinal) -or
            $Path.StartsWith($skipPath + '/', [StringComparison]::Ordinal)) {
            return $true
        }
    }
    return $false
}

function Test-FeatureEnabled {
    param([string]$Name, [string]$Value)

    if ($Value -ceq 'true') { return $true }
    if ($Value -ceq 'false') { return $false }
    throw "Project feature parameter '$Name' must be exactly 'true' or 'false'."
}

if (-not (Test-FeatureEnabled -Name 'feature.development.ReleaseNotesPlaceholder.enabled' -Value '%feature.development.ReleaseNotesPlaceholder.enabled%')) {
    Write-Host 'Feature disabled: feature.development.ReleaseNotesPlaceholder.enabled'
    exit 0
}

Assert-ConfigurationValue -Name 'github.repository' -Value $repository -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'release.notes.path' -Value '%release.notes.path%' -Pattern '^[A-Za-z0-9._/-]+$'
if ('%release.notes.path%' -match '(^|/)\.{1,2}(/|$)' -or '%release.notes.path%' -match '^/') { throw 'release.notes.path must be repository-relative.' }
Assert-ConfigurationValue -Name 'github.owner' -Value $owner -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'git.branch.development' -Value $developmentBranch -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*$'
Assert-ConfigurationValue -Name 'git.branch.releasePrefix' -Value $releaseBranchPrefix -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*/$'
Assert-ConfigurationValue -Name 'git.branch.mergeBackPrefix' -Value $mergeBackPrefix -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*/$'
Assert-ConfigurationValue -Name 'release.notes.placeholder' -Value $unreleasedHeading -Pattern '.+'
$requiredChecks = @()
if (Test-FeatureEnabled -Name 'feature.development.DirectCommitChecks.enabled' -Value '%feature.development.DirectCommitChecks.enabled%') {
    $requiredChecksJson = @'
%development.directCommit.requiredChecks%
'@
    if ($requiredChecksJson.Trim() -notmatch '^\[') {
        throw 'development.directCommit.requiredChecks must be a JSON array of status context names.'
    }
    $requiredChecks = @($requiredChecksJson | ConvertFrom-Json)
    if ($requiredChecks.Count -eq 0) {
        throw 'development.directCommit.requiredChecks must contain at least one status context.'
    }
    $seenChecks = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($context in $requiredChecks) {
        if ($context -isnot [string]) {
            throw 'development.directCommit.requiredChecks entries must be strings.'
        }
        Assert-ConfigurationValue -Name 'development.directCommit.requiredChecks entry' -Value $context
        if ($context -cne $context.Trim() -or -not $seenChecks.Add($context)) {
            throw 'development.directCommit.requiredChecks entries must be distinct and have no surrounding whitespace.'
        }
    }
}

$branch = '%teamcity.build.branch%'
$triggerRevision = '%build.vcs.number%'
$repositoryApi = "https://api.github.com/repos/$owner/$repository"
$notesPath = '%release.notes.path%'

if ($branch -notin @($developmentBranch, '<default>')) {
    throw "This configuration must run on ${developmentBranch}. Selected: $branch"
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

    # Emit one record per PR so empty pages have zero items.
    foreach ($record in (Invoke-RestMethod @request)) { $record }
}

# Identify the initial candidate merge-back that introduced this commit.
$releaseVersionPattern = '[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*)'
$mergeBackPattern = ('^' + [regex]::Escape($mergeBackPrefix) + '(?<version>') + $releaseVersionPattern + ')-rc\.1$'
$legacyPattern = ('^' + [regex]::Escape($releaseBranchPrefix) + '(?<version>') + $releaseVersionPattern + ')$'

$associatedPullRequests = @()
$page = 1

do {
    $items = @(
        Invoke-GitHub -Path (
            "commits/$triggerRevision/pulls?per_page=100&page=$page"
        ) | Where-Object { $null -ne $_ }
    )

    $associatedPullRequests += $items
    $page++
}
while ($items.Count -eq 100)

$matchingPullRequests = @(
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

        if (-not $sourceMatch.Success) {
            $sourceMatch = [regex]::Match($pr.head.ref, $legacyPattern)
        }

        if (-not $sourceMatch.Success) {
            continue
        }

        $version = $sourceMatch.Groups['version'].Value
        $expectedTitle = "merge-back: Bring release $version-rc.1 changes into $developmentBranch"

        if ($pr.title -eq $expectedTitle) {
            [pscustomobject]@{
                PullRequest = $pr
                ReleaseVersion = $version
            }
        }
    }
)

if ($matchingPullRequests.Count -eq 0) {
    Write-Host 'Not an initial release merge-back. No changes required.'
    exit 0
}

if ($matchingPullRequests.Count -ne 1) {
    throw 'Multiple matching release merge-back PRs found.'
}

$releaseVersion = $matchingPullRequests[0].ReleaseVersion

Write-Host "Initial release merge-back detected: $releaseVersion"

# Use current dev as the parent so newer development is preserved.
$devRef = Invoke-GitHub -Path "git/ref/heads/$developmentBranch"
$parentRevision = $devRef.object.sha

$ancestry = Invoke-GitHub -Path (
    "compare/${triggerRevision}...${parentRevision}"
)

if ($ancestry.status -notin @('identical', 'ahead')) {
    throw "The triggering merge commit is not an ancestor of current ${developmentBranch}."
}

$notesFile = Invoke-GitHub -Path (
    "contents/${notesPath}?ref=$parentRevision"
)

if ($notesFile.encoding -ne 'base64') {
    throw 'Unexpected release notes encoding returned by GitHub.'
}

$notesBytes = [Convert]::FromBase64String($notesFile.content)
$notes = [System.Text.Encoding]::UTF8.GetString($notesBytes)

$placeholderCount = [regex]::Matches(
    $notes,
    ('(?m)^## ' + [regex]::Escape($unreleasedHeading) + '[ \t]*\r?$')
).Count

if ($placeholderCount -eq 1) {
    Write-Host 'Development release notes placeholder already exists.'
    exit 0
}

if ($placeholderCount -gt 1) {
    throw 'Multiple development placeholders found. Review release notes.'
}

$releaseHeadingPattern = (
    '(?m)^## ' +
    [regex]::Escape($releaseVersion) +
    '[ \t]*\r?$'
)

if (-not [regex]::IsMatch($notes, $releaseHeadingPattern)) {
    throw "Finalized release heading not found: $releaseVersion"
}

# Insert above the first finalized release section.
$firstReleaseHeading = [regex]::Match(
    $notes,
    '(?m)^## [1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*)[ \t]*\r?$'
)

if (-not $firstReleaseHeading.Success) {
    throw 'No finalized release section found.'
}

$newLine = if ($notes.Contains("`r`n")) { "`r`n" } else { "`n" }

$updatedNotes = $notes.Insert(
    $firstReleaseHeading.Index,
    "## $unreleasedHeading$newLine$newLine"
)

# Direct dev updates can report successful checks only when this generated file
# is explicitly exempt under the same policy used for PR classification.
if (-not (Test-FeatureEnabled -Name 'feature.tests.SkipPaths.enabled' -Value '%feature.tests.SkipPaths.enabled%')) {
    Write-Warning 'Automatic development notes skipped: test skipping is disabled. Update the notes through a regular tested PR.'
    exit 0
}

$skipPathsJson = @'
%tests.skipPaths%
'@
$skipPaths = @(Get-TestSkipPaths -Json $skipPathsJson)

if (-not (Test-SkippablePath -Path $notesPath -SkipPaths $skipPaths)) {
    Write-Warning 'Automatic development notes skipped: the notes file is outside tests.skipPaths. Update it through a regular tested PR.'
    exit 0
}

$parentCommit = Invoke-GitHub -Path "git/commits/$parentRevision"

$blob = Invoke-GitHub -Path 'git/blobs' -Method Post -Body @{
    content = [Convert]::ToBase64String(
        [System.Text.Encoding]::UTF8.GetBytes($updatedNotes)
    )
    encoding = 'base64'
}

$tree = Invoke-GitHub -Path 'git/trees' -Method Post -Body @{
    base_tree = $parentCommit.tree.sha
    tree = @(
        @{
            path = $notesPath
            mode = '100644'
            type = 'blob'
            sha = $blob.sha
        }
    )
}

$commit = Invoke-GitHub -Path 'git/commits' -Method Post -Body @{
    message = 'chore: Prepare release notes for upcoming development'
    tree = $tree.sha
    parents = @($parentRevision)
}

# Independently verify the new commit before reporting checks.
$comparison = Invoke-GitHub -Path (
    "compare/${parentRevision}...$($commit.sha)"
)

$changedFiles = @($comparison.files)

if (
    $comparison.status -ne 'ahead' -or
    $comparison.ahead_by -ne 1 -or
    $changedFiles.Count -ne 1 -or
    $changedFiles[0].filename -ne $notesPath -or
    $changedFiles[0].status -ne 'modified'
) {
    throw 'Unexpected commit diff. No status checks or branch update performed.'
}

Write-Host "Verified documentation-only commit: $($commit.sha)"

# Satisfy the required checks using the verified path-based skip policy.
foreach ($context in $requiredChecks) {
    $statusBody = @{
        state = 'success'
        context = $context
        description = 'Documentation-only change; tests not required.'
    }

    if (-not [string]::IsNullOrWhiteSpace($env:BUILD_URL)) {
        $statusBody.target_url = $env:BUILD_URL
    }

    $null = Invoke-GitHub `
        -Path "statuses/$($commit.sha)" `
        -Method Post `
        -Body $statusBody
}

# Detect concurrent updates before advancing dev.
$currentDev = Invoke-GitHub -Path "git/ref/heads/$developmentBranch"

if ($currentDev.object.sha -ne $parentRevision) {
    throw "${developmentBranch} changed during preparation. Rerun this build with the same triggering merge revision."
}

$null = Invoke-GitHub `
    -Path "git/refs/heads/$developmentBranch" `
    -Method Patch `
    -Body @{
        sha = $commit.sha
        force = $false
    }

Write-Host "Prepared development release notes: $($commit.sha)"
