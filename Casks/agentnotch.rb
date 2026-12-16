cask "agentnotch" do
  version "1.0.0"
  sha256 "6be6391cd618b7e1f93bf7fb6eed4d8b4971e4ff24538fdd338ed5a443fa8d01"

  url "https://github.com/mehmetfatihinal/AgentNotch/releases/download/v#{version}/AgentNotch-v#{version}.dmg"
  name "AgentNotch"
  desc "Native macOS 26 (Tahoe) Liquid Glass notch HUD for AI coding agents"
  homepage "https://github.com/mehmetfatihinal/AgentNotch"

  depends_on macos: ">= :tahoe"

  app "AgentNotch.app"

  postflight do
    system_command "#{appdir}/AgentNotch.app/Contents/MacOS/AgentNotch",
                   args: ["--install-bridges"],
                   must_succeed: false
  end

  zap trash: [
    "~/.cache/agentnotch",
    "~/.local/share/agentnotch",
    "~/Library/Preferences/com.fatihsmac.AgentNotch.plist",
  ]
end
