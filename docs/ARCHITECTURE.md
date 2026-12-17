# Architecture

## Overview

Ubuntu Hotspot WiFi separates CLI UX, core Linux networking orchestration, and Python-based client monitoring:

- **CLI Layer** (`bin/ubuntu-hotspot`, `src/cli/commands.sh`, `src/cli/config.sh`): Parses subcommands, enforces root where needed, acquires an `flock` lock (`/run/ubuntu-hotspot-wifi/lock`), and validates configuration.
- **Core Engine** (`src/core/`):
  - `common.sh`: Logging, atomic file writes, runtime state persistence (`/run/ubuntu-hotspot-wifi/state.env`), and `/proc/<pid>/comm`-verified PID helpers.
  - `interfaces.sh`: Detects upstream interface (`ip route`), maps PHY, checks `iw phy` AP and concurrent `managed+AP` support, creates virtual `__ap` interface, generates a locally administered unicast MAC, and manages NetworkManager `managed` state.
  - `network.sh`: Verifies upstream IPv4 connectivity, maps upstream frequency to channel, rejects DFS/disabled/`no-IR` channels, and assigns/removes the gateway CIDR.
  - `hostapd.sh`: Generates `0600` runtime `hostapd.conf`, starts `hostapd`, and verifies the interface enters `AP` mode.
  - `dnsmasq.sh`: Runs an isolated DHCP server (`port=0` to avoid colliding with `systemd-resolved` on port 53) with dedicated lease, PID, and log files.
  - `firewall.sh`: Saves/restores `net.ipv4.ip_forward` and adds/removes only `ubuntu-hotspot-wifi`-tagged `iptables` rules (or `table ip ubuntu_hotspot` under `nftables`).
  - `startup.sh` / `shutdown.sh`: Transactional 20-step startup with `ERR`/`INT`/`TERM` rollback and idempotent 10-step shutdown.
- **Monitoring Layer** (`src/monitor/devices.py`): Queries `iw dev <ap> station dump` as the authoritative list of connected stations and enriches each MAC with IP/hostname from `dnsmasq.leases`.

## Packet Flow

1. Client associates with `<ap_iface>` (`hostapd`, WPA2-PSK/CCMP).
2. Client obtains IPv4 address, gateway (`10.42.0.1`), and DNS (`1.1.1.1, 8.8.8.8`) from `dnsmasq`.
3. Kernel IPv4 forwarding (`net.ipv4.ip_forward=1`) routes packets from `<ap_iface>` to `<upstream>`.
4. `FORWARD` permits `<ap_iface>` -> `<upstream>` and `RELATED,ESTABLISHED` return traffic.
5. `POSTROUTING` applies `MASQUERADE` on `<upstream>`.
