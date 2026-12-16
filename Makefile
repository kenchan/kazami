CLT_DEV := /Library/Developer/CommandLineTools/Library/Developer
TEST_FLAGS := -Xswiftc -F$(CLT_DEV)/Frameworks -Xlinker -F$(CLT_DEV)/Frameworks \
	-Xlinker -rpath -Xlinker $(CLT_DEV)/Frameworks -Xlinker -rpath -Xlinker $(CLT_DEV)/usr/lib
APP := build/Wing.app

.PHONY: build test app run clean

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

run: app
	open $(APP)

clean:
	rm -rf .build build
