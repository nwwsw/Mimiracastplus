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

# Repo-relative source files and their zip entry names. Entry names are always
# normalized to forward slashes below, independent of the host path separator.
# We deliberately do NOT use Compress-Archive (Windows PowerShell 5.1 writes
# backslash separators for nested paths) or jar (it injects META-INF/MANIFEST.MF),
# both of which break Magisk forks and recovery-based installers.
$moduleFiles = @(
    'customize.sh',
    'module.prop',
    'post-fs-data.sh',
    'service.sh',
    'uninstall.sh',
    'sepolicy.rule',
    'README.md',
    'LICENSE',
    'META-INF/com/google/android/update-binary',
    'META-INF/com/google/android/updater-script'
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

# Android shell/installer files must be UTF-8 without BOM and LF-only.
foreach ($relativePath in @(
    'customize.sh',
    'post-fs-data.sh',
    'service.sh',
    'uninstall.sh',
    'META-INF/com/google/android/update-binary',
    'META-INF/com/google/android/updater-script'
)) {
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

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$fileStream = [IO.File]::Open($OutputPath, [IO.FileMode]::Create, [IO.FileAccess]::Write)
$zip = $null
try {
    $zip = [IO.Compression.ZipArchive]::new(
        $fileStream,
        [IO.Compression.ZipArchiveMode]::Create,
        $false
    )
    foreach ($relativePath in $moduleFiles) {
        $entryName = $relativePath.Replace('\', '/')
        $entry = $zip.CreateEntry($entryName, [IO.Compression.CompressionLevel]::Optimal)
        $source = [IO.File]::OpenRead((Join-Path $repoRoot $relativePath))
        try {
            $target = $entry.Open()
            try {
                $source.CopyTo($target)
            }
            finally {
                $target.Dispose()
            }
        }
        finally {
            $source.Dispose()
        }
    }
}
finally {
    if ($null -ne $zip) { $zip.Dispose() }
    $fileStream.Dispose()
}

$archive = [IO.Compression.ZipFile]::OpenRead($OutputPath)
try {
    $entries = @($archive.Entries)
    foreach ($entry in $entries) {
        if ($entry.FullName.Contains('\')) {
            throw "ZIP entry uses a backslash separator: $($entry.FullName)"
        }
        if ($entry.FullName -eq 'META-INF/MANIFEST.MF') {
            throw 'ZIP unexpectedly contains META-INF/MANIFEST.MF'
        }
    }
    $actualEntries = @($entries | ForEach-Object FullName | Sort-Object)
    $expectedEntries = @($moduleFiles | ForEach-Object { $_.Replace('\', '/') } | Sort-Object)
    if (Compare-Object $expectedEntries $actualEntries) {
        throw 'ZIP entries do not match the expected Magisk module structure.'
    }
}
finally {
    $archive.Dispose()
}

$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $OutputPath).Hash
Write-Output "Built: $OutputPath"
Write-Output "SHA256: $hash"
