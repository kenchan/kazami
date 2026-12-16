CLT_DEV := /Library/Developer/CommandLineTools/Library/Developer
TEST_FLAGS := -Xswiftc -F$(CLT_DEV)/Frameworks -Xlinker -F$(CLT_DEV)/Frameworks \
	-Xlinker -rpath -Xlinker $(CLT_DEV)/Frameworks -Xlinker -rpath -Xlinker $(CLT_DEV)/usr/lib
APP := build/Wing.app

.PHONY: build test app run clean sheet icon

build:
	swift build

test:
	swift test $(if $(wildcard /Applications/Xcode.app),,$(TEST_FLAGS))

app:
	swift build -c release
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS
	cp .build/release/Wing $(APP)/Contents/MacOS/Wing
	cp Support/Info.plist $(APP)/Contents/Info.plist
	if [ -f Support/Wing.icns ]; then mkdir -p $(APP)/Contents/Resources && cp Support/Wing.icns $(APP)/Contents/Resources/Wing.icns; fi
	codesign --force --sign - --identifier com.github.kenchan.wing $(APP)

run: app
	open $(APP)

sheet:
	swift run wing-art sheet build/icon-candidates.png

icon:
	@test -n "$(DESIGN)" || (echo "usage: make icon DESIGN=<jet|paper|orb|formation|helmet>" && exit 2)
	rm -rf build/Wing.iconset
	swift run wing-art iconset $(DESIGN) build/Wing.iconset
	iconutil -c icns build/Wing.iconset -o Support/Wing.icns

clean:
	rm -rf .build build
