.PHONY: test app run clean

test:
	swift test

app:
	scripts/make-app.sh

run: app
	open build/EdgeDashboard.app

clean:
	rm -rf build
	swift package clean
