cask "steinra" do
  version "0.1.0"
  sha256 "36daf322df59b2a3ae6d5e3fa5851a96aef2a9ce82c1a01030f8bf97cf2dcfea"

  url "https://github.com/dogancanyucel/steinra/releases/download/v#{version}/Steinra-#{version}.dmg"
  name "Steinra"
  desc "Menu bar monitor that queues heavy jobs until memory and GPU have room"
  homepage "https://github.com/dogancanyucel/steinra"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "Steinra.app"
  binary "#{appdir}/Steinra.app/Contents/Helpers/steinra"

  # Not `quit:`: a plain quit event only hides Steinra to the menu bar. A quit given the logout reason ends it and
  # wakes any job it paused. Only while it runs: telling a closed app would start it.
  uninstall script: {
    executable:   "/usr/bin/osascript",
    args:         ["-e", 'if application id "com.dogancanyucel.steinra" is running then tell application id ' \
                         '"com.dogancanyucel.steinra" to «event aevtquit» given «class why?»:«constant ****logo»'],
    must_succeed: false,
  }

  zap trash: [
    "~/Library/Application Support/com.dogancanyucel.steinra",
    "~/Library/Preferences/com.dogancanyucel.pulse.plist",
    "~/Library/Preferences/com.dogancanyucel.steinra.plist",
  ]
end
