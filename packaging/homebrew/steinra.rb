cask "steinra" do
  version "0.1.4"
  sha256 "b5672e5106aa5aeea9ad3a8db222fd23433021541eebd6af16a68ad0ef2879fa"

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
