# Changelog

All notable changes to **Ubuntu Hotspot WiFi** will be documented in this file.
This project adheres to [Semantic Versioning](https://semver.org/).

## [0.1.0] - 2026-12-17

### Added
- Modular Bash core engine (`interfaces.sh`, `network.sh`, `hostapd.sh`, `dnsmasq.sh`, `firewall.sh`, `startup.sh`, `shutdown.sh`, `common.sh`).
- CLI entrypoint `ubuntu-hotspot` with `start`, `stop`, `restart`, `status`, `devices`, `config`, `logs`, `doctor`, `install`, and `uninstall`.
- Python 3 connected-device monitor (`src/monitor/devices.py`) combining `iw station dump` and `dnsmasq` leases with table, `--json`, and `--watch` modes.
- Optional `systemd` service (`ubuntu-hotspot.service`) and installer/uninstaller scripts.
- Mocked unit test suite (`tests/test_config.sh`, `tests/test_network.sh`, `tests/test_devices.py`) and hardware integration checklist.
