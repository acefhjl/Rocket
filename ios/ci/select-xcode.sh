# CI: picks the pinned Xcode (XCODE_VERSION) on the macOS runner.
#!/bin/bash
# Pick Xcode 26.6 explicitly (rule 49); fall back to the newest Xcode 26 with a warning.
set -e
APP="/Applications/Xcode_${XCODE_VERSION:-26.6}.app"
if [ ! -d "$APP" ]; then
  echo "::warning::Xcode ${XCODE_VERSION} not found; using the newest Xcode 26"
  ls -d /Applications/Xcode_26*.app || true
  APP=$(ls -d /Applications/Xcode_26*.app | sort -V | tail -1)
fi
sudo xcode-select -s "$APP"
xcodebuild -version
# The launch is drawn with Metal, and some of GitHub's Macs come without the part of Xcode that compiles it (27 Dec).
xcrun metal --version >/dev/null 2>&1 || xcodebuild -downloadComponent MetalToolchain || echo "::warning::Metal's compiler couldn't be downloaded"
