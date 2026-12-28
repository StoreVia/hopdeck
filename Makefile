APP     := build/Hopdeck.app
BIN     := $(APP)/Contents/MacOS/Hopdeck
SOURCES := $(wildcard Sources/*.swift)
FLAGS   := -O -wmo -module-name Hopdeck

MAKEFLAGS += -j2

.PHONY: all run install bench icon clean

all: $(BIN)

build/%/Hopdeck: $(SOURCES) Makefile
	mkdir -p $(@D)
	swiftc $(FLAGS) -target $*-apple-macos13 $(SOURCES) -o $@

$(BIN): build/arm64/Hopdeck build/x86_64/Hopdeck Resources/Info.plist Resources/AppIcon.icns
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	lipo -create build/arm64/Hopdeck build/x86_64/Hopdeck -output $(BIN)
	strip -x $(BIN)
	cp Resources/Info.plist $(APP)/Contents/
	cp Resources/AppIcon.icns $(APP)/Contents/Resources/
	codesign --force --sign - $(APP)

run: all
	open $(APP)

install: all
	rm -rf /Applications/Hopdeck.app
	cp -R $(APP) /Applications/
	open /Applications/Hopdeck.app

bench: all
	$(BIN) --bench

icon:
	swift Scripts/make-icon.swift

clean:
	rm -rf build
