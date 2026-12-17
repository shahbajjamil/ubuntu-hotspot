#!/usr/bin/env python3
"""Unit tests for src/monitor/devices.py."""

from __future__ import annotations

import io
import json
import sys
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "src" / "monitor"))

import devices  # noqa: E402


SAMPLE_STATION_DUMP = """\
Station aa:bb:cc:dd:ee:ff (on ap0)
\tinactive time:\t120 ms
\trx bytes:\t1258291
\ttx bytes:\t2516582
\tsignal:\t\t-48 [-50, -52] dBm
\tsignal avg:\t-49 dBm
\tconnected time:\t360 seconds
Station 11:22:33:44:55:66 (on ap0)
\tinactive time:\t40 ms
\tsignal avg:\t-62 dBm
Station 77:88:99:aa:bb:cc (on ap0)
\tinactive time:\t10 ms
"""

SAMPLE_LEASES = """\
2000000000 aa:bb:cc:dd:ee:ff 10.42.0.10 AndroidPhone 01:aa:bb:cc:dd:ee:ff
1000000000 11:22:33:44:55:66 10.42.0.11 ExpiredLaptop *
0 99:99:99:99:99:99 10.42.0.12 * *
"""


class TestDevicesMonitor(unittest.TestCase):
    def test_format_bytes(self) -> None:
        self.assertEqual(devices.format_bytes(None), "Unknown")
        self.assertEqual(devices.format_bytes(512), "512 B")
        self.assertEqual(devices.format_bytes(1024), "1.0 KB")
        self.assertEqual(devices.format_bytes(1048576), "1.0 MB")

    def test_parse_station_dump_handles_missing_fields(self) -> None:
        stations = devices.parse_station_dump(SAMPLE_STATION_DUMP)
        self.assertEqual(len(stations), 3)

        self.assertEqual(stations[0]["mac"], "AA:BB:CC:DD:EE:FF")
        self.assertEqual(stations[0]["signal_dbm"], -48)
        self.assertEqual(stations[0]["rx_bytes"], 1258291)
        self.assertEqual(stations[0]["tx_bytes"], 2516582)
        self.assertEqual(stations[0]["connected_seconds"], 360)

        # Second station has only signal avg and no rx/tx bytes
        self.assertEqual(stations[1]["mac"], "11:22:33:44:55:66")
        self.assertEqual(stations[1]["signal_dbm"], -62)
        self.assertIsNone(stations[1]["rx_bytes"])
        self.assertIsNone(stations[1]["tx_bytes"])

        # Third station has no signal or traffic fields
        self.assertEqual(stations[2]["mac"], "77:88:99:AA:BB:CC")
        self.assertIsNone(stations[2]["signal_dbm"])
        self.assertIsNone(stations[2]["rx_bytes"])

    def test_parse_dnsmasq_leases_filters_expired(self) -> None:
        leases = devices.parse_dnsmasq_leases(SAMPLE_LEASES, now=1500000000)
        self.assertIn("AA:BB:CC:DD:EE:FF", leases)
        self.assertEqual(leases["AA:BB:CC:DD:EE:FF"]["ip"], "10.42.0.10")
        self.assertEqual(leases["AA:BB:CC:DD:EE:FF"]["hostname"], "AndroidPhone")

        # Expired lease should be excluded
        self.assertNotIn("11:22:33:44:55:66", leases)

        # Infinite lease (expiry == 0) with '*' hostname -> Unknown
        self.assertIn("99:99:99:99:99:99", leases)
        self.assertEqual(leases["99:99:99:99:99:99"]["hostname"], "Unknown")

    def test_correlate_devices_unknown_when_no_lease(self) -> None:
        stations = devices.parse_station_dump(SAMPLE_STATION_DUMP)
        leases = devices.parse_dnsmasq_leases(SAMPLE_LEASES, now=1500000000)
        correlated = devices.correlate_devices(stations, leases)

        self.assertEqual(correlated[0]["ip"], "10.42.0.10")
        self.assertEqual(correlated[0]["hostname"], "AndroidPhone")
        self.assertEqual(correlated[1]["ip"], "Unknown")
        self.assertEqual(correlated[1]["hostname"], "Unknown")

    def test_render_table_empty(self) -> None:
        output = devices.render_table([], "ap0", "10.42.0.1", "TestAP")
        self.assertIn("No devices are currently connected.", output)

    def test_cli_json_output(self) -> None:
        with (
            patch.object(devices, "read_station_dump", return_value=SAMPLE_STATION_DUMP),
            patch.object(devices, "read_leases_file", return_value="2000000000 aa:bb:cc:dd:ee:ff 10.42.0.10 Phone *\n"),
        ):
            buf = io.StringIO()
            with redirect_stdout(buf):
                rc = devices.main(["--interface", "ap0", "--gateway", "10.42.0.1", "--ssid", "MyAP", "--json"])
            self.assertEqual(rc, 0)
            data = json.loads(buf.getvalue())
            self.assertEqual(data["count"], 3)
            self.assertEqual(data["devices"][0]["ip"], "10.42.0.10")
            self.assertEqual(data["devices"][1]["ip"], "Unknown")


if __name__ == "__main__":
    unittest.main()
