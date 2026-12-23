/// The control ids of the game frame's per-line buttons in the preview: each job's Pause and Stop... (W4) and each
/// program's tick (T202). The preview's other buttons sit in fixed bands from 100 to 195; the frame lists every heavy job
/// since T173, so a band of eight jobs (150-157 Pause, 160-167 Stop...) left the ninth job's buttons without a reachable
/// twin, and a click on them did nothing - and widened, the tenth job's Pause would have been the first job's Stop...
/// (160). Program ticks had the same flaw: `170 + i` gave the 21st program the id of Pause all heavy jobs (190), so
/// Quit ticked toggled a program and a program's line had no button. Each band now sits above every fixed id and apart
/// from the other; a line past its band gets an id above `largest`, so no button, never another line's.
public enum GamerJobIDs {
    /// Above the preview's fixed ids (100-195).
    public static let first: Int32 = 1000
    /// The program ticks' band, above every job's two ids.
    public static let tickFirst: Int32 = 30_000
    /// WM_COMMAND carries 16 bits of id: a larger one would come back as another button's, so it gets no button.
    public static let largest: Int32 = 0xFFFF

    /// How many jobs and programs get a button.
    public static let jobs = Int(tickFirst - first) / 2
    public static let ticks = Int(largest - tickFirst) + 1

    public static func pause(_ index: Int) -> Int32 { index >= 0 && index < jobs ? first + 2 * Int32(index) : largest + 1 }
    public static func stop(_ index: Int) -> Int32 { index >= 0 && index < jobs ? pause(index) + 1 : largest + 1 }
    public static func tick(_ index: Int) -> Int32 { index >= 0 && index < ticks ? tickFirst + Int32(index) : largest + 1 }
}
