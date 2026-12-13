cask "noteone" do
  version "0.3.0"
  sha256 "15bb5322ec8e81aacc12a8d2e1379d4d5716080da230e46a88027887c9fd17fe"

  url "https://github.com/TobyChain/noteone/releases/download/v#{version}/NoteOne.dmg"
  name "NoteOne"
  desc "本机优先的开源顺手记工具"
  homepage "https://github.com/TobyChain/noteone"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "NoteOne.app"

  zap trash: "~/Library/Application Support/NoteOne"
end
