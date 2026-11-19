# Terminal-only workflow — no Xcode window needed.
#   make run        build (SwiftPM, release) and (re)launch the menu bar app
#   make xcbuild    same app via the XcodeGen project (signing / profiling)
#   make previews   render every UI state to previews/*.png
#   make live       render the popover with real data from this Mac
#   make test       unit tests
#   make stats      RAM / CPU of the running app

PKG      := Packages/BatteryCore
APP      := build/BatteryToolkit.app
CONFIG   ?= Release
JOBS     ?= 4

.PHONY: gen app xcbuild run stop previews live test stats clean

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
