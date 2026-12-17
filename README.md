# Ubuntu Hotspot WiFi (`ubuntu-hotspot`)

An open-source Linux CLI application to turn your Ubuntu laptop into a WPA2 Wi-Fi hotspot while keeping your existing Wi-Fi (or wired) internet connection active—complete with NAT internet sharing, diagnostics, and real-time connected-device monitoring.

---

## Features

- **Concurrent Wi-Fi Client + Hotspot**: Creates a virtual AP interface (e.g., `ap0`) on the same physical radio as your upstream Wi-Fi (`wlo1`) when supported by your adapter.
- **Automatic Channel & Regulatory Checks**: Detects your upstream Wi-Fi frequency/channel and validates regulatory rules (rejecting unsupported DFS/`no-IR` channels with clear explanations).
- **Non-Destructive Networking**:
  - Sets only the virtual AP interface to unmanaged in NetworkManager and restores state on stop.
  - Runs an isolated `hostapd` and DHCP-only `dnsmasq` (`port=0` to avoid `systemd-resolved` port-53 conflicts).
  - Tracks its own `iptables`/`nftables` NAT rules and `net.ipv4.ip_forward` state—never flushes your firewall.
- **Transactional Startup & Idempotent Shutdown**: Automatically rolls back partial changes if any startup step fails.
- **Connected Device Monitoring**: Python 3 monitor correlating `iw station dump` with `dnsmasq` leases (`table`, `--json`, and `--watch` modes).
- **Built-in Diagnostics**: `ubuntu-hotspot doctor` checks drivers, AP/concurrency capabilities, channels, services, and connectivity.
- **Optional Boot Service**: Includes a `systemd` unit (`ubuntu-hotspot.service`).

---

## Terminal Examples

### Check Status
```text
Ubuntu Hotspot WiFi Status

  Hotspot:           RUNNING
  SSID:              MyHotspot
  AP Interface:      ap0 (UP (AP))
  Upstream:          wlo1
  Gateway:           10.42.0.1
  Channel:           40
  Security:          WPA2
  Hostapd:           RUNNING (PID 12345)
  Dnsmasq:           RUNNING (PID 12346)
  IP Forwarding:     ENABLED
  Connected Devices: 2
  Internet Sharing:  AVAILABLE
```

### Monitor Connected Devices
```text
Ubuntu Hotspot WiFi - Connected Devices

Interface: ap0
Gateway:   10.42.0.1
SSID:      MyHotspot

+---------------+-------------+-------------------+---------+-----------+-----------+
| IP Address    | Hostname    | MAC Address       | Signal  | RX Bytes  | TX Bytes  |
+---------------+-------------+-------------------+---------+-----------+-----------+
| 10.42.0.10    | Android     | AA:BB:CC:DD:EE:FF | -48 dBm | 1.2 MB    | 2.4 MB    |
| 10.42.0.11    | Laptop      | 11:22:33:44:55:66 | -55 dBm | 3.1 MB    | 1.8 MB    |
+---------------+-------------+-------------------+---------+-----------+-----------+

Connected devices: 2
Note: RX/TX counters are station-level interface counters since association.
```
*(Illustrative example output.)*

---

## Requirements & Supported Distributions

- **Primary Target**: Ubuntu 22.04 LTS / 24.04 LTS (and Ubuntu/Debian-based distributions).
- **Packages**: `bash`, `python3`, `iw`, `iproute2`, `hostapd`, `dnsmasq`, `iptables` (or `nftables`), `util-linux` (`flock`), `network-manager` (`nmcli`, when NetworkManager is used).
- **Hardware Support**:
  - **Reference Hardware**: HP Pavilion with **Realtek RTL8852AE (`rtw89_8852ae`)**, Kernel `6.8.0-136-generic`, NetworkManager `1.36.6`.
  - **Other Adapters**: Expected to work on any `nl80211` Wi-Fi adapter whose `iw list` output reports both `AP` mode and a valid `managed` + `AP` interface combination. Not every Wi-Fi adapter supports simultaneous client and AP operation.

---

## Installation

### One-Line Install
```bash
curl -fsSL https://raw.githubusercontent.com/shahbajjamil/ubuntu-hotspot/main/install.sh | sudo bash
```

To also enable automatic startup at boot:
```bash
curl -fsSL https://raw.githubusercontent.com/shahbajjamil/ubuntu-hotspot/main/install.sh | sudo bash -s -- --enable-service
```

### Install from Source
```bash
git clone https://github.com/shahbajjamil/ubuntu-hotspot.git
cd ubuntu-hotspot
sudo ./install.sh
```

### Updating
Automatically fetch and install the latest published GitHub release (preserving your `/etc/ubuntu-hotspot-wifi/config`):
```bash
sudo ubuntu-hotspot update
```
Or update to a specific tag or branch:
```bash
sudo ubuntu-hotspot update --ref main
```

See [docs/INSTALLATION.md](docs/INSTALLATION.md) for non-interactive flags, `--no-deps`, `--enable-service`, and uninstallation.

---

## Quick Start

1. **Configure your hotspot SSID, password, and country code**:
   ```bash
   sudo ubuntu-hotspot config
   ```
   Or set them directly:
   ```bash
   sudo ubuntu-hotspot config set ssid MyHotspot
   sudo ubuntu-hotspot config set password YourStrongPassword
   sudo ubuntu-hotspot config set country US
   ```
2. **Run diagnostics**:
   ```bash
   sudo ubuntu-hotspot doctor
   ```
3. **Start the hotspot**:
   ```bash
   sudo ubuntu-hotspot start
   ```
4. **Monitor connected devices**:
   ```bash
   sudo ubuntu-hotspot devices
   sudo ubuntu-hotspot devices --watch
   sudo ubuntu-hotspot devices --json
   ```
5. **Stop the hotspot**:
   ```bash
   sudo ubuntu-hotspot stop
   ```

---

## CLI Command Reference

| Command | Description |
| :--- | :--- |
| `sudo ubuntu-hotspot start` | Start the hotspot and NAT internet sharing |
| `sudo ubuntu-hotspot stop` | Stop the hotspot and restore system state |
| `sudo ubuntu-hotspot restart` | Cleanly restart the hotspot |
| `sudo ubuntu-hotspot status` | Show live daemon, interface, and sharing status |
| `sudo ubuntu-hotspot devices [--json\|--watch]` | List connected Wi-Fi stations and DHCP leases |
| `sudo ubuntu-hotspot config` | Run interactive configuration wizard |
| `sudo ubuntu-hotspot config show` | Show configuration (password is masked) |
| `sudo ubuntu-hotspot config set <key> <val>` | Update a setting (`ssid`, `password`, `country`, etc.) |
| `sudo ubuntu-hotspot logs [--service S] [-f]` | View `app`, `hostapd`, `dnsmasq`, or `all` logs |
| `ubuntu-hotspot doctor` | Run hardware, driver, and system diagnostics |
| `sudo ubuntu-hotspot install` | Run installer |
| `sudo ubuntu-hotspot update [--ref REF] [--no-restart]` | Update to the latest GitHub release (preserves config) |
| `sudo ubuntu-hotspot uninstall` | Run uninstaller |
| `ubuntu-hotspot --help` / `--version` | Show help or version |

---

## Configuration

Configuration is stored in `/etc/ubuntu-hotspot-wifi/config` with `0600` (`root:root`) permissions:

```ini
SSID="UbuntuHotspot"
PASSWORD="REPLACE_WITH_YOUR_PASSWORD"
UPSTREAM_INTERFACE="auto"
AP_INTERFACE="ap0"
AP_MAC="auto"
GATEWAY="10.42.0.1"
SUBNET="10.42.0.0/24"
DHCP_START="10.42.0.10"
DHCP_END="10.42.0.100"
DNS_SERVERS="1.1.1.1,8.8.8.8"
COUNTRY_CODE="US"
BAND="auto"
CHANNEL="auto"
SECURITY="wpa2"
```

Never hardcode or commit your Wi-Fi password. Passwords are masked in `config show` and never written to logs.

---

## How Internet Sharing Works

1. A virtual `__ap` interface (`ap0`) is created on the same `phy` as your upstream Wi-Fi (`wlo1`) and assigned a locally administered unicast MAC address.
2. NetworkManager is instructed not to manage `ap0` (`nmcli device set ap0 managed no`) while leaving `wlo1` untouched.
3. `hostapd` turns `ap0` into a WPA2-PSK (CCMP) access point on a compatible channel (matching the upstream Wi-Fi channel for single-radio adapters).
4. `dnsmasq` leases IPv4 addresses (`10.42.0.10–10.42.0.100`), gateway (`10.42.0.1`), and DNS (`1.1.1.1, 8.8.8.8`) to clients.
5. `sysctl` enables `net.ipv4.ip_forward=1`, and `iptables` (or `nftables`) applies `MASQUERADE` NAT and `FORWARD` rules between `ap0` and the upstream interface.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the full design.

---

## Connected-Device Monitoring

`ubuntu-hotspot devices` uses `iw dev <ap> station dump` as the **authoritative** source of currently associated Wi-Fi clients (since a DHCP lease alone does not prove a device is still connected). It matches each station's MAC address against active leases in `/var/lib/ubuntu-hotspot-wifi/dnsmasq.leases`. Missing IP addresses, hostnames, or signal/traffic metrics are displayed safely as `Unknown`.

---

## Known Limitations & Troubleshooting

- **Single-Radio Channel Constraint**: Most laptop Wi-Fi adapters have 1 radio (`channels <= 1`), so the hotspot must use the same channel as your upstream Wi-Fi.
- **DFS / `no-IR` Channels**: If your upstream Wi-Fi is on a 5 GHz DFS channel (52–144), `hostapd` cannot beacon on it in concurrent mode. Switch the upstream router to a non-DFS channel or 2.4 GHz.
- **IPv6**: Currently supports IPv4 NAT only; IPv6 traffic is not routed/NATed.
- **Captive Portals / 802.1X**: Some corporate or public Wi-Fi networks block tethered clients upstream.

See [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) for solutions.

---

## Contributing

Contributions are welcome! Please read [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md), and run `make test` before submitting a pull request.

## License

Licensed under the [MIT License](LICENSE).

## Trademark Disclaimer

Ubuntu Hotspot WiFi is an independent, community-developed open-source project and is **not** officially affiliated with, endorsed by, or sponsored by Canonical Ltd. or Ubuntu.
