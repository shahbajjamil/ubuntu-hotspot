#!/usr/bin/env bash
# Unit tests for configuration validation, masking, permissions, and CLI argument handling.

set -euo pipefail

REPO_ROOT="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

export HOTSPOT_ROOT_DIR="${REPO_ROOT}"
export HOTSPOT_CONFIG_DIR="${TMP_DIR}/etc"
export HOTSPOT_CONFIG_FILE="${HOTSPOT_CONFIG_DIR}/config"
export HOTSPOT_RUN_DIR="${TMP_DIR}/run"
export HOTSPOT_LOG_DIR="${TMP_DIR}/log"
export HOTSPOT_LIB_DIR="${TMP_DIR}/lib"
export HOTSPOT_STATE_FILE="${HOTSPOT_RUN_DIR}/state.env"
export HOTSPOT_LOCK_FILE="${HOTSPOT_RUN_DIR}/lock"
export HOTSPOT_LOG_FILE="${HOTSPOT_LOG_DIR}/ubuntu-hotspot.log"

# shellcheck source=src/core/common.sh
source "${REPO_ROOT}/src/core/common.sh"
# shellcheck source=src/cli/config.sh
source "${REPO_ROOT}/src/cli/config.sh"

PASS=0
FAIL=0

assert_ok() {
    local desc="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        printf '[PASS] %s\n' "${desc}"
        PASS=$((PASS + 1))
    else
        printf '[FAIL] %s (expected success)\n' "${desc}" >&2
        FAIL=$((FAIL + 1))
    fi
}

assert_fail() {
    local desc="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        printf '[FAIL] %s (expected failure)\n' "${desc}" >&2
        FAIL=$((FAIL + 1))
    else
        printf '[PASS] %s\n' "${desc}"
        PASS=$((PASS + 1))
    fi
}

# SSID validation
assert_ok "Valid SSID" validate_ssid "MyHotspot"
assert_fail "Empty SSID rejected" validate_ssid ""
assert_fail "Overlong SSID (>32 chars) rejected" validate_ssid "123456789012345678901234567890123"

# Password validation
assert_ok "Valid WPA2 password" validate_password "StrongPass123"
assert_fail "Short password (<8 chars) rejected" validate_password "short"
assert_fail "Overlong password (>63 chars) rejected" validate_password "$(printf 'a%.0s' {1..64})"

# Country / Band / Channel / Security
assert_ok "Valid country code auto" validate_country_code "auto"
assert_ok "Valid country code IN" validate_country_code "IN"
assert_fail "Lowercase country code rejected" validate_country_code "in"
assert_ok "Valid band 5" validate_band "5"
assert_fail "Invalid band 6" validate_band "6"
assert_ok "Valid channel 40" validate_channel "40"
assert_fail "Invalid channel 999" validate_channel "999"
assert_ok "Valid security wpa2" validate_security "wpa2"
assert_fail "Unsupported security wep" validate_security "wep"

# Network / DHCP range validation
assert_ok "Valid subnet and DHCP range" validate_network_params "10.42.0.1" "10.42.0.0/24" "10.42.0.10" "10.42.0.100"
assert_fail "Gateway inside DHCP range rejected" validate_network_params "10.42.0.50" "10.42.0.0/24" "10.42.0.10" "10.42.0.100"
assert_fail "DHCP start > end rejected" validate_network_params "10.42.0.1" "10.42.0.0/24" "10.42.0.100" "10.42.0.10"
assert_fail "DHCP end outside subnet rejected" validate_network_params "10.42.0.1" "10.42.0.0/24" "10.42.0.10" "10.42.1.10"

# Config save & password masking
load_runtime_config
# shellcheck disable=SC2034
SSID="TestNet"
# shellcheck disable=SC2034
PASSWORD="SecretTestPassword99"
save_config_file

if [[ "$(stat -c '%a' "${HOTSPOT_CONFIG_FILE}" 2>/dev/null || stat -f '%Lp' "${HOTSPOT_CONFIG_FILE}")" == "600" ]]; then
    printf '[PASS] Config file permissions are 0600\n'
    PASS=$((PASS + 1))
else
    printf '[FAIL] Config file permissions are not 0600\n' >&2
    FAIL=$((FAIL + 1))
fi

SHOW_OUT="$(config_show)"
if grep -q 'SecretTestPassword99' <<< "${SHOW_OUT}"; then
    printf '[FAIL] Password leaked in config_show output\n' >&2
    FAIL=$((FAIL + 1))
else
    printf '[PASS] Password masked in config_show output\n'
    PASS=$((PASS + 1))
fi

# Invalid CLI command
assert_fail "Invalid CLI subcommand rejected" "${REPO_ROOT}/bin/ubuntu-hotspot" "not-a-command"

printf '\nConfig tests: %d passed, %d failed\n' "${PASS}" "${FAIL}"
[[ ${FAIL} -eq 0 ]]
