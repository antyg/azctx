# Azure CLI Multi-Tenant Configuration

Workspace-rooted Azure CLI configuration with per-tenant isolation, context switching, and prompt integration.

## Structure

```
.azure/
  <context>/config             Tenant config (one per tenant, auto-discovered)
  azctx.ps1                    PowerShell context switcher
  azctx.sh                     Bash context switcher
  setup.ps1                    First-time authentication setup
  Install-AzCtxProfile.ps1     AST-based profile installer
  .gitignore                   Ignores runtime/secret files
```

## How It Works

Each tenant subdirectory is an independent `AZURE_CONFIG_DIR`. When you run `azctx <name>`, it sets `$env:AZURE_CONFIG_DIR` to point at that subdirectory. Azure CLI then reads its config, tokens, and subscription state from there — fully isolated from other tenants.

Contexts are **auto-discovered** at runtime by scanning subdirectories for a `config` file. No hardcoded list to maintain — adding a new tenant is just `azctx new <name>`.

| Component | What It Does |
|-----------|--------------|
| `*/config` | Azure CLI INI configuration (output format, defaults, extensions) |
| `azctx` | Sets `AZURE_CONFIG_DIR`, provides status, list, new, clear, and prompt indicator |
| `AZURE_CONFIG_DIR` | Azure CLI environment variable controlling state directory |

## Quick Start

### Prerequisites

- Azure CLI 2.61.0+ (`az version`)
- PowerShell 7+ and/or Git Bash

### 1. Create your contexts

```powershell
# Dot-source azctx (or add to $PROFILE — see step 4)
. '<workspace>\.azure\azctx.ps1'

# Create contexts for each tenant you use
azctx new personal
azctx new antyg
```

### 2. Authenticate each tenant

```powershell
azctx personal
az login --tenant <tenant-id>
# Select your subscription when prompted

azctx antyg
az login --tenant <tenant-id>
# Select your subscription when prompted
```

Or run the automated setup (handles all contexts sequentially):

```powershell
& "<workspace>\.azure\setup.ps1"
```

### 3. Install shared extensions

```powershell
foreach ($ctx in Get-AzCtxContexts) {
    azctx $ctx
    az extension add --name resource-graph --yes
    az extension add --name account --yes
}
```

### 4. Install azctx into your profile

```powershell
& "<workspace>\.azure\Install-AzCtxProfile.ps1"
```

This uses AST parsing to safely inject the dot-source and prompt function into your PowerShell profile. Run it from each host you use (pwsh terminal, VSCode) — it auto-targets the correct profile.

| Flag | Effect |
|------|--------|
| `-WhatIf` | Preview changes without modifying files |
| `-Force` | Skip confirmation prompt |
| `-ProfileType` | Target a specific profile (tab-completable: `CurrentUserCurrentHost`, `CurrentUserAllHosts`, `AllUsersCurrentHost`, `AllUsersAllHosts`) |

For Bash, add to `~/.bashrc`:

```bash
source <workspace>/.azure/azctx.sh
```

### 5. Verify

```powershell
azctx list
# personal  (configured)
# antyg     (configured)
```

## Usage

### Context Switching

```powershell
azctx personal          # Switch to personal tenant
azctx antyg              # Switch to antyg tenant
azctx                    # Show active context and location
azctx list               # Show all contexts with active marker (*)
azctx clear              # Unset context (return to default ~/.azure/)
azctx remove <name>      # Remove a context (with confirmation)
```

### Creating New Contexts

```powershell
azctx new <name>         # Create a new context with default config
```

This creates a subdirectory with a default Azure CLI config file. After creating, switch to it and authenticate:

```powershell
azctx <name>
az login --tenant <tenant-id>
```

### Removing Contexts

```powershell
azctx remove <name>      # Prompts for confirmation before deleting
```

This permanently deletes the context directory including config, authentication tokens, and logs. The active context cannot be removed — run `azctx clear` first.

### Prompt Indicator

When a context is active, the prompt shows `[az:<name>]` in cyan:

```
[az:antyg] PS C:\workspace>
```

No indicator when no context is set — clean prompt, no noise.

### Tab Completion

Both `azctx` and `Install-AzCtxProfile.ps1` support tab completion for all parameters. Context names are discovered dynamically — new contexts appear in tab completion immediately.

### VSCode Tasks

Add tasks to `.vscode/tasks.json` for quick context switching via `Ctrl+Shift+P` → `Tasks: Run Task`:

```json
{
    "label": "Az: Switch to <context>",
    "type": "shell",
    "command": ". '${workspaceFolder}/.azure/azctx.ps1'; azctx <context>",
    "problemMatcher": []
}
```

## Config Defaults

Each new context is created with these default settings:

```ini
[core]
output = table                    # Human-readable default (override with --output json)
collect_telemetry = no            # Privacy
enable_broker_on_windows = true   # WAM authentication (SSO with Windows session)
login_experience_v2 = on          # Subscription selector on login
error_recommendation = on         # Helpful error suggestions

[logging]
enable_log_file = yes             # Debug logs (per-context directory)

[extension]
use_dynamic_install = no          # No runtime extension prompts (pre-install manually)
```

Add tenant-specific defaults (e.g., default resource group, location) to each context's `config` file after authentication.

## Git Tracking

The `.gitignore` protects runtime and secret files if a repository is initialised at the workspace root:

- **Tracked**: `azctx.ps1`, `azctx.sh`, `setup.ps1`, `Install-AzCtxProfile.ps1`, `.gitignore`, `README.md`
- **Ignored**: `*/config`, `msal_token_cache*`, `azureProfile.json`, `msal_http_cache*`, `logs/`, `telemetry/`, `commands/`, `*.bin`

## Troubleshooting

| Problem | Solution |
|---------|----------|
| `az: command not found` | Azure CLI not installed or not on PATH |
| `No subscriptions found` | Run `az login --tenant <id>` in the active context |
| `AADSTS50076` (MFA required) | Expected — complete MFA in browser/WAM |
| Wrong subscription | Check `azctx` shows expected context, then `az account show` |
| Extension not found | Run `az extension add --name <ext>` in the active context |
| Prompt shows no indicator | No context set — run `azctx <name>` first |
| Profile installer targets wrong host | Run from the target host (pwsh vs VSCode) or use `-ProfileType` |
| No contexts found | Run `azctx new <name>` to create your first context |
