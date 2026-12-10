PREFIX ?= /usr/local
APP := build/WellAwake.app
VERSION := $(shell /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
BOTTLE := bottles/wellawake-$(VERSION).all.bottle.tar.gz
# Ad hoc unless a release passes a real identity. macOS ties privacy grants such as Screen Recording
# to the signature: ad hoc makes every build a new app, so the grant is lost on each update.
SIGN_IDENTITY ?= -
# A real identity also gets the hardened runtime and a secure timestamp, which Apple's notarisation needs.
SIGN_FLAGS := $(if $(filter -,$(SIGN_IDENTITY)),,--options runtime --timestamp)
# The download version (`make release`): Innowell's certificate and the notarytool credentials saved
# under this name (README, Release a new version).
DEVELOPER_ID ?= Developer ID Application: Innowell Pty Ltd (3FPL3J4L9H)
NOTARY_PROFILE ?= wellawake-notary
DMG := dist/WellAwake-$(VERSION).dmg
ZIP := dist/WellAwake-$(VERSION).zip

.PHONY: all install bottle bridge-bottle clean test release publish icon test-automatic-awake test-accessibility-trust

all: $(APP)

# Universal, so one build runs on Apple Silicon and Intel Macs.
$(APP): $(wildcard Sources/*.swift) Sources/CGVirtualDisplay.h Resources/Info.plist $(wildcard Resources/*.png) Resources/AppIcon.icns bin/wellawake
	rm -rf $@ build/arch
	mkdir -p $@/Contents/MacOS $@/Contents/Resources build/arch
	swiftc -O -target arm64-apple-macos13.0 -import-objc-header Sources/CGVirtualDisplay.h -o build/arch/arm64 Sources/*.swift
	swiftc -O -target x86_64-apple-macos13.0 -import-objc-header Sources/CGVirtualDisplay.h -o build/arch/x86_64 Sources/*.swift
	lipo -create -output $@/Contents/MacOS/WellAwake build/arch/arm64 build/arch/x86_64
	cp Resources/Info.plist $@/Contents/
	cp Resources/*.png $@/Contents/Resources/
	cp Resources/AppIcon.icns $@/Contents/Resources/
	install -m 755 bin/wellawake $@/Contents/Resources/wellawake
	codesign --force --sign "$(SIGN_IDENTITY)" $(SIGN_FLAGS) $@

# Resources/AppIcon.icns is a sun like the menu bar's, drawn by tools/icon.swift. Run this after changing
# the drawing, and commit the result.
icon:
	rm -rf build/AppIcon.iconset
	mkdir -p build/AppIcon.iconset
	swiftc -O -o build/icon tools/icon.swift
	build/icon build/icon-1024.png
	for s in 16 32 128 256 512; do \
		sips -z $$s $$s build/icon-1024.png --out build/AppIcon.iconset/icon_$${s}x$${s}.png >/dev/null; \
		sips -z $$((s * 2)) $$((s * 2)) build/icon-1024.png --out build/AppIcon.iconset/icon_$${s}x$${s}@2x.png >/dev/null; \
	done
	iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns

install: $(APP)
	mkdir -p $(PREFIX)/bin
	cp -R $(APP) $(PREFIX)/
	install -m 755 bin/wellawake $(PREFIX)/bin/wellawake

# The prebuilt keg brew pours, so installing doesn't need the Xcode Command Line Tools.
# Replaces any older WellAwake bottle: brew only ever needs the one the formula names.
bottle: $(APP)
	rm -rf build/bottle bottles/wellawake-*.bottle.tar.gz
	mkdir -p bottles
	$(MAKE) install PREFIX=build/bottle/wellawake/$(VERSION)
	COPYFILE_DISABLE=1 tar --no-mac-metadata -C build/bottle -czf $(BOTTLE) wellawake
	shasum -a 256 $(BOTTLE)

# LidAwake's last version: the stand-in in Bridge/ that moves LidAwake installs over to WellAwake.
# Built once. Its bottle stays in bottles/ for as long as an old LidAwake might still update.
BRIDGE_VERSION := $(shell /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Bridge/LidAwake.app/Contents/Info.plist)
BRIDGE_BOTTLE := bottles/lidawake-$(BRIDGE_VERSION).all.bottle.tar.gz
bridge-bottle:
	rm -rf build/bridge bottles/lidawake-*.bottle.tar.gz
	mkdir -p build/bridge/lidawake/$(BRIDGE_VERSION) bottles
	cp -R Bridge/LidAwake.app build/bridge/lidawake/$(BRIDGE_VERSION)/
	COPYFILE_DISABLE=1 tar --no-mac-metadata -C build/bridge -czf $(BRIDGE_BOTTLE) lidawake
	shasum -a 256 $(BRIDGE_BOTTLE)

# The download version for the repo's GitHub releases: a disk image for people and a zip for the updater
# (DownloadInstall.swift), both signed with Innowell's Developer ID and notarised by Apple, which takes a
# few minutes each. Leaves build/WellAwake.app signed and stapled, so `make bottle` can follow.
release:
	rm -rf build dist
	$(MAKE) $(APP) SIGN_IDENTITY="$(DEVELOPER_ID)"
	mkdir -p dist
	ditto -c -k --keepParent $(APP) build/notarise.zip
	xcrun notarytool submit build/notarise.zip --keychain-profile $(NOTARY_PROFILE) --wait | tee build/notarise.log
	grep -q "status: Accepted" build/notarise.log
	xcrun stapler staple $(APP)
	ditto -c -k --keepParent $(APP) $(ZIP)
	mkdir -p build/dmg
	ditto $(APP) build/dmg/WellAwake.app
	ln -s /Applications build/dmg/Applications
	hdiutil create -quiet -volname WellAwake -srcfolder build/dmg -format UDZO -ov $(DMG)
	codesign --sign "$(DEVELOPER_ID)" --timestamp $(DMG)
	xcrun notarytool submit $(DMG) --keychain-profile $(NOTARY_PROFILE) --wait | tee build/notarise.log
	grep -q "status: Accepted" build/notarise.log
	xcrun stapler staple $(DMG)
	spctl --assess --type execute $(APP)
	spctl --assess --type open --context context:primary-signature $(DMG)
	@echo "Built $(DMG) and $(ZIP)"

# Puts them on a GitHub release for the version's tag, which must already be pushed. Downloaded copies
# update to it within a day.
publish:
	test -f $(DMG) && test -f $(ZIP)
	gh release create v$(VERSION) $(DMG) $(ZIP) --repo innowellteam/homebrew-wellawake --verify-tag \
		--title "WellAwake $(VERSION)" --notes "To install, download WellAwake-$(VERSION).dmg, open it and drag WellAwake into Applications. Copies already installed this way update themselves."

test:
	mkdir -p build
	swiftc Sources/DisplaySleep.swift Tests/DisplaySleepTests.swift -o build/display-sleep-tests
	build/display-sleep-tests

clean:
	rm -rf build

test: test-recovery test-session

.PHONY: test-recovery test-session
test-session:
	mkdir -p build
	swiftc -o build/session-test Sources/Session.swift Tests/SessionTests.swift
	build/session-test

test-recovery:
	mkdir -p build
	swiftc -o build/recovery-test Sources/Recovery.swift Tests/recovery/main.swift
	python3 Tests/recovery/check.py "$(CURDIR)/build/recovery-test"

test: test-session-log

.PHONY: test-session-log
test-session-log:
	mkdir -p build
	swiftc -o build/session-log-test Sources/SessionLog.swift Tests/SessionLogTests.swift
	build/session-log-test

test: test-low-power

test: test-automatic-awake test-accessibility-trust test-release

test: test-cursor-recovery

.PHONY: test-cursor-recovery
test-cursor-recovery:
	mkdir -p build
	swiftc -o build/cursor-recovery-test Sources/CursorRecoveryDecision.swift Tests/CursorRecoveryTests.swift
	build/cursor-recovery-test

.PHONY: test-release
test-release:
	mkdir -p build
	swiftc -o build/release-test Sources/Release.swift Tests/ReleaseTests.swift
	build/release-test

test-automatic-awake:
	mkdir -p build
	swiftc -o build/automatic-awake-test Sources/AutomaticAwake.swift Tests/AutomaticAwakeTests.swift
	build/automatic-awake-test

test-accessibility-trust:
	mkdir -p build
	swiftc -o build/accessibility-trust-test Sources/AccessibilityTrust.swift Tests/AccessibilityTrustTests.swift
	build/accessibility-trust-test

.PHONY: test-low-power
test-low-power:
	mkdir -p build
	swiftc -o build/low-power-test Sources/LowPower.swift Tests/LowPowerTests.swift
	build/low-power-test

test: test-virtual-screen-placement

.PHONY: test-virtual-screen-placement
test-virtual-screen-placement:
	mkdir -p build
	swiftc -o build/virtual-screen-placement-test Sources/VirtualScreenPlacement.swift Tests/VirtualScreenPlacementTests.swift
	build/virtual-screen-placement-test
