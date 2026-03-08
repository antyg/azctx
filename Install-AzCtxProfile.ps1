#Requires -Version 7.0
<#
.SYNOPSIS
    AST-based profile installer for azctx — Azure CLI context switcher.

.DESCRIPTION
    Discovers all PowerShell profile types, analyses each with AST parsing,
    and injects azctx dot-source + prompt integration idempotently.

    Handles three scenarios:
      1. No profile exists        → creates one with dot-source + prompt function
      2. Profile has no prompt fn  → appends dot-source + prompt function
      3. Profile has prompt fn     → appends dot-source + injects indicator into existing prompt body

.PARAMETER ProfileType
    Which profile to target. Defaults to CurrentUserCurrentHost.

.PARAMETER Force
    Skip confirmation prompt and apply changes immediately.

.PARAMETER WhatIf
    Show what would be changed without modifying any files.

.EXAMPLE
    .\Install-AzCtxProfile.ps1
    # Interactive — shows discovery, preview, then asks to proceed

.EXAMPLE
    .\Install-AzCtxProfile.ps1 -WhatIf
    # Dry-run — shows what would change without modifying files

.EXAMPLE
    .\Install-AzCtxProfile.ps1 -ProfileType CurrentUserAllHosts -Force
    # Targets AllHosts profile, skips confirmation
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateSet('CurrentUserCurrentHost', 'CurrentUserAllHosts', 'AllUsersCurrentHost', 'AllUsersAllHosts')]
    [string]$ProfileType = 'CurrentUserCurrentHost',

    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$azctxSource = [IO.Path]::Combine($PSScriptRoot, 'azctx.ps1')

# --- Phase 1: Profile Discovery ---

Write-Host "`n=== azctx Profile Installer ===" -ForegroundColor Cyan
Write-Host "Source: $azctxSource`n"

$profilePaths = [ordered]@{
    CurrentUserCurrentHost = $PROFILE.CurrentUserCurrentHost
    CurrentUserAllHosts    = $PROFILE.CurrentUserAllHosts
    AllUsersCurrentHost    = $PROFILE.AllUsersCurrentHost
    AllUsersAllHosts       = $PROFILE.AllUsersAllHosts
}

Write-Host "  Profile Discovery:" -ForegroundColor Yellow
foreach ($entry in $profilePaths.GetEnumerator()) {
    $exists = Test-Path -LiteralPath $entry.Value -PathType Leaf
    $marker = if ($entry.Key -eq $ProfileType) { ' <-- target' } else { '' }
    if ($exists) {
        Write-Host "    [exists]  $($entry.Key): $($entry.Value)$marker" -ForegroundColor Green
    }
    else {
        Write-Host "    [absent]  $($entry.Key): $($entry.Value)$marker" -ForegroundColor DarkGray
    }
}

$targetPath = $profilePaths[$ProfileType]
Write-Host "`n  Target: $targetPath" -ForegroundColor Cyan

# --- Phase 2: AST Analysis ---

$profileExists = Test-Path -LiteralPath $targetPath -PathType Leaf
$content = ''
$hasDotSource = $false
$hasPromptFn = $false
$promptFnAst = $null

if ($profileExists) {
    $content = Get-Content -LiteralPath $targetPath -Raw
    if ([string]::IsNullOrWhiteSpace($content)) {
        $content = ''
    }

    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($content, [ref]$tokens, [ref]$parseErrors)

    if ($parseErrors.Count -gt 0) {
        Write-Host "`n  WARNING: Profile has $($parseErrors.Count) parse error(s):" -ForegroundColor Red
        foreach ($err in $parseErrors) {
            Write-Host "    Line $($err.Extent.StartLineNumber): $($err.Message)" -ForegroundColor Red
        }
        Write-Host "  Aborting — fix parse errors before running this installer." -ForegroundColor Red
        exit 1
    }

    # Check for existing azctx dot-source
    $dotSourceCmds = $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.CommandAst] -and
        $node.InvocationOperator -eq 'Dot'
    }, $true)

    foreach ($cmd in $dotSourceCmds) {
        if ($cmd.Extent.Text -match 'azctx\.ps1') {
            $hasDotSource = $true
            break
        }
    }

    # Check for existing prompt function
    $promptFunctions = $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $node.Name -eq 'prompt'
    }, $true)

    if ($promptFunctions.Count -gt 0) {
        $hasPromptFn = $true
        $promptFnAst = $promptFunctions | Select-Object -First 1
    }

    # Check if prompt already has azctx integration
    $promptHasAzCtx = $false
    if ($hasPromptFn) {
        $promptBody = $promptFnAst.Body.Extent.Text
        if ($promptBody -match 'Get-AzCtxPrompt') {
            $promptHasAzCtx = $true
        }
    }

    Write-Host "`n  AST Analysis:" -ForegroundColor Yellow
    Write-Host "    Profile exists:          yes"
    Write-Host "    Parse errors:            0" -ForegroundColor Green
    Write-Host "    azctx dot-source found:  $(if ($hasDotSource) { 'yes (will skip)' } else { 'no (will add)' })"
    Write-Host "    prompt function found:   $(if ($hasPromptFn) { 'yes' } else { 'no' })"
    if ($hasPromptFn) {
        Write-Host "    prompt has azctx:        $(if ($promptHasAzCtx) { 'yes (will skip)' } else { 'no (will inject)' })"
    }
}
else {
    Write-Host "`n  AST Analysis:" -ForegroundColor Yellow
    Write-Host "    Profile exists:          no (will create)" -ForegroundColor DarkGray
}

# --- Phase 3: Determine Actions ---

$actions = @()

if (-not $hasDotSource) {
    $actions += 'add-dotsource'
}

if (-not $hasPromptFn) {
    $actions += 'add-prompt'
}
elseif ($hasPromptFn -and -not $promptHasAzCtx) {
    $actions += 'inject-prompt'
}

if ($actions.Count -eq 0) {
    Write-Host "`n  Nothing to do — azctx is already fully integrated." -ForegroundColor Green
    exit 0
}

# --- Phase 4: Build Injection ---

# Dot-source snippet
$dotSourceSnippet = @"

# Azure CLI context switcher (azctx)
. '$azctxSource'
"@

# New prompt function (used when no prompt exists)
$newPromptSnippet = @"

# Prompt with Azure context indicator (active contexts only)
function prompt {
    `$azCtx = Get-AzCtxPrompt
    if (`$azCtx) {
        Write-Host "`$azCtx " -NoNewline -ForegroundColor Cyan
    }
    return "PS `$(`$executionContext.SessionState.Path.CurrentLocation)`$('>' * (`$nestedPromptLevel + 1)) "
}
"@

# Injection snippet for existing prompt (inserted at start of function body)
$injectSnippet = @"

    # Azure CLI context indicator (azctx)
    `$azCtx = Get-AzCtxPrompt
    if (`$azCtx) {
        Write-Host "`$azCtx " -NoNewline -ForegroundColor Cyan
    }
"@

# Build the new content
$newContent = $content

if ($actions -contains 'inject-prompt') {
    # Find the opening brace of the prompt function body and inject after it
    $bodyText = $promptFnAst.Body.Extent.Text
    $bodyStart = $promptFnAst.Body.Extent.StartOffset

    # The body extent includes { and }. Insert after the opening {
    $insertPos = $bodyStart + 1
    $newContent = $newContent.Insert($insertPos, $injectSnippet)
}

if ($actions -contains 'add-dotsource') {
    # Append dot-source (trim trailing whitespace, add clean ending)
    $newContent = $newContent.TrimEnd() + "`n" + $dotSourceSnippet
}

if ($actions -contains 'add-prompt') {
    $newContent = $newContent.TrimEnd() + "`n" + $newPromptSnippet
}

# Ensure file ends with a newline
$newContent = $newContent.TrimEnd() + "`n"

# --- Phase 5: Preview ---

Write-Host "`n  Planned actions:" -ForegroundColor Yellow
foreach ($action in $actions) {
    switch ($action) {
        'add-dotsource'  { Write-Host "    + Append azctx dot-source line" -ForegroundColor Green }
        'add-prompt'     { Write-Host "    + Append new prompt function with azctx indicator" -ForegroundColor Green }
        'inject-prompt'  { Write-Host "    ~ Inject azctx indicator into existing prompt function" -ForegroundColor Yellow }
    }
}

Write-Host "`n  Preview of additions:" -ForegroundColor Yellow
Write-Host "  ─────────────────────────────────────────" -ForegroundColor DarkGray

if ($actions -contains 'add-dotsource') {
    Write-Host $dotSourceSnippet -ForegroundColor DarkCyan
}
if ($actions -contains 'add-prompt') {
    Write-Host $newPromptSnippet -ForegroundColor DarkCyan
}
if ($actions -contains 'inject-prompt') {
    Write-Host "  (injected at start of existing prompt function body):" -ForegroundColor DarkGray
    Write-Host $injectSnippet -ForegroundColor DarkCyan
}

Write-Host "  ─────────────────────────────────────────" -ForegroundColor DarkGray

# --- Phase 6: Apply ---

if ($WhatIfPreference) {
    Write-Host "`n  WhatIf: No changes made." -ForegroundColor Yellow
    exit 0
}

if (-not $Force) {
    Write-Host ""
    $confirm = Read-Host "  Apply changes to $targetPath? (y/N)"
    if ($confirm -ne 'y') {
        Write-Host "  Cancelled." -ForegroundColor Yellow
        exit 0
    }
}

# Ensure parent directory exists
$parentDir = Split-Path -Parent $targetPath
if (-not (Test-Path -LiteralPath $parentDir -PathType Container)) {
    New-Item -Path $parentDir -ItemType Directory -Force | Out-Null
    Write-Host "  Created directory: $parentDir" -ForegroundColor Green
}

# Validate the new content parses cleanly before writing
$validateTokens = $null
$validateErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseInput($newContent, [ref]$validateTokens, [ref]$validateErrors)

if ($validateErrors.Count -gt 0) {
    Write-Host "`n  ERROR: Generated content has parse errors — aborting to protect your profile:" -ForegroundColor Red
    foreach ($err in $validateErrors) {
        Write-Host "    Line $($err.Extent.StartLineNumber): $($err.Message)" -ForegroundColor Red
    }
    exit 1
}

# Write the modified profile
Set-Content -LiteralPath $targetPath -Value $newContent -Encoding UTF8 -NoNewline
Write-Host "`n  Profile updated: $targetPath" -ForegroundColor Green

# Final validation — re-parse the written file
$finalTokens = $null
$finalErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($targetPath, [ref]$finalTokens, [ref]$finalErrors)

if ($finalErrors.Count -eq 0) {
    Write-Host "  Post-write validation: PASS (0 parse errors)" -ForegroundColor Green
}
else {
    Write-Host "  Post-write validation: FAIL ($($finalErrors.Count) parse errors)" -ForegroundColor Red
    foreach ($err in $finalErrors) {
        Write-Host "    Line $($err.Extent.StartLineNumber): $($err.Message)" -ForegroundColor Red
    }
}

Write-Host "`n  Reload your profile to activate:" -ForegroundColor Cyan
Write-Host "    . `$PROFILE`n"
