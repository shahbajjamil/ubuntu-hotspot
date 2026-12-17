.PHONY: install uninstall test lint

install:
	sudo ./scripts/install.sh

uninstall:
	sudo ./scripts/uninstall.sh

lint:
	bash -n bin/ubuntu-hotspot src/core/*.sh src/cli/*.sh scripts/*.sh config/default.conf
	python3 -m py_compile src/monitor/devices.py

test: lint
	bash tests/test_config.sh
	bash tests/test_network.sh
	python3 -m unittest discover -s tests -p "test_*.py" -v
