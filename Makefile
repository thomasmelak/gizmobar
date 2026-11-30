PREFIX ?= $(HOME)/.local
APP := build/Gizmobar.app

# With only the Command Line Tools installed (no Xcode), SwiftPM doesn't put
# swift-testing on the search path. Point it there so `make test` works.
DEV_DIR := $(shell xcode-select -p 2>/dev/null)
ifeq ($(findstring CommandLineTools,$(DEV_DIR)),CommandLineTools)
CLT_FW := $(DEV_DIR)/Library/Developer/Frameworks
TEST_FLAGS := -Xswiftc -F -Xswiftc $(CLT_FW) -Xlinker -F -Xlinker $(CLT_FW) \
	-Xlinker -rpath -Xlinker $(CLT_FW) -Xlinker -rpath -Xlinker $(DEV_DIR)/Library/Developer/usr/lib
endif

.PHONY: build test app dmg run install uninstall config clean

build:
	swift build

test:
	swift test $(TEST_FLAGS)

app:
	./scripts/bundle.sh

dmg: app
	./scripts/build-dmg.sh

run: app
	-pkill -x Gizmobar
	@for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do pgrep -x Gizmobar >/dev/null || break; sleep 0.25; done
	@for i in 1 2 3 4 5; do open $(APP) && exit 0; sleep 0.5; done; exit 1

install: app
	rm -rf /Applications/Gizmobar.app
	cp -R $(APP) /Applications/Gizmobar.app
	mkdir -p $(PREFIX)/bin
	ln -sf /Applications/Gizmobar.app/Contents/MacOS/gizmo $(PREFIX)/bin/gizmo
	@echo "installed; gizmo linked into $(PREFIX)/bin"

uninstall:
	./uninstall.sh

# Copies the example config into ~/.config/gizmobar without overwriting.
config:
	mkdir -p $(HOME)/.config/gizmobar
	cp -Rn examples/gizmobar/ $(HOME)/.config/gizmobar/ || true

clean:
	rm -rf .build build
