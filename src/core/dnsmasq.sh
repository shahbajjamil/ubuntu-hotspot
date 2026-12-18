#!/usr/bin/env bash
# dnsmasq configuration generation and isolated DHCP process management.

if [[ -n "${_UBUNTU_HOTSPOT_DNSMASQ_SH:-}" ]]; then
    return 0
fi
readonly _UBUNTU_HOTSPOT_DNSMASQ_SH=1

generate_dnsmasq_conf() {
    local ap_iface="$1"
    local gateway="$2"
    local subnet="$3"
    local dhcp_start="$4"
    local dhcp_end="$5"
    local dns_servers="$6"
    local conf_path="${HOTSPOT_DNSMASQ_CONF}"

    local netmask
    netmask="$(subnet_to_netmask "${subnet}")"

    {
        printf 'interface=%s\n' "${ap_iface}"
        printf 'bind-interfaces\n'
        printf 'except-interface=lo\n'
        printf 'listen-address=%s\n' "${gateway}"
        # Disable dnsmasq DNS listener (port=0) to avoid conflicting with systemd-resolved,
        # while advertising configured DNS servers directly to DHCP clients via option 6.
        printf 'port=0\n'
        printf 'dhcp-range=%s,%s,%s,12h\n' "${dhcp_start}" "${dhcp_end}" "${netmask}"
        printf 'dhcp-option=3,%s\n' "${gateway}"
        printf 'dhcp-option=6,%s\n' "${dns_servers}"
        printf 'dhcp-leasefile=%s\n' "${HOTSPOT_DNSMASQ_LEASES}"
        printf 'pid-file=%s\n' "${HOTSPOT_DNSMASQ_PID}"
        printf 'log-facility=%s\n' "${HOTSPOT_DNSMASQ_LOG}"
        printf 'dhcp-authoritative\n'
    } | atomic_write_file "${conf_path}" "0644"
}

start_dnsmasq() {
    local conf_path="${HOTSPOT_DNSMASQ_CONF}"
    local pid_file="${HOTSPOT_DNSMASQ_PID}"
    local log_file="${HOTSPOT_DNSMASQ_LOG}"

    rm -f "${pid_file}"
    touch "${HOTSPOT_DNSMASQ_LEASES}"
    : > "${log_file}"
    chmod 0640 "${log_file}"

    log_info "Starting dnsmasq DHCP service..."
    if ! dnsmasq --conf-file="${conf_path}" >> "${log_file}" 2>&1 9>&-; then
        log_error "dnsmasq failed to launch. Recent log output:"
        tail -n 15 "${log_file}" >&2 || true
        return 1
    fi

    local ticks=0
    local pid=""
    while [[ ${ticks} -lt 12 ]]; do
        pid="$(read_pid_file "${pid_file}")"
        if is_pid_running "${pid}" "dnsmasq"; then
            state_set "DNSMASQ_PID" "${pid}"
            log_info "dnsmasq running (PID ${pid})."
            return 0
        fi
        sleep 0.25
        ticks=$((ticks + 1))
    done

    log_error "dnsmasq did not stay running. Recent log output:"
    tail -n 15 "${log_file}" >&2 || true
    return 1
}

stop_dnsmasq() {
    local pid
    pid="$(read_pid_file "${HOTSPOT_DNSMASQ_PID}")"
    if [[ -z "${pid}" ]]; then
        pid="$(state_get "DNSMASQ_PID" "")"
    fi

    if is_pid_running "${pid}" "dnsmasq"; then
        log_info "Stopping dnsmasq (PID ${pid})..."
        safe_kill_pid "${pid}" "dnsmasq" 5
    fi

    rm -f "${HOTSPOT_DNSMASQ_PID}" "${HOTSPOT_DNSMASQ_CONF}"
}
