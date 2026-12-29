cask "steinra" do
  version "0.1.12"
  sha256 "b654e881a9eda07da7528bd7645fb624c4a862aaaa141d4dd28769b4289bd502"

  url "https://github.com/dogancanyucel/steinra/releases/download/v#{version}/Steinra-#{version}.dmg"
  name "Steinra"
  desc "Menu bar monitor that queues heavy jobs until memory and GPU have room"
  homepage "https://github.com/dogancanyucel/steinra"

  # The newest release that carries a .dmg: a release may ship Windows only (0.1.1-0.1.3), and the repository's latest
  # release then has no Mac file.
  livecheck do
    url :url
    regex(/^Steinra[._-]v?(\d+(?:\.\d+)+)\.dmg$/i)
    strategy :github_releases do |json, regex|
      json.map do |release|
        next if release["draft"] || release["prerelease"]

        release["assets"]&.map { |asset| asset["name"][regex, 1] }
      end.flatten.compact
    end
  end

  auto_updates true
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
    "~/Library/Application Scripts/9V3ZFD8DXN.com.dogancanyucel.steinra",
    "~/Library/Application Scripts/com.dogancanyucel.steinra.widgets",
    "~/Library/Application Support/com.dogancanyucel.steinra",
    "~/Library/Containers/com.dogancanyucel.steinra.widgets",
    "~/Library/Group Containers/9V3ZFD8DXN.com.dogancanyucel.steinra",
    "~/Library/Preferences/com.dogancanyucel.pulse.plist",
    "~/Library/Preferences/com.dogancanyucel.steinra.plist",
  ]
end
