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
$hotfixBranchPrefix = '%git.branch.hotfixPrefix%'.TrimEnd('/') + '/'
$unreleasedHeading = '%release.notes.placeholder%'
Assert-ConfigurationValue -Name 'github.repository' -Value $repository -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'release.notes.path' -Value '%release.notes.path%' -Pattern '^[A-Za-z0-9._/-]+$'
if ('%release.notes.path%' -match '(^|/)\.{1,2}(/|$)' -or '%release.notes.path%' -match '^/') { throw 'release.notes.path must be repository-relative.' }
Assert-ConfigurationValue -Name 'github.owner' -Value $owner -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'git.branch.production' -Value $productionBranch -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*$'
Assert-ConfigurationValue -Name 'git.branch.development' -Value $developmentBranch -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*$'
Assert-ConfigurationValue -Name 'git.branch.releasePrefix' -Value $releaseBranchPrefix -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*/$'
Assert-ConfigurationValue -Name 'git.branch.hotfixPrefix' -Value $hotfixBranchPrefix -Pattern '^[A-Za-z0-9][A-Za-z0-9._/-]*/$'
Assert-ConfigurationValue -Name 'release.notes.placeholder' -Value $unreleasedHeading -Pattern '.+'
if ($productionBranch -ceq $developmentBranch) { throw 'Production and development branches must be distinct.' }
if ($releaseBranchPrefix.StartsWith($hotfixBranchPrefix, [StringComparison]::Ordinal) -or $hotfixBranchPrefix.StartsWith($releaseBranchPrefix, [StringComparison]::Ordinal)) { throw 'Release and hotfix prefixes must not overlap.' }

$repositoryApi = "https://api.github.com/repos/$owner/$repository"
$branch = '%teamcity.build.branch%'
$revision = '%build.vcs.number%'
$notesPath = '%release.notes.path%'

if ($branch -notmatch '^pull/(?<number>[1-9]\d*)$') {
    throw "Production validation requires a PR branch. Selected: $branch"
}
$pullRequestNumber = $Matches['number']
if ($env:BUILD_IS_PERSONAL -eq 'true') { throw 'Production validation must use the actual PR revision, not a personal patch.' }
if ([string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) { throw 'GitHub build-scoped token is missing.' }
$headers = @{
    Authorization = "Bearer $env:GITHUB_TOKEN"
    Accept = 'application/vnd.github+json'
    'User-Agent' = "$repository-TeamCity"
    'X-GitHub-Api-Version' = '%github.apiVersion%'
}
function Invoke-GitHub {
    param([string]$Path)
    # The validator performs GET requests only. Commit Status Publisher reports the result.
    # Emit each GitHub result separately so empty lists produce no pipeline output.
    foreach ($record in (Invoke-RestMethod -Uri "$repositoryApi/$Path" -Headers $headers -Method Get)) { $record }
}
function Assert-PullRequest {
    param($PullRequest)
    if ($PullRequest.state -ne 'open' -or $PullRequest.draft -or
        $PullRequest.base.ref -ne $productionBranch -or $PullRequest.head.sha -ne $revision -or
        $null -eq $PullRequest.head.repo -or $PullRequest.head.repo.full_name -ne "$owner/$repository") {
        throw "PR is not a ready, open ${productionBranch} PR for the selected repository revision."
    }
}
function Get-OptionalRef {
    param([string]$Name)
    try { Invoke-GitHub -Path "git/ref/tags/$Name" }
    catch {
        if ($null -ne $_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404) { return $null }
        throw
    }
}
function Assert-Contains {
    param([string]$Ancestor, [string]$Descendant)
    $comparison = Invoke-GitHub -Path "compare/${Ancestor}...${Descendant}"
    if ($comparison.status -notin @('identical', 'ahead')) { throw "Required ancestry is missing: $Ancestor -> $Descendant" }
}
function Get-Notes {
    param([string]$Sha)
    $file = Invoke-GitHub -Path "contents/${notesPath}?ref=$Sha"
    if ($file.encoding -ne 'base64') { throw 'Unexpected release notes encoding.' }
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($file.content))
}
function Test-ReleasePullRequest {
    param($pullRequest)
    $sourceMatch = [regex]::Match(
        $pullRequest.head.ref,
        ('^' + [regex]::Escape($releaseBranchPrefix) + '(?<version>[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*))$')
    )

    if (-not $sourceMatch.Success) {
        throw "Invalid release source branch: $($pullRequest.head.ref)"
    }

    $releaseVersion = $sourceMatch.Groups['version'].Value
    $expectedTitle = "release: Merge $releaseVersion into $productionBranch"

    if ($pullRequest.title -cne $expectedTitle) {
        throw "Expected PR title: $expectedTitle"
    }

    Write-Host "Verified release branch and PR title: $releaseVersion"

    $tagPattern = '^refs/tags/v' + [regex]::Escape($releaseVersion) + '-rc\.(?<number>[1-9]\d*)$'
    $references = @(
        Invoke-GitHub -Path "git/matching-refs/tags/v$releaseVersion-rc." |
            Where-Object { $null -ne $_ }
    )
    $candidates = @(
        foreach ($reference in $references) {
            $tagMatch = [regex]::Match($reference.ref, $tagPattern)

            if (-not $tagMatch.Success) {
                continue
            }

            $number = [long]0

            if (-not [long]::TryParse($tagMatch.Groups['number'].Value, [ref]$number)) {
                throw "Candidate number is too large: $($reference.ref)"
            }

            if ($reference.object.type -ne 'commit') {
                throw "Candidate must be a lightweight commit tag: $($reference.ref)"
            }

            [pscustomobject]@{
                Number = $number
                Name = $reference.ref.Substring('refs/tags/'.Length)
                Revision = $reference.object.sha
            }
        }
    )

    if ($candidates.Count -eq 0) {
        throw "No candidate tags found for release $releaseVersion."
    }

    $matchingCandidates = @($candidates | Where-Object { $_.Revision -eq $revision })

    if ($matchingCandidates.Count -ne 1) {
        throw 'The current PR head must have exactly one matching release candidate tag.'
    }

    $candidate = $matchingCandidates[0]
    $latestCandidate = $candidates | Sort-Object Number -Descending | Select-Object -First 1

    if ($candidate.Number -ne $latestCandidate.Number) {
        throw 'The current PR head is not the latest numbered release candidate.'
    }

    Write-Host "Verified current candidate: $($candidate.Name) -> $revision"

    $devRef = Invoke-GitHub -Path "git/ref/heads/$developmentBranch"
    $devRevision = $devRef.object.sha
    $integration = Invoke-GitHub -Path "compare/${revision}...${devRevision}"

    if ($integration.status -notin @('identical', 'ahead')) {
        throw "The release candidate has not been merged back into ${developmentBranch}. Complete the merge-back and rerun this validation."
    }

    Write-Host "Verified candidate ancestry in ${developmentBranch}: $devRevision"

    $notesFile = Invoke-GitHub -Path "contents/${notesPath}?ref=$revision"

    if ($notesFile.encoding -ne 'base64') {
        throw 'Unexpected release notes encoding returned by GitHub.'
    }

    $notes = [System.Text.Encoding]::UTF8.GetString(
        [Convert]::FromBase64String($notesFile.content)
    )

    if ([regex]::IsMatch($notes, ('(?m)^## ' + [regex]::Escape($unreleasedHeading) + '[ \t]*\r?$'))) {
        throw "Release notes still contain the development placeholder $unreleasedHeading."
    }

    $headingPattern = '(?m)^## ' + [regex]::Escape($releaseVersion) + '[ \t]*\r?$'
    $headings = [regex]::Matches($notes, $headingPattern)

    if ($headings.Count -ne 1) {
        throw "Expected exactly one release notes heading: ## $releaseVersion"
    }

    $heading = $headings[0]
    $remainingNotes = $notes.Substring($heading.Index + $heading.Length)
    $nextHeading = [regex]::Match($remainingNotes, '(?m)^## ')
    $sectionLength = if ($nextHeading.Success) { $nextHeading.Index } else { $remainingNotes.Length }

    if ([string]::IsNullOrWhiteSpace($remainingNotes.Substring(0, $sectionLength))) {
        throw 'The finalized release notes section is empty.'
    }

    Write-Host "Verified finalized release notes: $notesPath"

    return [pscustomobject]@{ Kind = 'release'; Version = $releaseVersion; Tag = $candidate.Name; MainRevision = $null }
}

function Test-HotfixPullRequest {
    param($pullRequest)
    if ($pullRequest.head.ref -cnotmatch ('^' + [regex]::Escape($hotfixBranchPrefix) + '.+') -or $pullRequest.title -cnotmatch '^hotfix(?:\([^()\s][^()\r\n]*\))?: \S.+$') {
        throw 'Use a hotfix/* source branch and start the PR title with hotfix: or hotfix(<scope>): followed by a description or issue ID.'
    }
    $baseRevision = (Invoke-GitHub -Path "git/ref/heads/$productionBranch").object.sha
    $notesRevision = $revision
    Assert-Contains -Ancestor $baseRevision -Descendant $revision
    # The previous production commit, not a mutable Latest label, determines the patch.
    $productionPattern = '^refs/tags/v(?<base>[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*))\.(?<patch>0|[1-9]\d*)$'
    $previousTags = @(
        foreach ($reference in (Invoke-GitHub -Path 'git/matching-refs/tags/v')) {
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
    if ($null -ne $existingTag) {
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
    return [pscustomobject]@{ Kind = 'hotfix'; Version = $version; Tag = $tagName; MainRevision = $baseRevision }
}

$pullRequest = Invoke-GitHub -Path "pulls/$pullRequestNumber"
Assert-PullRequest -PullRequest $pullRequest

# Route every main PR through one required status; unsupported source branches fail.
if ($pullRequest.head.ref.StartsWith($releaseBranchPrefix, [StringComparison]::Ordinal)) {
    $result = Test-ReleasePullRequest -pullRequest $pullRequest
}
elseif ($pullRequest.head.ref.StartsWith($hotfixBranchPrefix, [StringComparison]::Ordinal)) {
    $result = Test-HotfixPullRequest -pullRequest $pullRequest
}
else {
    throw "Production PRs into $productionBranch must originate from $releaseBranchPrefix* or $hotfixBranchPrefix*."
}

# Re-read mutable PR data before reporting success for the selected revision.
$currentPullRequest = Invoke-GitHub -Path "pulls/$pullRequestNumber"
Assert-PullRequest -PullRequest $currentPullRequest
if ($currentPullRequest.head.ref -cne $pullRequest.head.ref -or $currentPullRequest.title -cne $pullRequest.title) {
    throw 'PR identity changed during validation. Rerun this check.'
}
if ($result.Kind -eq 'hotfix') {
    $currentMain = (Invoke-GitHub -Path "git/ref/heads/$productionBranch").object.sha
    if ($currentMain -ne $result.MainRevision) {
        throw "${productionBranch} changed during hotfix validation. Update the hotfix and rerun checks."
    }
}
Write-Host "Production validation passed: $($result.Kind) $($result.Version) ($($result.Tag))"
