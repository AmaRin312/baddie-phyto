$ErrorActionPreference = 'Stop'
$projectRef = 'buaosfrmhxooymcqpciv'
$importRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\.cache\migration-import'))
if (-not (Test-Path -LiteralPath (Join-Path $importRoot 'database-import-complete.txt'))) {
    throw 'Run scripts/import-migration-data.ps1 successfully first.'
}
if (-not (Test-Path -LiteralPath (Join-Path $importRoot 'image-path-map.json'))) {
    throw 'Prepared Storage files are missing; rerun scripts/prepare-migration-data.mjs.'
}

Write-Host "Storage upload target is fixed to project $projectRef."
Write-Host 'Enter the destination project Secret/service_role key. Input will be hidden and kept only for this process.'
$key = Read-Host 'Destination project Storage admin key (hidden)' -AsSecureString
$oldKey = $env:SUPABASE_MIGRATION_STORAGE_KEY
$pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($key)
try {
    $env:SUPABASE_MIGRATION_STORAGE_KEY = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
    node (Join-Path $PSScriptRoot 'upload-migration-storage.mjs')
    if ($LASTEXITCODE -ne 0) { throw 'Storage upload stopped. The script can safely resume because uploads use upsert.' }
} finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
    $env:SUPABASE_MIGRATION_STORAGE_KEY = $oldKey
    $key.Dispose()
}
