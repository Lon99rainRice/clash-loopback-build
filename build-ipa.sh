#!/usr/bin/env bash
# Build an unsigned iOS IPA from ProjectClash/Clash-Client 1.0.22 (58383bd)
# with the 1.0.20-era tun.loopback-address feature restored.
set -euo pipefail

UPSTREAM_REPO="${UPSTREAM_REPO:-https://github.com/ProjectClash/Clash-Client.git}"
UPSTREAM_COMMIT="${UPSTREAM_COMMIT:-58383bddf4ee3ff72976a70274bb4f575afe2423}"
APP_VERSION="${APP_VERSION:-1.0.22}"
APP_BUILD="${APP_BUILD:-22}"
BUNDLE_BASE="${BUNDLE_BASE:-org.example.clash}"
IPA_NAME="${IPA_NAME:-Clash-${APP_VERSION}-loopback-unsigned.ipa}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$ROOT/upstream-src"

if ! [[ "$BUNDLE_BASE" =~ ^[A-Za-z0-9]+([.-][A-Za-z0-9]+)+$ ]]; then
  echo "Invalid bundle base: $BUNDLE_BASE" >&2
  exit 1
fi

echo "== Toolchain =="
xcodebuild -version
xcode-select -p
sw_vers
go version
python3 --version
git --version

echo "== Fetch upstream source at pinned commit =="
rm -rf "$SRC"
git clone --filter=blob:none --no-checkout "$UPSTREAM_REPO" "$SRC"
git -C "$SRC" checkout --detach "$UPSTREAM_COMMIT"
ACTUAL="$(git -C "$SRC" rev-parse HEAD)"
if [ "$ACTUAL" != "$UPSTREAM_COMMIT" ]; then
  echo "Unexpected upstream commit: $ACTUAL" >&2
  exit 1
fi

echo "== Apply loopback port =="
git -C "$SRC" apply --check "$ROOT/loopback-port.patch"
git -C "$SRC" apply "$ROOT/loopback-port.patch"
git -C "$SRC" diff --stat
git -C "$SRC" diff --check

# Guard rails: the port must be present and the 1.0.22 hiding helpers must be gone.
grep -Fq 'let loopbackConfigured = !v4Addr.isEmpty && !loopback4.isEmpty' \
  "$SRC/apple/ClashClient/Extension/ExtensionProvider.swift"
grep -Fq 'loopbackAddresses.apply(key: "loopback-address", to: &patch)' \
  "$SRC/apple/ClashClient/Sources/AppArchitecture/ProfileRoutingDomain.swift"
grep -Fq 'dropIPv6FakePoolBesideALoopbackAddress(&root)' \
  "$SRC/apple/ClashClient/Sources/ConfigStore/ConfigTransforms.swift"
if grep -R -n -E 'isHiddenOnThisPlatform|hiddenOnThisPlatform|droppingFieldsIOSDoesNotRun' "$SRC/apple"; then
  echo "Stale 1.0.22 hiding symbols remain after patching" >&2
  exit 1
fi

echo "== Stamp app version $APP_VERSION ($APP_BUILD) =="
python3 - "$SRC/apple/ClashClient/project.yml" "$APP_VERSION" "$APP_BUILD" <<'PY'
import sys
from pathlib import Path

path = Path(sys.argv[1])
version, build = sys.argv[2], sys.argv[3]
text = path.read_text(encoding="utf-8")
replacements = [
    ("    CURRENT_PROJECT_VERSION: 1\n", f"    CURRENT_PROJECT_VERSION: {build}\n"),
    ("    MARKETING_VERSION: 1.0.9\n", f"    MARKETING_VERSION: {version}\n"),
    (
        "        CFBundleShortVersionString: '1.0'\n        CFBundleVersion: '1'\n",
        f"        CFBundleShortVersionString: {version}\n        CFBundleVersion: {build}\n",
    ),
]
for old, new in replacements:
    if old not in text:
        raise SystemExit(f"version pattern missing in project.yml: {old!r}")
    text = text.replace(old, new, 1)
path.write_text(text, encoding="utf-8")
PY

echo "== Prepare Python venv and XcodeGen =="
cd "$SRC"
mkdir -p build
python3 -m venv .build/python-env
# shellcheck disable=SC1091
source .build/python-env/bin/activate
python3 -m pip install --quiet --upgrade pip PyYAML
if ! command -v xcodegen >/dev/null 2>&1; then
  HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 brew install xcodegen
fi
xcodegen --version

echo "== Bootstrap pinned kernel/adapter and configure project =="
python3 scripts/bootstrap.py 2>&1 | tee build/bootstrap.log
python3 scripts/configure.py --bundle-base "$BUNDLE_BASE" 2>&1 | tee build/configure.log
git diff -- apple/ClashClient/project.yml > build/version-stamp.diff

echo "== Build unsigned Release app for iOS devices =="
set +e
xcodebuild -project apple/ClashClient/ClashClient.xcodeproj \
  -scheme ClashiOS \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$SRC/build/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  DEVELOPMENT_TEAM="" \
  build > "$SRC/build/xcodebuild.log" 2>&1
STATUS=$?
set -e
if [ "$STATUS" -ne 0 ]; then
  echo "xcodebuild failed with status $STATUS" >&2
  tail -n 120 "$SRC/build/xcodebuild.log" >&2
  echo "== Error lines ==" >&2
  grep -n -E 'error:|fatal error:|BUILD FAILED|The following build commands failed' "$SRC/build/xcodebuild.log" | tail -n 100 >&2 || true
  exit "$STATUS"
fi
tail -n 15 "$SRC/build/xcodebuild.log"

echo "== Package Payload/Clash.app into unsigned IPA =="
PRODUCTS_DIR="$SRC/build/DerivedData/Build/Products/Release-iphoneos"
APP_DIR="$(find "$PRODUCTS_DIR" -maxdepth 1 -type d -name 'Clash.app' -print -quit)"
if [ -z "$APP_DIR" ]; then
  echo "Clash.app was not produced under $PRODUCTS_DIR" >&2
  ls -la "$PRODUCTS_DIR" >&2 || true
  exit 1
fi
echo "App bundle: $APP_DIR"
plutil -p "$APP_DIR/Info.plist" | grep -E '"CFBundleIdentifier"|"CFBundleShortVersionString"|"CFBundleVersion"'
lipo -info "$APP_DIR/Clash"
for plist in "$APP_DIR"/PlugIns/*.appex/Info.plist; do
  [ -f "$plist" ] || continue
  echo "Extension: $plist"
  plutil -p "$plist" | grep -E '"CFBundleIdentifier"|"CFBundleShortVersionString"|"CFBundleVersion"'
done

STAGE="$SRC/build/ipa-stage"
rm -rf "$STAGE"
mkdir -p "$STAGE/Payload"
ditto "$APP_DIR" "$STAGE/Payload/Clash.app"
rm -f "$SRC/$IPA_NAME"
(cd "$STAGE" && zip -qry "$SRC/$IPA_NAME" Payload)
unzip -tq "$SRC/$IPA_NAME"
unzip -l "$SRC/$IPA_NAME" | grep -m1 'Payload/Clash.app/Info.plist'
shasum -a 256 "$SRC/$IPA_NAME" | tee "$SRC/$IPA_NAME.sha256"
ls -lh "$SRC/$IPA_NAME"

echo "== Done: $SRC/$IPA_NAME =="
