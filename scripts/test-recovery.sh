#!/bin/bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ROOT_DIR/target/tests"
xcrun clang -fobjc-arc -fblocks -mmacosx-version-min=14.0 -Wall -Wextra -Werror \
    -Wno-error=deprecated-declarations -framework Foundation -framework Security -I"$ROOT_DIR/macos-appkit" \
    "$ROOT_DIR/tests/ui/RecoveryPlanTest.m" "$ROOT_DIR/macos-appkit/RecoveryPlan.m" \
    "$ROOT_DIR/macos-appkit/CloudInventory.m" "$ROOT_DIR/macos-appkit/SettingsFiles.m" "$ROOT_DIR/macos-appkit/SettingsVault.m" -o "$ROOT_DIR/target/tests/recovery-plan"
"$ROOT_DIR/target/tests/recovery-plan"
xcrun clang -fobjc-arc -fblocks -mmacosx-version-min=14.0 -Wall -Wextra -Werror \
    -framework Foundation -framework Security -I"$ROOT_DIR/macos-appkit" \
    "$ROOT_DIR/tests/ui/SetupFileTest.m" "$ROOT_DIR/macos-appkit/SetupFile.m" \
    "$ROOT_DIR/macos-appkit/CloudInventory.m" "$ROOT_DIR/macos-appkit/SettingsFiles.m" "$ROOT_DIR/macos-appkit/SettingsVault.m" -o "$ROOT_DIR/target/tests/setup-file"
"$ROOT_DIR/target/tests/setup-file"
xcrun clang -fobjc-arc -fblocks -mmacosx-version-min=14.0 -DDEVCLOUD_TESTING -Wall -Wextra -Werror \
    -framework Foundation -framework Security -I"$ROOT_DIR/macos-appkit" \
    "$ROOT_DIR/tests/ui/SetupInstallerTest.m" "$ROOT_DIR/macos-appkit/SetupInstaller.m" "$ROOT_DIR/macos-appkit/SetupFile.m" \
    "$ROOT_DIR/macos-appkit/CloudInventory.m" "$ROOT_DIR/macos-appkit/SettingsFiles.m" "$ROOT_DIR/macos-appkit/SettingsVault.m" -o "$ROOT_DIR/target/tests/setup-installer"
"$ROOT_DIR/target/tests/setup-installer"
xcrun clang -fobjc-arc -fblocks -mmacosx-version-min=14.0 -Wall -Wextra -Werror \
    -framework Foundation -framework Security -I"$ROOT_DIR/macos-appkit" \
    "$ROOT_DIR/tests/ui/SettingsFilesTest.m" "$ROOT_DIR/macos-appkit/SettingsFiles.m" "$ROOT_DIR/macos-appkit/SettingsVault.m" \
    "$ROOT_DIR/macos-appkit/CloudInventory.m" -o "$ROOT_DIR/target/tests/settings-files"
"$ROOT_DIR/target/tests/settings-files" "$ROOT_DIR/resources/settings-catalog.json"
xcrun clang -fobjc-arc -fblocks -mmacosx-version-min=14.0 -DDEVCLOUD_TESTING -Wall -Wextra -Werror \
    -framework AppKit -I"$ROOT_DIR/macos-appkit" \
    "$ROOT_DIR/tests/ui/SetupPortsTest.m" "$ROOT_DIR/macos-appkit/SetupPorts.m" "$ROOT_DIR/macos-appkit/SetupEnvironment.m" \
    "$ROOT_DIR/macos-appkit/SetupInstaller.m" "$ROOT_DIR/macos-appkit/SetupFile.m" "$ROOT_DIR/macos-appkit/CloudInventory.m" \
    "$ROOT_DIR/macos-appkit/SettingsFiles.m" "$ROOT_DIR/macos-appkit/SettingsVault.m" -framework Security -o "$ROOT_DIR/target/tests/setup-ports"
"$ROOT_DIR/target/tests/setup-ports"
