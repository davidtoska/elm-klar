param(
    [Parameter(Mandatory = $true)][string]$CredentialsFile,
    [int]$Port = 8080
)
$ErrorActionPreference = 'Stop'
$taskRoot = Split-Path -Parent $PSScriptRoot
$taskCredentials = Get-Content -LiteralPath $CredentialsFile -Raw | ConvertFrom-Json
if (-not $taskCredentials.web.client_id -or -not $taskCredentials.web.client_secret) {
    throw 'Download an OAuth client JSON for a Web application from your own Google Cloud project.'
}
$taskRedirect = "http://localhost:$Port/api/connections/google/callback"
if ($taskCredentials.web.redirect_uris -notcontains $taskRedirect) {
    throw "Add this exact authorized redirect URI to your OAuth client and download the JSON again: $taskRedirect"
}
$taskData = Join-Path $taskRoot 'apps/calendar/data'
New-Item -ItemType Directory -Path $taskData -Force | Out-Null
$taskKeyFile = Join-Path $taskData 'google-token.key'
if (-not (Test-Path -LiteralPath $taskKeyFile)) {
    $taskBytes = New-Object byte[] 32
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($taskBytes)
    [System.IO.File]::WriteAllText($taskKeyFile, [Convert]::ToBase64String($taskBytes))
}
# Secrets stay in the child process environment and ignored local files.
$taskPrevious = @{}
foreach ($taskName in @('GOOGLE_CLIENT_ID','GOOGLE_CLIENT_SECRET','GOOGLE_REDIRECT_URI','GOOGLE_TOKEN_KEY')) {
    $taskPrevious[$taskName] = [Environment]::GetEnvironmentVariable($taskName, 'Process')
}
try {
    $env:GOOGLE_CLIENT_ID = $taskCredentials.web.client_id
    $env:GOOGLE_CLIENT_SECRET = $taskCredentials.web.client_secret
    $env:GOOGLE_REDIRECT_URI = $taskRedirect
    $env:GOOGLE_TOKEN_KEY = [System.IO.File]::ReadAllText($taskKeyFile).Trim()
    Push-Location $taskRoot
    try {
        npm run calendar:build
        if ($LASTEXITCODE -ne 0) { throw 'Elm build failed.' }
        Write-Host "Private calendar: http://localhost:$Port/ (register a local account, then Connections and import)"
        node scripts/calendar.mjs --addr "127.0.0.1:$Port" --db data/google-private.sqlite --import-json=
    } finally { Pop-Location }
} finally {
    foreach ($taskName in $taskPrevious.Keys) {
        [Environment]::SetEnvironmentVariable($taskName, $taskPrevious[$taskName], 'Process')
    }
}
