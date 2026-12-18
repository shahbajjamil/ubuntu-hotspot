#!/usr/bin/env bash
# hostapd configuration generation, process lifecycle, and AP verification.

if [[ -n "${_UBUNTU_HOTSPOT_HOSTAPD_SH:-}" ]]; then
    return 0
fi
readonly _UBUNTU_HOTSPOT_HOSTAPD_SH=1

generate_hostapd_conf() {
    local ap_iface="$1"
    local ssid="$2"
    local password="$3"
    local country_code="$4"
    local hw_mode="$5"
    local channel="$6"
    local conf_path="${HOTSPOT_HOSTAPD_CONF}"

    local security="${7:-${SECURITY:-wpa2}}"

    if [[ "${security}" != "open" && -z "${password}" ]]; then
        die "Hotspot password is not set. Run 'sudo ubuntu-hotspot config set password <passphrase>' or set security to 'open'."
    fi

    {
        printf 'interface=%s\n' "${ap_iface}"
        printf 'driver=nl80211\n'
        printf 'ssid=%s\n' "${ssid}"
        printf 'country_code=%s\n' "${country_code}"
        printf 'hw_mode=%s\n' "${hw_mode}"
        printf 'channel=%s\n' "${channel}"
        printf 'ieee80211n=1\n'
        printf 'wmm_enabled=1\n'
        printf 'auth_algs=1\n'
        if [[ "${security}" != "open" ]]; then
            printf 'wpa=2\n'
            printf 'wpa_key_mgmt=WPA-PSK\n'
            printf 'rsn_pairwise=CCMP\n'
            printf 'wpa_passphrase=%s\n' "${password}"
        fi
    } | atomic_write_file "${conf_path}" "0600"
}

start_hostapd() {
    local ap_iface="$1"
    local conf_path="${HOTSPOT_HOSTAPD_CONF}"
    local pid_file="${HOTSPOT_HOSTAPD_PID}"
    local log_file="${HOTSPOT_HOSTAPD_LOG}"

    rm -f "${pid_file}"
    : > "${log_file}"
    chmod 0640 "${log_file}"

    log_info "Starting hostapd on '${ap_iface}'..."
    if ! hostapd -B -P "${pid_file}" "${conf_path}" >> "${log_file}" 2>&1 9>&-; then
        log_error "hostapd failed to launch. Recent log output:"
        tail -n 15 "${log_file}" >&2 || true
        return 1
    fi

    # Verify hostapd remains alive and interface enters AP mode
    local ticks=0
    local max_ticks=20
    local pid=""
    while [[ ${ticks} -lt ${max_ticks} ]]; do
        pid="$(read_pid_file "${pid_file}")"
        if is_pid_running "${pid}" "hostapd"; then
            local iface_type
            iface_type="$(iw dev "${ap_iface}" info 2>/dev/null | awk '/type/ {print $2; exit}' || true)"
            if [[ "${iface_type}" == "AP" ]]; then
                state_set "HOSTAPD_PID" "${pid}"
                log_info "hostapd running (PID ${pid}) in AP mode on '${ap_iface}'."
                return 0
            fi
        elif [[ -n "${pid}" ]]; then
            break
        fi
        sleep 0.25
        ticks=$((ticks + 1))
    done

    log_error "hostapd did not reach active AP state. Recent log output:"
    tail -n 20 "${log_file}" >&2 || true
    safe_kill_pid "${pid}" "hostapd" 3
    rm -f "${pid_file}"
    return 1
}

stop_hostapd() {
    local pid
    pid="$(read_pid_file "${HOTSPOT_HOSTAPD_PID}")"
    if [[ -z "${pid}" ]]; then
        pid="$(state_get "HOSTAPD_PID" "")"
    fi

    if is_pid_running "${pid}" "hostapd"; then
        log_info "Stopping hostapd (PID ${pid})..."
        safe_kill_pid "${pid}" "hostapd" 5
    fi

    rm -f "${HOTSPOT_HOSTAPD_PID}" "${HOTSPOT_HOSTAPD_CONF}"
}
