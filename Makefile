.PHONY: install uninstall test lint shellcheck ci check check-all

install:
	sudo ./scripts/install.sh

uninstall:
	sudo ./scripts/uninstall.sh

lint:
	bash -n bin/ubuntu-hotspot install.sh src/core/*.sh src/cli/*.sh scripts/*.sh tests/*.sh config/default.conf
	python3 -m py_compile src/monitor/devices.py

shellcheck:
	@command -v shellcheck >/dev/null 2>&1 || { echo "shellcheck not installed (install with: brew install shellcheck  OR  sudo apt install shellcheck)" >&2; exit 1; }
	shellcheck -S warning bin/ubuntu-hotspot install.sh src/core/*.sh src/cli/*.sh scripts/*.sh tests/*.sh

test: lint
	bash tests/test_config.sh
	bash tests/test_network.sh
	python3 -m unittest discover -s tests -p "test_*.py" -v

ci: test shellcheck

check: test
	@if command -v git >/dev/null 2>&1 && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then \
		git diff --check; \
	fi
	@if command -v shellcheck >/dev/null 2>&1; then \
		shellcheck -S warning bin/ubuntu-hotspot install.sh src/core/*.sh src/cli/*.sh scripts/*.sh tests/*.sh; \
	else \
		echo "[WARN] shellcheck not installed locally (install with: brew install shellcheck  OR  sudo apt install shellcheck)"; \
	fi
	@echo "[OK] All local checks completed."

check-all: check
