$ErrorActionPreference = 'Stop'
$projectRef = 'buaosfrmhxooymcqpciv'
$parts = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\.cache\migration-schema-parts'))
foreach ($number in 4..9) {
    $file = Join-Path $parts ('{0:D3}.sql' -f $number)
    if (-not (Test-Path -LiteralPath $file)) { throw "Missing migration file: $file" }
}
docker info --format '{{.ServerVersion}}'
if ($LASTEXITCODE -ne 0) { throw 'Start Docker Desktop first.' }
Write-Host "Target project: $projectRef"
Write-Host 'Use the host, port, and username from Connect > Session pooler in this project.'
$dbHost = Read-Host 'Database host (without port)'
$dbPortText = Read-Host 'Database port'
$dbPort = 0
if (-not [int]::TryParse($dbPortText, [ref]$dbPort) -or $dbPort -lt 1 -or $dbPort -gt 65535) {
    throw 'Database port must be a valid TCP port number.'
}
$dbUser = Read-Host 'Database username'
if ($dbHost -eq "db.$projectRef.supabase.co") {
    if ($dbUser -ne 'postgres') { throw 'Unexpected direct connection username.' }
} elseif ($dbHost -match '^[a-zA-Z0-9.-]+\.pooler\.supabase\.com$') {
    if ($dbUser -ne "postgres.$projectRef") { throw 'Username must identify the approved project.' }
} else { throw 'Unexpected database host.' }
$password = Read-Host 'Database password (hidden)' -AsSecureString
$oldPassword = $env:PGPASSWORD
$oldOptions = $env:PGOPTIONS
$pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($password)
try {
    $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
    # The schema dump defines some functions before the tables they reference.
    # Defer PL/pgSQL body validation until those tables are created in later parts.
    $env:PGOPTIONS = '-c check_function_bodies=off'
    Write-Host 'Checking database connection without changing data...'
    docker run --rm --env PGPASSWORD postgres:17 psql -X -h $dbHost -p $dbPort -U $dbUser -d postgres --set=ON_ERROR_STOP=1 -c 'select current_database(), current_user;'
    if ($LASTEXITCODE -ne 0) { throw 'Connection check failed; no migration SQL was run.' }
    foreach ($number in 4..9) {
        $tag = '{0:D3}' -f $number
        $marker = Join-Path $parts "applied-exact-$tag.txt"
        if (Test-Path -LiteralPath $marker) {
            $expectedHash = (Get-FileHash -LiteralPath (Join-Path $parts "$tag.sql") -Algorithm SHA256).Hash
            $recordedHash = (Get-Content -LiteralPath $marker -Raw).Trim()
            if ($recordedHash -ne $expectedHash) { throw "Part $tag marker does not match the SQL file; refusing to skip." }
            Write-Host "Part $tag already completed; skipping."
            continue
        }
        Write-Host "Applying exact file $tag.sql"
        $previousErrorActionPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $migrationOutput = docker run --rm --env PGPASSWORD --env PGOPTIONS --mount "type=bind,source=$parts,target=/migration,readonly" postgres:17 psql -X -h $dbHost -p $dbPort -U $dbUser -d postgres --set=ON_ERROR_STOP=1 --single-transaction --file "/migration/$tag.sql" 2>&1
            $migrationExitCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $previousErrorActionPreference
        }
        $migrationOutput | ForEach-Object { Write-Host $_ }
        if ($migrationExitCode -ne 0) {
            throw "Part $tag failed. Its transaction was rolled back; inspect the PostgreSQL error above before retrying."
        }
        $hash = (Get-FileHash -LiteralPath (Join-Path $parts "$tag.sql") -Algorithm SHA256).Hash
        Set-Content -LiteralPath $marker -Value $hash
    }
    docker run --rm --env PGPASSWORD postgres:17 psql -X -h $dbHost -p $dbPort -U $dbUser -d postgres --set=ON_ERROR_STOP=1 -c "select count(*) as public_tables from pg_tables where schemaname='public'; select count(*) as rls_tables from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and c.relrowsecurity; select count(*) as policies from pg_policies where schemaname='public';"
    if ($LASTEXITCODE -ne 0) { throw 'Verification failed.' }
} finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
    $env:PGPASSWORD = $oldPassword
    $env:PGOPTIONS = $oldOptions
    $password.Dispose()
}
