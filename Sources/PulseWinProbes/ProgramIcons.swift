// A program's own icon for Uninstall apps (T333), read on a worker thread: files are opened as pictures, never as programs. Rules and the picture: `WinProgramIcon`, `ProgramPicture`.
import Foundation
import PulseCore
import WinSDK

public enum ProgramIcons {
    /// The entry's icon, `pixels` wide or smaller; nil when it names none that can be read, and the page draws its own sign. In this order: DisplayIcon, as Settings shows it; what
    /// Windows Installer keeps for its product; the program its folder is named for. A Store app's is the logo its package names.
    /// The thread needs COM (`withCOMApartment`): a logo is a PNG, which Windows' imaging component reads.
    public static func read(_ entry: WinInstalled, pixels: Int) -> ProgramPicture? {
        if entry.isStore { return entry.installLocation.flatMap { logo(package: $0, fullName: entry.key, pixels: pixels) } }
        var named = [entry.displayIcon]
        if let keys = WinProgramIcon.productKeys(entry) {
            named += [Registry.text(HKEY_CURRENT_USER, keys.user, "ProductIcon"), Registry.text(HKEY_LOCAL_MACHINE, keys.machine, "ProductIcon")]  // not words: a registry value
        }
        for place in named.lazy.compactMap({ $0 }).compactMap({ WinProgramIcon.place(Registry.expanded($0)) }) {
            if let found = icon(place, pixels: pixels) { return found }
        }
        return ownProgram(entry).flatMap { icon(WinProgramIcon.Place(file: $0), pixels: pixels) }
    }

    /// The program an entry's folder is named for. Of an installed one only that or one with the entry's name: the first of many by name may be any helper of it.
    static func ownProgram(_ entry: WinInstalled) -> String? {
        guard let raw = entry.installLocation else { return nil }
        var folder = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        while folder.hasSuffix("\\") { folder.removeLast() }
        guard folder.count > 3, isLocal(folder) else { return nil }
        let programs = PortablePrograms.programs(at: folder)
        guard let main = WinPortableRules.mainProgram(folder: folder, programs: programs, started: []) else { return nil }
        if entry.isPortable { return main }
        func name(_ path: String) -> String { WinGoneRules.normalized(String(path.split(separator: "\\").last?.dropLast(4) ?? "")) }
        let wanted = [WinGoneRules.normalized(entry.name), WinGoneRules.normalized(folder.split(separator: "\\").last.map(String.init) ?? "")]
        return ([main] + programs).first { wanted.contains(name($0)) }
    }

    /// On a drive of this PC: a letter that stands for another computer's folder would be asked over the network.
    static func isLocal(_ path: String) -> Bool {
        WinProgramIcon.isOnDrive(path) && withWide(String(path.prefix(3))) { GetDriveTypeW($0) } != UINT(DRIVE_REMOTE)
    }

    // MARK: - An icon

    /// The icon there, taken at a size its makers draw (48, or 256 for a large one) and made smaller here: Windows' own stretch to an odd size leaves edges broken.
    static func icon(_ place: WinProgramIcon.Place, pixels: Int) -> ProgramPicture? {
        guard pixels > 0, isLocal(place.file), StartupItems.isFile(place.file), !StartupItems.isOnlyInTheCloud(place.file) else { return nil }
        let side = Int32(pixels <= 48 ? 48 : 256)
        var handle: HICON?
        let count = withWide(place.file) { PrivateExtractIconsW($0, place.index, side, side, &handle, nil, 1, 0) }
        guard count > 0, count != UINT.max, let handle else { return nil }
        defer { DestroyIcon(handle) }
        guard let black = drawn(handle, side: side, ground: 0xFF00_0000), let white = drawn(handle, side: side, ground: 0xFFFF_FFFF) else { return nil }
        return ProgramPicture(side: Int(side), onBlack: black, onWhite: white)?.shrunk(to: pixels)
    }

    private static func drawn(_ icon: HICON, side: Int32, ground: UInt32) -> [UInt32]? {
        var info = BITMAPINFO()
        info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        info.bmiHeader.biWidth = side
        info.bmiHeader.biHeight = -side
        info.bmiHeader.biPlanes = 1
        info.bmiHeader.biBitCount = 32
        info.bmiHeader.biCompression = DWORD(BI_RGB)
        var bits: UnsafeMutableRawPointer?
        guard let memory = CreateCompatibleDC(nil) else { return nil }
        defer { DeleteDC(memory) }
        guard let bitmap = CreateDIBSection(memory, &info, UINT(DIB_RGB_COLORS), &bits, nil, 0) else { return nil }
        defer { DeleteObject(bitmap) }
        guard let bits else { return nil }
        let count = Int(side * side), pixels = bits.bindMemory(to: UInt32.self, capacity: count)
        for index in 0..<count { pixels[index] = ground }
        let previous = SelectObject(memory, bitmap)
        defer { SelectObject(memory, previous) }
        guard DrawIconEx(memory, 0, 0, icon, side, side, 0, nil, UINT(DI_NORMAL)) else { return nil }
        GdiFlush()
        return Array(UnsafeBufferPointer(start: pixels, count: count))
    }

    // MARK: - A Store app's logo

    /// - package: its folder, with its manifest. - fullName: the name Windows knows the package by. - outside: `outsideFolder`.
    static func logo(package: String, fullName: String, pixels: Int, outside: (String) -> String? = outsideFolder) -> ProgramPicture? {
        let folder = package.hasSuffix("\\") ? String(package.dropLast()) : package
        guard isLocal(folder), let data = FileManager.default.contents(atPath: folder + "\\AppxManifest.xml"), data.count < 4 << 20,  // not words: a file's name
              let named = WinProgramIcon.logo(inManifest: String(decoding: data, as: UTF8.self)) else { return nil }
        if let own = logo(in: folder, named: named, pixels: pixels) { return own }
        guard let other = outside(fullName) else { return nil }
        // Copilot's lies there; Visual Studio Code's manifest counts from the folder above.
        return logo(in: other, named: named, pixels: pixels) ?? logo(in: other.split(separator: "\\").dropLast().joined(separator: "\\"), named: named, pixels: pixels)
    }

    /// The best file of the logo `named` (`Assets\Logo.png`) below `folder`.
    private static func logo(in folder: String, named: String, pixels: Int) -> ProgramPicture? {
        let parts = (folder + "\\" + named).split(separator: "\\").map(String.init), place = parts.dropLast().joined(separator: "\\")
        guard isLocal(place + "\\"), let file = parts.last, case .success(let files) = StartupItems.listing(place),
              let best = WinProgramIcon.bestLogo(named: file, files: files, pixels: pixels), !StartupItems.isOnlyInTheCloud(place + "\\" + best) else { return nil }
        return picture(place + "\\" + best)?.shrunk(to: pixels)
    }

    /// Where a package says its files are when they are not in its own folder: Windows knows some programs of the desktop through a small package beside them. nil for every other one, and
    /// before Windows 10 2004, which has no such call.
    static func outsideFolder(_ fullName: String) -> String? {
        typealias Call = @convention(c) (UnsafePointer<WCHAR>?, Int32, UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<WCHAR>?) -> Int32
        guard let library = withWide("kernelbase.dll", { GetModuleHandleW($0) }),  // not words: a library
              let address = GetProcAddress(library, "GetPackagePathByFullName2") else { return nil }  // not words: a function
        let call = unsafeBitCast(address, to: Call.self)
        var buffer = [WCHAR](repeating: 0, count: 1024), length = UInt32(buffer.count)
        // PackagePathType_EffectiveExternal is 5 (appmodel.h).
        guard withWide(fullName, { call($0, 5, &length, &buffer) }) == ERROR_SUCCESS else { return nil }
        let folder = String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self)
        return folder.isEmpty ? nil : folder
    }

    /// A PNG's pixels through Windows' imaging component. A logo is square; one that is not, or is larger than any logo (1,024), is not taken.
    static func picture(_ path: String) -> ProgramPicture? {
        var clsid = CLSID(), iid = IID(), format = GUID(), out: UnsafeMutableRawPointer?
        // CLSID_WICImagingFactory, IID_IWICImagingFactory and GUID_WICPixelFormat32bppPBGRA (colours multiplied by their alpha), from wincodec.h.
        guard withWide("{cacaf262-9370-4615-a13b-9f5539da4c0a}", { CLSIDFromString($0, &clsid) }) >= 0,  // not words: a class id
              withWide("{ec5ec8a9-c395-4314-9c77-54d7a935ff70}", { IIDFromString($0, &iid) }) >= 0,  // not words: an interface id
              withWide("{6fddc324-4e03-4bfe-b185-3d77768dc910}", { IIDFromString($0, &format) }) >= 0,  // not words: a pixel format's id
              CoCreateInstance(&clsid, nil, DWORD(CLSCTX_INPROC_SERVER.rawValue), &iid, &out) >= 0, let out else { return nil }
        let factory = out.assumingMemoryBound(to: IWICImagingFactory.self)
        defer { _ = factory.pointee.lpVtbl.pointee.Release(factory) }
        var decoder: UnsafeMutablePointer<IWICBitmapDecoder>?
        guard withWide(path, { factory.pointee.lpVtbl.pointee.CreateDecoderFromFilename(factory, $0, nil, DWORD(GENERIC_READ), WICDecodeMetadataCacheOnDemand, &decoder) }) >= 0,
              let decoder else { return nil }
        defer { _ = decoder.pointee.lpVtbl.pointee.Release(decoder) }
        var frame: UnsafeMutablePointer<IWICBitmapFrameDecode>?
        guard decoder.pointee.lpVtbl.pointee.GetFrame(decoder, 0, &frame) >= 0, let frame else { return nil }
        defer { _ = frame.pointee.lpVtbl.pointee.Release(frame) }
        var wide: UINT = 0, high: UINT = 0
        guard frame.pointee.lpVtbl.pointee.GetSize(frame, &wide, &high) >= 0, wide == high, wide > 0, wide <= 1024 else { return nil }
        var converter: UnsafeMutablePointer<IWICFormatConverter>?
        guard factory.pointee.lpVtbl.pointee.CreateFormatConverter(factory, &converter) >= 0, let converter else { return nil }
        defer { _ = converter.pointee.lpVtbl.pointee.Release(converter) }
        let started = frame.withMemoryRebound(to: IWICBitmapSource.self, capacity: 1) {
            converter.pointee.lpVtbl.pointee.Initialize(converter, $0, &format, WICBitmapDitherTypeNone, nil, 0, WICBitmapPaletteTypeCustom)
        }
        guard started >= 0 else { return nil }
        var pixels = [UInt32](repeating: 0, count: Int(wide * high))
        let copied = pixels.withUnsafeMutableBytes {
            converter.pointee.lpVtbl.pointee.CopyPixels(converter, nil, wide * 4, UINT($0.count), $0.baseAddress?.assumingMemoryBound(to: BYTE.self))
        }
        return copied >= 0 ? ProgramPicture(side: Int(wide), pixels: pixels) : nil
    }
}
