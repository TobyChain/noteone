cask "noteone" do
  version "0.3.0"
  sha256 "9f92d2850107e07307739972d7f5c85260d1181622bc4988fe11c77e88a89386"

  url "https://github.com/TobyChain/noteone/releases/download/v#{version}/NoteOne.dmg"
  name "NoteOne"
  desc "本机优先的 macOS 开源顺手记工具"
  homepage "https://github.com/TobyChain/noteone"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma
  depends_on arch: :arm64

  app "NoteOne.app"

  zap trash: [
    "~/Library/Application Support/NoteOne",
  ]
end
