#!/usr/bin/env bash
# Configuration loading, validation, masking, atomic persistence, and interactive wizard.

if [[ -n "${_UBUNTU_HOTSPOT_CONFIG_CLI_SH:-}" ]]; then
    return 0
fi
readonly _UBUNTU_HOTSPOT_CONFIG_CLI_SH=1

validate_ssid() {
    local ssid="$1"
    if [[ -z "${ssid}" || "${#ssid}" -gt 32 ]]; then
        log_error "SSID must be between 1 and 32 characters."
        return 1
    fi
    if [[ "${ssid}" == *$'\n'* || "${ssid}" == *$'\r'* ]]; then
        log_error "SSID must not contain newline characters."
        return 1
    fi
}

validate_password() {
    local pass="$1"
    if [[ "${#pass}" -lt 8 || "${#pass}" -gt 63 ]]; then
        log_error "Password must be between 8 and 63 characters (WPA2-PSK requirement)."
        return 1
    fi
    if [[ "${pass}" == *$'\n'* || "${pass}" == *$'\r'* ]]; then
        log_error "Password must not contain newline characters."
        return 1
    fi
}

validate_interface_name() {
    local iface="$1"
    if [[ "${iface}" == "auto" ]]; then
        return 0
    fi
    if [[ ! "${iface}" =~ ^[a-zA-Z0-9_.-]{1,15}$ ]]; then
        log_error "Invalid interface name '${iface}' (must be 1-15 alphanumeric/._- characters)."
        return 1
    fi
}

validate_country_code() {
    local cc="$1"
    if [[ "${cc}" == "auto" ]]; then
        return 0
    fi
    if [[ ! "${cc}" =~ ^[A-Z]{2}$ ]]; then
        log_error "COUNTRY_CODE must be 'auto' or a 2-letter uppercase ISO 3166-1 code (e.g., US, IN, GB)."
        return 1
    fi
}

validate_band() {
    local band="$1"
    case "${band}" in
        auto|2.4|5) return 0 ;;
        *)
            log_error "BAND must be one of: auto, 2.4, 5."
            return 1
            ;;
    esac
}

validate_channel() {
    local ch="$1"
    if [[ "${ch}" == "auto" ]]; then
        return 0
    fi
    if [[ ! "${ch}" =~ ^[0-9]+$ ]] || [[ "${ch}" -lt 1 || "${ch}" -gt 177 ]]; then
        log_error "CHANNEL must be 'auto' or a valid Wi-Fi channel number (1-177)."
        return 1
    fi
}

validate_security() {
    local sec="$1"
    case "${sec}" in
        wpa2|open) return 0 ;;
        *)
            log_error "Unsupported SECURITY '${sec}'. Use 'wpa2' or 'open'."
            return 1
            ;;
    esac
}

validate_bool() {
    local name="$1"
    local val="$2"
    case "${val}" in
        true|false) return 0 ;;
        *)
            log_error "${name} must be 'true' or 'false'."
            return 1
            ;;
    esac
}

validate_network_params() {
    local gateway="$1"
    local subnet="$2"
    local dhcp_start="$3"
    local dhcp_end="$4"

    python3 - "${gateway}" "${subnet}" "${dhcp_start}" "${dhcp_end}" <<'PYEOF'
import ipaddress
import sys

gateway_s, subnet_s, start_s, end_s = sys.argv[1:5]
try:
    net = ipaddress.IPv4Network(subnet_s, strict=True)
except ValueError as exc:
    print(f"[ERROR] Invalid SUBNET '{subnet_s}': {exc}", file=sys.stderr)
    sys.exit(1)

if net.prefixlen > 30:
    print(f"[ERROR] SUBNET '{subnet_s}' is too small (prefix must be <= 30).", file=sys.stderr)
    sys.exit(1)

try:
    gw = ipaddress.IPv4Address(gateway_s)
    start = ipaddress.IPv4Address(start_s)
    end = ipaddress.IPv4Address(end_s)
except ValueError as exc:
    print(f"[ERROR] Invalid IPv4 address: {exc}", file=sys.stderr)
    sys.exit(1)

for label, addr in [("GATEWAY", gw), ("DHCP_START", start), ("DHCP_END", end)]:
    if addr not in net or addr == net.network_address or addr == net.broadcast_address:
        print(f"[ERROR] {label} ({addr}) must be a usable host address inside {net}.", file=sys.stderr)
        sys.exit(1)

if int(start) > int(end):
    print(f"[ERROR] DHCP_START ({start}) must be <= DHCP_END ({end}).", file=sys.stderr)
    sys.exit(1)

if int(start) <= int(gw) <= int(end):
    print(f"[ERROR] GATEWAY ({gw}) must not fall inside DHCP range {start}-{end}.", file=sys.stderr)
    sys.exit(1)
PYEOF
}

validate_all_config() {
    validate_ssid "${SSID:-}" || return 1
    if [[ -n "${PASSWORD:-}" ]]; then
        validate_password "${PASSWORD}" || return 1
    fi
    validate_interface_name "${UPSTREAM_INTERFACE:-auto}" || return 1
    if [[ "${AP_INTERFACE:-}" == "auto" ]] || ! validate_interface_name "${AP_INTERFACE:-}"; then
        log_error "AP_INTERFACE must be a valid interface name (e.g., ap0)."
        return 1
    fi
    validate_country_code "${COUNTRY_CODE:-}" || return 1
    validate_band "${BAND:-auto}" || return 1
    validate_channel "${CHANNEL:-auto}" || return 1
    validate_security "${SECURITY:-wpa2}" || return 1
    validate_bool "AUTO_SWITCH_2G" "${AUTO_SWITCH_2G:-true}" || return 1
    validate_network_params "${GATEWAY:-}" "${SUBNET:-}" "${DHCP_START:-}" "${DHCP_END:-}" || return 1
}

save_config_file() {
    ensure_runtime_dirs
    {
        printf '# Ubuntu Hotspot WiFi Configuration\n'
        printf '# Managed by ubuntu-hotspot config (permissions: 0600)\n\n'
        printf 'SSID=%q\n' "${SSID}"
        printf 'PASSWORD=%q\n' "${PASSWORD}"
        printf 'UPSTREAM_INTERFACE=%q\n' "${UPSTREAM_INTERFACE}"
        printf 'AP_INTERFACE=%q\n' "${AP_INTERFACE}"
        printf 'AP_MAC=%q\n' "${AP_MAC:-auto}"
        printf 'GATEWAY=%q\n' "${GATEWAY}"
        printf 'SUBNET=%q\n' "${SUBNET}"
        printf 'DHCP_START=%q\n' "${DHCP_START}"
        printf 'DHCP_END=%q\n' "${DHCP_END}"
        printf 'DNS_SERVERS=%q\n' "${DNS_SERVERS:-1.1.1.1,8.8.8.8}"
        printf 'COUNTRY_CODE=%q\n' "${COUNTRY_CODE}"
        printf 'BAND=%q\n' "${BAND}"
        printf 'CHANNEL=%q\n' "${CHANNEL}"
        printf 'SECURITY=%q\n' "${SECURITY}"
        printf 'AUTO_SWITCH_2G=%q\n' "${AUTO_SWITCH_2G:-true}"
    } | atomic_write_file "${HOTSPOT_CONFIG_FILE}" "0600"
}

config_show() {
    load_runtime_config
    local pw_display="<not set>"
    if [[ "${SECURITY:-wpa2}" == "open" || -z "${PASSWORD:-}" ]]; then
        if [[ "${SECURITY:-wpa2}" == "open" ]]; then
            pw_display="<none (open network)>"
        else
            pw_display="<not set> (run: sudo ubuntu-hotspot config set password <passphrase>)"
        fi
    else
        pw_display="******** (configured)"
    fi

    printf 'Ubuntu Hotspot WiFi Configuration (%s)\n\n' "${HOTSPOT_CONFIG_FILE}"
    printf '  SSID:               %s\n' "${SSID:-}"
    printf '  Password:           %s\n' "${pw_display}"
    printf '  Upstream Interface: %s\n' "${UPSTREAM_INTERFACE:-auto}"
    printf '  AP Interface:       %s\n' "${AP_INTERFACE:-ap0}"
    printf '  AP MAC:             %s\n' "${AP_MAC:-auto}"
    printf '  Gateway:            %s\n' "${GATEWAY:-}"
    printf '  Subnet:             %s\n' "${SUBNET:-}"
    printf '  DHCP Range:         %s - %s\n' "${DHCP_START:-}" "${DHCP_END:-}"
    printf '  DNS Servers:        %s\n' "${DNS_SERVERS:-}"
    printf '  Country Code:       %s\n' "${COUNTRY_CODE:-}"
    printf '  Band:               %s\n' "${BAND:-auto}"
    printf '  Channel:            %s\n' "${CHANNEL:-auto}"
    printf '  Security:           %s\n' "${SECURITY:-wpa2}"
    printf '  Auto Switch 2.4GHz: %s\n' "${AUTO_SWITCH_2G:-true}"
}

config_set() {
    require_root
    local key="${1:-}"
    local val="${2:-}"
    if [[ -z "${key}" || $# -lt 2 ]]; then
        die "Usage: sudo ubuntu-hotspot config set <key> <value>"
    fi

    load_runtime_config
    local lower_key
    lower_key="$(tr '[:upper:]' '[:lower:]' <<< "${key}")"

    case "${lower_key}" in
        ssid)
            validate_ssid "${val}" || exit 1
            SSID="${val}"
            ;;
        password|passphrase)
            if [[ -z "${val}" ]]; then
                PASSWORD=""
                SECURITY="open"
                log_warn "Empty password set; switching SECURITY to 'open' (no Wi-Fi password)."
            else
                validate_password "${val}" || exit 1
                PASSWORD="${val}"
                if [[ "${SECURITY:-wpa2}" == "open" ]]; then
                    SECURITY="wpa2"
                fi
            fi
            ;;
        upstream|upstream_interface)
            validate_interface_name "${val}" || exit 1
            UPSTREAM_INTERFACE="${val}"
            ;;
        ap_interface|ap)
            validate_interface_name "${val}" || exit 1
            [[ "${val}" != "auto" ]] || die "AP_INTERFACE cannot be 'auto'."
            AP_INTERFACE="${val}"
            ;;
        ap_mac|mac)
            AP_MAC="${val}"
            ;;
        gateway)
            validate_network_params "${val}" "${SUBNET}" "${DHCP_START}" "${DHCP_END}" || exit 1
            GATEWAY="${val}"
            ;;
        subnet)
            validate_network_params "${GATEWAY}" "${val}" "${DHCP_START}" "${DHCP_END}" || exit 1
            SUBNET="${val}"
            ;;
        dhcp_start)
            validate_network_params "${GATEWAY}" "${SUBNET}" "${val}" "${DHCP_END}" || exit 1
            DHCP_START="${val}"
            ;;
        dhcp_end)
            validate_network_params "${GATEWAY}" "${SUBNET}" "${DHCP_START}" "${val}" || exit 1
            DHCP_END="${val}"
            ;;
        dns|dns_servers)
            DNS_SERVERS="${val}"
            ;;
        country|country_code)
            if [[ "$(tr '[:upper:]' '[:lower:]' <<< "${val}")" == "auto" ]]; then
                val="auto"
            else
                val="$(tr '[:lower:]' '[:upper:]' <<< "${val}")"
            fi
            validate_country_code "${val}" || exit 1
            COUNTRY_CODE="${val}"
            ;;
        band)
            validate_band "${val}" || exit 1
            BAND="${val}"
            ;;
        channel)
            validate_channel "${val}" || exit 1
            CHANNEL="${val}"
            ;;
        security)
            val="$(tr '[:upper:]' '[:lower:]' <<< "${val}")"
            validate_security "${val}" || exit 1
            SECURITY="${val}"
            if [[ "${SECURITY}" == "open" ]]; then
                PASSWORD=""
            fi
            ;;
        auto_switch_2g)
            validate_bool "AUTO_SWITCH_2G" "${val}" || exit 1
            AUTO_SWITCH_2G="${val}"
            ;;
        *)
            die "Unknown configuration key '${key}'."
            ;;
    esac

    validate_all_config || exit 1
    save_config_file
    if [[ "${lower_key}" == "password" || "${lower_key}" == "passphrase" ]]; then
        log_info "Updated hotspot password in ${HOTSPOT_CONFIG_FILE} (mode 0600)."
    else
        log_info "Updated ${lower_key}='${val}' in ${HOTSPOT_CONFIG_FILE}."
    fi
}

config_wizard() {
    local mode="${1:-quick}"
    require_root
    load_runtime_config

    printf 'Ubuntu Hotspot WiFi - Interactive Configuration\n\n'

    local input_ssid input_pass
    read -r -p "Hotspot SSID [${SSID:-UbuntuHotspot}]: " input_ssid
    SSID="${input_ssid:-${SSID:-UbuntuHotspot}}"
    validate_ssid "${SSID}" || exit 1

    local pw_prompt="Hotspot WPA2 Password (8-63 chars, or leave blank for open network): "
    if [[ -n "${PASSWORD:-}" ]]; then
        pw_prompt="Hotspot WPA2 Password (8-63 chars, leave blank to keep current, or type 'none' for open): "
    fi

    while true; do
        read -r -s -p "${pw_prompt}" input_pass
        printf '\n'
        if [[ -z "${input_pass}" ]]; then
            if [[ -z "${PASSWORD:-}" ]]; then
                SECURITY="open"
                log_warn "No password entered; configuring an open (unencrypted) hotspot."
                break
            fi
            break
        elif [[ "${input_pass}" == "none" ]]; then
            PASSWORD=""
            SECURITY="open"
            log_warn "Password cleared; configuring an open (unencrypted) hotspot."
            break
        fi
        if validate_password "${input_pass}"; then
            PASSWORD="${input_pass}"
            SECURITY="wpa2"
            break
        fi
    done

    if [[ "${mode}" == "full" ]]; then
        local input_cc input_upstream input_ap input_gw input_sub input_dstart input_dend input_auto2g
        read -r -p "Country Code ('auto' or 2-letter ISO) [${COUNTRY_CODE:-auto}]: " input_cc
        COUNTRY_CODE="${input_cc:-${COUNTRY_CODE:-auto}}"
        if [[ "$(tr '[:upper:]' '[:lower:]' <<< "${COUNTRY_CODE}")" == "auto" ]]; then
            COUNTRY_CODE="auto"
        else
            COUNTRY_CODE="$(tr '[:lower:]' '[:upper:]' <<< "${COUNTRY_CODE}")"
        fi
        validate_country_code "${COUNTRY_CODE}" || exit 1

        read -r -p "Upstream Interface (or 'auto') [${UPSTREAM_INTERFACE:-auto}]: " input_upstream
        UPSTREAM_INTERFACE="${input_upstream:-${UPSTREAM_INTERFACE:-auto}}"

        read -r -p "AP Virtual Interface [${AP_INTERFACE:-ap0}]: " input_ap
        AP_INTERFACE="${input_ap:-${AP_INTERFACE:-ap0}}"

        read -r -p "Gateway IP [${GATEWAY:-10.42.0.1}]: " input_gw
        GATEWAY="${input_gw:-${GATEWAY:-10.42.0.1}}"

        read -r -p "Subnet [${SUBNET:-10.42.0.0/24}]: " input_sub
        SUBNET="${input_sub:-${SUBNET:-10.42.0.0/24}}"

        read -r -p "DHCP Start [${DHCP_START:-10.42.0.10}]: " input_dstart
        DHCP_START="${input_dstart:-${DHCP_START:-10.42.0.10}}"

        read -r -p "DHCP End [${DHCP_END:-10.42.0.100}]: " input_dend
        DHCP_END="${input_dend:-${DHCP_END:-10.42.0.100}}"

        read -r -p "Auto-switch 5GHz upstream to 2.4GHz if needed (true/false) [${AUTO_SWITCH_2G:-true}]: " input_auto2g
        AUTO_SWITCH_2G="${input_auto2g:-${AUTO_SWITCH_2G:-true}}"
    fi

    validate_all_config || exit 1
    save_config_file
    log_info "Configuration saved securely to ${HOTSPOT_CONFIG_FILE} (mode 0600)."
}

config_reset() {
    require_root
    local auto_yes=0
    if [[ "${1:-}" == "-y" || "${1:-}" == "--yes" ]]; then
        auto_yes=1
    fi

    if [[ ${auto_yes} -eq 0 ]]; then
        local ans=""
        read -r -p "Reset configuration (${HOTSPOT_CONFIG_FILE}) to defaults? [y/N]: " ans
        if [[ ! "${ans}" =~ ^[Yy]$ ]]; then
            log_info "Configuration reset cancelled."
            return 0
        fi
    fi

    local default_conf="${HOTSPOT_ROOT_DIR:-}/config/default.conf"
    [[ -f "${default_conf}" ]] || die "Default configuration template not found at ${default_conf}."
    # shellcheck disable=SC1090
    source "${default_conf}"
    save_config_file
    log_info "Configuration reset to defaults in ${HOTSPOT_CONFIG_FILE}."
}

cmd_config() {
    local sub="${1:-wizard}"
    shift || true
    case "${sub}" in
        show)
            require_root
            config_show
            ;;
        set)
            config_set "$@"
            ;;
        reset)
            config_reset "$@"
            ;;
        --full|full)
            config_wizard "full"
            ;;
        wizard)
            config_wizard "quick"
            ;;
        *)
            die "Unknown config subcommand '${sub}'. Use: config, config --full, config show, config set <key> <value>, config reset."
            ;;
    esac
}
