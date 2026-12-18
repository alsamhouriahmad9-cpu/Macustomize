#!/bin/zsh
# Builds Macustomize (formerly Notch Island), packages it as build/Macustomize.app and installs it to /Applications.
# Pass --no-install to only build.
set -e
cd "$(dirname "$0")"
swift build -c release
APP=build/Macustomize.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/NotchIsland "$APP/Contents/MacOS/Macustomize"
cp Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp -R Resources/Sounds "$APP/Contents/Resources/"
# Reads "Now Playing" (YouTube app, Netflix, podcasts...) from inside Apple's perl, which macOS still allows.
clang -dynamiclib -O2 -fobjc-arc -mmacosx-version-min=14.0 -framework AppKit Helper/NowPlayingHelper.m -o "$APP/Contents/Resources/NowPlayingHelper.dylib"
# The app id (local.notchisland) and certificate keep their old names on purpose: settings,
# the Spotify sign-in and macOS permissions are tied to them.
# Sign with your personal certificate (same identity every build, so macOS keeps the app's
# permissions and login item); fall back to ad-hoc signing if it isn't in the keychain.
if security find-identity -v -p codesigning | grep -q "Notch Island Developer"; then
    codesign --force --sign "Notch Island Developer" --identifier local.notchisland "$APP"
else
    codesign --force --sign - "$APP"
fi
echo "Built $APP"

if [[ "$1" != "--no-install" ]]; then
    pkill -x Macustomize 2>/dev/null && sleep 1 || true
    pkill -x NotchIsland 2>/dev/null && sleep 1 || true   # the old name
    rm -rf /Applications/NotchIsland.app                  # replaced by Macustomize
    rm -rf /Applications/Macustomize.app
    ditto "$APP" /Applications/Macustomize.app
    echo "Installed /Applications/Macustomize.app"
    # Don't leave a second copy in the project folder (Spotlight and Launchpad would list it too).
    rm -rf "$APP"
fi
