# Troubleshooting

Start by running the built-in diagnostics:
```bash
sudo ubuntu-hotspot doctor
```

## Common Issues

### 1. "Adapter does not report concurrent managed + AP support"
- **Cause**: Some Wi-Fi chips/drivers cannot run client (`managed`) and access point (`AP`) modes simultaneously on a single radio.
- **Check**: Run `iw list` and inspect `Supported interface modes` and `valid interface combinations`.
- **Workaround**: Use an Ethernet upstream connection (`UPSTREAM_INTERFACE=eth0`) or a second USB Wi-Fi adapter that supports AP mode.

### 2. "Channel X requires DFS/radar detection or forbids AP initiation (no IR)"
- **Cause**: Single-radio adapters with `channels <= 1` must share the upstream Wi-Fi channel. If your upstream router is on a 5 GHz DFS channel (e.g., 52–144), `hostapd` cannot beacon there in concurrent mode.
- **Fix**: Switch your upstream router to a non-DFS channel (e.g., 36, 40, 44, 48, 149–165) or a 2.4 GHz network.

### 3. `hostapd` fails to start
- **Check logs**: `sudo ubuntu-hotspot logs --service hostapd`
- **Common causes**:
  - `COUNTRY_CODE` does not match your region or blocks the selected channel.
  - NetworkManager is still managing the AP interface (`nmcli device set ap0 managed no`).
  - Another `hostapd` instance is already using the wireless interface.

### 4. Devices connect to Wi-Fi but get no IP address or no internet
- Check `sudo ubuntu-hotspot status`:
  - Ensure `Dnsmasq: RUNNING` and `IP Forwarding: ENABLED`.
  - Check `sudo ubuntu-hotspot logs --service dnsmasq`.
  - Ensure `Internet Sharing: AVAILABLE` (upstream interface must have a default IPv4 route).
  - If your upstream network is a captive portal or corporate 802.1X network, the upstream router may block tethered traffic.

### 5. `dnsmasq` port conflict
- Ubuntu Hotspot WiFi sets `port=0` in its `dnsmasq.conf` so it only serves DHCP and never collides with `systemd-resolved` on port 53. If `dnsmasq` still fails to start, ensure no other DHCP server is bound to `ap0`.
