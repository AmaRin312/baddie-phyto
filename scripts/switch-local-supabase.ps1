$ErrorActionPreference = 'Stop'
$targetProjectRef = 'buaosfrmhxooymcqpciv'
$targetSupabaseUrl = "https://$targetProjectRef.supabase.co"
$envFile = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\.env.local'))
if (-not (Test-Path -LiteralPath $envFile)) { throw '.env.local was not found.' }

function Read-HiddenValue([string]$prompt) {
    $secureValue = Read-Host $prompt -AsSecureString
    $pointerValue = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureValue)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointerValue) }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointerValue)
        $secureValue.Dispose()
    }
}

function Assert-TargetKey([string]$keyValue, [string]$expectedRole, [string]$label) {
    if ($keyValue.StartsWith('sb_publishable_') -and $expectedRole -eq 'anon') { return }
    if ($keyValue.StartsWith('sb_secret_') -and $expectedRole -eq 'service_role') { return }
    if (-not $keyValue.StartsWith('eyJ')) { throw "$label must be a matching publishable/anon or secret/service_role key." }
    try {
        $encodedClaims = $keyValue.Split('.')[1].Replace('-', '+').Replace('_', '/')
        while ($encodedClaims.Length % 4) { $encodedClaims += '=' }
        $claims = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($encodedClaims)) | ConvertFrom-Json
    } catch { throw "$label is not a readable project key." }
    if ($claims.ref -ne $targetProjectRef -or $claims.role -ne $expectedRole) {
        throw "$label does not belong to the approved project and role."
    }
}

$publishableKey = Read-HiddenValue 'New project publishable key (or legacy anon key)'
$serverKey = Read-HiddenValue 'New project secret key (or legacy service_role key)'
try {
    Assert-TargetKey $publishableKey 'anon' 'Publishable key'
    Assert-TargetKey $serverKey 'service_role' 'Secret key'

    $keyValues = @{
        'NEXT_PUBLIC_SUPABASE_URL' = $targetSupabaseUrl
        'SUPABASE_URL' = $targetSupabaseUrl
        'NEXT_PUBLIC_SUPABASE_ANON_KEY' = $publishableKey
        'SUPABASE_SERVICE_ROLE_KEY' = $serverKey
    }
    $lines = [System.Collections.Generic.List[string]]::new()
    $present = @{}
    foreach ($line in [System.IO.File]::ReadAllLines($envFile)) {
        if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)=') {
            $name = $Matches[1]
            if ($keyValues.ContainsKey($name)) {
                if (-not $present.ContainsKey($name)) { $lines.Add("$name=$($keyValues[$name])"); $present[$name] = $true }
                continue
            }
        }
        $lines.Add($line)
    }
    foreach ($name in $keyValues.Keys) {
        if (-not $present.ContainsKey($name)) { $lines.Add("$name=$($keyValues[$name])") }
    }
    [System.IO.File]::WriteAllLines($envFile, $lines, [Text.UTF8Encoding]::new($false))
    Write-Host "Local .env.local now points to $targetProjectRef. Key values were not printed."
} finally {
    $publishableKey = $null
    $serverKey = $null
    $keyValues = $null
}
