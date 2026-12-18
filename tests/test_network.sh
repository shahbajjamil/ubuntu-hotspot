#!/usr/bin/env bash
# Unit tests for interface detection, channel selection, config generation, and firewall rules
# using mocked system binaries so host networking is never modified.

set -euo pipefail

REPO_ROOT="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

MOCK_BIN="${TMP_DIR}/mock_bin"
mkdir -p "${MOCK_BIN}"

export HOTSPOT_ROOT_DIR="${REPO_ROOT}"
export HOTSPOT_CONFIG_DIR="${TMP_DIR}/etc"
export HOTSPOT_CONFIG_FILE="${HOTSPOT_CONFIG_DIR}/config"
export HOTSPOT_RUN_DIR="${TMP_DIR}/run"
export HOTSPOT_LOG_DIR="${TMP_DIR}/log"
export HOTSPOT_LIB_DIR="${TMP_DIR}/lib"
export HOTSPOT_STATE_FILE="${HOTSPOT_RUN_DIR}/state.env"
export HOTSPOT_LOCK_FILE="${HOTSPOT_RUN_DIR}/lock"
export HOTSPOT_LOG_FILE="${HOTSPOT_LOG_DIR}/ubuntu-hotspot.log"
export HOTSPOT_HOSTAPD_CONF="${HOTSPOT_RUN_DIR}/hostapd.conf"
export HOTSPOT_HOSTAPD_PID="${HOTSPOT_RUN_DIR}/hostapd.pid"
export HOTSPOT_HOSTAPD_LOG="${HOTSPOT_LOG_DIR}/hostapd.log"
export HOTSPOT_DNSMASQ_CONF="${HOTSPOT_RUN_DIR}/dnsmasq.conf"
export HOTSPOT_DNSMASQ_PID="${HOTSPOT_RUN_DIR}/dnsmasq.pid"
export HOTSPOT_DNSMASQ_LOG="${HOTSPOT_LOG_DIR}/dnsmasq.log"
export HOTSPOT_DNSMASQ_LEASES="${HOTSPOT_LIB_DIR}/dnsmasq.leases"

# Create mocked ip binary
cat > "${MOCK_BIN}/ip" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == "-4 route show default" ]]; then
    echo "default via 192.168.0.1 dev wlo1 proto dhcp metric 600"
    exit 0
fi
if [[ "$*" == "link show dev wlo1" ]]; then
    echo "3: wlo1: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 state UP"
    exit 0
fi
if [[ "$*" == "-o link show" ]]; then
    echo "1: lo: <LOOPBACK> link/loopback 00:00:00:00:00:00"
    echo "3: wlo1: <BROADCAST,UP> link/ether aa:bb:cc:dd:ee:ff"
    exit 0
fi
exit 0
EOF

# Create mocked iw binary
cat > "${MOCK_BIN}/iw" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "dev" && "$2" == "wlo1" && "$3" == "link" ]]; then
    echo "Connected to 11:22:33:44:55:66 (on wlo1)"
    echo "	SSID: UpstreamNet"
    echo "	freq: 5200"
    exit 0
fi
if [[ "$1" == "dev" && "$2" == "wlo1" && "$3" == "info" ]]; then
    echo "Interface wlo1"
    echo "	wiphy 0"
    echo "	type managed"
    exit 0
fi
if [[ "$1" == "phy" && "$2" == "phy0" && "$3" == "info" ]]; then
    cat <<PHY
Wiphy phy0
	Supported interface modes:
		 * managed
		 * AP
	Band 1:
		Frequencies:
			* 2412 MHz [1] (20.0 dBm)
			* 2437 MHz [6] (20.0 dBm)
	Band 2:
		Frequencies:
			* 5180 MHz [36] (20.0 dBm)
			* 5200 MHz [40] (20.0 dBm)
			* 5220 MHz [44] (20.0 dBm) (no IR)
			* 5260 MHz [52] (20.0 dBm) (radar detection)
			* 5500 MHz [100] (disabled)
	valid interface combinations:
		 * #{ managed } <= 1, #{ AP } <= 1, total <= 2, #channels <= 1
PHY
    exit 0
fi
if [[ "$1" == "reg" && "$2" == "get" ]]; then
    cat <<REG
phy#0 (self-managed)
country IN: DFS-UNSET
	(5210 - 5230 @ 80), (6, 22), (N/A), NO-OUTDOOR, AUTO-BW, IR-CONCURRENT, PASSIVE-SCAN
REG
    exit 0
fi
exit 0
EOF

# Create mocked iptables binary recording calls
IPT_STATE="${TMP_DIR}/iptables.rules"
IPT_LOG="${TMP_DIR}/iptables.calls"
touch "${IPT_STATE}" "${IPT_LOG}"
cat > "${MOCK_BIN}/iptables" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "${IPT_LOG}"
args="\$*"
if [[ "\${args}" == *" -C "* ]]; then
    rule="\${args/-C /-A }"
    grep -qxF -- "\${rule}" "${IPT_STATE}"
    exit \$?
elif [[ "\${args}" == *" -A "* ]]; then
    echo "\${args}" >> "${IPT_STATE}"
    exit 0
elif [[ "\${args}" == *" -D "* ]]; then
    rule="\${args/-D /-A }"
    grep -vxF -- "\${rule}" "${IPT_STATE}" > "${IPT_STATE}.tmp" || true
    mv "${IPT_STATE}.tmp" "${IPT_STATE}"
    exit 0
fi
exit 0
EOF

chmod +x "${MOCK_BIN}/ip" "${MOCK_BIN}/iw" "${MOCK_BIN}/iptables"
export PATH="${MOCK_BIN}:${PATH}"

# shellcheck source=src/core/common.sh
source "${REPO_ROOT}/src/core/common.sh"
# shellcheck source=src/core/interfaces.sh
source "${REPO_ROOT}/src/core/interfaces.sh"
# shellcheck source=src/core/network.sh
source "${REPO_ROOT}/src/core/network.sh"
# shellcheck source=src/core/hostapd.sh
source "${REPO_ROOT}/src/core/hostapd.sh"
# shellcheck source=src/core/dnsmasq.sh
source "${REPO_ROOT}/src/core/dnsmasq.sh"
# shellcheck source=src/core/firewall.sh
source "${REPO_ROOT}/src/core/firewall.sh"

ensure_runtime_dirs
state_init

PASS=0
FAIL=0

assert_eq() {
    local desc="$1"
    local expected="$2"
    local actual="$3"
    if [[ "${expected}" == "${actual}" ]]; then
        printf '[PASS] %s\n' "${desc}"
        PASS=$((PASS + 1))
    else
        printf '[FAIL] %s (expected=%q, actual=%q)\n' "${desc}" "${expected}" "${actual}" >&2
        FAIL=$((FAIL + 1))
    fi
}

# Frequency & channel mapping
assert_eq "2437 MHz -> ch 6" "6" "$(freq_to_channel 2437)"
assert_eq "2484 MHz -> ch 14" "14" "$(freq_to_channel 2484)"
assert_eq "5200 MHz -> ch 40" "40" "$(freq_to_channel 5200)"
assert_eq "Ch 6 -> band g" "g" "$(channel_to_band 6)"
assert_eq "Ch 40 -> band a" "a" "$(channel_to_band 40)"
assert_eq "Subnet /24 -> netmask 255.255.255.0" "255.255.255.0" "$(subnet_to_netmask 10.42.0.0/24)"

# Interface & PHY checks
assert_eq "Detect upstream wlo1" "wlo1" "$(detect_upstream_interface auto)"
assert_eq "Get PHY phy0" "phy0" "$(get_phy_for_interface wlo1)"

if check_ap_support phy0 && check_concurrent_sta_ap_support phy0; then
    printf '[PASS] AP and concurrent STA+AP support detected on mocked phy0\n'
    PASS=$((PASS + 1))
else
    printf '[FAIL] Concurrent STA+AP check failed\n' >&2
    FAIL=$((FAIL + 1))
fi

# Channel selection & DFS rejection
select_channel_and_band "wlo1" "phy0" "auto" "auto"
assert_eq "Auto channel matches upstream 5200 MHz -> 40" "40" "${SELECTED_CHANNEL}"
assert_eq "Auto band matches ch 40 -> a" "a" "${SELECTED_BAND}"

if is_channel_allowed phy0 44 5220.0 >/dev/null 2>&1; then
    printf '[PASS] IR-CONCURRENT channel 44 allowed when upstream is 5220 MHz\n'
    PASS=$((PASS + 1))
else
    printf '[FAIL] IR-CONCURRENT channel 44 should be allowed when upstream is 5220 MHz\n' >&2
    FAIL=$((FAIL + 1))
fi

if is_channel_allowed phy0 44 >/dev/null 2>&1; then
    printf '[FAIL] no-IR channel 44 without matching upstream should be rejected\n' >&2
    FAIL=$((FAIL + 1))
else
    printf '[PASS] no-IR channel 44 without matching upstream rejected\n'
    PASS=$((PASS + 1))
fi

if is_channel_allowed phy0 52 >/dev/null 2>&1; then
    printf '[FAIL] DFS channel 52 should be rejected\n' >&2
    FAIL=$((FAIL + 1))
else
    printf '[PASS] DFS channel 52 rejected\n'
    PASS=$((PASS + 1))
fi

if is_channel_allowed phy0 100 >/dev/null 2>&1; then
    printf '[FAIL] Disabled channel 100 should be rejected\n' >&2
    FAIL=$((FAIL + 1))
else
    printf '[PASS] Disabled channel 100 rejected\n'
    PASS=$((PASS + 1))
fi

# Locally administered MAC generation
mac="$(generate_local_mac)"
if [[ "${mac}" =~ ^[0-9a-f]{2}(:[0-9a-f]{2}){5}$ ]]; then
    printf '[PASS] Generated valid MAC: %s\n' "${mac}"
    PASS=$((PASS + 1))
else
    printf '[FAIL] Invalid generated MAC: %s\n' "${mac}" >&2
    FAIL=$((FAIL + 1))
fi

# hostapd & dnsmasq config generation
generate_hostapd_conf "ap0" "TestSSID" "TestPass123" "IN" "a" "40"
if [[ -f "${HOTSPOT_HOSTAPD_CONF}" ]] && grep -q 'channel=40' "${HOTSPOT_HOSTAPD_CONF}"; then
    printf '[PASS] Generated hostapd.conf with channel 40\n'
    PASS=$((PASS + 1))
else
    printf '[FAIL] hostapd.conf missing expected content\n' >&2
    FAIL=$((FAIL + 1))
fi

generate_dnsmasq_conf "ap0" "10.42.0.1" "10.42.0.0/24" "10.42.0.10" "10.42.0.100" "1.1.1.1,8.8.8.8"
if [[ -f "${HOTSPOT_DNSMASQ_CONF}" ]] && grep -q 'dhcp-range=10.42.0.10,10.42.0.100,255.255.255.0,12h' "${HOTSPOT_DNSMASQ_CONF}"; then
    printf '[PASS] Generated dnsmasq.conf with expected DHCP range\n'
    PASS=$((PASS + 1))
else
    printf '[FAIL] dnsmasq.conf missing expected content\n' >&2
    FAIL=$((FAIL + 1))
fi

# Firewall idempotency & clean teardown
setup_nat_and_forwarding "ap0" "wlo1"
setup_nat_and_forwarding "ap0" "wlo1"
rule_count="$(wc -l < "${IPT_STATE}" | tr -d '[:space:]')"
assert_eq "Firewall rules added idempotently (3 rules)" "3" "${rule_count}"

teardown_nat_and_forwarding "ap0" "wlo1" "iptables"
rule_count_after="$(wc -l < "${IPT_STATE}" | tr -d '[:space:]')"
assert_eq "Firewall teardown removed all 3 app rules" "0" "${rule_count_after}"

if grep -q ' -F' "${IPT_LOG}"; then
    printf '[FAIL] Firewall flush (-F) must never be called\n' >&2
    FAIL=$((FAIL + 1))
else
    printf '[PASS] No destructive firewall flush (-F) executed\n'
    PASS=$((PASS + 1))
fi

printf '\nNetwork tests: %d passed, %d failed\n' "${PASS}" "${FAIL}"
[[ ${FAIL} -eq 0 ]]
