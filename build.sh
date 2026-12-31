#!/bin/zsh
# Builds SessionBar.app next to this script, for Apple silicon and Intel.
# ./build.sh --install also copies it to ~/Applications and opens it.
set -e
cd "${0:A:h}"
APP=SessionBar.app
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for arch in arm64 x86_64; do
  swiftc -O -target $arch-apple-macosx13.0 Sources/*.swift -o "$TMP/$arch"
done

rm -rf $APP
mkdir -p $APP/Contents/MacOS
lipo -create "$TMP/arm64" "$TMP/x86_64" -output $APP/Contents/MacOS/SessionBar
cp Info.plist $APP/Contents/
codesign --force --sign - $APP
echo "Built $PWD/$APP"

if [[ $1 == --install ]]; then
  pkill -x SessionBar && sleep 1 || true
  mkdir -p ~/Applications
  rm -rf ~/Applications/$APP
  ditto $APP ~/Applications/$APP
  open ~/Applications/$APP
  echo "Installed in ~/Applications and running. Look for it in the menu bar."
fi
