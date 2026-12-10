.PHONY: test app run stop clean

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

clean:
	rm -rf build
	swift package clean
