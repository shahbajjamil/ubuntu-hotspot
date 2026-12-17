#!/usr/bin/env bash
# IPv4 forwarding and non-destructive NAT/FORWARD firewall management (iptables / nftables).

if [[ -n "${_UBUNTU_HOTSPOT_FIREWALL_SH:-}" ]]; then
    return 0
fi
readonly _UBUNTU_HOTSPOT_FIREWALL_SH=1

readonly HOTSPOT_IPT_COMMENT="ubuntu-hotspot-wifi"
readonly HOTSPOT_NFT_TABLE="ubuntu_hotspot"

detect_firewall_backend() {
    if command -v iptables >/dev/null 2>&1; then
        printf 'iptables'
    elif command -v nft >/dev/null 2>&1; then
        printf 'nftables'
    else
        die "Neither iptables nor nftables (nft) is installed."
    fi
}

enable_ip_forwarding() {
    local prev="0"
    if [[ -r /proc/sys/net/ipv4/ip_forward ]]; then
        prev="$(tr -d '[:space:]' < /proc/sys/net/ipv4/ip_forward)"
    fi
    state_set "PREV_IP_FORWARD" "${prev}"

    if [[ "${prev}" != "1" ]]; then
        log_info "Enabling IPv4 packet forwarding..."
        sysctl -w net.ipv4.ip_forward=1 >/dev/null
    else
        log_info "IPv4 packet forwarding is already enabled."
    fi
}

restore_ip_forwarding() {
    local prev="${1:-}"
    if [[ "${prev}" == "0" ]]; then
        log_info "Restoring IPv4 packet forwarding to 0..."
        sysctl -w net.ipv4.ip_forward=0 >/dev/null 2>&1 || true
    fi
}

_iptables_ensure_rule() {
    local table="$1"
    shift
    if ! iptables -w -t "${table}" -C "$@" 2>/dev/null; then
        iptables -w -t "${table}" -A "$@"
    fi
}

_iptables_delete_rule() {
    local table="$1"
    shift
    while iptables -w -t "${table}" -C "$@" 2>/dev/null; do
        iptables -w -t "${table}" -D "$@" 2>/dev/null || break
    done
}

setup_nat_and_forwarding() {
    local ap_iface="$1"
    local upstream_iface="$2"
    local backend
    backend="$(detect_firewall_backend)"

    state_set "FIREWALL_BACKEND" "${backend}"

    log_info "Configuring NAT and forwarding (${backend}) between '${ap_iface}' and '${upstream_iface}'..."
    if [[ "${backend}" == "iptables" ]]; then
        _iptables_ensure_rule nat POSTROUTING -o "${upstream_iface}" \
            -m comment --comment "${HOTSPOT_IPT_COMMENT}" -j MASQUERADE
        _iptables_ensure_rule filter FORWARD -i "${ap_iface}" -o "${upstream_iface}" \
            -m comment --comment "${HOTSPOT_IPT_COMMENT}" -j ACCEPT
        _iptables_ensure_rule filter FORWARD -i "${upstream_iface}" -o "${ap_iface}" \
            -m conntrack --ctstate RELATED,ESTABLISHED \
            -m comment --comment "${HOTSPOT_IPT_COMMENT}" -j ACCEPT
    else
        nft -f - <<EOF
table ip ${HOTSPOT_NFT_TABLE}
delete table ip ${HOTSPOT_NFT_TABLE}
table ip ${HOTSPOT_NFT_TABLE} {
    chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        oifname "${upstream_iface}" masquerade
    }
    chain forward {
        type filter hook forward priority filter; policy accept;
        iifname "${ap_iface}" oifname "${upstream_iface}" accept
        iifname "${upstream_iface}" oifname "${ap_iface}" ct state related,established accept
    }
}
EOF
    fi
}

teardown_nat_and_forwarding() {
    local ap_iface="$1"
    local upstream_iface="$2"
    local backend="${3:-}"

    if [[ -z "${backend}" ]]; then
        return 0
    fi

    log_info "Removing ubuntu-hotspot firewall rules (${backend})..."
    if [[ "${backend}" == "iptables" ]] && command -v iptables >/dev/null 2>&1; then
        if [[ -n "${upstream_iface}" ]]; then
            _iptables_delete_rule nat POSTROUTING -o "${upstream_iface}" \
                -m comment --comment "${HOTSPOT_IPT_COMMENT}" -j MASQUERADE
        fi
        if [[ -n "${ap_iface}" && -n "${upstream_iface}" ]]; then
            _iptables_delete_rule filter FORWARD -i "${ap_iface}" -o "${upstream_iface}" \
                -m comment --comment "${HOTSPOT_IPT_COMMENT}" -j ACCEPT
            _iptables_delete_rule filter FORWARD -i "${upstream_iface}" -o "${ap_iface}" \
                -m conntrack --ctstate RELATED,ESTABLISHED \
                -m comment --comment "${HOTSPOT_IPT_COMMENT}" -j ACCEPT
        fi
    elif [[ "${backend}" == "nftables" ]] && command -v nft >/dev/null 2>&1; then
        nft delete table ip "${HOTSPOT_NFT_TABLE}" 2>/dev/null || true
    fi
}
