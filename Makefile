-include Config/local.xcconfig

CONFIGURATION = Release
BUILD_DIR = build
PRODUCTS_DIR = Products
CODE_SIGN_IDENTITY ?= Developer ID Application
BUNDLE_ID_PREFIX ?= io.goodkind
ANALYZE_BUILD_DIR = $(BUILD_DIR)/Analyze
SWIFTLINT_ANALYZE_DERIVED_DATA = $(ANALYZE_BUILD_DIR)/SwiftLintDerivedData
SWIFTLINT_ANALYZE_LOG = $(ANALYZE_BUILD_DIR)/swiftlint-xcodebuild.log
APP_NAME = FanCurve
AGENT_EXECUTABLE_NAME = FanCurveAgent
TEST_CONTROL_EXECUTABLE_NAME = FanCurveTestControl
UI_TEST_SESSION_PATH ?=
UI_TEST_RESULT_BUNDLE_PATH ?=
UI_TEST_DERIVED_DATA_PATH = $(CURDIR)/$(BUILD_DIR)/UITests
UI_TEST_CANONICAL_APP_PATH = /Applications/Fan Curve.app
APP_DISPLAY_NAME = Fan Curve
APP_BUNDLE_NAME = $(APP_DISPLAY_NAME)
AGENT_DISPLAY_NAME = Fan Curve Background Control
HELPER_DISPLAY_NAME = Fan Curve Hardware Helper
HELPER_BUNDLE_ID ?= $(BUNDLE_ID_PREFIX).smcfanhelper
export TUIST_HELPER_EXECUTABLE_NAME := $(HELPER_BUNDLE_ID)
APP_BUNDLE_ID ?= $(BUNDLE_ID_PREFIX).fancurve
AGENT_BUNDLE_ID ?= $(BUNDLE_ID_PREFIX).fancurveagent
SHARED_SUITE_ID ?= $(BUNDLE_ID_PREFIX).fancurve.shared
DMG_NAME = $(APP_NAME)-$(CONFIGURATION)
RELEASE_TRACK ?= stable
ARTIFACT_VERSION ?= Release
MARKETING_VERSION ?= 0.0.0
CURRENT_PROJECT_VERSION ?= 0
SPARKLE_APPCAST_FEED_PATH = $(if $(filter prerelease,$(RELEASE_TRACK)),prerelease/appcast.xml,appcast.xml)
SPARKLE_FEED_URL = https://goodkind.io/fancurve/$(SPARKLE_APPCAST_FEED_PATH)
# Sparkle rejects signatures if the public key includes extra whitespace.
SPARKLE_PUBLIC_ED_KEY ?= $(shell cat Config/sparkle.pub)
RELEASE_TAG ?= $(CURRENT_PROJECT_VERSION)-$(shell git rev-parse --short HEAD)
GH_REPOSITORY ?= agoodkind/macos-fan-curve
# The DMG signs with the same identity as the app unless overridden.
DMG_SIGN_IDENTITY ?= $(CODE_SIGN_IDENTITY)
DMG_VOLUME_NAME = $(APP_DISPLAY_NAME)
XCODE_PRODUCTS_DIR = $(BUILD_DIR)/Build/Products/$(CONFIGURATION)
APP_SOURCE = $(XCODE_PRODUCTS_DIR)/$(APP_BUNDLE_NAME).app
APP_DEST = $(PRODUCTS_DIR)/$(APP_BUNDLE_NAME).app
RUN_APP_SOURCE = $(BUILD_DIR)/Build/Products/Debug/$(APP_BUNDLE_NAME).app
INSTALL_APP_DEST ?= /Applications/$(APP_BUNDLE_NAME).app
AGENT_LABEL ?= io.goodkind.fancurveagent
AGENT_PLIST_NAME ?= agent-launchd.plist
AGENT_BUNDLE_PROGRAM = Contents/MacOS/FanCurveAgent
DMG_PATH = $(PRODUCTS_DIR)/$(DMG_NAME).dmg
RELEASE_DMG_NAME = $(APP_NAME)-$(ARTIFACT_VERSION).dmg
RELEASE_DMG_PATH = $(PRODUCTS_DIR)/$(RELEASE_DMG_NAME)
SPARKLE_UPDATES_DIR = $(BUILD_DIR)/sparkle-updates
export APP_SETTINGS := FANCURVE_TEST_CONTROL_PATH BUNDLE_ID_PREFIX HELPER_BUNDLE_ID APP_BUNDLE_ID AGENT_BUNDLE_ID SHARED_SUITE_ID
APP_SETTINGS += HELPER_DISPLAY_NAME APP_DISPLAY_NAME AGENT_DISPLAY_NAME AGENT_EXECUTABLE_NAME
APP_SETTINGS += MARKETING_VERSION CURRENT_PROJECT_VERSION RELEASE_TAG SPARKLE_FEED_URL SPARKLE_PUBLIC_ED_KEY
XCODE_BUILD_SETTINGS = $(foreach name,$(APP_SETTINGS),$(name)="$($(name))")

export $(APP_SETTINGS)
export APP_NAME APP_SOURCE APP_DEST
export BUILD_DIR PRODUCTS_DIR DMG_VOLUME_NAME DMG_SIGN_IDENTITY DMG_PATH RELEASE_DMG_PATH
export SPARKLE_UPDATES_DIR GH_REPOSITORY CONFIGURATION

FANCURVE_DEV := Scripts/fan-curve-dev/main.swift
SWIFT_MK_BASE_URL := https://raw.githubusercontent.com/agoodkind/swift-makefile/agoodkind/engine-in-binary
SWIFT_MK_RELEASE_TAG := 26.12.29-pre.202612290005+4612d52
SWIFT_MK_REQUIRED_SETTINGS := DEVELOPMENT_TEAM CODE_SIGN_IDENTITY
SWIFT_MK_GENERATE_OUTPUTS := Generated
SWIFT_MK_BUILD_PRODUCTS := "$(APP_SOURCE)/Contents/MacOS/$(APP_NAME)" "$(APP_DEST)/Contents/MacOS/$(APP_NAME)"
SWIFT_MK_BUILD_SETTINGS := $(XCODE_BUILD_SETTINGS)
SWIFT_MK_BUILD_INPUTS := Config/sparkle.pub $(wildcard Templates/*/* Design/*.svg)
SWIFT_BUILD_CMD := $(FANCURVE_DEV) compile
SWIFT_RUN_CMD := $(MAKE) run-local
SWIFT_MK_RELEASE_BUILD_CMD := $(FANCURVE_DEV) compile --release-assets

# Coverage rebuilds unsigned products in a separate directory.
SWIFT_MK_DERIVED_DATA := $(ANALYZE_BUILD_DIR)/DeadcodeDerivedData
SWIFT_TEST_CMD := $(FANCURVE_DEV) test FanCurve
SWIFT_GENERATE_CMD = $(MAKE) CONFIGURATION=$(CONFIGURATION) generate-local
SWIFT_CLEAN_CMD := rm -rf $(BUILD_DIR) $(PRODUCTS_DIR) FanCurveApp.xcworkspace FanCurveApp.xcodeproj
SWIFT_ANALYZE_CMD := $(MAKE) xcode-analyze swiftlint-analyze

FANCURVE_GENERATOR := tuist
SWIFT_XCODE_GENERATOR := $(FANCURVE_GENERATOR)
SWIFT_XCODE_WORKSPACE := FanCurveApp.xcworkspace
SWIFT_XCODE_SCHEME := FanCurveCoverage
SWIFT_XCODE_CONFIGURATION := $(CONFIGURATION)
SWIFT_XCODE_COVERAGE_CONFIGURATION := Debug
SWIFT_XCODE_BUILD_SETTINGS := $(XCODE_BUILD_SETTINGS)

include bootstrap.mk

.PHONY: all install-dependencies app run-local install-app dmg release-assets
.PHONY: prepare-sparkle-updates generate-sparkle-appcast sparkle-appcast appcast
.PHONY: generate-project generate-local generate-config-artifacts open-project icons
.PHONY: test-agent test-control-build test-control-contract test-control-signing test-ui test-ui-build
.PHONY: xcode-analyze swiftlint-analyze launch-agent-audit run-audit settings-layout-audit verify-app

all: app

install-dependencies:
	"$(SWIFT_MK_BIN)" toolchain install --generator $(FANCURVE_GENERATOR)

generate-config-artifacts: export SRCROOT := $(CURDIR)
generate-config-artifacts:
	@TARGET_NAME="$(APP_NAME)" ./Scripts/GenerateConfig/main.swift
	@TARGET_NAME="$(AGENT_EXECUTABLE_NAME)" ./Scripts/GenerateConfig/main.swift
	@TARGET_NAME="SMCFanHelper" ./Scripts/GenerateConfig/main.swift

generate-project: generate

generate-local: install-dependencies generate-config-artifacts
	"$(SWIFT_MK_BIN)" toolchain generate --generator $(FANCURVE_GENERATOR)

open-project: generate-project
	open FanCurveApp.xcworkspace

icons:
	./Scripts/GenerateIcons/main.swift

app: build

log-audit: export SWIFT_LOG_AUDIT_CMD := Scripts/AuditLogging/main.swift Sources

# The shared run target builds Debug before executing SWIFT_RUN_CMD.
run: override CONFIGURATION := Debug
run: override SWIFT_XCODE_CONFIGURATION := Debug
run: override SWIFT_BUILD_CMD := $(FANCURVE_DEV) compile --debug

run-local:
	@Scripts/RefreshIconCache/main.swift "$(RUN_APP_SOURCE)" "$(BUILD_DIR)/.app-icon.sha"
	@Scripts/TerminateAppInstances/main.swift "$(APP_BUNDLE_ID)"
	@Scripts/DeployApp/main.swift "$(RUN_APP_SOURCE)" "$(INSTALL_APP_DEST)" "$(SWIFT_MK_BIN)" "$(CODE_SIGN_IDENTITY)" "$(DEVELOPMENT_TEAM)"
	@Scripts/TerminateAgentInstances/main.swift "$(AGENT_LABEL)"
	@open "$(INSTALL_APP_DEST)"

install-app: app
	@rm -rf "$(INSTALL_APP_DEST)"
	@cp -R "$(APP_DEST)" "$(INSTALL_APP_DEST)"
	@Scripts/RefreshIconCache/main.swift "$(INSTALL_APP_DEST)" "$(BUILD_DIR)/.app-icon.sha"

dmg: app
	@$(FANCURVE_DEV) dmg

release-assets: dmg
	@$(FANCURVE_DEV) release-assets

prepare-sparkle-updates:
	@$(FANCURVE_DEV) prepare-sparkle-updates

generate-sparkle-appcast:
	@$(FANCURVE_DEV) generate-sparkle-appcast

sparkle-appcast: release-assets
	@$(FANCURVE_DEV) prepare-sparkle-updates

appcast:
	@$(FANCURVE_DEV) appcast

test-agent:
	@$(MAKE) SWIFT_TEST_CMD='$(FANCURVE_DEV) test FanCurveAgentTests' test

test-control-contract:
	@$(MAKE) SWIFT_TEST_CMD='$(FANCURVE_DEV) test TestControlContractTests' test

test-ui:
	@$(MAKE) FANCURVE_TEST_CONTROL_PATH="$(UI_TEST_SESSION_PATH)" SWIFT_TEST_CMD=Scripts/RunFanCurveUITests.sh test

export UI_TEST_WORKSPACE := $(CURDIR)/FanCurveApp.xcworkspace
export UI_TEST_DERIVED_DATA_PATH UI_TEST_SESSION_PATH UI_TEST_RESULT_BUNDLE_PATH UI_TEST_CANONICAL_APP_PATH FANCURVE_GENERATOR

test-ui-build:
	@$(MAKE) CONFIGURATION=Debug SWIFT_BUILD_CMD='$(FANCURVE_DEV) compile --scheme FanCurveUITests' SWIFT_MK_BUILD_VARIANT=ui SWIFT_MK_BUILD_PRODUCTS= FORCE=1 build

test-control-build:
	@$(MAKE) CONFIGURATION=Debug SWIFT_BUILD_CMD='$(FANCURVE_DEV) compile --scheme $(TEST_CONTROL_EXECUTABLE_NAME)' SWIFT_MK_BUILD_VARIANT=control SWIFT_MK_BUILD_PRODUCTS="$(BUILD_DIR)/Build/Products/Debug/$(TEST_CONTROL_EXECUTABLE_NAME)" build
	@$(MAKE) test-control-signing

test-control-signing:
	@XCODE_XCCONFIG_FILE="$(CURDIR)/.make/signing.xcconfig" "$(SWIFT_MK_BIN)" verify-signing settings --workspace FanCurveApp.xcworkspace --scheme $(TEST_CONTROL_EXECUTABLE_NAME) --configuration Debug
	@"$(SWIFT_MK_BIN)" verify-signing artifacts "$(BUILD_DIR)/Build/Products/Debug/$(TEST_CONTROL_EXECUTABLE_NAME)"

xcode-analyze: generate-project
	"$(SWIFT_MK_BIN)" toolchain analyze --generator $(FANCURVE_GENERATOR) --workspace FanCurveApp.xcworkspace --scheme FanCurve --configuration Debug --derived-data-path $(BUILD_DIR)

swiftlint-analyze: generate-project
	@rm -rf "$(SWIFTLINT_ANALYZE_DERIVED_DATA)"
	@mkdir -p "$(ANALYZE_BUILD_DIR)"
	SWIFT_MK_XCODE_CACHE=0 "$(SWIFT_MK_BIN)" toolchain build --clean --log-path "$(SWIFTLINT_ANALYZE_LOG)" --generator $(FANCURVE_GENERATOR) --workspace FanCurveApp.xcworkspace --scheme FanCurve --configuration Debug --derived-data-path "$(SWIFTLINT_ANALYZE_DERIVED_DATA)"
	swiftlint analyze --strict --config .make/swiftlint.yml --compiler-log-path "$(SWIFTLINT_ANALYZE_LOG)"

launch-agent-audit: app
	@Scripts/AuditLaunchAgent/main.swift "$(APP_DEST)" "$(AGENT_PLIST_NAME)" "$(AGENT_BUNDLE_PROGRAM)" "$(AGENT_LABEL)"

run-audit:
	@Scripts/DeployAppTests.swift Scripts/DeployApp/main.swift "$(SWIFT_MK_BIN)"
	@Scripts/AuditMakeRunTests.swift Scripts/AuditMakeRun/main.swift
	@Scripts/AuditMakeRun/main.swift Makefile

settings-layout-audit:
	@Scripts/SettingsLayoutAudit/main.swift Sources/Views

verify-app: launch-agent-audit run-audit settings-layout-audit test
