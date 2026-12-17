#!/usr/bin/env bash
# Uninstaller for Ubuntu Hotspot WiFi.

set -euo pipefail

INSTALL_LIB_DIR="/usr/local/lib/ubuntu-hotspot-wifi"
INSTALL_BIN_LINK="/usr/local/bin/ubuntu-hotspot"
CONFIG_DIR="/etc/ubuntu-hotspot-wifi"
RUN_DIR="/run/ubuntu-hotspot-wifi"
LOG_DIR="/var/log/ubuntu-hotspot-wifi"
LIB_DIR="/var/lib/ubuntu-hotspot-wifi"
SYSTEMD_UNIT="/etc/systemd/system/ubuntu-hotspot.service"

PURGE=0
KEEP_CONFIG=0

usage() {
    cat <<EOF
Usage: sudo ./scripts/uninstall.sh [options]

Options:
  --purge         Remove configuration, logs, and lease data without prompting
  --keep-config   Preserve configuration, logs, and lease data
  -h, --help      Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --purge) PURGE=1; shift ;;
        --keep-config) KEEP_CONFIG=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "[ERROR] Unknown option: $1" >&2; exit 1 ;;
    esac
done

if [[ "$(uname -s)" != "Linux" ]]; then
    echo "[ERROR] Uninstaller must be run on Linux." >&2
    exit 1
fi

if [[ "${EUID}" -ne 0 ]]; then
    echo "[ERROR] Please run as root (sudo ./scripts/uninstall.sh)." >&2
    exit 1
fi

# Stop active hotspot if running
if [[ -x "${INSTALL_BIN_LINK}" ]]; then
    "${INSTALL_BIN_LINK}" stop >/dev/null 2>&1 || true
fi

# Remove systemd unit
if command -v systemctl >/dev/null 2>&1 && [[ -f "${SYSTEMD_UNIT}" ]]; then
    systemctl disable ubuntu-hotspot.service >/dev/null 2>&1 || true
    rm -f "${SYSTEMD_UNIT}"
    systemctl daemon-reload || true
    echo "[INFO] Removed systemd unit ${SYSTEMD_UNIT}."
fi

# Remove installed application files
rm -f "${INSTALL_BIN_LINK}"
rm -rf "${INSTALL_LIB_DIR}" "${RUN_DIR}"
echo "[INFO] Removed application files and CLI symlink."

# Handle user configuration and logs
if [[ ${KEEP_CONFIG} -eq 1 ]]; then
    echo "[INFO] Preserved ${CONFIG_DIR}, ${LOG_DIR}, and ${LIB_DIR}."
elif [[ ${PURGE} -eq 1 ]]; then
    rm -rf "${CONFIG_DIR}" "${LOG_DIR}" "${LIB_DIR}"
    echo "[INFO] Purged configuration, logs, and lease data."
else
    read -r -p "Remove user configuration (${CONFIG_DIR}), logs (${LOG_DIR}), and leases (${LIB_DIR})? [y/N]: " ans
    if [[ "${ans}" =~ ^[Yy]$ ]]; then
        rm -rf "${CONFIG_DIR}" "${LOG_DIR}" "${LIB_DIR}"
        echo "[INFO] Removed configuration, logs, and lease data."
    else
        echo "[INFO] Preserved ${CONFIG_DIR}, ${LOG_DIR}, and ${LIB_DIR}."
    fi
fi

echo "[INFO] Ubuntu Hotspot WiFi uninstalled."
