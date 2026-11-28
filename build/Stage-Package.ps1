[CmdletBinding()]
param(
    [string]$OutputPath = (Join-Path $PSScriptRoot '..\dist'),
    [switch]$ForPublication
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$source = Join-Path $root 'src\WHSTR'
$manifestPath = Join-Path $source 'WHSTR.psd1'
$manifest = Test-ModuleManifest -Path $manifestPath -ErrorAction Stop
if ($ForPublication) {
    $metadata = Import-PowerShellDataFile -LiteralPath $manifestPath
    foreach ($name in 'ProjectUri', 'LicenseUri') {
        $uri = $null
        $value = [string]$metadata.PrivateData.PSData[$name]
        if (-not [uri]::TryCreate($value, [UriKind]::Absolute, [ref]$uri) -or
            $uri.Scheme -ne 'https') {
            throw "Publication blocked: supply a public HTTPS $name in WHSTR.psd1."
        }
    }
}

$destination = Join-Path (Join-Path ([IO.Path]::GetFullPath($OutputPath)) 'WHSTR') $manifest.Version.ToString()
if (Test-Path -LiteralPath $destination) {
    throw "Package destination already exists: $destination. Choose another OutputPath; existing packages are not overwritten."
}
$files = @(
    'WHSTR.psd1'
    'WHSTR.psm1'
    'Public\Show-Whstr.ps1'
    'Private\History.ps1'
    'Private\Favorites.ps1'
    'Private\Console.ps1'
    'Private\PSReadLine.ps1'
)
foreach ($file in $files) {
    if (-not (Test-Path -LiteralPath (Join-Path $source $file) -PathType Leaf)) {
        throw "Required package file is missing: $file"
    }
}
foreach ($file in 'README.md', 'LICENSE') {
    if (-not (Test-Path -LiteralPath (Join-Path $root $file) -PathType Leaf)) {
        throw "Required release documentation is missing: $file"
    }
}
foreach ($file in $files) {
    $target = Join-Path $destination $file
    $null = New-Item -ItemType Directory -Path (Split-Path $target -Parent) -Force
    Copy-Item -LiteralPath (Join-Path $source $file) -Destination $target -ErrorAction Stop
}
foreach ($file in 'README.md', 'LICENSE') {
    Copy-Item -LiteralPath (Join-Path $root $file) -Destination (Join-Path $destination $file) -ErrorAction Stop
}
$null = Test-ModuleManifest -Path (Join-Path $destination 'WHSTR.psd1') -ErrorAction Stop
Write-Output $destination
