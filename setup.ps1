# Azure CLI Multi-Tenant Setup Script
# Run once to initialise all tenant contexts with authentication.
#
# Usage:
#   pwsh -NoProfile -File <workspace>\.azure\setup.ps1
#
# Prerequisites:
#   - Azure CLI 2.61.0+ installed
#   - Contexts created with 'azctx new <name>' before running this script
#   - This script must be run interactively (WAM/browser auth)

$ErrorActionPreference = 'Stop'
$azureRoot = $PSScriptRoot

Write-Host "`n=== Azure CLI Multi-Tenant Setup ===" -ForegroundColor Cyan
Write-Host "Root: $azureRoot`n"

# Verify az CLI is available
try {
    $version = az version --output json 2>$null | ConvertFrom-Json
    Write-Host "  Azure CLI version: $($version.'azure-cli')" -ForegroundColor Green
}
catch {
    Write-Host "  ERROR: Azure CLI not found. Install from https://aka.ms/installazurecli" -ForegroundColor Red
    exit 1
}

# Load azctx
. ([IO.Path]::Combine($azureRoot, 'azctx.ps1'))

# Discover all contexts
$contexts = Get-AzCtxContexts
if ($contexts.Count -eq 0) {
    Write-Host "`n  No contexts found. Create at least one first:" -ForegroundColor Yellow
    Write-Host "    azctx new personal" -ForegroundColor Cyan
    Write-Host "    azctx new antyg" -ForegroundColor Cyan
    exit 0
}

Write-Host "`n  Found $($contexts.Count) context(s): $($contexts -join ', ')`n" -ForegroundColor Cyan

# Authenticate each context
foreach ($ctx in $contexts) {
    Write-Host "--- $ctx ---" -ForegroundColor Yellow
    azctx $ctx
    Write-Host "  Authenticating... (follow the browser/WAM prompt)" -ForegroundColor Cyan
    Write-Host "  Tip: use 'az login --tenant <tenant-id>' to target a specific tenant" -ForegroundColor DarkGray
    az login
    Write-Host "  Done.`n" -ForegroundColor Green
}

# Install shared extensions
Write-Host "--- Installing shared extensions ---" -ForegroundColor Yellow
$extensions = @('resource-graph', 'account')
foreach ($ctx in $contexts) {
    azctx $ctx
    foreach ($ext in $extensions) {
        Write-Host "  [$ctx] Installing $ext..." -ForegroundColor DarkGray
        az extension add --name $ext --yes 2>$null
    }
}

# Verify
Write-Host "`n--- Verification ---" -ForegroundColor Cyan
azctx list

Write-Host "`nSetup complete. Use 'azctx <name>' to switch contexts." -ForegroundColor Green
Write-Host "Run Install-AzCtxProfile.ps1 to add azctx to your PowerShell profile.`n"
