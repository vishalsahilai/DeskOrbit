cask "deskorbit" do
  version "1.0.1"
  sha256 "191addd45a47f3c77e93b7861f85f421e894347667ac919d35476946ba5a64f1"

  url "https://github.com/vishalsahilai/DeskOrbit/releases/download/v#{version}/DeskOrbit.dmg"
  name "DeskOrbit"
  desc "Switch between projects with workspaces, window layouts and sessions"
  homepage "https://github.com/vishalsahilai/DeskOrbit"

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
