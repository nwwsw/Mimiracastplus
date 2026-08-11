[CmdletBinding()]
param(
    [string]$OutputPath
)

$ErrorActionPreference = 'Stop'
$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if (-not $OutputPath) {
    $OutputPath = Join-Path $repoRoot 'dist\Mimiracastplus-v1.0.0.zip'
}
$OutputPath = [IO.Path]::GetFullPath($OutputPath)

$moduleFiles = @(
    'customize.sh',
    'module.prop',
    'post-fs-data.sh',
    'service.sh',
    'uninstall.sh',
    'sepolicy.rule',
    'README.md',
    'LICENSE'
)

foreach ($relativePath in $moduleFiles) {
    $fullPath = Join-Path $repoRoot $relativePath
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        throw "Missing module file: $relativePath"
    }
}

$moduleProp = Get-Content -Raw -Encoding UTF8 (Join-Path $repoRoot 'module.prop')
$requiredFields = @(
    'id=mimiracastplus',
    'name=Mimiracastplus',
    'version=v1.0.0',
    'versionCode=100',
    'author=nwwsw'
)
foreach ($field in $requiredFields) {
    if ($moduleProp -notmatch "(?m)^$([regex]::Escape($field))$") {
        throw "module.prop is missing the expected field: $field"
    }
}

foreach ($relativePath in @('customize.sh', 'post-fs-data.sh', 'service.sh', 'uninstall.sh')) {
    $bytes = [IO.File]::ReadAllBytes((Join-Path $repoRoot $relativePath))
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        throw "$relativePath contains a UTF-8 BOM"
    }
    if ($bytes -contains 0x0D) {
        throw "$relativePath contains CR bytes; Android shell files must use LF"
    }
}

$outputDirectory = Split-Path -Parent $OutputPath
if (-not (Test-Path -LiteralPath $outputDirectory)) {
    New-Item -ItemType Directory -Path $outputDirectory | Out-Null
}

Push-Location $repoRoot
try {
    Compress-Archive -Path $moduleFiles -DestinationPath $OutputPath -CompressionLevel Optimal -Force
}
finally {
    Pop-Location
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::OpenRead($OutputPath)
try {
    $entries = @($archive.Entries | ForEach-Object FullName | Sort-Object)
}
finally {
    $archive.Dispose()
}
$expectedEntries = @($moduleFiles | Sort-Object)
if (Compare-Object $expectedEntries $entries) {
    throw 'ZIP root entries do not match the expected Magisk module structure.'
}

$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $OutputPath).Hash
Write-Output "Built: $OutputPath"
Write-Output "SHA256: $hash"
