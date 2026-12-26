#!/bin/bash
# Writes Casks/deskorbit.rb for the latest stable DeskOrbit release.
# The checksum is computed from the published DMG and must match the published SHA256SUMS.txt.
source "$(dirname "$0")/common.sh"
cd "$ROOT"
repo=vishalsahilai/DeskOrbit
# "latest" never returns drafts or prereleases.
tag="$(gh api "repos/$repo/releases/latest" --jq .tag_name)"
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Unexpected release tag: $tag"
version="${tag#v}"
current="$(sed -n 's/^  version "\(.*\)"$/\1/p' Casks/deskorbit.rb 2>/dev/null || true)"
if [[ "$current" == "$version" ]]; then echo "Already at $version"; exit 0; fi
if [[ -n "$current" && "$(printf '%s\n%s\n' "$current" "$version" | sort -V | tail -1)" != "$version" ]]; then fail "$version is older than $current"; fi
work="$BUILD/cask-$$"; mkdir -p "$work"
file="DeskOrbit.dmg"
for name in "$file" SHA256SUMS.txt; do
  curl -fsSL --retry 5 -o "$work/$name" "https://github.com/$repo/releases/download/$tag/$name" || fail "$name could not be downloaded"
done
sha="$(shasum -a 256 "$work/$file" | cut -d' ' -f1)"
published="$(awk -v f="$file" '$2==f{print $1}' "$work/SHA256SUMS.txt")"
[[ "$sha" =~ ^[0-9a-f]{64}$ && "$sha" == "$published" ]] || fail "The DMG does not match its published checksum"
remove_generated "$work"
mkdir -p Casks
cat > Casks/deskorbit.rb <<CASK
cask "deskorbit" do
  version "$version"
  sha256 "$sha"

  url "https://github.com/$repo/releases/download/v#{version}/DeskOrbit.dmg"
  name "DeskOrbit"
  desc "Switch between projects with workspaces, window layouts and sessions"
  homepage "https://github.com/$repo"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :ventura

  app "DeskOrbit.app"

  uninstall quit: "com.vishalsahilai.deskorbit"

  zap trash: [
    "~/Library/Application Support/DeskOrbit",
    "~/Library/Preferences/com.vishalsahilai.deskorbit.plist",
    "~/Library/Saved Application State/com.vishalsahilai.deskorbit.savedState",
  ]

  caveats <<~EOS
    DeskOrbit is signed ad hoc and is not notarized by Apple, so macOS blocks it
    the first time. Try to open it, then choose Open Anyway in
    System Settings > Privacy & Security.
  EOS
end
CASK
echo "Updated the cask to $version ($sha)"
