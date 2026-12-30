#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# MyDOME - GitHub Repository Configuration
# Compatible with macOS and Linux
# ============================================================

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$SCRIPT_DIR"

SSH_DIR="$REPO_ROOT/.ssh"
SSH_KEY="$SSH_DIR/id_MyDOME-GitHub"
SSH_PUB="$SSH_KEY.pub"

GIT_USERNAME="george-oniceag"
GIT_EMAIL="george.oniceag@gmail.com"
GITIGNORE="$REPO_ROOT/.gitignore"

INSTALL_DEPENDENCIES=true
SKIP_SUBMODULES=false

usage() {
    cat <<'EOF'
Usage: ./configure-git.sh [options]

Options:
  --install-dependencies  Install missing supported development dependencies
  --skip-dependencies     Check dependencies without installing missing ones
  --skip-submodules       Do not initialize or configure Git submodules
  -h, --help              Show this help

Dependency installation is enabled by default.
EOF
}

while (($#)); do
    case "$1" in
        --install-dependencies|--install)
            INSTALL_DEPENDENCIES=true
            ;;
        --skip-dependencies)
            INSTALL_DEPENDENCIES=false
            ;;
        --skip-submodules)
            SKIP_SUBMODULES=true
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "[ERROR] Unknown option: $1"
            usage
            exit 1
            ;;
    esac
    shift
done

echo "=========================================="
echo " MyDOME GitHub Configuration"
echo "=========================================="

# ------------------------------------------------------------
# 1. Detect operating system
# ------------------------------------------------------------

OS="$(uname -s)"
ARCH="$(uname -m)"

case "$OS" in
    Darwin)
        echo "[INFO] Operating system: macOS"
        ;;
    Linux)
        echo "[INFO] Operating system: Linux"
        ;;
    *)
        echo "[ERROR] Unsupported operating system: $OS"
        exit 1
        ;;
esac

# ------------------------------------------------------------
# 2. Validate Git repository
# ------------------------------------------------------------

if ! command -v git >/dev/null 2>&1; then
    echo "[ERROR] Git is not installed."
    exit 1
fi

if ! git -C "$REPO_ROOT" rev-parse --is-inside-work-tree \
    >/dev/null 2>&1; then
    echo "[ERROR] MyDOME is not a Git repository."
    exit 1
fi

echo "[INFO] Repository: $REPO_ROOT"

# ------------------------------------------------------------
# 3. Check or install development dependencies
# ------------------------------------------------------------

MISSING_DEPENDENCIES=()

check_dependency() {
    local name="$1"
    local command_name="${2:-$1}"
    if command -v "$command_name" >/dev/null 2>&1; then
        echo "[INFO] Dependency found: $name"
    else
        echo "[WARN] Dependency missing: $name"
        MISSING_DEPENDENCIES+=("$name")
    fi
}

check_dependency "curl" curl
check_dependency "Git" git
check_dependency "Python 3" python3
check_dependency "Helm" helm
check_dependency "kubectl" kubectl
check_dependency "Kustomize" kustomize
check_dependency "Kubeconform" kubeconform
check_dependency "Flux CLI" flux
check_dependency "Ansible" ansible
check_dependency "yamllint" yamllint
check_dependency "actionlint" actionlint
check_dependency "SOPS" sops
check_dependency "age" age
check_dependency "jq" jq

if [[ "$INSTALL_DEPENDENCIES" == true ]]; then
    if [[ "$OS" == "Darwin" ]]; then
        if [[ "$ARCH" == "x86_64" ]]; then
            echo "[WARN] Intel x86_64 macOS is no longer supported by current Homebrew releases."
            echo "       MacPorts may provide supported binary packages for this machine."
        fi

        if command -v brew >/dev/null 2>&1; then
            BREW_PREFIX="$(brew --prefix 2>/dev/null || true)"
            if [[ -n "$BREW_PREFIX" ]]; then
                echo "[INFO] Homebrew prefix: $BREW_PREFIX"
            fi

            BREW_PREFIX_UNWRITABLE=false
            if [[ -n "$BREW_PREFIX" ]]; then
                for BREW_DIR in "$BREW_PREFIX" "$BREW_PREFIX/bin" "$BREW_PREFIX/libexec"; do
                    if [[ -e "$BREW_DIR" && ! -w "$BREW_DIR" ]]; then
                        BREW_PREFIX_UNWRITABLE=true
                        break
                    fi
                done
            fi

            if [[ "$BREW_PREFIX_UNWRITABLE" == true ]]; then
                echo "[WARN] The Homebrew installation is not writable by this user:"
                echo "       $BREW_PREFIX"
                echo "[INFO] Fix ownership only when you trust this Homebrew installation:"
                echo "       sudo -A chown -R \"$(id -un)\":admin \"$BREW_PREFIX\""
                echo "[INFO] Then rerun ./configure-git.sh."
                echo "[WARN] Skipping Homebrew package installation."
            else
                echo "[INFO] Installing macOS dependencies with Homebrew..."
                brew install \
                    curl git python helm kubernetes-cli kustomize kubeconform \
                    fluxcd/tap/flux ansible yamllint actionlint sops age jq openssh \
                    || echo "[WARN] One or more Homebrew packages could not be installed."
            fi

        elif command -v port >/dev/null 2>&1; then
            echo "[INFO] Installing macOS dependencies with MacPorts..."
            if command -v sudo >/dev/null 2>&1; then
                sudo -A port -N install curl git python313 helm-3 kubectl kustomize \
                    kubeconform flux ansible yamllint actionlint sops age jq openssh \
                    || echo "[WARN] One or more MacPorts packages could not be installed."
            else
                echo "[WARN] sudo is unavailable; MacPorts packages were not installed."
            fi

        else
            echo "[WARN] Neither Homebrew nor MacPorts is available."
            echo "[INFO] For Intel Macs, MacPorts is the supported fallback:"
            echo "       https://www.macports.org/install.php"
        fi

    elif command -v apt-get >/dev/null 2>&1; then
        echo "[INFO] Installing Linux dependencies with apt-get..."
        sudo -A apt-get update
        sudo -A apt-get install -y curl git openssh-client python3 python3-venv python3-pip \
            ansible yamllint jq
        echo "[WARN] Helm, kubectl, kustomize, kubeconform, Flux, actionlint, SOPS, and age"
        echo "       are not all available as guaranteed distro packages."
    else
        echo "[ERROR] Automatic dependency installation is not supported for this Linux distribution."
        exit 1
    fi

    MISSING_DEPENDENCIES=()
    check_dependency "Helm" helm
    check_dependency "kubectl" kubectl
    check_dependency "Kustomize" kustomize
    check_dependency "Kubeconform" kubeconform
    check_dependency "Flux CLI" flux
    check_dependency "Ansible" ansible
    check_dependency "yamllint" yamllint
    check_dependency "actionlint" actionlint
    check_dependency "SOPS" sops
    check_dependency "age" age
fi

if [[ ${#MISSING_DEPENDENCIES[@]} -gt 0 ]]; then
    echo "[WARN] Missing dependencies: ${MISSING_DEPENDENCIES[*]}"
    if [[ "$INSTALL_DEPENDENCIES" != true ]]; then
        echo "[INFO] Rerun with dependency installation enabled to install supported dependencies."
    fi
fi

# Install repository-specific Python and Ansible dependencies when tools are available.
if [[ "$INSTALL_DEPENDENCIES" == true ]] && command -v python3 >/dev/null 2>&1; then
    for REQUIREMENTS in \
        "$REPO_ROOT/k3s-manifests/requirements-ci.txt" \
        "$REPO_ROOT/Ansible/inventories/requirements-ci.txt"; do
        if [[ -f "$REQUIREMENTS" ]]; then
            if [[ ! -x "$REPO_ROOT/.venv/bin/python" ]]; then
                python3 -m venv "$REPO_ROOT/.venv"
            fi
            "$REPO_ROOT/.venv/bin/python" -m pip install --upgrade pip
            "$REPO_ROOT/.venv/bin/python" -m pip install --upgrade -r "$REQUIREMENTS"
        fi
    done

    if [[ -f "$REPO_ROOT/Ansible/requirements.yml" ]] && command -v ansible-galaxy >/dev/null 2>&1; then
        ansible-galaxy collection install \
            -r "$REPO_ROOT/Ansible/requirements.yml"
    fi

    if [[ -f "$GITIGNORE" ]]; then
        grep -qxF '/.venv/' "$GITIGNORE" \
            || printf '\n# MyDOME local Python environment\n/.venv/\n' >> "$GITIGNORE"
    fi
fi

# ------------------------------------------------------------
# 3. Configure SSH directory
# ------------------------------------------------------------

mkdir -p "$SSH_DIR"
chmod 700 "$SSH_DIR"

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
KNOWN_HOSTS="$HOME/.ssh/known_hosts"
touch "$KNOWN_HOSTS"
chmod 600 "$KNOWN_HOSTS"

# ------------------------------------------------------------
# 4. Validate SSH key
# ------------------------------------------------------------

if [[ ! -f "$SSH_KEY" ]]; then
    echo "[ERROR] SSH private key not found:"
    echo "        $SSH_KEY"
    exit 1
fi

chmod 600 "$SSH_KEY"

if [[ -f "$SSH_PUB" ]]; then
    chmod 644 "$SSH_PUB"
fi

echo "[INFO] SSH key found."

# ------------------------------------------------------------
# 5. Protect SSH credentials
# ------------------------------------------------------------

touch "$GITIGNORE"

if ! grep -qxF '/.ssh/' "$GITIGNORE"; then
    printf '\n# MyDOME local SSH credentials\n/.ssh/\n' \
        >> "$GITIGNORE"
fi

echo "[INFO] SSH directory excluded from Git."

# Prevent accidentally tracked SSH credentials

if git -C "$REPO_ROOT" ls-files --cached -- '.ssh/' | grep -q .; then
    echo "[ERROR] SSH credentials are already tracked by Git."
    echo "[ERROR] Remove them from the Git index before continuing:"
    echo "        git rm -r --cached .ssh"
    exit 1
fi

# ------------------------------------------------------------
# 6. Configure repository-specific SSH authentication
# ------------------------------------------------------------

SSH_COMMAND="ssh -i \"$SSH_KEY\" -o IdentitiesOnly=yes \
-o StrictHostKeyChecking=accept-new \
-o UserKnownHostsFile=\"$KNOWN_HOSTS\""

git -C "$REPO_ROOT" config --local \
    core.sshCommand "$SSH_COMMAND"

echo "[INFO] Repository SSH authentication configured."

# ------------------------------------------------------------
# 7. Configure repository-specific Git identity
# ------------------------------------------------------------

git -C "$REPO_ROOT" config --local \
    user.name "$GIT_USERNAME"

git -C "$REPO_ROOT" config --local \
    user.email "$GIT_EMAIL"

git -C "$REPO_ROOT" config --local \
    user.useConfigOnly true

echo "[INFO] Git identity configured."
echo "[INFO] Username: $GIT_USERNAME"
echo "[INFO] Email: $GIT_EMAIL"

# ------------------------------------------------------------
# 8. Initialize and configure Git submodules
# ------------------------------------------------------------

if [[ "$SKIP_SUBMODULES" == true ]]; then
    echo "[INFO] Skipping Git submodule initialization."
else
    echo "[INFO] Initializing Git submodules recursively..."
    export GIT_SSH_COMMAND="$SSH_COMMAND"
    git -C "$REPO_ROOT" submodule sync --recursive
    git -C "$REPO_ROOT" submodule update --init --recursive
    echo "[INFO] Recursive submodule initialization completed."
fi

export MYDOME_SSH_COMMAND="$SSH_COMMAND"
export MYDOME_GIT_USERNAME="$GIT_USERNAME"
export MYDOME_GIT_EMAIL="$GIT_EMAIL"

git -C "$REPO_ROOT" submodule foreach --recursive '

    git config --local \
        core.sshCommand "$MYDOME_SSH_COMMAND"

    git config --local \
        user.name "$MYDOME_GIT_USERNAME"

    git config --local \
        user.email "$MYDOME_GIT_EMAIL"

    git config --local \
        user.useConfigOnly true

'

echo "[INFO] Submodule configuration completed."

SUBMODULE_STATUS="$(git -C "$REPO_ROOT" submodule status --recursive)"
if grep -q '^-' <<< "$SUBMODULE_STATUS"; then
    echo "[WARN] Some submodules are not initialized."
    echo "       Initialize them separately, then rerun this script."
fi

# ------------------------------------------------------------
# 9. Unlock and verify SSH authentication
# ------------------------------------------------------------

if ! command -v ssh-add >/dev/null 2>&1; then
    echo "[ERROR] ssh-add is unavailable."
    exit 1
fi

if [[ -z "${SSH_AUTH_SOCK:-}" ]]; then
    if [[ -t 0 ]]; then
        echo "[INFO] Starting a local SSH agent..."
        eval "$(ssh-agent -s)"
    else
        echo "[ERROR] SSH agent is unavailable."
        echo "        Run this script in a terminal to start and unlock the key."
        exit 1
    fi
fi

if [[ ! -f "$SSH_PUB" ]] || ! ssh-add -T "$SSH_PUB" >/dev/null 2>&1; then
    if [[ ! -t 0 ]]; then
        echo "[ERROR] SSH key is not available in the agent."
        echo "        Run this script in a terminal to unlock the key."
        exit 1
    fi
    if [[ "$OS" == "Darwin" ]]; then
        ssh-add --apple-use-keychain "$SSH_KEY" || ssh-add "$SSH_KEY"
    else
        ssh-add "$SSH_KEY"
    fi
fi

SSH_STATUS=0
SSH_RESULT="$(ssh -i "$SSH_KEY" -o IdentitiesOnly=yes -o BatchMode=yes \
    -o StrictHostKeyChecking=accept-new \
    -o UserKnownHostsFile="$KNOWN_HOSTS" \
    -o ConnectTimeout=10 -T git@github.com 2>&1)" || SSH_STATUS=$?
if [[ "$SSH_STATUS" -ne 1 || "$SSH_RESULT" != *"Hi $GIT_USERNAME! You've successfully authenticated"* ]]; then
    echo "[ERROR] GitHub SSH authentication did not confirm account $GIT_USERNAME."
    echo "$SSH_RESULT"
    exit 1
fi
echo "[INFO] GitHub SSH authentication verified for $GIT_USERNAME."

# ------------------------------------------------------------
# 10. Verify configuration
# ------------------------------------------------------------

echo
echo "=========================================="
echo " Configuration Summary"
echo "=========================================="

echo "Repository: $REPO_ROOT"
echo "Operating system: $OS"
echo "Architecture: $ARCH"
echo "SSH key: $SSH_KEY"

echo
echo "Git identity:"
echo "Username: $(git -C "$REPO_ROOT" config --local --get user.name)"
echo "Email: $(git -C "$REPO_ROOT" config --local --get user.email)"

echo
echo "Git SSH command:"
git -C "$REPO_ROOT" config --local --get core.sshCommand

echo
echo "Git status:"
git -C "$REPO_ROOT" status --short

echo
echo "[SUCCESS] MyDOME configuration completed."