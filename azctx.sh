#!/usr/bin/env bash
# azctx — Azure CLI context switcher for Bash
# Source this file in ~/.bashrc:  source <workspace>/.azure/azctx.sh

# Resolve the .azure root from this script's location
_AZCTX_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Auto-discover available contexts (subdirectories containing a config file)
_azctx_contexts() {
    for dir in "$_AZCTX_ROOT"/*/; do
        [[ -d "$dir" ]] || continue
        if [[ -f "${dir}config" ]]; then
            basename "$dir"
        fi
    done
}

# Default config template for new contexts
_AZCTX_DEFAULT_CONFIG='[core]
output = table
collect_telemetry = no
enable_broker_on_windows = true
login_experience_v2 = on
error_recommendation = on

[logging]
enable_log_file = yes

[extension]
use_dynamic_install = no'

azctx() {
    local ctx="$1"
    local name="$2"

    # No argument: show current context
    if [[ -z "$ctx" ]]; then
        if [[ -z "$AZURE_CONFIG_DIR" ]]; then
            echo "  Active: (none) -- run 'azctx <name>' to select a context"
        else
            local cname
            cname=$(basename "$AZURE_CONFIG_DIR")
            local location
            location=$(az config get defaults.location --query value --output tsv 2>/dev/null || true)
            [[ -z "$location" ]] && location="unknown"
            echo "  Active: $cname ($location)"
            echo "  Config: $AZURE_CONFIG_DIR"
        fi
        return 0
    fi

    # 'list' subcommand: show all available contexts
    if [[ "$ctx" == "list" ]]; then
        local found=false
        for dir in "$_AZCTX_ROOT"/*/; do
            [[ -d "$dir" ]] || continue
            [[ -f "${dir}config" ]] || continue
            if [[ "$found" == "false" ]]; then
                echo "  Available contexts:"
                found=true
            fi
            local c
            c=$(basename "$dir")
            if [[ "$AZURE_CONFIG_DIR" == "${_AZCTX_ROOT}/${c}" ]]; then
                echo "    $c  (configured) *"
            else
                echo "    $c  (configured)"
            fi
        done
        if [[ "$found" == "false" ]]; then
            echo "  No contexts found. Run 'azctx new <name>' to create one."
        fi
        return 0
    fi

    # 'clear' subcommand: unset context
    if [[ "$ctx" == "clear" ]]; then
        unset AZURE_CONFIG_DIR
        echo "  Context cleared. Azure CLI will use default ~/.azure/"
        return 0
    fi

    # 'new' subcommand: create a new context
    if [[ "$ctx" == "new" ]]; then
        if [[ -z "$name" ]]; then
            echo "  Usage: azctx new <name>"
            echo "  Creates a new tenant context with default config."
            return 1
        fi

        # Reserved name check
        if [[ "$name" == "list" || "$name" == "clear" || "$name" == "new" || "$name" == "remove" ]]; then
            echo "  Error: '$name' is a reserved name."
            return 1
        fi

        local dir="${_AZCTX_ROOT}/${name}"
        local config_file="${dir}/config"

        if [[ -f "$config_file" ]]; then
            echo "  Context '$name' already exists."
            return 1
        fi

        mkdir -p "$dir"
        printf '%s\n' "$_AZCTX_DEFAULT_CONFIG" > "$config_file"
        echo "  Created context: $name"
        echo "  Config: $config_file"
        echo ""
        echo "  Next steps:"
        echo "    azctx $name"
        echo "    az login --tenant <tenant-id>"
        return 0
    fi

    # 'remove' subcommand: delete a context and all its data
    if [[ "$ctx" == "remove" ]]; then
        if [[ -z "$name" ]]; then
            echo "  Usage: azctx remove <name>"
            echo "  Removes a tenant context and all its data (config, tokens, logs)."
            return 1
        fi

        local dir="${_AZCTX_ROOT}/${name}"
        if [[ ! -f "${dir}/config" ]]; then
            echo "  Error: context '$name' not found."
            return 1
        fi

        if [[ "$AZURE_CONFIG_DIR" == "$dir" ]]; then
            echo "  Error: cannot remove the active context. Run 'azctx clear' first."
            return 1
        fi

        echo "  This will permanently delete:"
        echo "    $dir"
        echo "  Including config, authentication tokens, and logs."
        read -rp "  Remove context '$name'? (y/N) " confirm
        if [[ "$confirm" != "y" ]]; then
            echo "  Cancelled."
            return 0
        fi

        rm -rf "$dir"
        echo "  Removed context: $name"
        return 0
    fi

    # Validate context name against discovered contexts
    local valid=false
    for dir in "$_AZCTX_ROOT"/*/; do
        [[ -d "$dir" ]] || continue
        [[ -f "${dir}config" ]] || continue
        if [[ "$(basename "$dir")" == "$ctx" ]]; then
            valid=true
            break
        fi
    done

    if [[ "$valid" != "true" ]]; then
        echo "  Error: unknown context '$ctx'"
        local available
        available=$(_azctx_contexts | tr '\n' ', ' | sed 's/,$//')
        if [[ -n "$available" ]]; then
            echo "  Available: $available"
        fi
        echo "  Run 'azctx new $ctx' to create it."
        return 1
    fi

    # Switch context
    export AZURE_CONFIG_DIR="${_AZCTX_ROOT}/${ctx}"
    echo "  Switched to: $ctx"
    echo "  Config: $AZURE_CONFIG_DIR"
}

# Prompt indicator function — returns empty when no context is active
_azctx_prompt() {
    if [[ -n "$AZURE_CONFIG_DIR" ]]; then
        local name
        name=$(basename "$AZURE_CONFIG_DIR")
        echo "[az:$name]"
    fi
}

# Bash prompt integration — only shows when a context is active
# Adjust colours as desired:
#   \033[0;36m = cyan (active context)
#   \033[0m    = reset
_azctx_ps1() {
    if [[ -n "$AZURE_CONFIG_DIR" ]]; then
        local name
        name=$(basename "$AZURE_CONFIG_DIR")
        printf '\033[0;36m[az:%s]\033[0m ' "$name"
    fi
}

# Uncomment the following line to enable the prompt indicator:
# PROMPT_COMMAND='PS1="$(_azctx_ps1)${PS1_BASE:-\u@\h \w \$ }"'
# Or, if using PROMPT_COMMAND already, append:
# PROMPT_COMMAND="${PROMPT_COMMAND:+$PROMPT_COMMAND; }"'PS1="$(_azctx_ps1)${PS1_BASE:-\u@\h \w \$ }"'

# Tab completion (dynamic, position-aware)
_azctx_completions() {
    local cur="${COMP_WORDS[COMP_CWORD]}"
    local prev="${COMP_WORDS[COMP_CWORD-1]}"

    # Second argument: context-aware completion for 'remove'
    if [[ "$COMP_CWORD" -eq 2 && "$prev" == "remove" ]]; then
        local contexts
        contexts=$(_azctx_contexts | tr '\n' ' ')
        COMPREPLY=($(compgen -W "$contexts" -- "$cur"))
        return
    fi

    # First argument: subcommands + discovered contexts
    if [[ "$COMP_CWORD" -eq 1 ]]; then
        local contexts
        contexts=$(_azctx_contexts | tr '\n' ' ')
        local opts="${contexts}list clear new remove"
        COMPREPLY=($(compgen -W "$opts" -- "$cur"))
    fi
}
complete -F _azctx_completions azctx
