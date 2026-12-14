class MacosAppUpdater < Formula
  desc "Check and update macOS applications and user-level packages"
  homepage "https://github.com/ThalesMMS/macOS-app-updater"
  url "https://github.com/ThalesMMS/macOS-app-updater/releases/download/v0.1.0/update-all.sh"
  version "0.1.0"
  sha256 "b29a1d2ff88208da2f5602b03a868631529069a0bf1ca9bce080e5111ff3b75f"
  license "MIT"

  depends_on :macos

  def install
    bin.install "update-all.sh" => "macos-app-updater"
  end

  test do
    assert_equal version.to_s, shell_output("#{bin}/macos-app-updater --no-config --version").strip
  end
end
