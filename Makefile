# Terminal-only workflow — no Xcode window needed.
#   make run        build (xcodebuild via XcodeGen: app + widget + Shortcuts), install to /Applications, relaunch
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

.PHONY: icon release license gen app install run stop previews live test stats clean helper helper-uninstall diag
BTDIAG   := $(PKG)/.build/release/btdiag

gen:
	xcodegen generate --quiet

# xcodebuild is required: App Intents metadata and the widget extension need it.
app: gen
	cd $(PKG) && swift build -c release -j $(JOBS) --product batteryhelper -q
	cd $(PKG) && swift build -c release -j $(JOBS) --product stamina -q
	xcodebuild -project Stamina.xcodeproj -scheme Stamina -configuration $(CONFIG) \
		-derivedDataPath build/xcode -jobs $(JOBS) -quiet build
	rm -rf $(APP) && ditto build/xcode/Build/Products/$(CONFIG)/Stamina.app $(APP)
	CLI=$(PKG)/.build/release/stamina Tools/embed-helper.sh $(APP) $(PKG)/.build/release/batteryhelper

stop:
	-pkill -x Stamina

# Dev builds run from /Applications, like a real install (one copy, one widget,
# Sparkle and the login item see the same path).
INSTALLED := /Applications/Stamina.app
LSREG := /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

install: stop
	rm -rf $(INSTALLED) && ditto $(APP) $(INSTALLED)
	-pluginkit -r $(APP)/Contents/PlugIns/StaminaWidget.appex 2>/dev/null
	-$(LSREG) -u $(APP) 2>/dev/null
	$(LSREG) -f $(INSTALLED)
	pluginkit -a $(INSTALLED)/Contents/PlugIns/StaminaWidget.appex

run: app install
	open $(INSTALLED)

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

icon:
	swiftc -O -o build/icongen Tools/icon/main.swift
	build/icongen App/Assets.xcassets/AppIcon.appiconset
