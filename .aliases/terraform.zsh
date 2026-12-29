# Share downloaded providers across projects so `tf init` reuses them.
export TF_PLUGIN_CACHE_DIR="$HOME/.terraform.d/plugin-cache"
[[ -d "$TF_PLUGIN_CACHE_DIR" ]] || mkdir -p "$TF_PLUGIN_CACHE_DIR"

# Detect OpenTofu vs Terraform from signals OpenTofu itself produces (cwd only, no subprocesses):
#   - *.tofu / *.tofu.json files (only OpenTofu reads these)
#   - .opentofu-version pin (tofuenv)
#   - providers installed or locked from registry.opentofu.org (tofu init default)
# Anything else fall back to terraform.
function tf_bin() {
  local f
  local -a tofu_files=(*.tofu(N) *.tofu.json(N))
  if (( $#tofu_files )) || [[ -f .opentofu-version || -d .terraform/providers/registry.opentofu.org ]]; then
    echo tofu; return
  fi
  for f in .terraform.lock.hcl .tool-versions .mise.toml mise.toml; do
    [[ -f $f && "$(<$f)" == *(registry.opentofu.org|opentofu)* ]] && { echo tofu; return; }
  done
  echo terraform
}

function tf() {
  command "$(tf_bin)" "$@"
}

alias twl="tf workspace list"
alias tfa="tf apply"
alias tfp="tf plan"
alias tfi="tf init && tf providers lock -platform=darwin_arm64 -platform=linux_amd64 -platform=linux_arm64"
alias tfiu="tf init -upgrade && tf providers lock -platform=darwin_arm64 -platform=linux_amd64 -platform=linux_arm64"
alias tfia="tfi && tf apply"
alias tfip="tfi && tf plan"
alias tfo="tf output"
alias tsl="tf state list"
alias tss='tf state list | fzf --multi --bind "tab:toggle+down" | while IFS= read -r addr; do tf state show "$addr"; done'
alias tsf='tf state list | fzf --multi --bind "tab:toggle+down"'
alias tfc="tf console"
alias tfd="tf destroy"
alias tff="tf fmt"
alias tffr="tf fmt -recursive"
alias tfv="tf validate"
alias tfs="tf state"
alias tft="tf test"
alias tfsh="tf show"
# alias 'tfd!'="tf destroy -auto-approve"
# alias tfaa="tf apply -auto-approve"

# Tab completion via each binary's built-in completer (replaces oh-my-zsh terraform plugin).
autoload -U +X bashcompinit && bashcompinit
complete -o nospace -C "$(command -v terraform)" terraform
complete -o nospace -C "$(command -v tofu)" tofu
complete -o nospace -C "$(command -v terraform)" tf

function tws() {
  local workspaces
  workspaces=$(tf workspace list 2>/dev/null | sed 's/^[* ]*//') || return $?

  if [ "$#" -eq 0 ]; then
    local ws
    ws=$(printf '%s\n' "$workspaces" | fzf --prompt="workspace > ")
    if [ -z "$ws" ]; then
      return 0
    fi
    set -- "$ws"
  fi

  local workspace_name="${@: -1}"
  if ! printf '%s\n' "$workspaces" | grep -Fx -- "$workspace_name" >/dev/null; then
    echo "workspace does not exist: $workspace_name" >&2
    return 1
  fi

  unset TF_WORKSPACE
  tf workspace select "$workspace_name" >/dev/null || return $?

  if typeset -f set_aws_profile_for_env >/dev/null; then
    set_aws_profile_for_env "$workspace_name"
  fi
}

tfUnlock() {
  echo "Running tf plan..."
  lock_id=$(tf plan -no-color 2>&1 | awk '/ID:/ { gsub(/[^0-9]/, "", $0); print $0 }')
  echo "LockID: $lock_id"

  if [ -n "$lock_id" ]; then
    echo "Lock detected. Lock ID: $lock_id"
    echo "Unlocking..."
    tf force-unlock -force "$lock_id"
    echo "Unlocked"
  else
    echo "No lock ID found. Aborting."
    return 1
  fi
}

function applyAllRegions() {
  for file in regional_config/*.yaml; do
    filename=$(basename "$file" .yaml)
    tws $filename
    tfa
  done
}

function applyAllWorkspaces() {
  workspaces=($(tf workspace list | sed 's/*//g' | tr -d ' '))
  for workspace in "${workspaces[@]}"; do
    if [[ $workspace == "default" && ${#workspaces[@]} -gt 1 ]]; then
      continue
    fi
    tf workspace select $workspace
    tf apply
  done
}

function planAllWorkspaces() {
  workspaces=($(tf workspace list | sed 's/*//g' | tr -d ' '))
  for workspace in "${workspaces[@]}"; do
    if [[ $workspace == "default" && ${#workspaces[@]} -gt 1 ]]; then
      continue
    fi
    tf workspace select $workspace
    tf plan
  done
}

function checkWorkspaceLocks() {
  workspaces=($(tf workspace list | sed 's/*//g' | tr -d ' '))
  for workspace in "${workspaces[@]}"; do
    if [[ $workspace == "default" && ${#workspaces[@]} -gt 1 ]]; then
      continue
    fi
    tf workspace select $workspace
    lock_id=$(tf state pull | jq -r '.lock_id // empty')
    if [[ -n $lock_id ]]; then
      echo "Workspace $workspace is locked with Lock ID: $lock_id."
    else
      echo "Workspace $workspace is not locked."
    fi
  done
}


tf_targets() {
  local input
  input=$(pbpaste)

  local targets
  targets=$(echo "$input" \
    | grep -E '^\s+#\s+(module\.|[a-z])' \
    | grep -E '(will be|must be)' \
    | sed 's/.*# //' \
    | sed -E 's/ (will be|must be).*//' \
    | sort -u \
    | sed "s/.*/-target='&'/" \
    | tr '\n' ' ')

  if [ -z "$targets" ]; then
    echo "No resources found in clipboard."
    return 1
  fi

  echo "$targets" | pbcopy
  echo "Copied to clipboard"
}
