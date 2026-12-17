# Ubuntu Hotspot WiFi — Feature Roadmap

This document tracks planned and proposed features for upcoming releases of **Ubuntu Hotspot WiFi**.

Contributions are welcome—see [CONTRIBUTING.md](../CONTRIBUTING.md) if you would like to implement any item below.

---

## Upcoming Features

### User Interface (TUI & Desktop GUI)
- [ ] **Interactive Terminal UI (`ubuntu-hotspot tui`)** — App-like terminal dashboard (built with Python `curses` or `textual`) for one-key Start/Stop/Restart, live connected-device table, real-time traffic/signal stats, log viewer, and interactive settings editor.
- [ ] **Desktop GUI & System Tray App (`ubuntu-hotspot-gui`)** — Native Ubuntu desktop application (GTK / PyGObject or Tkinter) + top-bar system tray indicator to toggle the hotspot, view connected devices, edit SSID/password, and display a scannable Wi-Fi QR code.

### CLI & User Experience
- [ ] **Wi-Fi QR Code (`ubuntu-hotspot qr`)** — Print a scannable `WIFI:T:WPA;S:<SSID>;P:<PASSWORD>;;` QR code in the terminal for quick mobile connections.
- [ ] **Bash & Zsh Autocompletion** — Tab-completion for subcommands (`start`, `stop`, `devices`, `config set <key>`, etc.), installed automatically by `install.sh`.
- [ ] **Man Page (`ubuntu-hotspot.1`)** — Standard manual page installed under `/usr/local/share/man/man1/`.

### Networking & Security
- [ ] **WPA3 / WPA2-WPA3 Transition Mode** — Add `SECURITY="wpa3"` (`SAE`) support in `hostapd.sh` for Wi-Fi 6 adapters (such as Realtek RTL8852AE).
- [ ] **Hidden SSID Support** — Add `HIDDEN="true|false"` config option (`ignore_broadcast_ssid=1` in `hostapd.conf`).
- [ ] **Client Block / Disconnect (`ubuntu-hotspot block <MAC>`)** — Disconnect or block specific client MAC addresses using `iw` / `iptables`.
- [ ] **Upstream Channel-Switch Hook** — NetworkManager dispatcher script (`/etc/NetworkManager/dispatcher.d/`) to restart the hotspot if the upstream Wi-Fi reconnects on a different channel.
- [ ] **IPv6 Support (Optional)** — Investigate NDP proxying or IPv6 NAT for dual-stack upstream networks.

### Device Monitoring
- [ ] **Friendly Device Aliases** — Map known MAC addresses in `/etc/ubuntu-hotspot-wifi/aliases` so `devices` displays custom names instead of `Unknown`.
- [ ] **Live Bandwidth Rate (`KB/s`) in `--watch`** — Calculate delta RX/TX throughput per second between refresh ticks in `src/monitor/devices.py`.

### Packaging & CI
- [ ] **GitHub Actions CI (`.github/workflows/ci.yml`)** — Run `make test` and `shellcheck` automatically on every push and pull request.
- [ ] **`.deb` Package Releases** — Build and attach `.deb` packages to GitHub Releases for `apt install ./ubuntu-hotspot_*.deb`.

---

## Completed in `v0.1.0`
- [x] Core engine (`interfaces.sh`, `network.sh`, `hostapd.sh`, `dnsmasq.sh`, `firewall.sh`, `startup.sh`, `shutdown.sh`, `common.sh`)
- [x] CLI subcommands (`start`, `stop`, `restart`, `status`, `devices`, `config`, `logs`, `doctor`, `install`, `update`, `uninstall`)
- [x] Python 3 connected-device monitor (`table`, `--json`, `--watch`)
- [x] Root & script installer (`curl | sudo bash` one-liner), uninstaller, and `systemd` unit
- [x] Mocked unit test suite (46 tests) and hardware integration checklist
