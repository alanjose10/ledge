.PHONY: test app run stop install clean

test:
	swift test

app:
	scripts/make-app.sh

# `open` on a running app only activates the old process, so stop it before the build.
run: stop
	$(MAKE) app
	open build/EdgeDashboard.app

stop:
	pkill -x EdgeDashboard || true

# A symlink, so that each `make app` also updates the installed `edgectl`.
install:
	@test -x build/EdgeDashboard.app/Contents/MacOS/edgectl || { echo "Run make app first." >&2; exit 1; }
	mkdir -p "$(HOME)/.local/bin"
	ln -sfn "$(CURDIR)/build/EdgeDashboard.app/Contents/MacOS/edgectl" "$(HOME)/.local/bin/edgectl"

clean:
	rm -rf build
	swift package clean
