#!/usr/bin/env bash
# Subcommand handlers for Ubuntu Hotspot WiFi CLI.

if [[ -n "${_UBUNTU_HOTSPOT_COMMANDS_SH:-}" ]]; then
    return 0
fi
readonly _UBUNTU_HOTSPOT_COMMANDS_SH=1

cmd_start() {
    require_linux
    require_root
    acquire_lock
    hotspot_start
    release_lock
}

cmd_stop() {
    require_linux
    require_root
    acquire_lock
    hotspot_stop
    release_lock
}

cmd_restart() {
    require_linux
    require_root
    acquire_lock
    hotspot_shutdown_internal 1 || true
    hotspot_start
    release_lock
}

cmd_status() {
    require_linux
    require_root
    load_runtime_config

    local h_pid d_pid h_status d_status overall
    h_pid="$(read_pid_file "${HOTSPOT_HOSTAPD_PID}")"
    d_pid="$(read_pid_file "${HOTSPOT_DNSMASQ_PID}")"

    if is_pid_running "${h_pid}" "hostapd"; then
        h_status="RUNNING (PID ${h_pid})"
    else
        h_status="STOPPED"
    fi

    if is_pid_running "${d_pid}" "dnsmasq"; then
        d_status="RUNNING (PID ${d_pid})"
    else
        d_status="STOPPED"
    fi

    local ap_iface upstream_iface channel ssid gateway security
    ap_iface="$(state_get "AP_INTERFACE" "${AP_INTERFACE:-ap0}")"
    upstream_iface="$(state_get "UPSTREAM_INTERFACE" "${UPSTREAM_INTERFACE:-auto}")"
    channel="$(state_get "CHANNEL" "${CHANNEL:-auto}")"
    ssid="$(state_get "SSID" "${SSID:-}")"
    gateway="${GATEWAY:-10.42.0.1}"
    security="$(tr '[:lower:]' '[:upper:]' <<< "${SECURITY:-wpa2}")"

    local ap_oper="DOWN"
    local connected_count=0
    if interface_exists "${ap_iface}"; then
        local iface_type
        iface_type="$(iw dev "${ap_iface}" info 2>/dev/null | awk '/type/ {print $2; exit}' || true)"
        if [[ "${iface_type}" == "AP" ]]; then
            ap_oper="UP (AP)"
        else
            ap_oper="UP (${iface_type:-unknown})"
        fi
        connected_count="$(iw dev "${ap_iface}" station dump 2>/dev/null | grep -c '^Station ' || true)"
    fi

    local ip_fwd="DISABLED"
    if [[ -r /proc/sys/net/ipv4/ip_forward ]] && [[ "$(tr -d '[:space:]' < /proc/sys/net/ipv4/ip_forward)" == "1" ]]; then
        ip_fwd="ENABLED"
    fi

    local sharing="UNAVAILABLE"
    if [[ "${h_status}" == RUNNING* && "${d_status}" == RUNNING* && "${ip_fwd}" == "ENABLED" ]]; then
        if [[ -n "${upstream_iface}" && "${upstream_iface}" != "auto" ]] && \
           ip -4 route show default dev "${upstream_iface}" 2>/dev/null | grep -q '^default'; then
            sharing="AVAILABLE"
        else
            sharing="NO UPSTREAM ROUTE"
        fi
    fi

    if [[ "${h_status}" == RUNNING* && "${d_status}" == RUNNING* ]]; then
        overall="RUNNING"
    elif [[ "${h_status}" == RUNNING* || "${d_status}" == RUNNING* ]]; then
        overall="DEGRADED"
    else
        overall="STOPPED"
    fi

    printf 'Ubuntu Hotspot WiFi Status\n\n'
    printf '  Hotspot:           %s\n' "${overall}"
    printf '  SSID:              %s\n' "${ssid}"
    printf '  AP Interface:      %s (%s)\n' "${ap_iface}" "${ap_oper}"
    printf '  Upstream:          %s\n' "${upstream_iface}"
    printf '  Gateway:           %s\n' "${gateway}"
    printf '  Channel:           %s\n' "${channel}"
    printf '  Security:          %s\n' "${security}"
    printf '  Hostapd:           %s\n' "${h_status}"
    printf '  Dnsmasq:           %s\n' "${d_status}"
    printf '  IP Forwarding:     %s\n' "${ip_fwd}"
    printf '  Connected Devices: %s\n' "${connected_count}"
    printf '  Internet Sharing:  %s\n' "${sharing}"
}

cmd_devices() {
    require_linux
    require_root
    load_runtime_config

    local monitor_py="${HOTSPOT_ROOT_DIR}/src/monitor/devices.py"
    if [[ ! -f "${monitor_py}" ]]; then
        die "Device monitor module not found at ${monitor_py}."
    fi

    local ap_iface ssid
    ap_iface="$(state_get "AP_INTERFACE" "${AP_INTERFACE:-ap0}")"
    ssid="$(state_get "SSID" "${SSID:-}")"

    exec python3 "${monitor_py}" \
        --interface "${ap_iface}" \
        --gateway "${GATEWAY:-10.42.0.1}" \
        --ssid "${ssid}" \
        --leases "${HOTSPOT_DNSMASQ_LEASES}" \
        "$@"
}

cmd_logs() {
    require_linux
    require_root

    local service="all"
    local lines=50
    local follow=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --service|-s)
                service="${2:-all}"
                shift 2
                ;;
            --lines|-n)
                lines="${2:-50}"
                shift 2
                ;;
            --follow|-f)
                follow=1
                shift
                ;;
            *)
                die "Unknown logs option '$1'. Use --service <app|hostapd|dnsmasq|all>, --lines N, --follow."
                ;;
        esac
    done

    local files=()
    case "${service}" in
        app) files=("${HOTSPOT_LOG_FILE}") ;;
        hostapd) files=("${HOTSPOT_HOSTAPD_LOG}") ;;
        dnsmasq) files=("${HOTSPOT_DNSMASQ_LOG}") ;;
        all) files=("${HOTSPOT_LOG_FILE}" "${HOTSPOT_HOSTAPD_LOG}" "${HOTSPOT_DNSMASQ_LOG}") ;;
        *) die "Invalid service '${service}'. Choose: app, hostapd, dnsmasq, all." ;;
    esac

    local existing=()
    local f
    for f in "${files[@]}"; do
        [[ -f "${f}" ]] && existing+=("${f}")
    done

    if [[ ${#existing[@]} -eq 0 ]]; then
        log_info "No log files found yet in ${HOTSPOT_LOG_DIR}."
        return 0
    fi

    if [[ ${follow} -eq 1 ]]; then
        tail -n "${lines}" -f "${existing[@]}"
    else
        tail -n "${lines}" "${existing[@]}"
    fi
}

_doc_ok()   { printf '[OK]    %s\n' "$*"; }
_doc_warn() { printf '[WARN]  %s\n' "$*"; }
_doc_err()  { printf '[ERROR] %s\n' "$*"; }

cmd_doctor() {
    require_linux
    load_runtime_config

    printf 'Ubuntu Hotspot WiFi - System Diagnostics\n\n'

    # 1. OS & Kernel
    local distro="Linux"
    if [[ -r /etc/os-release ]]; then
        distro="$(awk -F= '/^PRETTY_NAME=/ {gsub(/"/, "", $2); print $2}' /etc/os-release)"
    fi
    _doc_ok "OS: ${distro} | Kernel: $(uname -r)"

    # 2. Required commands
    local cmd
    for cmd in bash python3 iw ip hostapd dnsmasq sysctl flock; do
        if command -v "${cmd}" >/dev/null 2>&1; then
            _doc_ok "Command available: ${cmd} ($(command -v "${cmd}"))"
        else
            _doc_err "Missing command: ${cmd}. Install via: sudo apt install hostapd dnsmasq iw iproute2 python3"
        fi
    done

    if command -v iptables >/dev/null 2>&1; then
        _doc_ok "Firewall available: iptables"
    elif command -v nft >/dev/null 2>&1; then
        _doc_ok "Firewall available: nftables"
    else
        _doc_err "Missing firewall tool: install iptables or nftables"
    fi

    # 3. Password configuration
    if [[ -n "${PASSWORD:-}" ]]; then
        _doc_ok "Hotspot password is configured"
    else
        _doc_warn "Hotspot password is not set (run: sudo ubuntu-hotspot config set password <passphrase>)"
    fi

    # 4. Upstream & Wireless PHY checks
    local upstream_iface=""
    if upstream_iface="$(detect_upstream_interface "${UPSTREAM_INTERFACE:-auto}" 2>/dev/null)"; then
        _doc_ok "Upstream interface detected: ${upstream_iface}"
        local driver
        driver="$(get_driver_for_interface "${upstream_iface}")"
        _doc_ok "Upstream driver: ${driver}"

        if is_wireless_interface "${upstream_iface}"; then
            local phy
            phy="$(get_phy_for_interface "${upstream_iface}")"
            if iw phy "${phy}" info 2>/dev/null | grep -qE '^[[:space:]]*\* AP([[:space:]]|$)'; then
                _doc_ok "AP mode supported on ${phy}"
            else
                _doc_err "AP mode NOT supported on ${phy}"
            fi

            if check_concurrent_sta_ap_support "${phy}" 2>/dev/null; then
                _doc_ok "Concurrent managed + AP mode supported on ${phy}"
            else
                _doc_err "Concurrent managed + AP mode NOT supported on ${phy}"
            fi

            local freq
            freq="$(get_upstream_freq_mhz "${upstream_iface}")"
            if [[ -n "${freq}" ]]; then
                local ch
                ch="$(freq_to_channel "${freq}" || true)"
                if [[ -n "${ch}" ]] && is_channel_allowed "${phy}" "${ch}" 2>/dev/null; then
                    _doc_ok "Upstream channel ${ch} (${freq} MHz) is compatible for AP"
                elif [[ -n "${ch}" && "${ch}" -ge 32 && "${AUTO_SWITCH_2G:-true}" == "true" ]] && nm_is_running; then
                    _doc_warn "Upstream channel ${ch} (${freq} MHz) is DFS/no-IR/disabled for AP; 'start' will auto-switch to 2.4 GHz (AUTO_SWITCH_2G=true)."
                else
                    _doc_err "Upstream channel ${ch:-unknown} (${freq} MHz) is DFS/no-IR/disabled for AP"
                    if [[ "${driver}" == "iwlwifi" ]]; then
                        _doc_warn "Intel 'iwlwifi' often blocks 5 GHz AP mode (LAR/no-IR); connect upstream to 2.4 GHz or enable AUTO_SWITCH_2G."
                    fi
                fi
            fi
        fi
    else
        _doc_warn "No active upstream default route detected"
    fi

    # 5. NetworkManager & AP interface state
    local ap_iface="${AP_INTERFACE:-ap0}"
    if nm_is_running; then
        _doc_ok "NetworkManager is running"
        if interface_exists "${ap_iface}"; then
            local managed
            managed="$(nm_get_managed_state "${ap_iface}")"
            if [[ "${managed}" == "yes" ]]; then
                _doc_warn "AP interface '${ap_iface}' is currently managed by NetworkManager (hotspot start will set managed=no)"
            else
                _doc_ok "AP interface '${ap_iface}' is unmanaged (${managed})"
            fi
        fi
    else
        _doc_warn "NetworkManager is not running"
    fi

    # 6. Regulatory domain
    local reg
    reg="$(iw reg get 2>/dev/null | awk '/country / {gsub(/:/, "", $2); print $2; exit}' || true)"
    if [[ "${reg}" == "00" ]]; then
        _doc_warn "Regulatory domain is '00' (unset). Set COUNTRY_CODE (e.g., sudo ubuntu-hotspot config set country IN) and run: sudo iw reg set <CODE>"
    elif [[ -n "${reg}" ]]; then
        _doc_ok "Regulatory domain: ${reg}"
    else
        _doc_warn "Could not read regulatory domain (iw reg get)"
    fi

    # 7. IP forwarding
    if [[ -r /proc/sys/net/ipv4/ip_forward ]]; then
        local fwd
        fwd="$(tr -d '[:space:]' < /proc/sys/net/ipv4/ip_forward)"
        _doc_ok "IPv4 forwarding currently: ${fwd}"
    fi
}

cmd_install() {
    local installer="${HOTSPOT_ROOT_DIR}/scripts/install.sh"
    [[ -f "${installer}" ]] || die "Installer not found at ${installer}."
    exec bash "${installer}" "$@"
}

cmd_uninstall() {
    local uninstaller="${HOTSPOT_ROOT_DIR}/scripts/uninstall.sh"
    [[ -f "${uninstaller}" ]] || die "Uninstaller not found at ${uninstaller}."
    exec bash "${uninstaller}" "$@"
}

cmd_update() {
    require_linux
    require_root

    local repo="${HOTSPOT_GITHUB_REPO:-shahbajjamil/ubuntu-hotspot}"
    local ref="${HOTSPOT_GITHUB_REF:-}"
    local restart_after=1

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --ref)
                ref="${2:-}"
                [[ -n "${ref}" ]] || die "Missing value for --ref."
                shift 2
                ;;
            --no-restart)
                restart_after=0
                shift
                ;;
            *)
                die "Unknown update option '$1'. Use --ref <branch|tag> or --no-restart."
                ;;
        esac
    done

    local cmd
    for cmd in curl tar; do
        command -v "${cmd}" >/dev/null 2>&1 || die "'${cmd}' is required to update."
    done

    if [[ -z "${ref}" ]]; then
        local latest_url
        latest_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/${repo}/releases/latest" 2>/dev/null || true)"
        if [[ "${latest_url}" == *"/releases/tag/"* ]]; then
            ref="${latest_url##*/}"
            log_info "Detected latest release: ${ref}"
        else
            ref="main"
            log_info "No published release found; falling back to '${ref}'."
        fi
    fi

    local old_version="${HOTSPOT_VERSION}"
    local was_running=0
    if hotspot_is_running; then
        was_running=1
        log_info "Stopping active hotspot before updating..."
        acquire_lock
        hotspot_shutdown_internal 1 || true
        release_lock
    fi

    local tmp_dir
    tmp_dir="$(mktemp -d)"
    trap 'rm -rf "${tmp_dir:-}"; trap - RETURN' RETURN

    local archive_url="https://github.com/${repo}/archive/${ref}.tar.gz"
    log_info "Downloading ubuntu-hotspot (${ref}) from ${repo}..."
    if ! curl -fsSL "${archive_url}" | tar -xz -C "${tmp_dir}"; then
        die "Failed to download or extract update from ${archive_url}."
    fi

    local extracted_dir
    extracted_dir="$(find "${tmp_dir}" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
    [[ -n "${extracted_dir}" && -f "${extracted_dir}/scripts/install.sh" ]] || die "Downloaded archive is missing scripts/install.sh."

    log_info "Installing updated files (preserving existing configuration)..."
    bash "${extracted_dir}/scripts/install.sh" --yes

    local new_version="${old_version}"
    if [[ -f "/usr/local/lib/ubuntu-hotspot-wifi/src/core/common.sh" ]]; then
        new_version="$(awk -F'"' '/HOTSPOT_VERSION=/ {print $2; exit}' /usr/local/lib/ubuntu-hotspot-wifi/src/core/common.sh || echo "${old_version}")"
    fi
    log_info "Updated ubuntu-hotspot: ${old_version} -> ${new_version}."

    if [[ ${was_running} -eq 1 && ${restart_after} -eq 1 ]]; then
        log_info "Restarting hotspot..."
        /usr/local/bin/ubuntu-hotspot start
    fi
}
