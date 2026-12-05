$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = Split-Path -Parent $PSScriptRoot
$files = @(Get-ChildItem -LiteralPath (Join-Path $root 'docs') -Filter '*.ps1' -File -Recurse)
$failed = $false
foreach ($file in $files) {
    $tokens = $null
    $parseErrors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$parseErrors)
    foreach ($errorItem in $parseErrors) {
        $failed = $true
        Write-Host "$($file.Name):$($errorItem.Extent.StartLineNumber): $($errorItem.Message)"
    }
}
if ($failed) { throw 'PowerShell syntax validation failed.' }
Write-Host "Parsed $($files.Count) shared scripts and templates successfully."
