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

if (-not (Test-FeatureEnabled -Name 'feature.distribution.Smb.enabled' -Value '%feature.distribution.Smb.enabled%')) {
    Write-Host 'Feature disabled: feature.distribution.Smb.enabled'
    exit 0
}

Assert-ConfigurationValue -Name 'distribution.packagesDirectory' -Value $packagesDirectory -Pattern '.+'
Assert-ConfigurationValue -Name 'distribution.smb.productionFolder' -Value $productionFolder -Pattern '^[A-Za-z0-9][A-Za-z0-9 ._-]*$'
Assert-ConfigurationValue -Name 'distribution.smb.candidateFolder' -Value $candidateFolder -Pattern '^[A-Za-z0-9][A-Za-z0-9 ._-]*$'

if (-not $IsWindows) {
    throw 'This SMB upload step requires a Windows agent.'
}

$branch = '%teamcity.build.branch%'
$version = '%distribution.version%'
$smbRoot = '%distribution.smb.root%'
$target = '%distribution.smb.target%'

$versionPattern = '[1-9]\d{3}\.(?:[1-9]|1[0-2])\.(?:0|[1-9]\d*)(?:-rc\.[1-9]\d*|\.(?:0|[1-9]\d*))'

if ($version -notmatch "^$versionPattern`$" -or $branch -ne "v$version") {
    throw 'Prepared distribution version does not match the selected tag.'
}

$category = if ($version.Contains('-rc.')) { $candidateFolder } else { $productionFolder }
$expectedTarget = $smbRoot.TrimEnd([char]'\') + "\$category\$version"

if (-not [string]::Equals($target, $expectedTarget, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw 'Prepared SMB destination does not match the expected version folder.'
}

$targetMatch = [regex]::Match($target, '^(?<share>\\\\[^\\]+\\[^\\]+)(?<relative>\\.+)$')

if (-not $targetMatch.Success) {
    throw 'SMB destination must identify a version folder below a UNC share.'
}

if (
    [string]::IsNullOrWhiteSpace($env:RELEASE_SMB_USERNAME) -or
    [string]::IsNullOrEmpty($env:RELEASE_SMB_PASSWORD)
) {
    throw 'SMB credentials are missing from the TeamCity environment parameters.'
}

$username = $env:RELEASE_SMB_USERNAME

if (-not [string]::IsNullOrWhiteSpace($env:RELEASE_SMB_DOMAIN)) {
    $username = "$($env:RELEASE_SMB_DOMAIN)\$username"
}

$securePassword = ConvertTo-SecureString $env:RELEASE_SMB_PASSWORD -AsPlainText -Force
$credential = [System.Management.Automation.PSCredential]::new($username, $securePassword)

$packagesPath = Resolve-WorkspacePath -Root (Get-Location).Path -Relative $packagesDirectory -Name 'distribution.packagesDirectory'
$manifestPath = Join-Path $packagesPath 'SHA256SUMS.txt'

if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    throw 'SHA256SUMS.txt is missing. Run Prepare distribution first.'
}

$packages = @(Get-ChildItem -LiteralPath $packagesPath -File -Force | Where-Object { $_.Name -ine 'SHA256SUMS.txt' } | Sort-Object Name)

if ($packages.Count -eq 0) {
    throw 'No packages found for SMB upload.'
}

$manifestLines = @(Get-Content -LiteralPath $manifestPath)
$expectedHashes = @{}

foreach ($package in $packages) {
    $hash = (Get-FileHash -LiteralPath $package.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    $expectedLine = "$hash  $($package.Name)"

    if ($manifestLines -cnotcontains $expectedLine) {
        throw "Package no longer matches its prepared checksum: $($package.Name)"
    }

    $expectedHashes[$package.Name] = $hash
}

if ($manifestLines.Count -ne $packages.Count) {
    throw 'Checksum manifest contains unexpected or duplicate entries.'
}

$expectedHashes['SHA256SUMS.txt'] = (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash.ToLowerInvariant()

function Assert-PackageSet {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        throw "Package destination is not a directory: $Path"
    }

    $items = @(Get-ChildItem -LiteralPath $Path -Force)

    if ($items.Count -ne $expectedHashes.Count) {
        throw "Destination contains a different package set: $Path"
    }

    foreach ($item in $items) {
        if (
            $item.PSIsContainer -or
            ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or
            -not $expectedHashes.ContainsKey($item.Name)
        ) {
            throw "Unexpected item in package destination: $($item.Name)"
        }

        $hash = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash.ToLowerInvariant()

        if ($hash -ne $expectedHashes[$item.Name]) {
            throw "Destination checksum differs: $($item.Name). Existing files will not be replaced."
        }
    }
}

$driveName = 'DistributionSmb' + [guid]::NewGuid().ToString('N')
$driveCreated = $false
$stagingPath = $null

try {
    # Temporary, script-scoped mapping: no persistent drive or saved login.
    $null = New-PSDrive `
        -Name $driveName `
        -PSProvider FileSystem `
        -Root $targetMatch.Groups['share'].Value `
        -Credential $credential `
        -Scope Script

    $driveCreated = $true
    $relative = $targetMatch.Groups['relative'].Value.TrimStart([char]'\')
    $destination = Join-Path "${driveName}:\" $relative

    if (Test-Path -LiteralPath $destination) {
        Assert-PackageSet -Path $destination
        Write-Host "Identical packages already published: $target"
        return
    }

    $parent = Split-Path -Path $destination -Parent
    $null = New-Item -Path $parent -ItemType Directory -Force
    $stagingName = '.upload-' + $version + '-' + [guid]::NewGuid().ToString('N')
    $stagingPath = Join-Path $parent $stagingName
    $null = New-Item -Path $stagingPath -ItemType Directory

    foreach ($package in $packages) {
        Write-Host "Uploading: $($package.Name)"
        Copy-Item -LiteralPath $package.FullName -Destination (Join-Path $stagingPath $package.Name)
    }

    Copy-Item -LiteralPath $manifestPath -Destination (Join-Path $stagingPath 'SHA256SUMS.txt')
    Assert-PackageSet -Path $stagingPath

    # Rename within the same parent instead of merging into an existing folder.
    # If another uploader wins the race, only identical destination data is accepted.
    try {
        Rename-Item -LiteralPath $stagingPath -NewName $version
        $stagingPath = $null
    }
    catch {
        if (-not (Test-Path -LiteralPath $destination)) {
            throw
        }

        Assert-PackageSet -Path $destination
    }

    Assert-PackageSet -Path $destination
    Write-Host "Verified SMB publication: $target"
}
finally {
    if ($null -ne $stagingPath) {
        try {
            if (Test-Path -LiteralPath $stagingPath) {
                Remove-Item -LiteralPath $stagingPath -Recurse -Force
            }
        }
        catch {
            Write-Warning "Could not remove this upload's temporary folder: $stagingPath"
        }
    }

    if ($driveCreated) {
        try {
            Remove-PSDrive -Name $driveName -Force
        }
        catch {
            Write-Warning 'Could not remove the temporary SMB mapping.'
        }
    }

    $credential = $null
    $securePassword.Dispose()
}
