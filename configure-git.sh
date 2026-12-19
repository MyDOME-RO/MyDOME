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

echo "=========================================="
echo " MyDOME GitHub Configuration"
echo "=========================================="

# ------------------------------------------------------------
# 1. Detect operating system
# ------------------------------------------------------------

OS="$(uname -s)"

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
# 3. Configure SSH directory
# ------------------------------------------------------------

mkdir -p "$SSH_DIR"
chmod 700 "$SSH_DIR"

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

GITIGNORE="$REPO_ROOT/.gitignore"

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

SSH_COMMAND="ssh -i \"$SSH_KEY\" -o IdentitiesOnly=yes"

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
# 8. Configure initialized Git submodules
# ------------------------------------------------------------

echo "[INFO] Configuring initialized Git submodules..."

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

if ! command -v ssh-add >/dev/null 2>&1 || [[ -z "${SSH_AUTH_SOCK:-}" ]]; then
    echo "[ERROR] SSH agent is unavailable. Start an agent and rerun this script."
    exit 1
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