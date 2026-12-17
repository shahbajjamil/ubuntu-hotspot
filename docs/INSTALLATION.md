# Installation Guide

## Prerequisites

- Ubuntu 22.04 / 24.04 (or compatible Debian-based Linux distribution)
- A Wi-Fi adapter whose `nl80211` driver supports **AP mode** and **concurrent managed + AP** operation (or a wired upstream interface paired with an AP-capable Wi-Fi adapter)
- Root (`sudo`) access

### Required Packages
```bash
sudo apt update
sudo apt install hostapd dnsmasq iw iproute2 iptables python3 util-linux network-manager
```

## Installing Ubuntu Hotspot WiFi

### One-Line Install
```bash
curl -fsSL https://raw.githubusercontent.com/shahbajjamil/ubuntu-hotspot/main/install.sh | sudo bash
```

### Install from Source
1. Clone the repository:
   ```bash
   git clone https://github.com/shahbajjamil/ubuntu-hotspot.git
   cd ubuntu-hotspot
   ```
2. Run the installer:
   ```bash
   sudo ./scripts/install.sh
   ```
   Useful flags:
   - `--no-deps`: Skip `apt-get` dependency installation.
   - `--enable-service`: Enable `ubuntu-hotspot.service` to start automatically at boot.
   - `-y` / `--yes`: Non-interactive installation.

3. Configure your SSID, password, and country code:
   ```bash
   sudo ubuntu-hotspot config
   ```
   Or set them individually:
   ```bash
   sudo ubuntu-hotspot config set ssid MyHotspot
   sudo ubuntu-hotspot config set password YourStrongPassword
   sudo ubuntu-hotspot config set country US
   ```

4. Verify your hardware and environment:
   ```bash
   sudo ubuntu-hotspot doctor
   ```

## Uninstalling

```bash
sudo ubuntu-hotspot uninstall
```
You will be prompted before `/etc/ubuntu-hotspot-wifi`, `/var/log/ubuntu-hotspot-wifi`, and `/var/lib/ubuntu-hotspot-wifi` are removed. Pass `--purge` to remove everything without prompting, or `--keep-config` to preserve your settings.
