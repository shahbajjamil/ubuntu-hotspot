#!/usr/bin/env bash
# Root-level installer wrapper for shorter one-line installation.

set -euo pipefail

GITHUB_REPO="${HOTSPOT_GITHUB_REPO:-shahbajjamil/ubuntu-hotspot}"
GITHUB_REF="${HOTSPOT_GITHUB_REF:-main}"

if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
    ROOT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
else
    ROOT_DIR=""
fi

if [[ -n "${ROOT_DIR}" && -f "${ROOT_DIR}/scripts/install.sh" ]]; then
    exec bash "${ROOT_DIR}/scripts/install.sh" "$@"
fi

if [[ "${EUID}" -ne 0 ]]; then
    echo "[ERROR] Please run as root (curl ... | sudo bash)." >&2
    exit 1
fi

for cmd in curl tar; do
    command -v "${cmd}" >/dev/null 2>&1 || { echo "[ERROR] '${cmd}' is required." >&2; exit 1; }
done

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

echo "[INFO] Downloading ubuntu-hotspot-wifi (${GITHUB_REF})..."
curl -fsSL "https://github.com/${GITHUB_REPO}/archive/refs/heads/${GITHUB_REF}.tar.gz" \
    | tar -xz -C "${TMP_DIR}"
EXTRACTED_DIR="$(find "${TMP_DIR}" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
exec bash "${EXTRACTED_DIR}/scripts/install.sh" --yes "$@"
