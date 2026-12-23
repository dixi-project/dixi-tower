# Cask de la app de escritorio de Dixi Tower para macOS. Este repositorio es también un tap:
#   brew tap dixi-project/dixi-tower https://github.com/dixi-project/dixi-tower
#   brew install --cask dixi-tower
# La CI la actualiza (versión y sha256) con un PR en cada versión publicada:
# .github/scripts/actualizar-cask.sh, desde .github/workflows/release.yml.
cask "dixi-tower" do
  version "0.5.14"
  sha256 "5ec6e142747b8bb5cbdd3b1700d4a751357f6a30baaf6f921aa72d6b0e58f63c"

  url "https://github.com/dixi-project/dixi-tower/releases/download/v#{version}/DixiTower-#{version}.dmg"
  name "Dixi Tower"
  desc "Control tower for local AI coding agents"
  homepage "https://github.com/dixi-project/dixi-tower"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :ventura
  depends_on formula: "tmux"

  app "Dixi Tower.app"

  zap trash: [
    "~/Library/Caches/com.dixi-project.dixi-tower.app",
    "~/Library/HTTPStorages/com.dixi-project.dixi-tower.app",
    "~/Library/Preferences/com.dixi-project.dixi-tower.app.plist",
    "~/Library/Saved Application State/com.dixi-project.dixi-tower.app.savedState",
    "~/Library/WebKit/com.dixi-project.dixi-tower.app",
  ]

  caveats <<~EOS
    On first launch the app installs the dixi-tower command from PyPI with uv or pipx
    (install one with: brew install uv) and starts the panel as a service.
  EOS
end
