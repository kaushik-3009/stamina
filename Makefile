# Terminal-only workflow — no Xcode window needed.
#   make run        build (SwiftPM, release) and (re)launch the menu bar app
#   make xcbuild    same app via the XcodeGen project (signing / profiling)
#   make previews   render every UI state to previews/*.png
#   make live       render the popover with real data from this Mac
#   make test       unit tests
#   make stats      RAM / CPU of the running app
#   make helper     build + install the privileged helper (sudo)
#   make diag       build btdiag signed so it may talk to the helper
#   make release    Developer ID sign + notarize + DMG (needs SIGN_ID, TEAM_ID, NOTARY_PROFILE)
#   make license EMAIL=x   issue a Pro license key

PKG      := Packages/BatteryCore
APP      := build/Stamina.app
CONFIG   ?= Release
JOBS     ?= 4

.PHONY: release license gen app xcbuild run stop previews live test stats clean helper helper-uninstall diag
BTDIAG   := $(PKG)/.build/release/btdiag

gen:
	xcodegen generate --quiet

app:
	cd App && swift build -c release -j $(JOBS) -q
	cd $(PKG) && swift build -c release -j $(JOBS) --product batteryhelper -q
	Tools/bundle.sh App/.build/release/Stamina build 0.1.0 $(PKG)/.build/release/batteryhelper

xcbuild: gen
	xcodebuild -project Stamina.xcodeproj -scheme Stamina -configuration $(CONFIG) \
		-derivedDataPath build/xcode -jobs $(JOBS) -quiet build

stop:
	-pkill -x Stamina

run: app stop
	open $(APP)

previews:
	cd $(PKG) && swift build -j $(JOBS) --scratch-path .build-dev --product uipreview -q
	$(PKG)/.build-dev/debug/uipreview previews

live:
	cd $(PKG) && swift build -j $(JOBS) --scratch-path .build-dev --product uipreview -q
	$(PKG)/.build-dev/debug/uipreview live previews

test:
	cd $(PKG) && swift test -j $(JOBS) --scratch-path .build-dev

stats:
	@pid=$$(pgrep -x Stamina) || { echo "not running"; exit 1; }; \
	ps -o pid,rss,%cpu,time,command -p $$pid | awk 'NR==1{print;next}{printf "%s  %.1f MB  %s%%  %s\n",$$1,$$2/1024,$$3,$$4}'; \
	footprint $$pid 2>/dev/null | grep -E "phys_footprint:" || true

clean:
	rm -rf build Stamina.xcodeproj

helper:
	cd $(PKG) && swift build -c release -j $(JOBS) --product batteryhelper -q
	codesign --force --sign - --identifier app.getstamina.helper --options runtime $(PKG)/.build/release/batteryhelper
	sudo Tools/helper.sh install $(PKG)/.build/release/batteryhelper

helper-uninstall:
	sudo Tools/helper.sh uninstall

diag:
	cd $(PKG) && swift build -c release -j $(JOBS) --product btdiag -q
	codesign --force --sign - --identifier app.getstamina.btdiag $(BTDIAG)
	@echo $(BTDIAG)

release:
	Tools/release.sh

license:
	cd $(PKG) && swift build -j $(JOBS) --scratch-path .build-dev --product licensetool -q
	$(PKG)/.build-dev/debug/licensetool issue $(EMAIL)
