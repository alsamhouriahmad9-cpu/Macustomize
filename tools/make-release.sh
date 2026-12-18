#!/bin/zsh
# Makes release/Macustomize.zip, the download for a GitHub release.
# Run from the project folder: tools/make-release.sh
set -e
cd "$(dirname "$0")/.."
./build.sh --no-install
mkdir -p release
rm -f release/Macustomize.zip
ditto -c -k --sequesterRsrc --keepParent build/Macustomize.app release/Macustomize.zip
rm -rf build/Macustomize.app # no second copy for Spotlight to find
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
echo "Made release/Macustomize.zip (version $VERSION, $(du -h release/Macustomize.zip | cut -f1))"
