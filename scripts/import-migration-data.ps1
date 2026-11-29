$ErrorActionPreference = 'Stop'
$projectRef = 'buaosfrmhxooymcqpciv'
$importRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\.cache\migration-import'))
$sqlFile = Join-Path $importRoot 'migration-data.sql'
$summaryFile = Join-Path $importRoot 'summary.json'
$marker = Join-Path $importRoot 'database-import-complete.txt'
if (-not (Test-Path -LiteralPath $sqlFile) -or -not (Test-Path -LiteralPath $summaryFile)) {
    throw 'Run scripts/prepare-migration-data.mjs first.'
}
if (Test-Path -LiteralPath $marker) {
    Write-Host 'Database data import is already marked complete; refusing to run it twice.'
    exit 0
}

$summary = Get-Content -LiteralPath $summaryFile -Raw | ConvertFrom-Json
if ($summary.targetProjectRef -ne $projectRef) { throw 'Prepared data is not for the approved target project.' }
docker info --format '{{.ServerVersion}}'
if ($LASTEXITCODE -ne 0) { throw 'Start Docker Desktop first.' }

Write-Host "Target project: $projectRef"
$dbHost = Read-Host 'Session pooler host (without port)'
$dbPortText = Read-Host 'Session pooler port'
$dbPort = 0
if (-not [int]::TryParse($dbPortText, [ref]$dbPort) -or $dbPort -lt 1 -or $dbPort -gt 65535) {
    throw 'Database port must be a valid TCP port number.'
}
$dbUser = Read-Host 'Session pooler user'
if ($dbHost -notmatch '^[a-zA-Z0-9.-]+\.pooler\.supabase\.com$' -or $dbUser -ne "postgres.$projectRef") {
    throw 'The host and username must identify the approved project through its Session pooler.'
}
$password = Read-Host 'Database password (hidden)' -AsSecureString
$oldPassword = $env:PGPASSWORD
$pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($password)
try {
    $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
    $previousPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        Write-Host 'Checking target is empty before importing...'
        $check = docker run --rm --env PGPASSWORD postgres:17 psql -X -q -A -t -h $dbHost -p $dbPort -U $dbUser -d postgres --set=ON_ERROR_STOP=1 -c "select (select count(*) from auth.users)::text || '|' || (select count(*) from public.cards)::text || '|' || (select count(*) from public.decks)::text || '|' || (select count(*) from public.card_images)::text;" 2>&1
        $checkExitCode = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previousPreference }
    if ($checkExitCode -ne 0) { $check | ForEach-Object { Write-Host $_ }; throw 'Database preflight failed; no data was imported.' }
    $checkLine = ($check | Where-Object { "$_" -match '^\d+\|\d+\|\d+\|\d+$' } | Select-Object -Last 1).ToString().Trim()
    if ($checkLine -ne '0|0|0|0') { throw "Target data tables are not empty ($checkLine); refusing to import duplicates." }

    Write-Host 'Importing selected application data and Storage policies...'
    $previousPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $result = docker run --rm --env PGPASSWORD --mount "type=bind,source=$importRoot,target=/migration,readonly" postgres:17 psql -X -q -h $dbHost -p $dbPort -U $dbUser -d postgres --set=ON_ERROR_STOP=1 --file /migration/migration-data.sql 2>&1
        $importExitCode = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previousPreference }
    $result | ForEach-Object { Write-Host $_ }
    if ($importExitCode -ne 0) { throw 'Database import failed. The SQL transaction was rolled back; do not retry until the PostgreSQL error is reviewed.' }

    $hash = (Get-FileHash -LiteralPath $sqlFile -Algorithm SHA256).Hash
    Set-Content -LiteralPath $marker -Value "$projectRef $hash"
    Write-Host 'Database data import completed.'
    Write-Host 'Expected rows: 3 users, 4 identities, 1,854 cards, 2,220 card image records, 123 decks, 2,171 deck cards.'
} finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
    $env:PGPASSWORD = $oldPassword
    $password.Dispose()
}
