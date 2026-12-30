#!/bin/sh
set -eu

script_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)

has_python() {
    command -v python3 >/dev/null 2>&1 &&
        python3 -c 'import sys; sys.exit(sys.version_info < (3, 8))' >/dev/null 2>&1
}

if ! has_python; then
    case "$(uname -s)" in
        Darwin)
            command -v brew >/dev/null 2>&1 || { echo "Install Homebrew first." >&2; exit 1; }
            echo "Python 3.8 or newer is missing. Install it using Homebrew?"
            ;;
        Linux)
            if [ ! -r /etc/os-release ] || ! grep -Eq '^ID="?ubuntu"?$' /etc/os-release; then
                echo "Only Ubuntu Linux is supported." >&2
                exit 1
            fi
            command -v apt-get >/dev/null 2>&1 || { echo "apt-get is required." >&2; exit 1; }
            echo "Python 3.8 or newer is missing. Install it using apt (may require sudo)?"
            ;;
        *)
            echo "Unsupported platform; use macOS or Ubuntu." >&2
            exit 1
            ;;
    esac
    printf 'Install Python? [y/N]: '
    if ! read -r answer; then
        echo "Input closed; Python installation cancelled." >&2
        exit 1
    fi
    case "$answer" in y|Y|yes|YES|Yes) ;; *) echo "Python installation declined." >&2; exit 1;; esac
    case "$(uname -s)" in
        Darwin) brew install python ;;
        Linux)
            if [ "$(id -u)" -eq 0 ]; then
                apt-get update
                apt-get install -y python3
            else
                command -v sudo >/dev/null 2>&1 || { echo "sudo is required." >&2; exit 1; }
                sudo apt-get update
                sudo apt-get install -y python3
            fi
            ;;
    esac
    has_python || { echo "Python 3.8 or newer is not on PATH; restart the terminal and retry." >&2; exit 1; }
fi

exec python3 "$script_dir/issue-device-certificate.py" "$@"
