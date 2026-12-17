#!/usr/bin/env bash
# Installer for Ubuntu Hotspot WiFi.

set -euo pipefail

GITHUB_REPO="${HOTSPOT_GITHUB_REPO:-shahbajjamil/ubuntu-hotspot}"
GITHUB_REF="${HOTSPOT_GITHUB_REF:-main}"

if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
    SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    REPO_ROOT="$(cd -P "${SCRIPT_DIR}/.." && pwd)"
else
    SCRIPT_DIR=""
    REPO_ROOT=""
fi

# Self-bootstrap when piped via `curl ... | sudo bash`
if [[ -z "${REPO_ROOT}" || ! -d "${REPO_ROOT}/src" ]]; then
    if [[ "${EUID}" -ne 0 ]]; then
        echo "[ERROR] Please run as root (curl ... | sudo bash)." >&2
        exit 1
    fi
    for cmd in curl tar; do
        if ! command -v "${cmd}" >/dev/null 2>&1; then
            echo "[ERROR] '${cmd}' is required for remote installation." >&2
            exit 1
        fi
    done
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "${TMP_DIR}"' EXIT
    echo "[INFO] Downloading ubuntu-hotspot-wifi (${GITHUB_REF})..."
    curl -fsSL "https://github.com/${GITHUB_REPO}/archive/refs/heads/${GITHUB_REF}.tar.gz" \
        | tar -xz -C "${TMP_DIR}"
    EXTRACTED_DIR="$(find "${TMP_DIR}" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
    exec bash "${EXTRACTED_DIR}/scripts/install.sh" --yes "$@"
fi

INSTALL_LIB_DIR="/usr/local/lib/ubuntu-hotspot-wifi"
INSTALL_BIN_LINK="/usr/local/bin/ubuntu-hotspot"
CONFIG_DIR="/etc/ubuntu-hotspot-wifi"
CONFIG_FILE="${CONFIG_DIR}/config"
LOG_DIR="/var/log/ubuntu-hotspot-wifi"
LIB_DIR="/var/lib/ubuntu-hotspot-wifi"
SYSTEMD_UNIT="/etc/systemd/system/ubuntu-hotspot.service"

AUTO_YES=0
INSTALL_DEPS=1
ENABLE_SERVICE=0

usage() {
    cat <<EOF
Usage: sudo ./scripts/install.sh [options]

Options:
  -y, --yes             Non-interactive mode (accept defaults)
  --no-deps             Skip apt dependency installation
  --enable-service      Enable ubuntu-hotspot.service at boot
  -h, --help            Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -y|--yes) AUTO_YES=1; shift ;;
        --no-deps) INSTALL_DEPS=0; shift ;;
        --enable-service) ENABLE_SERVICE=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "[ERROR] Unknown option: $1" >&2; exit 1 ;;
    esac
done

if [[ "$(uname -s)" != "Linux" ]]; then
    echo "[ERROR] Ubuntu Hotspot WiFi can only be installed on Linux." >&2
    exit 1
fi

if [[ "${EUID}" -ne 0 ]]; then
    echo "[ERROR] Please run the installer as root (sudo ./scripts/install.sh)." >&2
    exit 1
fi

# Check OS
if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    source /etc/os-release
    echo "[INFO] Detected OS: ${PRETTY_NAME:-Unknown}"
    if [[ "${ID:-}" != "ubuntu" && "${ID_LIKE:-}" != *ubuntu* && "${ID_LIKE:-}" != *debian* ]]; then
        echo "[WARN] Primary target is Ubuntu/Debian. Proceeding with manual dependency check."
    fi
fi

# Check & install dependencies
check_missing_deps() {
    local missing=()
    local cmd
    for cmd in iw ip hostapd dnsmasq python3 flock sysctl; do
        command -v "${cmd}" >/dev/null 2>&1 || missing+=("${cmd}")
    done
    if ! command -v iptables >/dev/null 2>&1 && ! command -v nft >/dev/null 2>&1; then
        missing+=("iptables")
    fi
    printf '%s\n' "${missing[@]:-}"
}

if [[ ${INSTALL_DEPS} -eq 1 ]] && command -v apt-get >/dev/null 2>&1; then
    missing_list="$(check_missing_deps)"
    if [[ -n "${missing_list}" ]]; then
        echo "[INFO] Installing required packages via apt..."
        apt-get update
        apt-get install -y hostapd dnsmasq iw iproute2 iptables python3 util-linux
    else
        echo "[INFO] All required system dependencies are already installed."
    fi
else
    missing_list="$(check_missing_deps)"
    if [[ -n "${missing_list}" ]]; then
        echo "[WARN] Missing dependencies: ${missing_list//$'\n'/ }"
        echo "[WARN] Install them manually before starting the hotspot."
    fi
fi

# Install application files
echo "[INFO] Installing application files to ${INSTALL_LIB_DIR}..."
mkdir -p "${INSTALL_LIB_DIR}"
cp -a "${REPO_ROOT}/bin" "${INSTALL_LIB_DIR}/"
cp -a "${REPO_ROOT}/src" "${INSTALL_LIB_DIR}/"
cp -a "${REPO_ROOT}/config" "${INSTALL_LIB_DIR}/"
cp -a "${REPO_ROOT}/scripts" "${INSTALL_LIB_DIR}/"
cp -a "${REPO_ROOT}/systemd" "${INSTALL_LIB_DIR}/"

chmod 0755 "${INSTALL_LIB_DIR}/bin/ubuntu-hotspot"
chmod 0755 "${INSTALL_LIB_DIR}/src/monitor/devices.py"
chmod 0755 "${INSTALL_LIB_DIR}/scripts/install.sh" "${INSTALL_LIB_DIR}/scripts/uninstall.sh"

ln -sf "${INSTALL_LIB_DIR}/bin/ubuntu-hotspot" "${INSTALL_BIN_LINK}"
echo "[INFO] Linked CLI binary at ${INSTALL_BIN_LINK}"

# Create state/config/log directories
mkdir -p "${CONFIG_DIR}" "${LOG_DIR}" "${LIB_DIR}"
chmod 0700 "${CONFIG_DIR}"
chmod 0755 "${LOG_DIR}" "${LIB_DIR}"

if [[ ! -f "${CONFIG_FILE}" ]]; then
    cp "${INSTALL_LIB_DIR}/config/default.conf" "${CONFIG_FILE}"
    chmod 0600 "${CONFIG_FILE}"
    echo "[INFO] Created default configuration at ${CONFIG_FILE} (mode 0600)."
else
    echo "[INFO] Preserving existing configuration at ${CONFIG_FILE}."
fi

# Install systemd unit
if command -v systemctl >/dev/null 2>&1 && [[ -d /etc/systemd/system ]]; then
    cp "${INSTALL_LIB_DIR}/systemd/ubuntu-hotspot.service" "${SYSTEMD_UNIT}"
    chmod 0644 "${SYSTEMD_UNIT}"
    systemctl daemon-reload

    if [[ ${ENABLE_SERVICE} -eq 1 ]]; then
        systemctl enable ubuntu-hotspot.service
        echo "[INFO] Enabled ubuntu-hotspot.service at boot."
    elif [[ ${AUTO_YES} -eq 0 ]]; then
        read -r -p "Enable hotspot to start automatically at boot? [y/N]: " ans
        if [[ "${ans}" =~ ^[Yy]$ ]]; then
            systemctl enable ubuntu-hotspot.service
            echo "[INFO] Enabled ubuntu-hotspot.service at boot."
        fi
    fi
fi

cat <<EOF

Installation complete!
Next steps:
  1. Set your hotspot SSID and password:
     sudo ubuntu-hotspot config
  2. Run diagnostics:
     sudo ubuntu-hotspot doctor
  3. Start the hotspot:
     sudo ubuntu-hotspot start
EOF
