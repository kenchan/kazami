CLT_DEV := /Library/Developer/CommandLineTools/Library/Developer
TEST_FLAGS := -Xswiftc -F$(CLT_DEV)/Frameworks -Xlinker -F$(CLT_DEV)/Frameworks \
	-Xlinker -rpath -Xlinker $(CLT_DEV)/Frameworks -Xlinker -rpath -Xlinker $(CLT_DEV)/usr/lib
APP := build/Kazami.app

.PHONY: build test app run clean sheet icon

build:
	swift build

test:
	swift test $(if $(wildcard /Applications/Xcode.app),,$(TEST_FLAGS))

app:
	swift build -c release
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS
	cp .build/release/Kazami $(APP)/Contents/MacOS/Kazami
	cp Support/Info.plist $(APP)/Contents/Info.plist
	if [ -f Support/Kazami.icns ]; then mkdir -p $(APP)/Contents/Resources && cp Support/Kazami.icns $(APP)/Contents/Resources/Kazami.icns; fi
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
