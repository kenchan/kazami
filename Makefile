CLT_DEV := /Library/Developer/CommandLineTools/Library/Developer
TEST_FLAGS := -Xswiftc -F$(CLT_DEV)/Frameworks -Xlinker -F$(CLT_DEV)/Frameworks \
	-Xlinker -rpath -Xlinker $(CLT_DEV)/Frameworks -Xlinker -rpath -Xlinker $(CLT_DEV)/usr/lib
APP := build/Kazami.app
# The compiler writes the texts it finds for the screen here, for LocalizationTests. It does so only for
# the files it compiles, so without the folder all have to be compiled again.
STRINGS := $(CURDIR)/.build/localized-strings

# Why not the newest SDK of the Command Line Tools: from macOS 27 on, SwiftUI's @State is a
# macro, and only Xcode has the plug-in for it.
SDK26 := /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
ifeq ($(origin SDKROOT)$(DEVELOPER_DIR),undefined)
ifeq ($(shell xcode-select -p 2>/dev/null)$(wildcard $(SDK26)),/Library/Developer/CommandLineTools$(SDK26))
export SDKROOT := $(SDK26)
endif
endif

.PHONY: build test app run clean sheet icon

build:
	swift build

test:
	[ -d "$(STRINGS)" ] || { swift package clean && mkdir -p "$(STRINGS)"; }
	KAZAMI_STRINGS="$(STRINGS)" swift test -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$(STRINGS)" \
		$(if $(wildcard /Applications/Xcode.app),,$(TEST_FLAGS))

app:
	swift build -c release
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp .build/release/Kazami $(APP)/Contents/MacOS/Kazami
	cp Support/Info.plist $(APP)/Contents/Info.plist
	cp -R Support/en.lproj Support/ja.lproj $(APP)/Contents/Resources/
	if [ -f Support/Kazami.icns ]; then cp Support/Kazami.icns $(APP)/Contents/Resources/Kazami.icns; fi
	codesign --force --sign - --identifier com.github.kenchan.kazami $(APP)

run: app
	open $(APP)

sheet:
	swift run kazami-art sheet build/icon-candidates.png

icon:
	@test -n "$(DESIGN)" || (echo "usage: make icon DESIGN=<jet|paper|orb|formation|helmet>" && exit 2)
	rm -rf build/Kazami.iconset
	swift run kazami-art iconset $(DESIGN) build/Kazami.iconset
	iconutil -c icns build/Kazami.iconset -o Support/Kazami.icns

clean:
	rm -rf .build build
