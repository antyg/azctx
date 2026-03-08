# azctx — Azure CLI context switcher for PowerShell 7
# Dot-source this file in $PROFILE:  . '<workspace>\.azure\azctx.ps1'
# Or from VSCode task:              . "$PSScriptRoot\azctx.ps1"

# Resolve the .azure root from this script's location
$script:AzCtxRoot = $PSScriptRoot

# Auto-discover available contexts (subdirectories containing a config file)
function Get-AzCtxContexts {
    $dirs = Get-ChildItem -LiteralPath $script:AzCtxRoot -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path -LiteralPath ([IO.Path]::Combine($_.FullName, 'config')) -PathType Leaf }
    return @($dirs | ForEach-Object { $_.Name })
}

# Default config template for new contexts
$script:AzCtxDefaultConfig = @'
[core]
output = table
collect_telemetry = no
enable_broker_on_windows = true
login_experience_v2 = on
error_recommendation = on

[logging]
enable_log_file = yes

[extension]
use_dynamic_install = no
'@

function azctx {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [string]$Context,

        [Parameter(Position = 1)]
        [string]$Name
    )

    # No argument: show current context
    if ([string]::IsNullOrEmpty($Context)) {
        if ([string]::IsNullOrEmpty($env:AZURE_CONFIG_DIR)) {
            Write-Host "  Active: (none) -- run 'azctx <name>' to select a context" -ForegroundColor Yellow
        }
        else {
            $ctxName = Split-Path -Leaf $env:AZURE_CONFIG_DIR
            $location = try { az config get defaults.location --query value --output tsv 2>$null } catch { 'unknown' }
            if ([string]::IsNullOrEmpty($location)) { $location = 'unknown' }
            Write-Host "  Active: $ctxName ($location)" -ForegroundColor Cyan
            Write-Host "  Config: $env:AZURE_CONFIG_DIR" -ForegroundColor DarkGray
        }
        return
    }

    # 'list' subcommand: show all available contexts
    if ($Context -eq 'list') {
        $contexts = Get-AzCtxContexts
        if ($contexts.Count -eq 0) {
            Write-Host "  No contexts found. Run 'azctx new <name>' to create one." -ForegroundColor Yellow
            return
        }
        Write-Host "  Available contexts:"
        foreach ($c in $contexts) {
            $dir = [IO.Path]::Combine($script:AzCtxRoot, $c)
            $marker = if ($env:AZURE_CONFIG_DIR -eq $dir) { ' *' } else { '' }
            Write-Host "    $c  (configured)$marker" -ForegroundColor Green
        }
        return
    }

    # 'clear' subcommand: unset context
    if ($Context -eq 'clear') {
        Remove-Item Env:\AZURE_CONFIG_DIR -ErrorAction SilentlyContinue
        Write-Host "  Context cleared. Azure CLI will use default ~/.azure/" -ForegroundColor Yellow
        return
    }

    # 'new' subcommand: create a new context
    if ($Context -eq 'new') {
        if ([string]::IsNullOrEmpty($Name)) {
            Write-Host "  Usage: azctx new <name>" -ForegroundColor Yellow
            Write-Host "  Creates a new tenant context with default config." -ForegroundColor DarkGray
            return
        }

        $reserved = @('list', 'clear', 'new', 'remove')
        if ($Name -in $reserved) {
            Write-Host "  Error: '$Name' is a reserved name." -ForegroundColor Red
            return
        }

        $dir = [IO.Path]::Combine($script:AzCtxRoot, $Name)
        $configFile = [IO.Path]::Combine($dir, 'config')

        if (Test-Path -LiteralPath $configFile -PathType Leaf) {
            Write-Host "  Context '$Name' already exists." -ForegroundColor Yellow
            return
        }

        if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
            New-Item -Path $dir -ItemType Directory -Force | Out-Null
        }
        Set-Content -LiteralPath $configFile -Value $script:AzCtxDefaultConfig -Encoding UTF8 -NoNewline
        Write-Host "  Created context: $Name" -ForegroundColor Green
        Write-Host "  Config: $configFile" -ForegroundColor DarkGray
        Write-Host ""
        Write-Host "  Next steps:" -ForegroundColor Cyan
        Write-Host "    azctx $Name"
        Write-Host "    az login --tenant <tenant-id>"
        return
    }

    # 'remove' subcommand: delete a context and all its data
    if ($Context -eq 'remove') {
        if ([string]::IsNullOrEmpty($Name)) {
            Write-Host "  Usage: azctx remove <name>" -ForegroundColor Yellow
            Write-Host "  Removes a tenant context and all its data (config, tokens, logs)." -ForegroundColor DarkGray
            return
        }

        $dir = [IO.Path]::Combine($script:AzCtxRoot, $Name)
        $configFile = [IO.Path]::Combine($dir, 'config')

        if (-not (Test-Path -LiteralPath $configFile -PathType Leaf)) {
            Write-Host "  Error: context '$Name' not found." -ForegroundColor Red
            return
        }

        if ($env:AZURE_CONFIG_DIR -eq $dir) {
            Write-Host "  Error: cannot remove the active context. Run 'azctx clear' first." -ForegroundColor Red
            return
        }

        Write-Host "  This will permanently delete:" -ForegroundColor Yellow
        Write-Host "    $dir" -ForegroundColor DarkGray
        Write-Host "  Including config, authentication tokens, and logs." -ForegroundColor Yellow
        $confirm = Read-Host "  Remove context '$Name'? (y/N)"
        if ($confirm -ne 'y') {
            Write-Host "  Cancelled." -ForegroundColor Yellow
            return
        }

        Remove-Item -LiteralPath $dir -Recurse -Force
        Write-Host "  Removed context: $Name" -ForegroundColor Green
        return
    }

    # Validate context name against discovered contexts
    $contexts = Get-AzCtxContexts
    if ($Context -notin $contexts) {
        Write-Host "  Error: unknown context '$Context'" -ForegroundColor Red
        if ($contexts.Count -gt 0) {
            Write-Host "  Available: $($contexts -join ', ')"
        }
        Write-Host "  Run 'azctx new $Context' to create it." -ForegroundColor DarkGray
        return
    }

    # Switch context
    $dir = [IO.Path]::Combine($script:AzCtxRoot, $Context)
    $env:AZURE_CONFIG_DIR = $dir
    Write-Host "  Switched to: $Context" -ForegroundColor Cyan
    Write-Host "  Config: $dir" -ForegroundColor DarkGray
}

# Prompt indicator function — returns $null when no context is active (no console output)
function Get-AzCtxPrompt {
    if ([string]::IsNullOrEmpty($env:AZURE_CONFIG_DIR)) {
        return $null
    }
    $name = Split-Path -Leaf $env:AZURE_CONFIG_DIR
    return "[az:$name]"
}

# PowerShell prompt integration
# Add this to your existing prompt function in $PROFILE:
#
#   function prompt {
#       $azCtx = Get-AzCtxPrompt
#       if ($azCtx) {
#           Write-Host "$azCtx " -NoNewline -ForegroundColor Cyan
#       }
#       # ... rest of your prompt ...
#       return "PS $($executionContext.SessionState.Path.CurrentLocation)$('>' * ($nestedPromptLevel + 1)) "
#   }

# Tab completion (dynamic — discovers contexts at completion time)
Register-ArgumentCompleter -CommandName 'azctx' -ParameterName 'Context' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    $contexts = Get-AzCtxContexts
    $options = @($contexts) + @('list', 'clear', 'new', 'remove')
    $options | Where-Object { $_ -like "$wordToComplete*" } | ForEach-Object {
        [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_)
    }
}

# Second-level tab completion for Name parameter (context-aware)
Register-ArgumentCompleter -CommandName 'azctx' -ParameterName 'Name' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    $subCmd = $fakeBoundParameters['Context']
    if ($subCmd -eq 'remove' -or $subCmd -eq 'new') {
        $contexts = Get-AzCtxContexts
        if ($subCmd -eq 'remove') {
            # Only offer existing contexts for removal
            $contexts | Where-Object { $_ -like "$wordToComplete*" } | ForEach-Object {
                [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_)
            }
        }
    }
}
