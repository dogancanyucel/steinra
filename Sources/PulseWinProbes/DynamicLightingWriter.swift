// Writes the keyboard's effect into Windows' own Dynamic Lighting values (T93 part 4), on G-Helper's
// Dynamic-Lighting-only ASUS models alone, as its `Helpers/DynamicLightingHelper.cs` `SetEffect` does (seerge/g-helper,
// GPL-3.0, Copyright (c) Serge): each value to the user's Lighting key, then to every device under it. The values
// (`DynamicLighting.values`) are in PulseCore. The owner's TUF is not such a model, so nothing here runs on his laptop.
import Foundation
import PulseCore
import WinSDK

public enum DynamicLightingWriter {
    /// Writes the lighting; true when every value reached the Lighting key itself. A device key that refuses one is
    /// passed over, as G-Helper's loop goes on to the next device.
    public static func set(_ lighting: LaptopLighting) -> Bool {
        let devices = Registry.subkeys(HKEY_CURRENT_USER, DynamicLighting.devicesKey) ?? []
        var taken = true
        for (name, value) in DynamicLighting.values(lighting) {
            taken = write(DynamicLighting.key, name, value) && taken
            for device in devices { _ = write(DynamicLighting.devicesKey + "\\" + device, name, value) }
        }
        return taken
    }

    /// One DWORD value; the key is made when it is missing (as .NET's Registry.SetValue makes it).
    static func write(_ key: String, _ name: String, _ value: UInt32) -> Bool {
        var data = value
        let status = withWide(key) { k in withWide(name) { n in
            RegSetKeyValueW(HKEY_CURRENT_USER, k, n, DWORD(REG_DWORD), &data, DWORD(MemoryLayout<UInt32>.size))
        }}
        return status == ERROR_SUCCESS
    }
}
