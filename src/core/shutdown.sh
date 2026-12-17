#!/usr/bin/env bash
# Idempotent 10-step hotspot shutdown that cleans up only app-owned resources.

if [[ -n "${_UBUNTU_HOTSPOT_SHUTDOWN_SH:-}" ]]; then
    return 0
fi
readonly _UBUNTU_HOTSPOT_SHUTDOWN_SH=1

hotspot_shutdown_internal() {
    local quiet_if_stopped="${1:-0}"

    if [[ ! -f "${HOTSPOT_STATE_FILE}" ]] && ! hotspot_is_running; then
        if [[ "${quiet_if_stopped}" -eq 0 ]]; then
            log_info "Ubuntu Hotspot WiFi is not running."
        fi
        return 0
    fi

    local ap_iface upstream_iface fw_backend prev_ip_fwd cidr added_ip created_ap nm_prev
    ap_iface="$(state_get "AP_INTERFACE" "${AP_INTERFACE:-ap0}")"
    upstream_iface="$(state_get "UPSTREAM_INTERFACE" "")"
    fw_backend="$(state_get "FIREWALL_BACKEND" "")"
    prev_ip_fwd="$(state_get "PREV_IP_FORWARD" "")"
    cidr="$(state_get "GATEWAY_CIDR" "")"
    added_ip="$(state_get "ADDED_GATEWAY_IP" "0")"
    created_ap="$(state_get "CREATED_AP_IFACE" "0")"
    nm_prev="$(state_get "NM_PREV_MANAGED" "unavailable")"

    # 1. Stop dnsmasq
    stop_dnsmasq

    # 2. Stop hostapd
    stop_hostapd

    # 3. Remove only our firewall rules
    teardown_nat_and_forwarding "${ap_iface}" "${upstream_iface}" "${fw_backend}"

    # 4. Restore IPv4 forwarding if we changed it
    restore_ip_forwarding "${prev_ip_fwd}"

    # 5. Remove gateway IP if we added it
    remove_gateway_ip "${ap_iface}" "${cidr}" "${added_ip}"

    # 6. Restore NetworkManager state before deleting virtual interface (if kept) or clean up
    if [[ "${created_ap}" == "1" ]]; then
        delete_ap_interface "${ap_iface}" "${created_ap}"
    else
        nm_restore_managed "${ap_iface}" "${nm_prev}"
    fi

    # 7. Clean up runtime state
    state_clear

    if [[ "${quiet_if_stopped}" -eq 0 ]]; then
        log_info "Hotspot stopped cleanly. Upstream connection preserved."
    fi
}

hotspot_stop() {
    require_linux
    require_root
    ensure_runtime_dirs
    load_runtime_config
    hotspot_shutdown_internal 0
}
