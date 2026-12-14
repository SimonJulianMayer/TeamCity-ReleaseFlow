$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Resolve-WorkspacePath {
    param([string]$Root, [string]$Relative, [string]$Name)

    if ([string]::IsNullOrWhiteSpace($Relative) -or $Relative.Contains([char]37) -or
        [IO.Path]::IsPathRooted($Relative) -or $Relative.Contains('\') -or $Relative.Contains(':') -or
        $Relative -match '(^|/)(\.{1,2}|\.git)(/|$)') {
        throw "$Name must be a relative path below its workspace root, using forward slashes."
    }
    $rootPath = [IO.Path]::GetFullPath($Root).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    $fullPath = [IO.Path]::GetFullPath((Join-Path $Root $Relative))
    $comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    if (-not $fullPath.StartsWith($rootPath, $comparison)) { throw "$Name escapes its workspace root." }
    return $fullPath
}

function Assert-ConfigurationValue {
    param([string]$Name, [string]$Value, [string]$Pattern = '.+')

    if ([string]::IsNullOrWhiteSpace($Value) -or $Value.Contains([char]37) -or $Value -notmatch $Pattern -or $Value -match '[\r\n]') {
        throw "Invalid project parameter: $Name"
    }
}

$repository = '%github.repository%'
$owner = '%github.owner%'
$packagesDirectory = '%distribution.packagesDirectory%'

function Test-FeatureEnabled {
    param([string]$Name, [string]$Value)

    if ($Value -ceq 'true') { return $true }
    if ($Value -ceq 'false') { return $false }
    throw "Project feature parameter '$Name' must be exactly 'true' or 'false'."
}

if (-not (Test-FeatureEnabled -Name 'feature.distribution.GitHubRelease.enabled' -Value '%feature.distribution.GitHubRelease.enabled%')) {
    Write-Host 'Feature disabled: feature.distribution.GitHubRelease.enabled'
    exit 0
}

Assert-ConfigurationValue -Name 'github.repository' -Value $repository -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'release.notes.path' -Value '%release.notes.path%' -Pattern '^[A-Za-z0-9._/-]+$'
if ('%release.notes.path%' -match '(^|/)\.{1,2}(/|$)' -or '%release.notes.path%' -match '^/') { throw 'release.notes.path must be repository-relative.' }
Assert-ConfigurationValue -Name 'github.owner' -Value $owner -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'distribution.packagesDirectory' -Value $packagesDirectory -Pattern '.+'

$hotfixNotesEnabled = Test-FeatureEnabled -Name 'feature.hotfix.ReleaseNotesMinimal.enabled' -Value '%feature.hotfix.ReleaseNotesMinimal.enabled%'

$repositoryApi = "https://api.github.com/repos/$owner/$repository"
$branch = '%teamcity.build.branch%'
$revision = '%build.vcs.number%'
$version = '%distribution.version%'
$productionFlag = '%distribution.isProduction%'
$notesPath = '%release.notes.path%'

$baseVersionPattern = '[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*)'

if ($branch -match ('^v' + $baseVersionPattern + '-rc\.[1-9]\d*$')) {
    Write-Host 'Release candidate: GitHub Release is not required.'
    exit 0
}

$versionMatch = [regex]::Match(
    $version,
    '^(?<base>' + $baseVersionPattern + ')\.(?:0|[1-9]\d*)$'
)

if (
    -not $versionMatch.Success -or
    $branch -ne "v$version" -or
    $productionFlag -ne 'true'
) {
    throw 'GitHub publication requires a verified production tag and version.'
}

if ($env:BUILD_IS_PERSONAL -eq 'true') {
    throw 'GitHub Releases must not be published by personal builds.'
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

function Assert-ProductionTag {
    $tag = Invoke-GitHub -Path "git/ref/tags/$branch"

    if ($tag.object.type -ne 'commit' -or $tag.object.sha -ne $revision) {
        throw 'Production tag does not identify the selected Publish revision.'
    }
}

function Find-Release {
    # Listing includes accessible drafts. Looking up a published release by
    # tag alone must not cause a second draft to be created on a retry.
    $found = @()
    $page = 1

    do {
        $items = @(
            Invoke-GitHub -Path "releases?per_page=100&page=$page" |
                Where-Object { $null -ne $_ }
        )
        $found += @($items | Where-Object { $_.tag_name -ceq $branch })
        $page++
    }
    while ($items.Count -eq 100)

    if ($found.Count -gt 1) {
        throw 'Multiple GitHub Releases refer to this tag. Review them manually.'
    }

    if ($found.Count -eq 1) {
        return $found[0]
    }

    return $null
}

function Get-ReleaseAssets {
    param([long]$ReleaseId)

    $page = 1

    do {
        $items = @(
            Invoke-GitHub -Path "releases/$ReleaseId/assets?per_page=100&page=$page" |
                Where-Object { $null -ne $_ }
        )

        foreach ($item in $items) {
            $item
        }

        $page++
    }
    while ($items.Count -eq 100)
}

function Assert-ReleaseIdentity {
    param($Release)

    if (
        $Release.tag_name -cne $branch -or
        $Release.name -cne $releaseName -or
        $Release.prerelease -or
        $Release.body -cne $releaseBody
    ) {
        throw 'Existing GitHub Release metadata differs. It will not be overwritten.'
    }
}

function Assert-Asset {
    param($Asset)

    if ($fileNames -cnotcontains $Asset.name) {
        throw "Unexpected GitHub Release asset: $($Asset.name)"
    }

    $expected = $expectedFiles[$Asset.name]

    if ($Asset.state -ne 'uploaded' -or [long]$Asset.size -ne $expected.Length) {
        throw "GitHub asset is incomplete or differs in size: $($Asset.name)"
    }

    $digestProperty = $Asset.PSObject.Properties['digest']

    if (
        $null -ne $digestProperty -and
        -not [string]::IsNullOrWhiteSpace([string]$digestProperty.Value)
    ) {
        if ($digestProperty.Value -ne "sha256:$($expected.Hash)") {
            throw "GitHub asset checksum differs: $($Asset.name). It will not be replaced."
        }

        return
    }

    # Older assets may lack digest metadata. Download and hash instead.
    $downloadHeaders = $headers.Clone()
    $downloadHeaders.Accept = 'application/octet-stream'
    $temporaryFile = [System.IO.Path]::GetTempFileName()

    try {
        Invoke-WebRequest `
            -Uri "$repositoryApi/releases/assets/$($Asset.id)" `
            -Headers $downloadHeaders `
            -OutFile $temporaryFile

        $hash = (Get-FileHash -LiteralPath $temporaryFile -Algorithm SHA256).Hash.ToLowerInvariant()

        if ($hash -ne $expected.Hash) {
            throw "GitHub asset checksum differs: $($Asset.name). It will not be replaced."
        }
    }
    finally {
        Remove-Item -LiteralPath $temporaryFile -Force
    }
}

Assert-ProductionTag

# Read only the release section from the exact tagged commit, never dev.
$releaseBaseVersion = $versionMatch.Groups['base'].Value
$notesFile = Invoke-GitHub -Path "contents/${notesPath}?ref=$revision"

if ($notesFile.encoding -ne 'base64') {
    throw 'Unexpected release notes encoding returned by GitHub.'
}

$notes = [System.Text.Encoding]::UTF8.GetString(
    [Convert]::FromBase64String($notesFile.content)
)
$headingPattern = '(?m)^## ' + [regex]::Escape($releaseBaseVersion) + '[ \t]*\r?$'
$headings = [regex]::Matches($notes, $headingPattern)

if ($headings.Count -ne 1) {
    throw "Expected exactly one release notes heading for $releaseBaseVersion."
}

$heading = $headings[0]
$remainingNotes = $notes.Substring($heading.Index + $heading.Length)
$nextHeading = [regex]::Match($remainingNotes, '(?m)^## ')
$sectionLength = if ($nextHeading.Success) { $nextHeading.Index } else { $remainingNotes.Length }
$releaseSection = $remainingNotes.Substring(0, $sectionLength).Trim()

if ([string]::IsNullOrWhiteSpace($releaseSection)) {
    throw "Release notes section is empty: $releaseBaseVersion"
}

# A production patch publishes only its own subsection; initial .0 releases retain the full base section.
$patchNumber = [long]::Parse($version.Split('.')[-1])
if ($patchNumber -gt 0 -and $hotfixNotesEnabled) {
    $hotfixPattern = '(?m)^### Hotfix ' + [regex]::Escape($version) + '(?: \((?<date>\d{4}-\d{2}-\d{2})\))?[ \t]*\r?$'
    $hotfixHeadings = [regex]::Matches($releaseSection, $hotfixPattern)
    if ($hotfixHeadings.Count -ne 1) {
        throw "Expected exactly one hotfix subsection for $version."
    }
    if ($hotfixHeadings[0].Groups['date'].Success) {
        $null = [DateOnly]::ParseExact($hotfixHeadings[0].Groups['date'].Value, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    }
    $hotfixHeading = $hotfixHeadings[0]
    $hotfixBody = $releaseSection.Substring($hotfixHeading.Index + $hotfixHeading.Length)
    $nextSubsection = [regex]::Match($hotfixBody, '(?m)^#{2,3} ')
    if ($nextSubsection.Success) { $hotfixBody = $hotfixBody.Substring(0, $nextSubsection.Index) }
    $releaseSection = $hotfixBody.Trim()
    if (-not [regex]::IsMatch($releaseSection, '(?m)^[-*] \S')) {
        throw "Hotfix notes contain no change bullets: $version"
    }
}

$releaseName = $version
$releaseBody = $releaseSection.Replace("`r`n", "`n")
$packagesPath = Resolve-WorkspacePath -Root (Get-Location).Path -Relative $packagesDirectory -Name 'distribution.packagesDirectory'
$manifestPath = Join-Path $packagesPath 'SHA256SUMS.txt'

if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    throw 'Checksum manifest is missing. Run Prepare distribution first.'
}

$packages = @(Get-ChildItem -LiteralPath $packagesPath -File -Force | Where-Object { $_.Name -ine 'SHA256SUMS.txt' } | Sort-Object Name)

if ($packages.Count -eq 0) {
    throw 'No files found for GitHub publication.'
}

$manifestLines = @(Get-Content -LiteralPath $manifestPath)
$files = @($packages) + @(Get-Item -LiteralPath $manifestPath)
$expectedFiles = @{}
$fileNames = @($files | ForEach-Object { $_.Name })

foreach ($file in $files) {
    if ($file.Length -eq 0 -or $file.Length -ge 2GB) {
        throw "Release asset must be non-empty and smaller than 2 GiB: $($file.Name)"
    }

    $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()

    if ($file.Name -ne 'SHA256SUMS.txt') {
        if ($manifestLines -cnotcontains "$hash  $($file.Name)") {
            throw "Prepared checksum differs: $($file.Name)"
        }
    }

    $expectedFiles[$file.Name] = @{
        Hash = $hash
        Length = $file.Length
    }
}

if ($manifestLines.Count -ne $packages.Count) {
    throw 'Checksum manifest contains unexpected or duplicate entries.'
}

$release = Find-Release

if ($null -eq $release) {
    $release = Invoke-GitHub -Path 'releases' -Method Post -Body @{
        tag_name = $branch
        target_commitish = $revision
        name = $releaseName
        body = $releaseBody
        draft = $true
        prerelease = $false
    }

    Write-Host "Created GitHub Release draft: $releaseName"
}

Assert-ReleaseIdentity -Release $release
$assets = @(Get-ReleaseAssets -ReleaseId $release.id)

if (@($assets | Group-Object name | Where-Object Count -gt 1).Count -gt 0) {
    throw 'Duplicate GitHub asset names found. Review them manually.'
}

foreach ($asset in $assets) {
    Assert-Asset -Asset $asset
}

if (-not $release.draft) {
    if ($assets.Count -ne $files.Count) {
        throw 'Published GitHub Release is incomplete. It will not be modified automatically.'
    }

    Write-Host "Identical GitHub Release already published: $($release.html_url)"
    exit 0
}

foreach ($file in $files) {
    if (@($assets | Where-Object { $_.name -ceq $file.Name }).Count -eq 1) {
        Write-Host "Verified existing asset: $($file.Name)"
        continue
    }

    $name = [Uri]::EscapeDataString($file.Name)
    $uploadUri = "https://uploads.github.com/repos/$owner/$repository/releases/$($release.id)/assets?name=$name"
    $contentType = if ($file.Extension -eq '.zip') { 'application/zip' } else { 'text/plain' }

    Write-Host "Uploading GitHub asset: $($file.Name)"
    $uploaded = Invoke-RestMethod `
        -Uri $uploadUri `
        -Headers $headers `
        -Method Post `
        -ContentType $contentType `
        -InFile $file.FullName

    Assert-Asset -Asset $uploaded
}

$assets = @(Get-ReleaseAssets -ReleaseId $release.id)

if (
    $assets.Count -ne $files.Count -or
    @($assets | Group-Object name | Where-Object Count -gt 1).Count -gt 0
) {
    throw 'GitHub Release asset set is incomplete or duplicated. Draft will not be published.'
}

foreach ($asset in $assets) {
    Assert-Asset -Asset $asset
}

# Recheck identity and tag before the final publication.
Assert-ProductionTag
$release = Invoke-GitHub -Path "releases/$($release.id)"
Assert-ReleaseIdentity -Release $release

# Only the numerically newest production tag is eligible for Latest.
# A backport's patch counter belongs to its older base version.
$newestProduction = [version]$version
foreach ($reference in @(Invoke-GitHub -Path 'git/matching-refs/tags/v')) {
    $tagMatch = [regex]::Match($reference.ref, '^refs/tags/v(?<version>' + $baseVersionPattern + '\.(?:0|[1-9]\d*))$')
    if ($tagMatch.Success) {
        $tagVersion = [version]$tagMatch.Groups['version'].Value
        if ($tagVersion -gt $newestProduction) { $newestProduction = $tagVersion }
    }
}
$makeLatest = if ([version]$version -eq $newestProduction) { 'true' } else { 'false' }
Write-Host "Latest eligibility for $version : $makeLatest"

if ($release.draft) {
    $release = Invoke-GitHub -Path "releases/$($release.id)" -Method Patch -Body @{
        draft = $false
        prerelease = $false
        make_latest = $makeLatest
    }
}

if ($release.draft -or $release.prerelease -or $release.tag_name -cne $branch) {
    throw 'GitHub did not confirm production Release publication.'
}

Write-Host "Published GitHub Release: $($release.html_url)"
