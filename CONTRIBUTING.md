# Contributing to Ubuntu Hotspot WiFi

Thank you for your interest in contributing!

## Branching & Release Flow

This repository uses a three-tier promotion chain:

- **`dev`** *(development)*: All feature and bug-fix PRs (`feat/*`, `fix/*`) must target `dev` first.
- **`staging`** *(pre-prod)*: Verified changes from `dev` are merged into `staging` for pre-production / hardware testing.
- **`main`** *(production)*: Stable, release-ready code promoted from `staging`.

## Development Setup

1. Clone the repository and branch off `dev`:
   ```bash
   git checkout dev
   git pull origin dev
   git checkout -b feat/your-feature-name
   ```
2. Run the linter and mocked unit test suite:
   ```bash
   make test
   ```
3. If you have a Linux laptop with a concurrent STA+AP Wi-Fi adapter, also run through [HARDWARE_INTEGRATION_CHECKLIST.md](tests/HARDWARE_INTEGRATION_CHECKLIST.md).

## Coding Standards
- **Bash**: Use `set -euo pipefail` in entrypoints/tests, quote all variable expansions (`"${var}"`), and keep modules focused on a single responsibility.
- **Python**: Follow PEP 8 with type hints; keep parsing logic pure and unit-testable.
- **Security**: Never commit passwords, personal SSIDs, MAC addresses, or machine-specific configs.
- **Commits**: Use clear, descriptive commit messages (e.g. `feat(firewall): add nftables cleanup guard`, `fix(devices): handle missing signal avg`).

## Submitting a Pull Request
1. Ensure `make test` passes with zero failures.
2. Update documentation (`README.md`, `docs/`, `CHANGELOG.md`) if you change CLI flags or configuration keys.
3. Clearly state whether changes were verified with mocked unit tests only or also tested on real Linux hardware (and include your kernel/driver info).
