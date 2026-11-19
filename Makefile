# Terminal-only workflow — no Xcode window needed.
#   make run        build (SwiftPM, release) and (re)launch the menu bar app
#   make xcbuild    same app via the XcodeGen project (signing / profiling)
#   make previews   render every UI state to previews/*.png
#   make live       render the popover with real data from this Mac
#   make test       unit tests
#   make stats      RAM / CPU of the running app
#   make helper     build + install the privileged helper (sudo)
#   make diag       build btdiag signed so it may talk to the helper

PKG      := Packages/BatteryCore
APP      := build/BatteryToolkit.app
CONFIG   ?= Release
JOBS     ?= 4

.PHONY: gen app xcbuild run stop previews live test stats clean helper helper-uninstall diag
BTDIAG   := $(PKG)/.build/release/btdiag

gen:
	xcodegen generate --quiet

app:
	cd App && swift build -c release -j $(JOBS) -q
	Tools/bundle.sh App/.build/release/BatteryToolkit build

xcbuild: gen
	xcodebuild -project BatteryToolkit.xcodeproj -scheme BatteryToolkit -configuration $(CONFIG) \
		-derivedDataPath build/xcode -jobs $(JOBS) -quiet build

stop:
	-pkill -x BatteryToolkit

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
	@pid=$$(pgrep -x BatteryToolkit) || { echo "not running"; exit 1; }; \
	ps -o pid,rss,%cpu,time,command -p $$pid | awk 'NR==1{print;next}{printf "%s  %.1f MB  %s%%  %s\n",$$1,$$2/1024,$$3,$$4}'; \
	footprint $$pid 2>/dev/null | grep -E "phys_footprint:" || true

clean:
	rm -rf build BatteryToolkit.xcodeproj

helper:
	cd $(PKG) && swift build -c release -j $(JOBS) --product batteryhelper -q
	codesign --force --sign - --identifier dev.batterytoolkit.helper --options runtime $(PKG)/.build/release/batteryhelper
	sudo Tools/helper.sh install $(PKG)/.build/release/batteryhelper

helper-uninstall:
	sudo Tools/helper.sh uninstall

diag:
	cd $(PKG) && swift build -c release -j $(JOBS) --product btdiag -q
	codesign --force --sign - --identifier dev.batterytoolkit.btdiag $(BTDIAG)
	@echo $(BTDIAG)
