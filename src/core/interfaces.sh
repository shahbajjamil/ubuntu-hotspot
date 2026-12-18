#!/usr/bin/env bash
# Wireless interface discovery, capability checks, virtual AP lifecycle, and NetworkManager state.

if [[ -n "${_UBUNTU_HOTSPOT_INTERFACES_SH:-}" ]]; then
    return 0
fi
readonly _UBUNTU_HOTSPOT_INTERFACES_SH=1

interface_exists() {
    local iface="$1"
    ip link show dev "${iface}" >/dev/null 2>&1
}

is_wireless_interface() {
    local iface="$1"
    [[ -d "/sys/class/net/${iface}/wireless" ]] || iw dev "${iface}" info >/dev/null 2>&1
}

detect_upstream_interface() {
    local configured="${1:-auto}"
    if [[ -n "${configured}" && "${configured}" != "auto" ]]; then
        if ! interface_exists "${configured}"; then
            die "Configured upstream interface '${configured}' does not exist."
        fi
        printf '%s' "${configured}"
        return 0
    fi

    local route_output iface
    route_output="$(ip -4 route show default 2>/dev/null || true)"
    if [[ -z "${route_output}" ]]; then
        die "No default IPv4 route found. Connect to an upstream network or set UPSTREAM_INTERFACE."
    fi

    # Prefer a wireless default-route interface when available, otherwise use the first default route.
    local first_iface=""
    while IFS= read -r line; do
        iface="$(awk '{for (i=1; i<=NF; i++) if ($i=="dev") {print $(i+1); exit}}' <<< "${line}")"
        if [[ -z "${iface}" ]]; then
            continue
        fi
        if [[ -z "${first_iface}" ]]; then
            first_iface="${iface}"
        fi
        if is_wireless_interface "${iface}"; then
            printf '%s' "${iface}"
            return 0
        fi
    done <<< "${route_output}"

    if [[ -n "${first_iface}" ]]; then
        printf '%s' "${first_iface}"
        return 0
    fi

    die "Unable to detect an upstream network interface."
}

get_phy_for_interface() {
    local iface="$1"
    if [[ -r "/sys/class/net/${iface}/phy80211/name" ]]; then
        tr -d '[:space:]' < "/sys/class/net/${iface}/phy80211/name"
        return 0
    fi

    local wiphy
    wiphy="$(iw dev "${iface}" info 2>/dev/null | awk '/wiphy/ {print $2; exit}')"
    if [[ -n "${wiphy}" ]]; then
        printf 'phy%s' "${wiphy}"
        return 0
    fi

    die "Could not determine wireless PHY for interface '${iface}'."
}

get_driver_for_interface() {
    local iface="$1"
    local driver_link="/sys/class/net/${iface}/device/driver"
    if [[ -L "${driver_link}" ]]; then
        basename "$(readlink -f "${driver_link}")"
        return 0
    fi
    printf 'unknown'
}

check_ap_support() {
    local phy="$1"
    local phy_info
    phy_info="$(iw phy "${phy}" info 2>/dev/null || true)"
    if [[ -z "${phy_info}" ]]; then
        die "Failed to query capabilities for ${phy}."
    fi

    if ! grep -qE '^[[:space:]]*\* AP([[:space:]]|$)' <<< "${phy_info}"; then
        die "Wireless adapter (${phy}) does not support Access Point (AP) mode."
    fi
}

check_concurrent_sta_ap_support() {
    local phy="$1"
    local phy_info
    phy_info="$(iw phy "${phy}" info 2>/dev/null || true)"

    if ! grep -q 'valid interface combinations:' <<< "${phy_info}"; then
        log_warn "Driver for ${phy} did not report 'valid interface combinations'. Concurrent STA+AP may not be supported."
        return 1
    fi

    local combo_block
    combo_block="$(awk '/valid interface combinations:/,/^[[:space:]]*HT Capability|^[[:space:]]*VHT Capability|^[[:space:]]*Supported commands:|^[[:space:]]*$/' <<< "${phy_info}")"

    if grep -qE 'managed' <<< "${combo_block}" && grep -qE '\bAP\b' <<< "${combo_block}"; then
        return 0
    fi

    return 1
}

get_phy_max_concurrent_channels() {
    local phy="$1"
    local phy_info
    phy_info="$(iw phy "${phy}" info 2>/dev/null || true)"
    local chans
    chans="$(awk '/valid interface combinations:/,/Supported commands:/ { if ($0 ~ /channels <= [0-9]+/) { match($0, /channels <= ([0-9]+)/, m); print m[1]; exit } }' <<< "${phy_info}" 2>/dev/null || true)"
    if [[ -n "${chans}" ]]; then
        printf '%s' "${chans}"
    else
        printf '1'
    fi
}

is_valid_mac() {
    local mac="$1"
    [[ "${mac}" =~ ^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$ ]]
}

generate_local_mac() {
    local existing_macs
    existing_macs="$(ip -o link show 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i ~ /^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$/) print tolower($i)}' || true)"

    for _ in $(seq 1 10); do
        local b1 b2 b3 b4 b5 b6 candidate
        b1=$(printf '%02x' $(( (RANDOM % 256 & 0xFC) | 0x02 )))
        b2=$(printf '%02x' $(( RANDOM % 256 )))
        b3=$(printf '%02x' $(( RANDOM % 256 )))
        b4=$(printf '%02x' $(( RANDOM % 256 )))
        b5=$(printf '%02x' $(( RANDOM % 256 )))
        b6=$(printf '%02x' $(( RANDOM % 256 )))
        candidate="${b1}:${b2}:${b3}:${b4}:${b5}:${b6}"

        if ! grep -qxF "${candidate}" <<< "${existing_macs}"; then
            printf '%s' "${candidate}"
            return 0
        fi
    done

    die "Failed to generate a collision-free locally administered MAC address."
}

create_ap_interface() {
    local upstream_iface="$1"
    local ap_iface="$2"
    local requested_mac="${3:-auto}"

    if interface_exists "${ap_iface}"; then
        local existing_type
        existing_type="$(iw dev "${ap_iface}" info 2>/dev/null | awk '/type/ {print $2; exit}' || true)"
        if [[ "${existing_type}" != "AP" && "${existing_type}" != "__ap" ]]; then
            die "Interface '${ap_iface}' already exists with type '${existing_type:-unknown}', not AP."
        fi
        log_info "Reusing existing AP interface '${ap_iface}'."
        state_set "CREATED_AP_IFACE" "0"
        return 0
    fi

    log_info "Creating virtual AP interface '${ap_iface}' on '${upstream_iface}'..."
    if ! iw dev "${upstream_iface}" interface add "${ap_iface}" type __ap; then
        die "Failed to create virtual AP interface '${ap_iface}' on '${upstream_iface}'."
    fi
    state_set "CREATED_AP_IFACE" "1"

    # Prevent NetworkManager from managing the new interface before bringing it up
    nm_set_unmanaged "${ap_iface}"

    local target_mac
    if [[ -n "${requested_mac}" && "${requested_mac}" != "auto" ]]; then
        if ! is_valid_mac "${requested_mac}"; then
            die "Invalid AP_MAC '${requested_mac}'."
        fi
        target_mac="${requested_mac}"
    else
        target_mac="$(generate_local_mac)"
    fi

    ip link set dev "${ap_iface}" down 2>/dev/null || true
    if ip link set dev "${ap_iface}" address "${target_mac}" 2>/dev/null; then
        log_info "Configured '${ap_iface}' with MAC ${target_mac}."
    elif [[ "${requested_mac}" == "auto" ]]; then
        log_warn "Driver did not allow changing MAC on '${ap_iface}'; keeping default MAC."
    else
        die "Failed to set requested AP_MAC '${target_mac}' on '${ap_iface}'."
    fi

    if ! ip link set dev "${ap_iface}" up 2>/dev/null; then
        log_warn "Could not bring '${ap_iface}' up yet; hostapd will activate it."
    fi
}

delete_ap_interface() {
    local ap_iface="$1"
    local created="${2:-0}"

    if [[ "${created}" != "1" ]]; then
        return 0
    fi
    if interface_exists "${ap_iface}"; then
        log_info "Removing virtual AP interface '${ap_iface}'..."
        ip link set dev "${ap_iface}" down 2>/dev/null || true
        iw dev "${ap_iface}" del 2>/dev/null || log_warn "Could not delete '${ap_iface}'."
    fi
}

nm_is_running() {
    command -v nmcli >/dev/null 2>&1 && [[ "$(nmcli -t -f RUNNING general 2>/dev/null || true)" == "running" ]]
}

nm_get_active_connection_for_device() {
    local iface="$1"
    if ! nm_is_running; then
        return 0
    fi
    nmcli -t -f NAME,DEVICE connection show --active 2>/dev/null | \
        awk -F: -v dev="${iface}" '$2==dev {print $1; exit}' || true
}

nm_switch_to_2g() {
    local iface="$1"
    if ! nm_is_running; then
        return 1
    fi

    local nm_conn
    nm_conn="$(nm_get_active_connection_for_device "${iface}")"
    if [[ -z "${nm_conn}" ]]; then
        return 1
    fi

    local prev_band
    prev_band="$(nmcli -g 802-11-wireless.band connection show "${nm_conn}" 2>/dev/null | head -n 1 || true)"
    if [[ "${prev_band}" == "bg" ]]; then
        return 1
    fi

    state_set "NM_SWITCHED_CONN" "${nm_conn}"
    state_set "NM_PREV_BAND" "${prev_band}"

    log_info "Switching upstream connection '${nm_conn}' to 2.4 GHz for hotspot compatibility..."
    if ! nmcli connection modify "${nm_conn}" 802-11-wireless.band bg >/dev/null 2>&1 || \
       ! nmcli connection up "${nm_conn}" >/dev/null 2>&1; then
        log_warn "Could not switch '${nm_conn}' to 2.4 GHz; restoring previous band..."
        nmcli connection modify "${nm_conn}" 802-11-wireless.band "${prev_band}" >/dev/null 2>&1 || true
        nmcli connection up "${nm_conn}" >/dev/null 2>&1 || true
        state_set "NM_SWITCHED_CONN" ""
        return 1
    fi

    local ticks=0
    while [[ ${ticks} -lt 20 ]]; do
        local freq
        freq="$(iw dev "${iface}" link 2>/dev/null | awk '/freq:/ {print $2; exit}' || true)"
        local freq_int="${freq%%.*}"
        if [[ -n "${freq_int}" && "${freq_int}" -ge 2400 && "${freq_int}" -le 2499 ]]; then
            log_info "Upstream '${nm_conn}' reconnected on 2.4 GHz (${freq} MHz)."
            return 0
        fi
        sleep 0.5
        ticks=$((ticks + 1))
    done

    log_warn "Upstream '${nm_conn}' did not reconnect on 2.4 GHz; restoring previous band..."
    nmcli connection modify "${nm_conn}" 802-11-wireless.band "${prev_band}" >/dev/null 2>&1 || true
    nmcli connection up "${nm_conn}" >/dev/null 2>&1 || true
    state_set "NM_SWITCHED_CONN" ""
    return 1
}

nm_restore_band() {
    local nm_conn="${1:-}"
    local prev_band="${2:-}"
    if [[ -z "${nm_conn}" ]] || ! nm_is_running; then
        return 0
    fi

    log_info "Restoring '${nm_conn}' back to previous Wi-Fi band (${prev_band:-auto})..."
    nmcli connection modify "${nm_conn}" 802-11-wireless.band "${prev_band}" >/dev/null 2>&1 || true
    nmcli connection up "${nm_conn}" >/dev/null 2>&1 || true
}

nm_get_managed_state() {
    local iface="$1"
    if ! nm_is_running; then
        printf 'unavailable'
        return 0
    fi
    local state
    state="$(nmcli -g GENERAL.NM-MANAGED device show "${iface}" 2>/dev/null | head -n 1 || true)"
    printf '%s' "${state:-unknown}"
}

nm_set_unmanaged() {
    local iface="$1"
    if ! nm_is_running; then
        state_set "NM_PREV_MANAGED" "unavailable"
        return 0
    fi

    local prev
    prev="$(nm_get_managed_state "${iface}")"
    state_set "NM_PREV_MANAGED" "${prev}"

    if [[ "${prev}" == "yes" ]]; then
        log_info "Setting '${iface}' to unmanaged in NetworkManager..."
        nmcli device set "${iface}" managed no >/dev/null 2>&1 || log_warn "Failed to set '${iface}' unmanaged via nmcli."
    fi
}

nm_restore_managed() {
    local iface="$1"
    local prev="${2:-unavailable}"
    if [[ "${prev}" == "yes" ]] && nm_is_running && interface_exists "${iface}"; then
        log_info "Restoring NetworkManager management on '${iface}'..."
        nmcli device set "${iface}" managed yes >/dev/null 2>&1 || true
    fi
}
