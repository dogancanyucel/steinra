import PulseCore

extension JobSound {
    /// Its line in Settings.
    public var title: String {
        switch self {
        case .off: t(.jobSoundNone)
        case .every: t(.jobSoundEvery)
        case .minute, .fiveMinutes: tf(.jobSoundOver, ["time": Format.duration(shortest ?? 0)])
        }
    }
}
