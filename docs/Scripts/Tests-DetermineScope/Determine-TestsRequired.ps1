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

function Test-FeatureEnabled {
    param([string]$Name, [string]$Value)

    if ($Value -ceq 'true') { return $true }
    if ($Value -ceq 'false') { return $false }
    throw "Project feature parameter '$Name' must be exactly 'true' or 'false'."
}

$branch = '%teamcity.build.branch%'
$revision = '%build.vcs.number%'
$repositoryApi = "https://api.github.com/repos/$owner/$repository"

# Default: run tests, including when classification fails.
Write-Host "##teamcity[setParameter name='tests.run.required' value='true']"

if (-not (Test-FeatureEnabled -Name 'feature.tests.SkipPaths.enabled' -Value '%feature.tests.SkipPaths.enabled%')) {
    Write-Host 'Feature disabled: feature.tests.SkipPaths.enabled'
    exit 0
}

Assert-ConfigurationValue -Name 'github.repository' -Value $repository -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'
Assert-ConfigurationValue -Name 'github.owner' -Value $owner -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]*$'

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

$skipPathsJson = @'
%tests.skipPaths%
'@
$skipPaths = @(Get-TestSkipPaths -Json $skipPathsJson)

if ($skipPaths.Count -eq 0) {
    Write-Host 'No test-skip paths configured. Tests are required.'
    exit 0
}

if ($env:BUILD_IS_PERSONAL -eq 'true') {
    Write-Host 'Personal build: tests are required.'
    exit 0
}

if ($branch -notmatch '^pull/(?<number>\d+)$') {
    Write-Host 'Not a pull request build: tests are required.'
    exit 0
}

$pullRequestNumber = $Matches['number']

if ([string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) {
    Write-Warning 'GitHub token is missing. Tests will run.'
    exit 0
}

$headers = @{
    Authorization = "Bearer $env:GITHUB_TOKEN"
    Accept = 'application/vnd.github+json'
    'User-Agent' = "$repository-TeamCity"
    'X-GitHub-Api-Version' = '%github.apiVersion%'
}

function Get-PullRequest {
    Invoke-RestMethod `
        -Uri "$repositoryApi/pulls/$pullRequestNumber" `
        -Headers $headers `
        -Method Get
}

try {
    $pullRequest = Get-PullRequest

    if ($pullRequest.head.sha -ne $revision) {
        Write-Host 'PR revision changed. Tests will run.'
        exit 0
    }

    # GitHub returns at most 3000 changed files.
    if (
        $pullRequest.changed_files -le 0 -or
        $pullRequest.changed_files -ge 3000
    ) {
        Write-Host 'Changed file list cannot be classified safely. Tests will run.'
        exit 0
    }

    $baseRevision = $pullRequest.base.sha
    $files = [System.Collections.Generic.List[object]]::new()
    $page = 1

    while ($files.Count -lt $pullRequest.changed_files) {
        $pageFiles = Invoke-RestMethod `
            -Uri "$repositoryApi/pulls/$pullRequestNumber/files?per_page=100&page=$page" `
            -Headers $headers `
            -Method Get

        $pageFiles = @($pageFiles)

        if ($pageFiles.Count -eq 0) {
            break
        }

        foreach ($file in $pageFiles) {
            $files.Add($file)
        }

        $page++

        if ($page -gt 30) {
            break
        }
    }

    if ($files.Count -ne $pullRequest.changed_files) {
        Write-Host 'Changed file list is incomplete. Tests will run.'
        exit 0
    }

    foreach ($file in $files) {
        $paths = @([string]$file.filename)

        # Both the old and new location of a rename must satisfy the skip policy.
        $previousName = $file.PSObject.Properties['previous_filename']

        if ($null -ne $previousName) {
            $paths += [string]$previousName.Value
        }

        foreach ($path in $paths) {
            Write-Host "Changed path: $path"

            if (-not (Test-SkippablePath -Path $path -SkipPaths $skipPaths)) {
                Write-Host 'Changes outside the configured skip paths detected. Tests are required.'
                exit 0
            }
        }
    }

    # Detect updates during pagination before deciding to skip tests.
    $latestPullRequest = Get-PullRequest

    if (
        $latestPullRequest.head.sha -ne $revision -or
        $latestPullRequest.base.sha -ne $baseRevision -or
        $latestPullRequest.changed_files -ne $files.Count
    ) {
        Write-Host 'PR changed during classification. Tests will run.'
        exit 0
    }

    Write-Host 'All changed paths match tests.skipPaths. Test execution is not required.'
    Write-Host "##teamcity[setParameter name='tests.run.required' value='false']"
}
catch {
    Write-Warning "Change classification failed: $($_.Exception.Message)"
    Write-Host 'Tests remain required.'
}
