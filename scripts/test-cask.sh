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
# Launching needs a disposable machine: on a personal Mac, macOS asks the user to approve the app first.
if [[ -n "${CI:-}" ]]; then
  profile="$BUILD/cask-profile-$$"; mkdir -p "$profile"
  DESKORBIT_DATA_DIR="$profile" "$app/Contents/MacOS/DeskOrbit" >/dev/null 2>&1 & pid=$!
  for _ in $(seq 60); do [[ -f "$profile/DeskOrbit.sqlite" ]] && break; sleep 0.5; done
  if kill -0 "$pid" 2>/dev/null && [[ -f "$profile/DeskOrbit.sqlite" ]]; then
    kill "$pid"; wait "$pid" 2>/dev/null || true; echo "Launch: OK"
  else
    status=0; wait "$pid" || status=$?
    # 137 means macOS stopped the process, which is Gatekeeper waiting for approval. Anything else is a fault.
    [[ "$status" == 137 ]] || fail "The installed app did not start (status $status)"
    echo "Launch: held by Gatekeeper until approved, as documented"
  fi
  remove_generated "$profile"
fi
brew reinstall --cask "$cask"
brew uninstall --cask "$cask"
[[ ! -e "$app" ]] || fail "The app was not removed"
echo "Cask $version: OK"
