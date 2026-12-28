// Steinra's notifications on Windows (T51; the Mac's Notifier; DECISIONS "T51 notifications on Windows"): Windows'
// own toasts through WinRT, reached as plain COM - the WinRT headers are not in WinSDK's Swift module, so the few
// interfaces used are called by their vtable slots and their functions are taken from combase.dll by name. A click on a
// toast reaches Steinra's COM activator (`listenForToastClicks`, WinToast.activatorCLSID), which opens the toast's
// page, as the Mac's notification opens its section. Nothing leaves the PC.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// The running Steinra hears a toast's click here, from the copy Windows started for it (main.swift): `wParam` is the
/// page's `RailPage` raw value.
let toastClickMessage = RegisterWindowMessageW(wideForever("SteinraToastClick"))  // not words: a message's name

/// What Windows said when the last toast was handed over (S_OK = 0), for `--toast-log`: a toast shows outside the app,
/// so this is what a check can read.
nonisolated(unsafe) var lastToastResult: HRESULT = 0

/// Takes Steinra's app id (WinToast.appID) for this process before any window is made. The Start menu entry and the
/// taskbar pin carry the same id (install.ps1), which Windows needs to list the toasts; a process started at sign-in
/// (the Run value, no shortcut) would otherwise have none, and its windows would stand apart from the pin.
func claimAppID() {
    typealias SetID = @convention(c) (UnsafePointer<WCHAR>?) -> HRESULT
    guard let shell = LoadLibraryW(wideForever("shell32.dll")),
          let set = GetProcAddress(shell, "SetCurrentProcessExplicitAppUserModelID") else { return }
    _ = withWide(WinToast.appID) { unsafeBitCast(set, to: SetID.self)($0) }
}

/// Shows a toast; a click on it opens `page`. Called on the window's thread. - isSilent: news that asks nothing of him at once.
func showToast(title: String, body: String, page: RailPage, isSilent: Bool = false) {
    showToast(title: title, body: body, launch: WinToast.launch(page), isSilent: isSilent)
}

func showToast(title: String, body: String, launch: String, isSilent: Bool = false) {
    lastToastResult = Toasts.show(xml: WinToast.xml(title: title, body: body, language: Language.current.rawValue, launch: launch, isSilent: isSilent))
    // A toast Windows refused is not shown anywhere else; the alert itself stays on Weekly report. Said to the debugger
    // output, as the store's failures are (StoreLog), with Windows' code.
    if lastToastResult < 0 {
        let line = ThisApp.name + " toast: Windows refused, HRESULT 0x" + String(UInt32(bitPattern: lastToastResult), radix: 16) + "\n"  // not words: a debugger line
        line.withCString(encodedAs: UTF16.self) { OutputDebugStringW($0) }
    }
}

/// Whether Windows shows Steinra's toasts (a NotificationSetting, 0 = shown; nil = could not be asked), for Weekly
/// report's card. One COM round on the window's thread, asked when the page is read and when the window comes back to
/// the front (the user may have just switched it in Settings).
func notificationSetting() -> Int32? { Toasts.setting() }

/// An alert from the rule: kept in the log for Weekly report, and shown as a toast, as on the Mac.
func raise(_ alert: Alert) {
    // A measuring copy's alerts are his Steinra's too: told once, by his, into one log.
    guard !measuringCopy else { return }
    logAlert(alert)
    showToast(title: alert.titleText, body: alert.bodyText, page: WinToast.page(for: alert))
}

private enum Toasts {
    typealias Create = @convention(c) (UnsafePointer<WCHAR>?, UInt32, UnsafeMutablePointer<OpaquePointer?>) -> HRESULT
    typealias Delete = @convention(c) (OpaquePointer?) -> HRESULT
    typealias Factory = @convention(c) (OpaquePointer?, UnsafePointer<IID>, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> HRESULT
    typealias Activate = @convention(c) (OpaquePointer?, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> HRESULT
    typealias Initialize = @convention(c) (Int32) -> HRESULT

    struct Runtime {
        let create: Create, delete: Delete, factory: Factory, activate: Activate
    }

    /// combase.dll's WinRT functions, loaded once; nil on a Windows without them (before 8), where no toast shows.
    static let runtime: Runtime? = {
        guard let library = LoadLibraryW(wideForever("combase.dll")),
              let a = GetProcAddress(library, "WindowsCreateString"), let b = GetProcAddress(library, "WindowsDeleteString"),
              let c = GetProcAddress(library, "RoGetActivationFactory"), let d = GetProcAddress(library, "RoActivateInstance"),
              let e = GetProcAddress(library, "RoInitialize") else { return nil }
        // The window's thread joins WinRT once (single-threaded, as the windows); already joined is fine.
        _ = unsafeBitCast(e, to: Initialize.self)(0)
        return Runtime(create: unsafeBitCast(a, to: Create.self), delete: unsafeBitCast(b, to: Delete.self),
                       factory: unsafeBitCast(c, to: Factory.self), activate: unsafeBitCast(d, to: Activate.self))
    }()

    static let notificationManager = guid(0x50AC_103F, 0xD235, 0x4598, [0xBB, 0xEF, 0x98, 0xFE, 0x4D, 0x1A, 0x3A, 0xD4])
    static let notificationFactory = guid(0x0412_4B20, 0x82C6, 0x4229, [0xB1, 0x09, 0xFD, 0x9E, 0xD4, 0x66, 0x2B, 0x53])
    static let xmlDocumentIO = guid(0x6CD0_E74E, 0xEE65, 0x4489, [0x9E, 0xBF, 0xCA, 0x43, 0xE8, 0x7B, 0xA6, 0x37])
    static let xmlDocument = guid(0xF7F3_A506, 0x1E87, 0x42D6, [0xBC, 0xFB, 0xB8, 0xC8, 0x09, 0xFA, 0x54, 0x94])

    static func guid(_ a: UInt32, _ b: UInt16, _ c: UInt16, _ d: [UInt8]) -> IID {
        IID(Data1: a, Data2: b, Data3: c, Data4: (d[0], d[1], d[2], d[3], d[4], d[5], d[6], d[7]))
    }

    /// A WinRT string for the call, deleted after it.
    static func withString<T>(_ rt: Runtime, _ text: String, _ body: (OpaquePointer?) -> T) -> T {
        let units = Array(text.utf16)
        var string: OpaquePointer?
        _ = units.withUnsafeBufferPointer { rt.create($0.baseAddress, UInt32(units.count), &string) }
        defer { _ = rt.delete(string) }
        return body(string)
    }

    /// The function in vtable slot `slot` of a COM object (0-2 IUnknown, 3-5 IInspectable, then the interface's own).
    static func slot<T>(_ object: UnsafeMutableRawPointer, _ slot: Int, _ type: T.Type) -> T {
        object.load(as: UnsafeRawPointer.self).load(fromByteOffset: slot * MemoryLayout<UnsafeRawPointer>.size, as: type)
    }

    typealias QueryInterface = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<IID>, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> HRESULT
    typealias Release = @convention(c) (UnsafeMutableRawPointer) -> UInt32

    static func release(_ object: UnsafeMutableRawPointer?) {
        if let object { _ = slot(object, 2, Release.self)(object) }
    }

    static func query(_ object: UnsafeMutableRawPointer, _ iid: IID) -> UnsafeMutableRawPointer? {
        var iid = iid, out: UnsafeMutableRawPointer?
        return slot(object, 0, QueryInterface.self)(object, &iid, &out) >= 0 ? out : nil
    }

    /// ToastNotificationManager.CreateToastNotifier(appID) - IToastNotificationManagerStatics slot 7 - handed to `body`
    /// and released after it; Windows' failure otherwise.
    static func withNotifier(_ rt: Runtime, _ body: (UnsafeMutableRawPointer) -> HRESULT) -> HRESULT {
        typealias WithString = @convention(c) (UnsafeMutableRawPointer, OpaquePointer?, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> HRESULT
        var manager: UnsafeMutableRawPointer?, notifier: UnsafeMutableRawPointer?
        var iid = notificationManager
        var result = withString(rt, "Windows.UI.Notifications.ToastNotificationManager") { rt.factory($0, &iid, &manager) }
        guard result >= 0, let manager else { return result }
        defer { release(manager) }
        result = withString(rt, WinToast.appID) { slot(manager, 7, WithString.self)(manager, $0, &notifier) }
        guard result >= 0, let notifier else { return result }
        defer { release(notifier) }
        return body(notifier)
    }

    /// Whether Windows shows Steinra's toasts: `IToastNotifier.get_Setting` (slot 8), a NotificationSetting (0 shown,
    /// 1-4 the reasons it does not, WinToast.showsOffCard); nil when it could not be asked.
    static func setting() -> Int32? {
        guard let rt = runtime else { return nil }
        typealias GetSetting = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Int32>) -> HRESULT
        var value: Int32 = 0
        let result = withNotifier(rt) { slot($0, 8, GetSetting.self)($0, &value) }
        return result >= 0 ? value : nil
    }

    /// Hands `xml` to Windows as a toast under Steinra's app id; returns Windows' answer (E_FAIL with no WinRT,
    /// E_NOINTERFACE when an object lacks the face asked for).
    static func show(xml: String) -> HRESULT {
        guard let rt = runtime else { return HRESULT(bitPattern: 0x8000_4005) }
        return withNotifier(rt) { show(rt, xml: xml, notifier: $0) }
    }

    private static func show(_ rt: Runtime, xml: String, notifier: UnsafeMutableRawPointer) -> HRESULT {
        typealias LoadXml = @convention(c) (UnsafeMutableRawPointer, OpaquePointer?) -> HRESULT
        typealias Make = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> HRESULT
        typealias Show = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> HRESULT

        // An XmlDocument holding the toast: IXmlDocumentIO.LoadXml (slot 6), then its IXmlDocument face.
        var instance: UnsafeMutableRawPointer?
        var result = withString(rt, "Windows.Data.Xml.Dom.XmlDocument") { rt.activate($0, &instance) }
        guard result >= 0, let instance else { return result }
        defer { release(instance) }
        guard let io = query(instance, xmlDocumentIO) else { return HRESULT(bitPattern: 0x8000_4002) }
        defer { release(io) }
        result = withString(rt, xml) { slot(io, 6, LoadXml.self)(io, $0) }
        guard result >= 0 else { return result }
        guard let document = query(instance, xmlDocument) else { return HRESULT(bitPattern: 0x8000_4002) }
        defer { release(document) }

        // new ToastNotification(document) - IToastNotificationFactory slot 6; IToastNotifier.Show is slot 6.
        var factory: UnsafeMutableRawPointer?, toast: UnsafeMutableRawPointer?
        var iid = notificationFactory
        result = withString(rt, "Windows.UI.Notifications.ToastNotification") { rt.factory($0, &iid, &factory) }
        guard result >= 0, let factory else { return result }
        defer { release(factory) }
        result = slot(factory, 6, Make.self)(factory, document, &toast)
        guard result >= 0, let toast else { return result }
        defer { release(toast) }
        return slot(notifier, 6, Show.self)(notifier, toast)
    }
}

/// Registers the class Windows calls when one of Steinra's toasts is clicked (WinToast.activatorCLSID, named by the
/// Start menu entry and kept in HKCU by install.ps1): its INotificationActivationCallback gets the toast's `launch`, a
/// page's name, and the strip opens that page. Clicked while Steinra was not running, Windows starts Steinra.exe first
/// and calls the class once this has run. Calls arrive through the window thread's message loop (single-threaded COM).
func listenForToastClicks() {
    _ = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))  // the window's thread, for good; joined already is fine
    var clsid = CLSID()
    guard withWide("{" + WinToast.activatorCLSID + "}", { CLSIDFromString($0, &clsid) }) >= 0 else { return }
    var cookie: DWORD = 0
    let factory = ToastActivator.factory.assumingMemoryBound(to: IUnknown.self)
    let result = CoRegisterClassObject(&clsid, factory, DWORD(CLSCTX_LOCAL_SERVER.rawValue), DWORD(REGCLS_MULTIPLEUSE.rawValue), &cookie)
    if result < 0 {
        let line = ThisApp.name + " toast: clicks not heard, CoRegisterClassObject 0x" + String(UInt32(bitPattern: result), radix: 16) + "\n"  // not words: a debugger line
        line.withCString(encodedAs: UTF16.self) { OutputDebugStringW($0) }
    }
}

/// Two COM objects made by hand, one of each for the whole run (never freed, so their counts are not kept): the class
/// factory Windows asks for the callback, and the callback (`INotificationActivationCallback.Activate`).
private enum ToastActivator {
    typealias QueryInterface = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<IID>?, UnsafeMutablePointer<UnsafeMutableRawPointer?>?) -> HRESULT
    typealias Count = @convention(c) (UnsafeMutableRawPointer?) -> UInt32

    static let unknownIID = guid(0x0000_0000, 0x0000, 0x0000, [0xC0, 0, 0, 0, 0, 0, 0, 0x46])
    static let classFactoryIID = guid(0x0000_0001, 0x0000, 0x0000, [0xC0, 0, 0, 0, 0, 0, 0, 0x46])
    static let callbackIID = guid(0x53E3_1837, 0x6600, 0x4A81, [0x93, 0x95, 0x75, 0xCF, 0xFE, 0x74, 0x6F, 0x94])

    static func guid(_ a: UInt32, _ b: UInt16, _ c: UInt16, _ d: [UInt8]) -> IID {
        IID(Data1: a, Data2: b, Data3: c, Data4: (d[0], d[1], d[2], d[3], d[4], d[5], d[6], d[7]))
    }
    static func same(_ a: IID, _ b: IID) -> Bool {
        withUnsafeBytes(of: a) { x in withUnsafeBytes(of: b) { y in x.elementsEqual(y) } }
    }

    /// An object is one pointer to its slots.
    static func object(_ slots: [UnsafeRawPointer]) -> UnsafeMutableRawPointer {
        let table = UnsafeMutablePointer<UnsafeRawPointer>.allocate(capacity: slots.count)
        table.initialize(from: slots, count: slots.count)
        let object = UnsafeMutablePointer<UnsafeRawPointer>.allocate(capacity: 1)
        object.initialize(to: UnsafeRawPointer(table))
        return UnsafeMutableRawPointer(object)
    }

    static let addRef: Count = { _ in 2 }
    static let release: Count = { _ in 1 }

    static let callbackQuery: QueryInterface = { this, iid, out in
        guard let iid, let out else { return HRESULT(bitPattern: 0x8000_4003) }  // E_POINTER
        guard same(iid.pointee, unknownIID) || same(iid.pointee, callbackIID) else {
            out.pointee = nil
            return HRESULT(bitPattern: 0x8000_4002)  // E_NOINTERFACE
        }
        out.pointee = this
        return 0
    }
    /// Activate(appUserModelId, invokedArgs, data, count): `invokedArgs` is the toast's `launch`.
    static let activate: @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<WCHAR>?, UnsafePointer<WCHAR>?, UnsafeRawPointer?, UInt32) -> HRESULT = { _, _, invoked, _, _ in
        let launch = invoked.map { String(decodingCString: $0, as: UTF16.self) } ?? ""
        let page = WinToast.page(launch: launch)
        if let strip { PostMessageW(strip, toastClickMessage, WPARAM(UInt(bitPattern: page?.rawValue ?? -1)), 0) }
        return 0
    }
    nonisolated(unsafe) static let callback = object([
        unsafeBitCast(callbackQuery, to: UnsafeRawPointer.self), unsafeBitCast(addRef, to: UnsafeRawPointer.self),
        unsafeBitCast(release, to: UnsafeRawPointer.self), unsafeBitCast(activate, to: UnsafeRawPointer.self),
    ])

    static let factoryQuery: QueryInterface = { this, iid, out in
        guard let iid, let out else { return HRESULT(bitPattern: 0x8000_4003) }
        guard same(iid.pointee, unknownIID) || same(iid.pointee, classFactoryIID) else {
            out.pointee = nil
            return HRESULT(bitPattern: 0x8000_4002)
        }
        out.pointee = this
        return 0
    }
    /// CreateInstance(outer, iid, out): the one callback, by the face asked for.
    static let createInstance: @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafePointer<IID>?, UnsafeMutablePointer<UnsafeMutableRawPointer?>?) -> HRESULT = { _, outer, iid, out in
        guard outer == nil else { return HRESULT(bitPattern: 0x8004_0110) }  // CLASS_E_NOAGGREGATION
        return callbackQuery(callback, iid, out)
    }
    static let lockServer: @convention(c) (UnsafeMutableRawPointer?, Int32) -> HRESULT = { _, _ in 0 }
    nonisolated(unsafe) static let factory = object([
        unsafeBitCast(factoryQuery, to: UnsafeRawPointer.self), unsafeBitCast(addRef, to: UnsafeRawPointer.self),
        unsafeBitCast(release, to: UnsafeRawPointer.self), unsafeBitCast(createInstance, to: UnsafeRawPointer.self),
        unsafeBitCast(lockServer, to: UnsafeRawPointer.self),
    ])
}
