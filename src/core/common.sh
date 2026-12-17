#!/usr/bin/env bash
# Shared constants, logging, locking, state persistence, and PID helpers.

if [[ -n "${_UBUNTU_HOTSPOT_COMMON_SH:-}" ]]; then
    return 0
fi
readonly _UBUNTU_HOTSPOT_COMMON_SH=1

# shellcheck disable=SC2034
readonly HOTSPOT_VERSION="0.1.0"
# shellcheck disable=SC2034
readonly HOTSPOT_APP_NAME="ubuntu-hotspot"

HOTSPOT_CONFIG_DIR="${HOTSPOT_CONFIG_DIR:-/etc/ubuntu-hotspot-wifi}"
HOTSPOT_CONFIG_FILE="${HOTSPOT_CONFIG_FILE:-${HOTSPOT_CONFIG_DIR}/config}"
HOTSPOT_RUN_DIR="${HOTSPOT_RUN_DIR:-/run/ubuntu-hotspot-wifi}"
HOTSPOT_LOG_DIR="${HOTSPOT_LOG_DIR:-/var/log/ubuntu-hotspot-wifi}"
HOTSPOT_LIB_DIR="${HOTSPOT_LIB_DIR:-/var/lib/ubuntu-hotspot-wifi}"

HOTSPOT_STATE_FILE="${HOTSPOT_STATE_FILE:-${HOTSPOT_RUN_DIR}/state.env}"
HOTSPOT_LOCK_FILE="${HOTSPOT_LOCK_FILE:-${HOTSPOT_RUN_DIR}/lock}"
HOTSPOT_LOG_FILE="${HOTSPOT_LOG_FILE:-${HOTSPOT_LOG_DIR}/ubuntu-hotspot.log}"
HOTSPOT_HOSTAPD_CONF="${HOTSPOT_HOSTAPD_CONF:-${HOTSPOT_RUN_DIR}/hostapd.conf}"
HOTSPOT_HOSTAPD_PID="${HOTSPOT_HOSTAPD_PID:-${HOTSPOT_RUN_DIR}/hostapd.pid}"
HOTSPOT_HOSTAPD_LOG="${HOTSPOT_HOSTAPD_LOG:-${HOTSPOT_LOG_DIR}/hostapd.log}"
HOTSPOT_DNSMASQ_CONF="${HOTSPOT_DNSMASQ_CONF:-${HOTSPOT_RUN_DIR}/dnsmasq.conf}"
HOTSPOT_DNSMASQ_PID="${HOTSPOT_DNSMASQ_PID:-${HOTSPOT_RUN_DIR}/dnsmasq.pid}"
HOTSPOT_DNSMASQ_LOG="${HOTSPOT_DNSMASQ_LOG:-${HOTSPOT_LOG_DIR}/dnsmasq.log}"
HOTSPOT_DNSMASQ_LEASES="${HOTSPOT_DNSMASQ_LEASES:-${HOTSPOT_LIB_DIR}/dnsmasq.leases}"

_log_write() {
    local level="$1"
    shift
    local msg="$*"
    local ts
    ts="$(date '+%Y-%m-%d %H:%M:%S')"
    if [[ -d "${HOTSPOT_LOG_DIR}" && -w "${HOTSPOT_LOG_DIR}" ]] || [[ -w "${HOTSPOT_LOG_FILE}" ]]; then
        printf '[%s] [%s] %s\n' "${ts}" "${level}" "${msg}" >> "${HOTSPOT_LOG_FILE}" 2>/dev/null || true
    fi
}

log_info() {
    _log_write "INFO" "$*"
    printf '[INFO] %s\n' "$*"
}

log_warn() {
    _log_write "WARN" "$*"
    printf '[WARN] %s\n' "$*" >&2
}

log_error() {
    _log_write "ERROR" "$*"
    printf '[ERROR] %s\n' "$*" >&2
}

die() {
    log_error "$*"
    exit 1
}

ensure_runtime_dirs() {
    mkdir -p "${HOTSPOT_RUN_DIR}" "${HOTSPOT_LOG_DIR}" "${HOTSPOT_LIB_DIR}"
    chmod 0755 "${HOTSPOT_RUN_DIR}" "${HOTSPOT_LOG_DIR}" "${HOTSPOT_LIB_DIR}"
    if [[ ! -d "${HOTSPOT_CONFIG_DIR}" ]]; then
        mkdir -p "${HOTSPOT_CONFIG_DIR}"
        chmod 0700 "${HOTSPOT_CONFIG_DIR}"
    fi
}

require_linux() {
    if [[ "$(uname -s)" != "Linux" ]]; then
        die "Ubuntu Hotspot WiFi requires Linux (detected: $(uname -s))."
    fi
}

require_root() {
    if [[ "${EUID}" -ne 0 ]]; then
        die "This command requires root privileges. Run with sudo."
    fi
}

acquire_lock() {
    ensure_runtime_dirs
    exec 9>"${HOTSPOT_LOCK_FILE}"
    if ! flock -n 9; then
        die "Another ubuntu-hotspot operation is already in progress (lock: ${HOTSPOT_LOCK_FILE})."
    fi
}

release_lock() {
    exec 9>&- 2>/dev/null || true
}

atomic_write_file() {
    local dest="$1"
    local mode="${2:-0644}"
    local parent
    parent="$(dirname "${dest}")"
    mkdir -p "${parent}"
    local tmp
    tmp="$(mktemp "${parent}/.tmp.XXXXXX")"
    cat > "${tmp}"
    chmod "${mode}" "${tmp}"
    mv -f "${tmp}" "${dest}"
}

state_init() {
    ensure_runtime_dirs
    : > "${HOTSPOT_STATE_FILE}"
    chmod 0600 "${HOTSPOT_STATE_FILE}"
}

state_set() {
    local key="$1"
    local val="$2"
    ensure_runtime_dirs
    touch "${HOTSPOT_STATE_FILE}"
    chmod 0600 "${HOTSPOT_STATE_FILE}"

    local tmp
    tmp="$(mktemp "${HOTSPOT_RUN_DIR}/.state.XXXXXX")"
    if [[ -s "${HOTSPOT_STATE_FILE}" ]]; then
        grep -v "^${key}=" "${HOTSPOT_STATE_FILE}" > "${tmp}" || true
    fi
    printf '%s=%q\n' "${key}" "${val}" >> "${tmp}"
    chmod 0600 "${tmp}"
    mv -f "${tmp}" "${HOTSPOT_STATE_FILE}"
}

state_get() {
    local key="$1"
    local default="${2:-}"
    if [[ ! -f "${HOTSPOT_STATE_FILE}" ]]; then
        printf '%s' "${default}"
        return 0
    fi
    local line
    line="$(grep "^${key}=" "${HOTSPOT_STATE_FILE}" | tail -n 1 || true)"
    if [[ -z "${line}" ]]; then
        printf '%s' "${default}"
        return 0
    fi
    local raw="${line#*=}"
    # Safely evaluate %q-quoted value
    eval "printf '%s' ${raw}"
}

state_clear() {
    rm -f "${HOTSPOT_STATE_FILE}"
}

read_pid_file() {
    local pid_file="$1"
    if [[ -f "${pid_file}" ]]; then
        tr -d '[:space:]' < "${pid_file}" 2>/dev/null || true
    fi
}

is_pid_running() {
    local pid="$1"
    local expected_comm="${2:-}"

    if [[ -z "${pid}" || ! "${pid}" =~ ^[0-9]+$ ]]; then
        return 1
    fi
    if ! kill -0 "${pid}" 2>/dev/null; then
        return 1
    fi
    if [[ -n "${expected_comm}" && -r "/proc/${pid}/comm" ]]; then
        local actual_comm
        actual_comm="$(tr -d '[:space:]' < "/proc/${pid}/comm" 2>/dev/null || true)"
        if [[ -n "${actual_comm}" && "${actual_comm}" != "${expected_comm}" ]]; then
            return 1
        fi
    fi
    return 0
}

safe_kill_pid() {
    local pid="$1"
    local expected_comm="$2"
    local timeout_sec="${3:-5}"

    if ! is_pid_running "${pid}" "${expected_comm}"; then
        return 0
    fi

    kill -TERM "${pid}" 2>/dev/null || true
    local waited=0
    local max_ticks=$((timeout_sec * 4))
    while [[ ${waited} -lt ${max_ticks} ]]; do
        if ! is_pid_running "${pid}" "${expected_comm}"; then
            return 0
        fi
        sleep 0.25
        waited=$((waited + 1))
    done

    if is_pid_running "${pid}" "${expected_comm}"; then
        log_warn "Process ${expected_comm} (PID ${pid}) did not exit on SIGTERM; sending SIGKILL."
        kill -KILL "${pid}" 2>/dev/null || true
        sleep 0.2
    fi
}

load_runtime_config() {
    local default_conf="${HOTSPOT_ROOT_DIR:-}/config/default.conf"
    if [[ -f "${default_conf}" ]]; then
        # shellcheck disable=SC1090
        source "${default_conf}"
    fi
    if [[ -f "${HOTSPOT_CONFIG_FILE}" ]]; then
        # shellcheck disable=SC1090
        source "${HOTSPOT_CONFIG_FILE}"
    fi
}
