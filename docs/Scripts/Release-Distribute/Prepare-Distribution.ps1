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

$packagesDirectory = '%distribution.packagesDirectory%'
$productionFolder = '%distribution.smb.productionFolder%'
$candidateFolder = '%distribution.smb.candidateFolder%'
function Test-FeatureEnabled {
    param([string]$Name, [string]$Value)

    if ($Value -ceq 'true') { return $true }
    if ($Value -ceq 'false') { return $false }
    throw "Project feature parameter '$Name' must be exactly 'true' or 'false'."
}

$smbEnabled = Test-FeatureEnabled -Name 'feature.distribution.Smb.enabled' -Value '%feature.distribution.Smb.enabled%'

Assert-ConfigurationValue -Name 'distribution.packagesDirectory' -Value $packagesDirectory -Pattern '.+'
if ($smbEnabled) { Assert-ConfigurationValue -Name 'distribution.smb.productionFolder' -Value $productionFolder -Pattern '^[A-Za-z0-9][A-Za-z0-9 ._-]*$' }
if ($smbEnabled) { Assert-ConfigurationValue -Name 'distribution.smb.candidateFolder' -Value $candidateFolder -Pattern '^[A-Za-z0-9][A-Za-z0-9 ._-]*$' }

$branch = '%teamcity.build.branch%'
$smbRoot = '%distribution.smb.root%'

function Set-TeamCityParameter {
    param([string]$Name, [string]$Value)

    $escaped = $Value.Replace('|', '||').Replace("'", "|'").Replace("`n", '|n').Replace("`r", '|r').Replace('[', '|[').Replace(']', '|]')
    Write-Host "##teamcity[setParameter name='$Name' value='$escaped']"
}

# Fail closed until the package set has been verified.
Set-TeamCityParameter -Name 'distribution.isProduction' -Value 'false'
Set-TeamCityParameter -Name 'distribution.version' -Value ''
Set-TeamCityParameter -Name 'distribution.smb.target' -Value ''

$baseVersion = '[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*)'
$tagPattern = '^v(?<version>' + $baseVersion + '(?:-rc\.[1-9]\d*|\.(?:0|[1-9]\d*)))$'
$tagMatch = [regex]::Match($branch, $tagPattern)

if (-not $tagMatch.Success) {
    throw "Distribution requires an RC or production tag. Selected: $branch"
}

$version = $tagMatch.Groups['version'].Value
$isProduction = -not $version.Contains('-rc.')
$category = if ($isProduction) { $productionFolder } else { $candidateFolder }

$target = ''
if ($smbEnabled) {
    if ($smbRoot -notmatch '^\\\\[^\\]+\\[^\\]+' -or $smbRoot.Contains('/')) {
        throw 'distribution.smb.root must be an absolute UNC path.'
    }
    $target = $smbRoot.TrimEnd([char]'\') + "\$category\$version"
}

$packagesPath = Resolve-WorkspacePath -Root (Get-Location).Path -Relative $packagesDirectory -Name 'distribution.packagesDirectory'

if (-not (Test-Path -LiteralPath $packagesPath -PathType Container)) {
    throw 'Packages directory is missing. Check the Publish artifact dependency.'
}

# Publish owns package naming, contents, versions, and completeness.
# Distribution consumes every file directly in the artifact directory.
if (@(Get-ChildItem -LiteralPath $packagesPath -Directory -Force).Count -gt 0) {
    throw 'Place distributable files directly in the packages directory; package directories as archives.'
}
$packages = @(Get-ChildItem -LiteralPath $packagesPath -File -Force | Where-Object { $_.Name -ine 'SHA256SUMS.txt' } | Sort-Object Name)
if ($packages.Count -eq 0) { throw 'No files found for distribution. Check the Publish artifact dependency.' }
$checksums = @(
    foreach ($package in $packages) {
        if ($package.Length -eq 0) { throw "Empty distribution file: $($package.Name)" }
        if ($package.Name -match '[\r\n]') { throw 'Artifact filenames must fit on one checksum-manifest line.' }
        $hash = (Get-FileHash -LiteralPath $package.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        "$hash  $($package.Name)"
    }
)

$checksumPath = Join-Path $packagesPath 'SHA256SUMS.txt'
[System.IO.File]::WriteAllLines(
    $checksumPath,
    [string[]]$checksums,
    [System.Text.UTF8Encoding]::new($false)
)

Set-TeamCityParameter -Name 'distribution.version' -Value $version
Set-TeamCityParameter -Name 'distribution.smb.target' -Value $target
Set-TeamCityParameter -Name 'distribution.isProduction' -Value $isProduction.ToString().ToLowerInvariant()

Write-Host "Prepared $($packages.Count) files from the selected Publish artifacts."
if ($smbEnabled) { Write-Host "SMB destination: $target" }
else { Write-Host 'Feature disabled: feature.distribution.Smb.enabled' }
Write-Host "Created checksums: $checksumPath"
Write-Host "Production package set: $isProduction"
