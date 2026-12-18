#!/usr/bin/env bash
# Transactional 20-step hotspot startup with automatic rollback on failure.

if [[ -n "${_UBUNTU_HOTSPOT_STARTUP_SH:-}" ]]; then
    return 0
fi
readonly _UBUNTU_HOTSPOT_STARTUP_SH=1

_STARTUP_ACTIVE=0

_rollback_on_failure() {
    local exit_code=$?
    if [[ ${_STARTUP_ACTIVE} -eq 1 ]]; then
        log_error "Startup failed (exit ${exit_code}). Rolling back changes..."
        hotspot_shutdown_internal 1 || true
    fi
    exit "${exit_code}"
}

check_required_tools() {
    local missing=()
    local cmd
    for cmd in iw ip hostapd dnsmasq sysctl awk grep flock; do
        if ! command -v "${cmd}" >/dev/null 2>&1; then
            missing+=("${cmd}")
        fi
    done
    if ! command -v iptables >/dev/null 2>&1 && ! command -v nft >/dev/null 2>&1; then
        missing+=("iptables|nftables")
    fi
    if [[ ${#missing[@]} -gt 0 ]]; then
        die "Missing required tools: ${missing[*]}. Run 'sudo ubuntu-hotspot doctor' or install dependencies."
    fi
}

hotspot_is_running() {
    local h_pid d_pid
    h_pid="$(read_pid_file "${HOTSPOT_HOSTAPD_PID}")"
    d_pid="$(read_pid_file "${HOTSPOT_DNSMASQ_PID}")"
    is_pid_running "${h_pid}" "hostapd" && is_pid_running "${d_pid}" "dnsmasq"
}

hotspot_start() {
    require_linux
    require_root
    ensure_runtime_dirs
    load_runtime_config

    # 1. Check required tools
    check_required_tools

    # 2. Validate essential config
    if [[ "${SECURITY:-wpa2}" != "open" ]]; then
        if [[ -z "${PASSWORD:-}" ]]; then
            die "Hotspot password is not configured. Run 'sudo ubuntu-hotspot config set password <passphrase>' (or set security to 'open')."
        fi
        if [[ "${#PASSWORD}" -lt 8 || "${#PASSWORD}" -gt 63 ]]; then
            die "Hotspot password must be 8-63 characters."
        fi
    fi
    if [[ -z "${SSID:-}" || "${#SSID}" -gt 32 ]]; then
        die "Hotspot SSID must be 1-32 characters."
    fi

    # 3. Check for existing running hotspot or stale state
    if hotspot_is_running; then
        log_info "Ubuntu Hotspot WiFi is already running (SSID: $(state_get SSID "${SSID}"))."
        return 0
    fi
    if [[ -f "${HOTSPOT_STATE_FILE}" ]]; then
        log_warn "Cleaning up stale runtime state from a previous session..."
        hotspot_shutdown_internal 1 || true
    fi

    state_init
    _STARTUP_ACTIVE=1
    trap '_rollback_on_failure' ERR INT TERM

    # 4. Detect upstream interface & verify connectivity
    local upstream_iface
    upstream_iface="$(detect_upstream_interface "${UPSTREAM_INTERFACE:-auto}")"
    state_set "UPSTREAM_INTERFACE" "${upstream_iface}"
    log_info "Using upstream interface '${upstream_iface}'."
    check_upstream_connectivity "${upstream_iface}"

    # 5-6. Detect wireless PHY & verify AP + concurrent STA+AP support
    local ap_iface="${AP_INTERFACE:-ap0}"
    state_set "AP_INTERFACE" "${ap_iface}"

    if is_wireless_interface "${upstream_iface}"; then
        local phy
        phy="$(get_phy_for_interface "${upstream_iface}")"
        state_set "PHY" "${phy}"
        check_ap_support "${phy}"
        if ! check_concurrent_sta_ap_support "${phy}"; then
            die "Adapter ${phy} does not report concurrent managed + AP support."
        fi
        # 7. Select compatible channel & band
        select_channel_and_band "${upstream_iface}" "${phy}" "${BAND:-auto}" "${CHANNEL:-auto}"
    else
        # Wired upstream: pick any wireless PHY available for ap_iface
        local phy
        phy="$(iw dev 2>/dev/null | awk '/phy#/ {sub(/#/, "", $1); print $1; exit}' || true)"
        [[ -n "${phy}" ]] || die "No wireless PHY found to host the AP."
        state_set "PHY" "${phy}"
        check_ap_support "${phy}"
        select_channel_and_band "${upstream_iface}" "${phy}" "${BAND:-auto}" "${CHANNEL:-auto}"
    fi

    state_set "CHANNEL" "${SELECTED_CHANNEL}"
    state_set "BAND" "${SELECTED_BAND}"
    state_set "SSID" "${SSID}"

    # 8-10. Create virtual AP interface, set unmanaged in NetworkManager, and configure MAC
    create_ap_interface "${upstream_iface}" "${ap_iface}" "${AP_MAC:-auto}"

    # 11. Assign gateway IP
    assign_gateway_ip "${ap_iface}" "${GATEWAY}" "${SUBNET}"

    # 12-13. Generate and start hostapd
    generate_hostapd_conf "${ap_iface}" "${SSID}" "${PASSWORD:-}" "${RESOLVED_COUNTRY_CODE:-${COUNTRY_CODE:-US}}" "${SELECTED_BAND}" "${SELECTED_CHANNEL}" "${SECURITY:-wpa2}"
    start_hostapd "${ap_iface}"

    # 14. Generate and start dnsmasq
    generate_dnsmasq_conf "${ap_iface}" "${GATEWAY}" "${SUBNET}" "${DHCP_START}" "${DHCP_END}" "${DNS_SERVERS}"
    start_dnsmasq

    # 15-16. Enable IPv4 forwarding and configure NAT/forwarding
    enable_ip_forwarding
    setup_nat_and_forwarding "${ap_iface}" "${upstream_iface}"

    state_set "STARTED_AT" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    _STARTUP_ACTIVE=0
    trap - ERR INT TERM

    log_info "Hotspot started successfully!"
    printf '\n'
    printf '  SSID:       %s\n' "${SSID}"
    printf '  Interface:  %s (upstream: %s)\n' "${ap_iface}" "${upstream_iface}"
    printf '  Channel:    %s\n' "${SELECTED_CHANNEL}"
    printf '  Gateway:    %s\n' "${GATEWAY}"
    printf '  Next:       sudo ubuntu-hotspot status | sudo ubuntu-hotspot devices\n\n'
}
