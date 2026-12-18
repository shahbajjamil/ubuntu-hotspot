# Changelog

All notable changes to **Ubuntu Hotspot WiFi** will be documented in this file.
This project adheres to [Semantic Versioning](https://semver.org/).

## [0.3.0] - 2026-12-18

### Added
- **Timezone-Based Country Code (`COUNTRY_CODE="auto"`)**: Automatically detects the ISO 3166-1 country code from the system timezone (`timedatectl` / `/etc/timezone` / `/etc/localtime` + `zone1970.tab`).
- **Quick vs. Full Config Wizard**: `sudo ubuntu-hotspot config` now prompts only for SSID and Password; `sudo ubuntu-hotspot config --full` exposes all advanced network options.
- **Open (No-Password) Hotspot Support**: Supports `SECURITY="open"` (or leaving password blank / typing `none` in the wizard) and displays `<none (open network)>` in `config show`.
- **`ubuntu-hotspot config reset`**: Resets configuration to defaults (`-y` / `--yes` for non-interactive reset).

### Changed
- **`ubuntu-hotspot doctor`**: Reports `[WARN]` instead of `[ERROR]` on restricted 5 GHz channels when `AUTO_SWITCH_2G=true` and NetworkManager is active.

## [0.2.0] - 2026-12-18

### Added
- `ubuntu-hotspot update` command with automatic latest GitHub release resolution (`--ref` and `--no-restart` flags).
- `AUTO_SWITCH_2G` (`true` by default): automatically switches a dual-band upstream Wi-Fi connection to 2.4 GHz when 5 GHz AP mode is blocked (e.g., Intel `iwlwifi` `NO-IR` or DFS), and restores the previous band on `stop`.
- Automatic regulatory domain initialization (`iw reg set`) when `iw reg get` is `00`.
- `make check` / `make ci` targets and GitHub Actions CI (`Lint and Unit Tests`).

### Fixed
- Graceful handling of drivers (such as `iwlwifi`) that return `EBUSY` on virtual AP MAC change or pre-`hostapd` link-up.
- `RETURN` trap scoping in `cmd_update`.

## [0.1.0] - 2026-12-17

### Added
- Modular Bash core engine (`interfaces.sh`, `network.sh`, `hostapd.sh`, `dnsmasq.sh`, `firewall.sh`, `startup.sh`, `shutdown.sh`, `common.sh`).
- CLI entrypoint `ubuntu-hotspot` with `start`, `stop`, `restart`, `status`, `devices`, `config`, `logs`, `doctor`, `install`, and `uninstall`.
- Python 3 connected-device monitor (`src/monitor/devices.py`) combining `iw station dump` and `dnsmasq` leases with table, `--json`, and `--watch` modes.
- Optional `systemd` service (`ubuntu-hotspot.service`) and installer/uninstaller scripts.
- Mocked unit test suite (`tests/test_config.sh`, `tests/test_network.sh`, `tests/test_devices.py`) and hardware integration checklist.
