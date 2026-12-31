#!/bin/bash
# Builds Thread Deck, installs it in Applications and opens it.
set -euo pipefail

cd "$(dirname "$0")/.."
identifier=io.github.nagy135.thread-deck
applications=/Applications
if [[ ! -w "$applications" ]]; then
    applications="$HOME/Applications"
    mkdir -p "$applications"
fi
app="$applications/Thread Deck.app"
if [[ -e "$app" ]] && [[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != "$identifier" ]]; then
    echo "Refusing to overwrite an unrelated app at $app" >&2
    exit 1
fi

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
contents="$stage/Thread Deck.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"

(swift scripts/icon.swift "$stage/icon.iconset" && iconutil -c icns "$stage/icon.iconset" -o "$contents/Resources/icon.icns") &
icon=$!
swift build -c release
wait "$icon"
install -m 755 "$(swift build -c release --show-bin-path)/thread-deck" "$contents/MacOS/thread-deck"

plist="$contents/Info.plist"
plutil -create xml1 "$plist"
plutil -insert CFBundleIdentifier -string "$identifier" "$plist"
plutil -insert CFBundleName -string "Thread Deck" "$plist"
plutil -insert CFBundleExecutable -string thread-deck "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
plutil -insert CFBundleShortVersionString -string 0.1.0 "$plist"
plutil -insert CFBundleVersion -string 1 "$plist"
plutil -insert CFBundleIconFile -string icon "$plist"
plutil -insert LSMinimumSystemVersion -string 14.0 "$plist"
plutil -insert LSUIElement -bool true "$plist"
plutil -insert LSMultipleInstancesProhibited -bool true "$plist"
codesign --force --sign - "$stage/Thread Deck.app"

# Runs already sent keep going in T3 Code. The new copy just won't notify about them.
pattern="^$app/Contents/MacOS/thread-deck\$"
if pgrep -u "$(id -u)" -f "$pattern" >/dev/null; then
    pkill -u "$(id -u)" -f "$pattern"
    while pgrep -u "$(id -u)" -f "$pattern" >/dev/null; do sleep 0.1; done
fi
if [[ -e "$app" ]]; then mv "$app" "$stage/previous.app"; fi
ditto "$stage/Thread Deck.app" "$app"
codesign --verify --strict "$app"
mkdir -p "$HOME/.local/bin"
ln -sf "$app/Contents/MacOS/thread-deck" "$HOME/.local/bin/thread-deck"
open "$app"
for _ in {1..50}; do
    if "$HOME/.local/bin/thread-deck" status 2>/dev/null; then
        echo "Installed $app"
        exit 0
    fi
    sleep 0.1
done
echo "Installed $app, but it is not answering." >&2
exit 1
