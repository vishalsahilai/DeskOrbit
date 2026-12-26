#!/bin/bash
# Checks the cask with Homebrew: style, audit, install, reinstall and uninstall.
# Refuses to run where DeskOrbit is already installed, so it never touches a real installation.
source "$(dirname "$0")/common.sh"
cd "$ROOT"
cask=vishalsahilai/deskorbit/deskorbit; app=/Applications/DeskOrbit.app
[[ ! -e "$app" ]] || fail "$app already exists"
version="$(sed -n 's/^  version "\(.*\)"$/\1/p' Casks/deskorbit.rb)"
brew style "$cask"
# Installing by full name trusts this one cask, which the audit needs.
brew install --cask "$cask"
brew audit --cask --online "$cask"
[[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" == "$version" ]] || fail "The wrong version was installed"
codesign --verify --strict --deep "$app"
xattr -p com.apple.quarantine "$app" >/dev/null || fail "The quarantine mark is missing, so Gatekeeper would not check the app"
brew reinstall --cask "$cask"
brew uninstall --cask "$cask"
[[ ! -e "$app" ]] || fail "The app was not removed"
echo "Cask $version: OK"
