# Command Line Tools ship Testing.framework outside the default search paths;
# full Xcode wires it up automatically. `make test` injects the CLT paths only
# when the CLT are the active developer directory, so the compiler and
# Testing.framework always come from the same toolchain.
CLT_DIR := /Library/Developer/CommandLineTools
CLT_FRAMEWORKS := $(CLT_DIR)/Library/Developer/Frameworks
CLT_TESTING_LIBS := $(CLT_DIR)/Library/Developer/usr/lib
ACTIVE_DEVELOPER_DIR := $(shell xcode-select -p 2>/dev/null)

TEST_FLAGS :=
ifeq ($(ACTIVE_DEVELOPER_DIR),$(CLT_DIR))
ifneq ($(wildcard $(CLT_FRAMEWORKS)/Testing.framework),)
TEST_FLAGS := -Xswiftc -F -Xswiftc $(CLT_FRAMEWORKS) \
	-Xlinker -F -Xlinker $(CLT_FRAMEWORKS) \
	-Xlinker -rpath -Xlinker $(CLT_FRAMEWORKS) \
	-Xlinker -rpath -Xlinker $(CLT_TESTING_LIBS)
endif
endif

PREFIX ?= /usr/local
SWIFT_TEST_FLAGS ?=
SIGN_IDENTITY ?= -
APP_BUNDLE := .build/Vindu.app
DMG_PATH := .build/Vindu.dmg
DMGBUILD_VENV := .build/dmgbuild-venv
BORDER_TEST_BINARY := .build/vindu-tests/border-engine-tests

.PHONY: build test test-border check-template release app dmg install uninstall clean

build:
	swift build

test: check-template test-border
	swift test $(TEST_FLAGS) $(SWIFT_TEST_FLAGS)

test-border:
	@mkdir -p $(dir $(BORDER_TEST_BINARY))
	xcrun clang -std=c11 -g -O1 -fsanitize=address,undefined -fno-omit-frame-pointer \
		-I Sources/VinduBorderEngine -I Sources/VinduBorderEngine/include \
		-framework CoreFoundation -framework CoreGraphics \
		Tests/VinduBorderEngineTests/BorderEngineTests.c -o $(BORDER_TEST_BINARY)
	$(BORDER_TEST_BINARY)

release:
	swift build -c release
	# Ad-hoc signing keeps a stable code identity so the Accessibility grant
	# survives rebuilds of the same source tree.
	codesign --force --options runtime --sign "$(SIGN_IDENTITY)" .build/release/vindud
	codesign --force --options runtime --sign "$(SIGN_IDENTITY)" .build/release/vinductl

app: release
	./scripts/package-app.sh \
		--vindud .build/release/vindud \
		--vinductl .build/release/vinductl \
		--output "$(APP_BUNDLE)" \
		--sign-identity "$(SIGN_IDENTITY)"

dmg: app
	@if [ ! -x "$(DMGBUILD_VENV)/bin/dmgbuild" ] && ! command -v dmgbuild >/dev/null 2>&1; then \
		python3 -m venv "$(DMGBUILD_VENV)" && "$(DMGBUILD_VENV)/bin/pip" install --quiet --only-binary=:all: --require-hashes -r packaging/dmg/requirements.txt; \
	fi
	./scripts/build-dmg.sh \
		--app "$(APP_BUNDLE)" \
		--output "$(DMG_PATH)" \
		--sign-identity "$(SIGN_IDENTITY)"

install: release
	install -d $(PREFIX)/bin
	install .build/release/vindud $(PREFIX)/bin/vindud
	install .build/release/vinductl $(PREFIX)/bin/vinductl

uninstall:
	rm -f $(PREFIX)/bin/vindud $(PREFIX)/bin/vinductl

clean:
	swift package clean
	rm -rf "$(APP_BUNDLE)" "$(DMG_PATH)" "$(DMGBUILD_VENV)"

# The default config template ships inside the binary; the example file must
# stay byte-identical so docs and first-run behavior never drift apart.
check-template:
	@sed -n '/^let defaultConfigTemplate = """$$/,/^"""$$/p' Sources/vindud/DefaultConfig.swift | sed '1d;$$d' | diff -u - examples/vindu.toml \
		|| { echo "examples/vindu.toml is out of sync with Sources/vindud/DefaultConfig.swift"; exit 1; }
