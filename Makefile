# Build, bundle and sign the SennheiserVolume menu-bar app.
#
# Signing: TCC (Accessibility) keys the permission grant to the code-signing
# identity. Use a STABLE identity so the grant survives rebuilds. SIGN_ID
# defaults to a self-signed code-signing certificate named "Ambeo Volume Local"
# (create it via Keychain Access -> Certificate Assistant -> Create a
# Certificate, type "Code Signing"). Override on the command line if needed:
#   make app SIGN_ID="My Other Identity"
# Pass an empty value to force ad-hoc signing, which works but the
# Accessibility grant must be re-approved after most rebuilds:
#   make app SIGN_ID=

APP_NAME    := SennheiserVolume
BUNDLE      := $(APP_NAME).app
CONFIG      := release
BIN         := .build/$(CONFIG)/$(APP_NAME)
CONTENTS    := $(BUNDLE)/Contents
SIGN_ID     ?= Ambeo Volume Local

.PHONY: all build app sign run clean install

all: app

build:
	swift build -c $(CONFIG)

app: build
	@rm -rf "$(BUNDLE)"
	@mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"
	@cp "$(BIN)" "$(CONTENTS)/MacOS/$(APP_NAME)"
	@cp Resources/Info.plist "$(CONTENTS)/Info.plist"
	@$(MAKE) sign
	@echo "Built $(BUNDLE)"

sign:
ifeq ($(strip $(SIGN_ID)),)
	@echo "Signing ad-hoc (set SIGN_ID for a stable Accessibility grant)"
	@codesign --force --options runtime --sign - "$(BUNDLE)"
else
	@echo "Signing with identity: $(SIGN_ID)"
	@codesign --force --options runtime --sign "$(SIGN_ID)" "$(BUNDLE)"
endif

# Launch the built bundle directly (recommended over `open` during dev to
# avoid the Launch-Services event-tap silent-disable race).
run: app
	@"$(CONTENTS)/MacOS/$(APP_NAME)"

# Copy to /Applications for a stable install path (helps path-keyed TCC too).
install: app
	@rm -rf "/Applications/$(BUNDLE)"
	@cp -R "$(BUNDLE)" "/Applications/$(BUNDLE)"
	@echo "Installed to /Applications/$(BUNDLE)"

clean:
	@rm -rf .build "$(BUNDLE)"
