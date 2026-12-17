# Hardware Integration Test Checklist

Run this checklist on a real Linux laptop (primary reference: **Ubuntu 24.04 / Kernel 6.8+, NetworkManager, Realtek RTL8852AE / `rtw89_8852ae`**).

## 1. Pre-Flight Diagnostics
- [ ] Connect `wlo1` to an upstream Wi-Fi network (prefer a non-DFS channel for 5 GHz).
- [ ] Run `sudo ubuntu-hotspot doctor`.
- [ ] Verify `[OK]` for AP mode, concurrent `managed + AP` support, `hostapd`, `dnsmasq`, `iptables`/`nftables`, and upstream channel compatibility.

## 2. Configuration
- [ ] Run `sudo ubuntu-hotspot config set ssid TestHotspot`
- [ ] Run `sudo ubuntu-hotspot config set password <YourTestPassphrase>`
- [ ] Run `sudo ubuntu-hotspot config show` and verify the password is masked (`********`) and `/etc/ubuntu-hotspot-wifi/config` has `0600` permissions (`ls -l /etc/ubuntu-hotspot-wifi/config`).

## 3. Startup & Idempotency
- [ ] Run `sudo ubuntu-hotspot start`.
- [ ] Verify `wlo1` remains connected to the upstream Wi-Fi network.
- [ ] Verify `ap0` exists in `AP` mode (`iw dev ap0 info`) and has `10.42.0.1/24`.
- [ ] Run `sudo ubuntu-hotspot start` a second time; verify it exits `0` cleanly without duplicating processes or firewall rules.
- [ ] Run `sudo ubuntu-hotspot status`; verify `Hotspot: RUNNING`, `Hostapd: RUNNING`, `Dnsmasq: RUNNING`, `IP Forwarding: ENABLED`, `Internet Sharing: AVAILABLE`.

## 4. Client Association, DHCP, Internet & Monitoring
- [ ] Connect a phone/laptop to `TestHotspot`.
- [ ] Verify the client receives an IP in `10.42.0.10–10.42.0.100`, gateway `10.42.0.1`, and can browse the internet.
- [ ] Run `sudo ubuntu-hotspot devices`, `sudo ubuntu-hotspot devices --json`, and `sudo ubuntu-hotspot devices --watch`.
- [ ] Verify MAC, IP, hostname, signal, and RX/TX bytes match the connected client.

## 5. Shutdown & Cleanup
- [ ] Run `sudo ubuntu-hotspot stop`.
- [ ] Verify `ap0` is removed, `hostapd` and `dnsmasq` PIDs are gone, `ubuntu-hotspot-wifi` firewall rules are removed, and `wlo1` still has internet access.
- [ ] Run `sudo ubuntu-hotspot stop` a second time; verify idempotent exit `0`.
