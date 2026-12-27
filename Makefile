.PHONY: build test app package install clean check-scripts

build:
	swift build

test:
	swift test

check-scripts:
	@set -e; for script in scripts/*.sh; do bash -n "$$script"; done
	@if command -v shellcheck >/dev/null; then shellcheck -x scripts/*.sh; fi
	python3 scripts/test-packaging.py

app:
	./scripts/build-app.sh

package:
	./scripts/package-release.sh

install:
	./scripts/install.sh

clean:
	swift package clean
	rm -rf dist
