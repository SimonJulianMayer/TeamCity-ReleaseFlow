$ErrorActionPreference = 'Stop'

$branch = '%teamcity.build.branch%'
$manualVersion = '%app.version%'

if ($branch -match '^v(?<version>\d+\.\d+\.\d+-rc\.[1-9]\d*|\d+\.\d+\.\d+\.\d+)$') {
    $resolvedVersion = $Matches['version']

    Write-Host "Release tag: $branch"
}
elseif (
    $branch -notlike 'v*' -and
    $manualVersion -match '^0\.0\.0-ci\.[1-9]\d*$'
) {
    $resolvedVersion = $manualVersion

    Write-Host "Manual CI publish from branch: $branch"
}
else {
    throw 'Select a release tag or use a 0.0.0-ci.N version for a manual test.'
}

Write-Host "Publish version: $resolvedVersion"
Write-Host "##teamcity[setParameter name='app.version' value='$resolvedVersion']"
