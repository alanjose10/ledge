.PHONY: test app run stop install clean

test:
	swift test

app:
	scripts/make-app.sh

# `open` on a running app only activates the old process, so stop it before the build.
run: stop
	$(MAKE) app
	open build/Ledge.app

stop:
	pkill -x Ledge || true

BINDIR ?= $(HOME)/.local/bin

# A symlink, so that each `make app` also updates the installed `ledgectl`.
# It replaces an old link, but never a real file.
install:
	@test -x build/Ledge.app/Contents/MacOS/ledgectl || \
		{ echo "install: build/Ledge.app/Contents/MacOS/ledgectl does not exist. Run make app first." >&2; exit 1; }
	@t="$(BINDIR)/ledgectl"; [ ! -e "$$t" ] || [ -L "$$t" ] || \
		{ echo "install: $$t exists and is not a link. Remove it, then run make install again." >&2; exit 1; }
	mkdir -p "$(BINDIR)"
	ln -sfn "$(CURDIR)/build/Ledge.app/Contents/MacOS/ledgectl" "$(BINDIR)/ledgectl"

clean:
	rm -rf build
	swift package clean
