#!/usr/bin/env bash
# Upstream connectivity checks, frequency-to-channel mapping, regulatory validation, and AP IP setup.

if [[ -n "${_UBUNTU_HOTSPOT_NETWORK_SH:-}" ]]; then
    return 0
fi
readonly _UBUNTU_HOTSPOT_NETWORK_SH=1

check_upstream_connectivity() {
    local upstream_iface="$1"

    if ! ip link show dev "${upstream_iface}" 2>/dev/null | grep -qE 'state UP|UP'; then
        die "Upstream interface '${upstream_iface}' is down."
    fi

    local ipv4_addr
    ipv4_addr="$(ip -4 addr show dev "${upstream_iface}" 2>/dev/null | awk '/inet / {print $2; exit}' || true)"
    if [[ -z "${ipv4_addr}" ]]; then
        die "Upstream interface '${upstream_iface}' has no IPv4 address."
    fi

    if ! ip -4 route show default dev "${upstream_iface}" 2>/dev/null | grep -q '^default'; then
        log_warn "No default IPv4 route via '${upstream_iface}'; internet sharing may not work."
    fi
}

freq_to_channel() {
    local freq_mhz="$1"
    local freq="${freq_mhz%%.*}"

    if [[ "${freq}" -eq 2484 ]]; then
        printf '14'
    elif [[ "${freq}" -ge 2412 && "${freq}" -le 2472 ]]; then
        printf '%d' $(( (freq - 2407) / 5 ))
    elif [[ "${freq}" -ge 5160 && "${freq}" -le 5885 ]]; then
        printf '%d' $(( (freq - 5000) / 5 ))
    elif [[ "${freq}" -ge 5955 && "${freq}" -le 7115 ]]; then
        printf '%d' $(( (freq - 5950) / 5 ))
    else
        return 1
    fi
}

channel_to_band() {
    local channel="$1"
    if [[ "${channel}" -ge 1 && "${channel}" -le 14 ]]; then
        printf 'g'
    elif [[ "${channel}" -ge 32 && "${channel}" -le 177 ]]; then
        printf 'a'
    else
        return 1
    fi
}

get_upstream_freq_mhz() {
    local upstream_iface="$1"
    iw dev "${upstream_iface}" link 2>/dev/null | awk '/freq:/ {print $2; exit}' || true
}

is_channel_allowed() {
    local phy="$1"
    local channel="$2"
    local phy_info
    phy_info="$(iw phy "${phy}" info 2>/dev/null || true)"

    local line
    line="$(grep -E "\* [0-9]+(\.[0-9]+)? MHz \[${channel}\]" <<< "${phy_info}" | head -n 1 || true)"
    if [[ -z "${line}" ]]; then
        log_error "Channel ${channel} is not supported by ${phy}."
        return 1
    fi
    if grep -q 'disabled' <<< "${line}"; then
        log_error "Channel ${channel} is disabled by the current regulatory domain."
        return 1
    fi
    if grep -q 'radar detection' <<< "${line}"; then
        log_error "Channel ${channel} requires DFS/radar detection."
        return 1
    fi
    if grep -q 'no IR' <<< "${line}"; then
        log_error "Channel ${channel} forbids AP initiation (no IR) in hostapd."
        return 1
    fi
    return 0
}

detect_country_code_from_timezone() {
    local tz="${HOTSPOT_TIMEZONE_OVERRIDE:-}"

    if [[ -z "${tz}" ]] && command -v timedatectl >/dev/null 2>&1; then
        tz="$(timedatectl show -p Timezone --value 2>/dev/null || true)"
    fi
    if [[ -z "${tz}" && -r /etc/timezone ]]; then
        tz="$(tr -d '[:space:]' < /etc/timezone 2>/dev/null || true)"
    fi
    if [[ -z "${tz}" && -L /etc/localtime ]]; then
        local target
        target="$(readlink -f /etc/localtime 2>/dev/null || readlink /etc/localtime 2>/dev/null || true)"
        if [[ "${target}" == *"/zoneinfo/"* ]]; then
            tz="${target#*/zoneinfo/}"
        fi
    fi

    [[ -n "${tz}" ]] || return 1

    local tab_file=""
    for tab_file in /usr/share/zoneinfo/zone1970.tab /usr/share/zoneinfo/zone.tab; do
        if [[ -r "${tab_file}" ]]; then
            local cc
            cc="$(awk -v tz="${tz}" '!/^#/ && $3 == tz {split($1, a, ","); print a[1]; exit}' "${tab_file}" 2>/dev/null || true)"
            if [[ "${cc}" =~ ^[A-Z]{2}$ ]]; then
                printf '%s' "${cc}"
                return 0
            fi
        fi
    done

    return 1
}

resolve_country_code() {
    local cfg_cc="${1:-auto}"
    if [[ -n "${cfg_cc}" && "${cfg_cc}" != "auto" ]]; then
        # shellcheck disable=SC2034
        RESOLVED_COUNTRY_CODE="${cfg_cc}"
        return 0
    fi

    local detected=""
    detected="$(detect_country_code_from_timezone || true)"
    if [[ -n "${detected}" ]]; then
        log_info "Auto-detected country code '${detected}' from system timezone."
        # shellcheck disable=SC2034
        RESOLVED_COUNTRY_CODE="${detected}"
    else
        log_warn "Could not detect country code from timezone; defaulting to 'US'."
        # shellcheck disable=SC2034
        RESOLVED_COUNTRY_CODE="US"
    fi
}

ensure_regulatory_domain() {
    local country_code="${1:-}"
    if [[ -z "${country_code}" || "${country_code}" == "00" ]]; then
        return 0
    fi
    local current_reg
    current_reg="$(iw reg get 2>/dev/null | awk '/country / {gsub(/:/, "", $2); print $2; exit}' || true)"
    if [[ "${current_reg}" == "00" ]]; then
        log_info "Regulatory domain is '00' (unset); applying country code '${country_code}'..."
        if iw reg set "${country_code}" 2>/dev/null; then
            sleep 0.5
        else
            log_warn "Failed to set regulatory domain to '${country_code}'."
        fi
    fi
}

select_channel_and_band() {
    local upstream_iface="$1"
    local phy="$2"
    local cfg_band="${3:-auto}"
    local cfg_channel="${4:-auto}"

    resolve_country_code "${COUNTRY_CODE:-auto}"
    ensure_regulatory_domain "${RESOLVED_COUNTRY_CODE}"

    local selected_channel=""
    local selected_band=""
    local freq_mhz=""
    freq_mhz="$(get_upstream_freq_mhz "${upstream_iface}")"

    if [[ "${cfg_channel}" == "auto" ]]; then
        if [[ -n "${freq_mhz}" ]]; then
            selected_channel="$(freq_to_channel "${freq_mhz}" || true)"
        fi

        if [[ -z "${selected_channel}" ]]; then
            # Fallback if upstream is Ethernet or freq unavailable
            if [[ "${cfg_band}" == "5" ]]; then
                selected_channel="36"
            else
                selected_channel="6"
            fi
            log_info "Upstream is not wireless; defaulting to channel ${selected_channel}."
        else
            log_info "Detected upstream frequency ${freq_mhz} MHz (channel ${selected_channel})."
        fi
    else
        selected_channel="${cfg_channel}"
    fi

    if [[ "${cfg_band}" == "2.4" ]]; then
        selected_band="g"
    elif [[ "${cfg_band}" == "5" ]]; then
        selected_band="a"
    else
        selected_band="$(channel_to_band "${selected_channel}" || true)"
        if [[ -z "${selected_band}" ]]; then
            die "Could not determine band for channel '${selected_channel}'."
        fi
    fi

    if ! is_channel_allowed "${phy}" "${selected_channel}"; then
        local max_ch=1
        if declare -F get_phy_max_concurrent_channels >/dev/null 2>&1; then
            max_ch="$(get_phy_max_concurrent_channels "${phy}")"
        fi

        if [[ "${cfg_channel}" == "auto" && "${max_ch}" -ge 2 ]]; then
            local fallback_ch=""
            local candidate
            for candidate in 6 1 11; do
                if is_channel_allowed "${phy}" "${candidate}" 2>/dev/null; then
                    fallback_ch="${candidate}"
                    break
                fi
            done
            if [[ -n "${fallback_ch}" ]]; then
                log_warn "Channel ${selected_channel} is restricted; falling back to 2.4 GHz channel ${fallback_ch} (multi-channel supported)."
                selected_channel="${fallback_ch}"
                selected_band="g"
            else
                die "Selected channel ${selected_channel} and 2.4 GHz fallback channels cannot be used for AP mode on ${phy}."
            fi
        elif [[ "${cfg_channel}" == "auto" && "${selected_channel}" -ge 32 && "${AUTO_SWITCH_2G:-true}" == "true" ]] && \
             declare -F nm_switch_to_2g >/dev/null 2>&1 && nm_switch_to_2g "${upstream_iface}"; then
            freq_mhz="$(get_upstream_freq_mhz "${upstream_iface}")"
            selected_channel="$(freq_to_channel "${freq_mhz}" || true)"
            selected_band="$(channel_to_band "${selected_channel}" || true)"
            if [[ -z "${selected_channel}" || -z "${selected_band}" ]] || ! is_channel_allowed "${phy}" "${selected_channel}"; then
                die "Switched to 2.4 GHz (${freq_mhz:-unknown} MHz), but channel '${selected_channel:-unknown}' is not usable for AP mode on ${phy}."
            fi
        else
            local driver=""
            if declare -F get_driver_for_interface >/dev/null 2>&1; then
                driver="$(get_driver_for_interface "${upstream_iface}")"
            fi
            if [[ "${driver}" == "iwlwifi" && "${selected_channel}" -ge 32 ]]; then
                log_error "Intel 'iwlwifi' restricts 5 GHz AP mode (LAR/no-IR) on single-channel adapters."
                local nm_conn=""
                if declare -F nm_get_active_connection_for_device >/dev/null 2>&1; then
                    nm_conn="$(nm_get_active_connection_for_device "${upstream_iface}")"
                fi
                if [[ -n "${nm_conn}" ]]; then
                    log_error "Fix: Switch '${nm_conn}' to 2.4 GHz: sudo nmcli connection modify \"${nm_conn}\" 802-11-wireless.band bg && sudo nmcli connection up \"${nm_conn}\""
                else
                    log_error "Fix: Connect '${upstream_iface}' to a 2.4 GHz Wi-Fi network (or use wired/USB Wi-Fi)."
                fi
            elif [[ "${selected_channel}" -ge 32 ]]; then
                log_error "Fix: Set your country code (sudo ubuntu-hotspot config set country <CODE>) or connect upstream to a non-DFS / 2.4 GHz network."
            fi
            die "Selected channel ${selected_channel} cannot be used for AP mode on ${phy}."
        fi
    fi

    # shellcheck disable=SC2034
    SELECTED_CHANNEL="${selected_channel}"
    # shellcheck disable=SC2034
    SELECTED_BAND="${selected_band}"
}

subnet_prefix_len() {
    local subnet="$1"
    printf '%s' "${subnet#*/}"
}

subnet_to_netmask() {
    local prefix
    prefix="$(subnet_prefix_len "$1")"
    local mask=$(( 0xFFFFFFFF ^ ((1 << (32 - prefix)) - 1) ))
    printf '%d.%d.%d.%d' \
        $(( (mask >> 24) & 255 )) \
        $(( (mask >> 16) & 255 )) \
        $(( (mask >> 8) & 255 )) \
        $(( mask & 255 ))
}

assign_gateway_ip() {
    local ap_iface="$1"
    local gateway_ip="$2"
    local subnet="$3"
    local prefix
    prefix="$(subnet_prefix_len "${subnet}")"
    local cidr="${gateway_ip}/${prefix}"

    if ip -4 addr show dev "${ap_iface}" 2>/dev/null | grep -qF "${cidr}"; then
        log_info "Gateway IP ${cidr} is already assigned to '${ap_iface}'."
        state_set "ADDED_GATEWAY_IP" "0"
        state_set "GATEWAY_CIDR" "${cidr}"
        return 0
    fi

    log_info "Assigning gateway IP ${cidr} to '${ap_iface}'..."
    if ! ip addr add "${cidr}" dev "${ap_iface}"; then
        die "Failed to assign ${cidr} to '${ap_iface}'."
    fi
    state_set "ADDED_GATEWAY_IP" "1"
    state_set "GATEWAY_CIDR" "${cidr}"
}

remove_gateway_ip() {
    local ap_iface="$1"
    local cidr="$2"
    local added="${3:-0}"

    if [[ "${added}" != "1" || -z "${cidr}" ]]; then
        return 0
    fi
    if ip -4 addr show dev "${ap_iface}" 2>/dev/null | grep -qF "${cidr}"; then
        log_info "Removing gateway IP ${cidr} from '${ap_iface}'..."
        ip addr del "${cidr}" dev "${ap_iface}" 2>/dev/null || true
    fi
}
