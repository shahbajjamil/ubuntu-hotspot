#!/usr/bin/env python3
"""Connected device monitor for Ubuntu Hotspot WiFi.

Uses `iw dev <iface> station dump` as the authoritative source of currently
associated Wi-Fi stations and correlates MAC addresses against dnsmasq DHCP
leases. RX/TX counters represent station-level interface byte counts since
association (not persistent total internet usage).
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

STATION_HEADER_RE = re.compile(r"^Station\s+([0-9a-fA-F:]{17})\b")
SIGNAL_RE = re.compile(r"^\s*signal(?:\s+avg)?:\s*(-?\d+)")
RX_BYTES_RE = re.compile(r"^\s*rx bytes:\s*(\d+)")
TX_BYTES_RE = re.compile(r"^\s*tx bytes:\s*(\d+)")
CONNECTED_TIME_RE = re.compile(r"^\s*connected time:\s*(\d+)\s*seconds")


def format_bytes(num_bytes: int | None) -> str:
    """Format a byte count into a human-readable string."""
    if num_bytes is None:
        return "Unknown"
    value = float(num_bytes)
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if value < 1024.0 or unit == "TB":
            if unit == "B":
                return f"{int(value)} B"
            return f"{value:.1f} {unit}"
        value /= 1024.0
    return f"{num_bytes} B"


def parse_station_dump(raw_output: str) -> list[dict[str, Any]]:
    """Parse `iw dev <iface> station dump` output into a list of station dicts."""
    stations: list[dict[str, Any]] = []
    current: dict[str, Any] | None = None

    for line in raw_output.splitlines():
        header_match = STATION_HEADER_RE.match(line)
        if header_match:
            if current is not None:
                stations.append(current)
            current = {
                "mac": header_match.group(1).upper(),
                "signal_dbm": None,
                "rx_bytes": None,
                "tx_bytes": None,
                "connected_seconds": None,
            }
            continue

        if current is None:
            continue

        # Prefer instantaneous `signal:` over `signal avg:` if both appear
        if line.lstrip().startswith("signal:") and current["signal_dbm"] is None:
            m = SIGNAL_RE.match(line)
            if m:
                current["signal_dbm"] = int(m.group(1))
        elif line.lstrip().startswith("signal avg:") and current["signal_dbm"] is None:
            m = SIGNAL_RE.match(line)
            if m:
                current["signal_dbm"] = int(m.group(1))
        elif (m := RX_BYTES_RE.match(line)) is not None:
            current["rx_bytes"] = int(m.group(1))
        elif (m := TX_BYTES_RE.match(line)) is not None:
            current["tx_bytes"] = int(m.group(1))
        elif (m := CONNECTED_TIME_RE.match(line)) is not None:
            current["connected_seconds"] = int(m.group(1))

    if current is not None:
        stations.append(current)

    return stations


def parse_dnsmasq_leases(raw_leases: str, now: int | None = None) -> dict[str, dict[str, Any]]:
    """Parse dnsmasq lease file contents into a MAC-keyed dict of active leases."""
    if now is None:
        now = int(time.time())

    leases: dict[str, dict[str, Any]] = {}
    for line in raw_leases.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        if len(parts) < 4:
            continue

        try:
            expiry = int(parts[0])
        except ValueError:
            continue

        # expiry == 0 means infinite lease; otherwise skip expired leases
        if expiry != 0 and expiry < now:
            continue

        mac = parts[1].upper()
        ip_addr = parts[2]
        hostname = parts[3] if parts[3] != "*" else "Unknown"

        leases[mac] = {
            "ip": ip_addr,
            "hostname": hostname,
            "lease_expiry": expiry,
        }

    return leases


def correlate_devices(
    stations: list[dict[str, Any]],
    leases: dict[str, dict[str, Any]],
) -> list[dict[str, Any]]:
    """Combine authoritative associated stations with optional DHCP lease metadata."""
    devices: list[dict[str, Any]] = []
    for st in stations:
        mac = st["mac"]
        lease = leases.get(mac, {})
        devices.append(
            {
                "ip": lease.get("ip", "Unknown"),
                "hostname": lease.get("hostname", "Unknown"),
                "mac": mac,
                "signal_dbm": st.get("signal_dbm"),
                "rx_bytes": st.get("rx_bytes"),
                "tx_bytes": st.get("tx_bytes"),
                "connected_seconds": st.get("connected_seconds"),
            }
        )
    return devices


def read_station_dump(interface: str) -> str:
    """Invoke `iw dev <interface> station dump` and return stdout."""
    try:
        proc = subprocess.run(
            ["iw", "dev", interface, "station", "dump"],
            capture_output=True,
            text=True,
            check=False,
        )
    except FileNotFoundError as exc:
        raise RuntimeError("'iw' command not found.") from exc

    if proc.returncode != 0:
        err = proc.stderr.strip() or f"iw exited with status {proc.returncode}"
        raise RuntimeError(f"Failed to query interface '{interface}': {err}")
    return proc.stdout


def read_leases_file(leases_path: Path) -> str:
    """Read dnsmasq leases file if present, returning empty string if missing."""
    if not leases_path.is_file():
        return ""
    return leases_path.read_text(encoding="utf-8", errors="replace")


def render_table(
    devices: list[dict[str, Any]],
    interface: str,
    gateway: str,
    ssid: str,
) -> str:
    """Render connected devices as an ASCII table."""
    lines = [
        "Ubuntu Hotspot WiFi - Connected Devices",
        "",
        f"Interface: {interface}",
        f"Gateway:   {gateway}",
        f"SSID:      {ssid or 'N/A'}",
        "",
    ]

    if not devices:
        lines.append("No devices are currently connected.")
        return "\n".join(lines)

    headers = ["IP Address", "Hostname", "MAC Address", "Signal", "RX Bytes", "TX Bytes"]
    rows = []
    for d in devices:
        sig = f"{d['signal_dbm']} dBm" if d["signal_dbm"] is not None else "Unknown"
        rows.append(
            [
                str(d["ip"]),
                str(d["hostname"]),
                str(d["mac"]),
                sig,
                format_bytes(d["rx_bytes"]),
                format_bytes(d["tx_bytes"]),
            ]
        )

    widths = [len(h) for h in headers]
    for row in rows:
        for idx, col in enumerate(row):
            widths[idx] = max(widths[idx], len(col))

    border = "+" + "+".join("-" * (w + 2) for w in widths) + "+"

    def fmt_row(cols: list[str]) -> str:
        return "| " + " | ".join(col.ljust(widths[i]) for i, col in enumerate(cols)) + " |"

    lines.append(border)
    lines.append(fmt_row(headers))
    lines.append(border)
    for row in rows:
        lines.append(fmt_row(row))
    lines.append(border)
    lines.append("")
    lines.append(f"Connected devices: {len(devices)}")
    lines.append("Note: RX/TX counters are station-level interface counters since association.")
    return "\n".join(lines)


def collect_devices(interface: str, leases_path: Path) -> list[dict[str, Any]]:
    """Collect and correlate live station and DHCP lease data."""
    raw_stations = read_station_dump(interface)
    raw_leases = read_leases_file(leases_path)
    stations = parse_station_dump(raw_stations)
    leases = parse_dnsmasq_leases(raw_leases)
    return correlate_devices(stations, leases)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="ubuntu-hotspot devices",
        description="Monitor connected Wi-Fi devices on the Ubuntu Hotspot.",
    )
    parser.add_argument("--interface", default="ap0", help="AP wireless interface")
    parser.add_argument("--gateway", default="10.42.0.1", help="Hotspot gateway IP")
    parser.add_argument("--ssid", default="", help="Hotspot SSID")
    parser.add_argument(
        "--leases",
        default="/var/lib/ubuntu-hotspot-wifi/dnsmasq.leases",
        help="Path to dnsmasq leases file",
    )
    parser.add_argument("--json", action="store_true", help="Output JSON")
    parser.add_argument("--watch", action="store_true", help="Continuously refresh")
    parser.add_argument("--interval", type=float, default=2.0, help="Watch refresh interval (s)")

    args = parser.parse_args(argv)
    leases_path = Path(args.leases)

    if args.watch and args.json:
        print("Error: --watch and --json cannot be used together.", file=sys.stderr)
        return 1

    try:
        if args.watch:
            while True:
                devices = collect_devices(args.interface, leases_path)
                sys.stdout.write("\033[2J\033[H")
                sys.stdout.write(render_table(devices, args.interface, args.gateway, args.ssid))
                sys.stdout.write(f"\nRefreshing every {args.interval:g}s (Ctrl+C to exit)...\n")
                sys.stdout.flush()
                time.sleep(max(0.5, args.interval))
        else:
            devices = collect_devices(args.interface, leases_path)
            if args.json:
                payload = {
                    "interface": args.interface,
                    "gateway": args.gateway,
                    "ssid": args.ssid,
                    "count": len(devices),
                    "devices": devices,
                }
                print(json.dumps(payload, indent=2))
            else:
                print(render_table(devices, args.interface, args.gateway, args.ssid))
    except KeyboardInterrupt:
        return 0
    except RuntimeError as exc:
        print(f"[ERROR] {exc}", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
