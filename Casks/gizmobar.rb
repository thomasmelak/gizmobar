cask "gizmobar" do
  version "0.2.8"
  sha256 "aa4c33eedbb095fbe55da8da6fc9a53d13abeedc92c07dbadfec1814bf8cba82"

  url "https://github.com/thomasmelak/gizmobar/releases/download/v0.2.8/Gizmobar.zip"
  name "Gizmobar"
  desc "Native status bar with AeroSpace workspaces, plugins and 3D models"
  homepage "https://thomasmelak.github.io/gizmobar/"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "Gizmobar.app"
  binary "#{appdir}/Gizmobar.app/Contents/MacOS/gizmo"

  # Releases are not notarized: clear the quarantine flag so
  # Gatekeeper opens the app, then start it.
  postflight_steps do
    run "/usr/bin/xattr",
        args:         ["-dr", "com.apple.quarantine", "{{appdir}}/Gizmobar.app"],
        must_succeed: false
    run "/usr/bin/open",
        args:         ["{{appdir}}/Gizmobar.app"],
        must_succeed: false
  end

  caveats <<~EOS
    The first launch sets up the default config in ~/.config/gizmobar.
    Open a new terminal window (or run `rehash` in zsh) to use `gizmo`.
  EOS

  uninstall launchctl: "io.thomasmelak.gizmobar",
            quit:      "io.thomasmelak.gizmobar"

  zap trash: [
    "~/Library/Application Support/Gizmobar",
    "~/Library/Preferences/io.thomasmelak.gizmobar.plist",
  ]
end
