import Darwin
import Foundation
import IOSurface
import XPC

/// The messages between Plume and its Chromium engine, and the limits every value must respect.
///
/// Keep in step with `PlumeEngine/Messages.h`. Values from the engine are the page's word, so every
/// read is bounded and anything out of range is ignored rather than clamped.
nonisolated enum ChromiumMessage {
    static let operation = "op"
    static let page = "page"

    // Plume → engine.
    static let preview = "preview"
    static let hello = "hello"
    static let create = "create"
    static let close = "close"
    static let navigate = "navigate"
    static let back = "back"
    static let forward = "forward"
    static let reload = "reload"
    static let stop = "stop"
    static let resize = "resize"
    static let visible = "visible"
    static let covered = "covered"
    static let focus = "focus"
    static let mouse = "mouse"
    static let key = "key"
    static let ime = "ime"
    static let edit = "edit"
    static let zoom = "zoom"
    static let scripts = "scripts"
    static let proxy = "proxy"
    static let dialogReply = "dialogReply"
    /// A whole document written as a PDF, or a website asking for the print panel.
    static let print = "print"
    static let find = "find"
    static let removeSpace = "removeSpace"
    /// Empties the storage of the open page’s own origin.
    static let clearSite = "clearSite"
    static let erased = "erased"
    /// One destination directory descriptor for a browser-created transfer.
    static let directory = "directory"
    /// Read-only upload descriptors for one confirmed picker.
    static let files = "files"
    static let quit = "quit"
    /// Copies a prepared extension for the next start.
    static let installExtension = "installExtension"
    static let removeExtension = "removeExtension"
    /// Tells open profiles the person’s switches and extra access for one extension.
    static let chooseExtension = "chooseExtension"
    static let extensionReply = "extensionReply"
    static let extensionEvent = "extensionEvent"
    /// Whether Chromium may encrypt its own address lookups.
    static let secureDNS = "secureDNS"
    /// Certificates that Chromium must refuse, from a package Plume verified.
    static let securityList = "securityList"

    // Engine → Plume.
    static let frame = "frame"
    static let popup = "popup"
    /// The website enters or leaves full screen, and Plume's own request to end it.
    static let fullScreen = "fullScreen"
    static let state = "state"
    static let security = "security"
    static let failure = "failure"
    static let blocked = "blocked"
    static let cursor = "cursor"
    /// The page didn’t use a shortcut that Plume showed it first.
    static let unusedKey = "unusedKey"
    static let openTab = "openTab"
    static let dialog = "dialog"
    /// Something is dragged over the page: files from another app, or the page's own item.
    static let drag = "drag"
    /// A password-protected site asks for a name and password, and Plume's answer.
    static let signIn = "signIn"
    /// A server asks for a certificate, and Plume's answer.
    static let certificate = "certificate"
    /// A login field in the main document: where it is, what was submitted, and what to fill.
    static let login = "login"
    /// Whether the page stands at its top while two fingers pull it down, and its answer.
    static let pull = "pull"
    /// A passkey call from the main document, and Plume's answer.
    static let passkey = "passkey"
    /// A document that needs the Mac's position, and Plume's answers.
    static let location = "location"
    /// What an assistive app can read of the page.
    static let outline = "outline"
    /// Chromium refused the page's request for protected playback, with no details.
    static let playback = "playback"
    /// A password field in any frame got or lost the page’s focus.
    static let secret = "secret"
    static let menu = "menu"
    static let copyImage = "copyImage"
    static let findResult = "findResult"
    static let composition = "composition"
    static let crashed = "crashed"
    static let closed = "closed"
    /// Chromium’s own number for a page, which extension functions use.
    static let tab = "tab"
    static let extensionCall = "extensionCall"
    /// The size an extension’s popup needs.
    static let fit = "fit"

    // Limits shared with the engine.
    static let address = 8192
    static let title = 1024
    static let text = 16384
    static let identifier = 64
    static let viewPoints = 16384
    static let maximumScale = 4.0
    /// The most frames a page may draw each second.
    static let maximumRate = 120
    /// Each side of the largest pointer image a website can supply.
    static let cursorPixels = 256
    static let maximumPages = 256
    static let surfaceSlots = 3
    static let extensionBytes = 1 << 20
    /// The longest list of verified extensions with their choices.
    static let approvalBytes = 8 << 20
    /// The largest copied picture, as PNG.
    static let pictureBytes = 128 << 20

}

/// One message from the engine, copied out of XPC so it can cross to the main actor.
///
/// A shared surface travels as a Mach send right, the only Sendable form of an `IOSurface`.
nonisolated struct ChromiumSnapshot: Sendable {
    /// One value of a known XPC type.
    enum Value: Sendable {
        case string(String)
        case integer(Int64)
        case unsigned(UInt64)
        case number(Double)
        case flag(Bool)
        case surface(mach_port_t)
        case picture(Data)
        case outline(Data)
        case json(Data)
    }

    /// The message's values by key, dropping unsupported types.
    let values: [String: Value]

    /// Copies a message, keeping at most 32 values.
    ///
    /// - Parameter message: The message as XPC delivered it.
    init(_ message: XPCDictionary) {
        var values: [String: Value] = [:]
        // Large values are copied only for the message that needs them.
        let operation: String? = message[ChromiumMessage.operation]
        let longest = operation == ChromiumMessage.passkey ? PasskeyRequest.largest : ChromiumMessage.text
        message.forEach { (key: String, object: xpc_object_t) in
            guard values.count < 32, key.utf8.count <= 32 else { return }
            if key == "change" {
                guard operation == ChromiumMessage.outline, unsafe xpc_get_type(object) == XPC_TYPE_DATA else { return }
                let count = xpc_data_get_length(object)
                guard (1...OutlineChange.limit).contains(count), let bytes = unsafe xpc_data_get_bytes_ptr(object)
                else { return }
                values[key] = unsafe .outline(Data(bytes: bytes, count: count))
            } else if key == "png" || key == "pixels" || key == "picture" {
                guard key != "picture" || operation == ChromiumMessage.drag || operation == ChromiumMessage.copyImage,
                    unsafe xpc_get_type(object) == XPC_TYPE_DATA
                else { return }
                let count = xpc_data_get_length(object)
                let limit = key == "picture" ? ChromiumMessage.pictureBytes : 524_288
                guard (1...limit).contains(count), let bytes = unsafe xpc_data_get_bytes_ptr(object) else { return }
                if count <= 524_288 {
                    values[key] = unsafe .picture(Data(bytes: bytes, count: count))
                } else {
                    // A large picture stays in the message’s own memory, which never changes and lives as long as this.
                    values[key] = unsafe .picture(
                        Data(
                            bytesNoCopy: UnsafeMutableRawPointer(mutating: bytes), count: count,
                            deallocator: .custom { _, _ in withExtendedLifetime(object) {} }))
                }
            } else if key == "values" {
                guard unsafe xpc_get_type(object) == XPC_TYPE_DATA else { return }
                let count = xpc_data_get_length(object)
                guard (1...ChromiumMessage.extensionBytes).contains(count),
                    let bytes = unsafe xpc_data_get_bytes_ptr(object)
                else { return }
                values[key] = unsafe .json(Data(bytes: bytes, count: count))
            } else if key == "surface" {
                if let surface = IOSurfaceLookupFromXPCObject(object) {
                    values[key] = .surface(IOSurfaceCreateMachPort(surface))
                }
            } else if let text: String = message[key] {
                guard text.utf8.count <= (key == "text" ? longest : ChromiumMessage.text) else { return }
                values[key] = .string(text)
            } else if let flag: Bool = message[key] {
                values[key] = .flag(flag)
            } else if let whole: Int64 = message[key] {
                values[key] = .integer(whole)
            } else if let whole: UInt64 = message[key] {
                values[key] = .unsigned(whole)
            } else if let fraction: Double = message[key] {
                values[key] = .number(fraction)
            }
        }
        self.values = values
    }
}

/// An engine message on the main actor, with its surface, if any, turned back into an `IOSurface`.
struct ChromiumEvent {
    private let contents: [String: ChromiumSnapshot.Value]
    /// The shared surface carried by a frame message.
    let surface: IOSurfaceRef?

    /// Takes ownership of a snapshot's Mach send rights.
    ///
    /// - Parameter snapshot: The copied message.
    init(_ snapshot: ChromiumSnapshot) {
        var surface: IOSurfaceRef?
        for value in snapshot.values.values {
            guard case .surface(let port) = value else { continue }
            if surface == nil { surface = IOSurfaceLookupFromMachPort(port) }
            // The lookup holds its own reference. Release the right the copy carried.
            _ = unsafe mach_port_deallocate(mach_task_self_, port)
        }
        contents = snapshot.values
        self.surface = surface
    }

    /// A change to what assistive apps can read, still the page's word.
    var outline: Data? {
        guard case .outline(let data) = contents["change"] else { return nil }
        return data
    }

    /// The raw image of a website's own pointer, still untrusted.
    var pixels: Data? {
        guard case .picture(let data) = contents["pixels"] else { return nil }
        return data
    }

    /// A picture the person asked to copy, encoded by the engine and never decoded here.
    var picture: Data? {
        guard case .picture(let data) = contents["picture"] else { return nil }
        return data
    }

    /// A bounded image reply, still untrusted until the requested document and PNG are checked.
    var preview: Data? {
        guard case .picture(let data) = contents["png"] else { return nil }
        return data
    }

    /// The arguments an extension’s script sent, still untrusted.
    var values: Data? {
        guard case .json(let data) = contents["values"] else { return nil }
        return data
    }

    /// Reads a bounded string.
    ///
    /// - Parameters:
    ///   - key: The value's name.
    ///   - limit: The most UTF-8 bytes accepted.
    /// - Returns: The string, or nil if missing or too long.
    func string(_ key: String, limit: Int) -> String? {
        guard case .string(let value) = contents[key], value.utf8.count <= limit else { return nil }
        return value
    }

    /// Reads a finite number (or whole integer) within a closed range.
    ///
    /// - Parameters:
    ///   - key: The value's name.
    ///   - range: The accepted values.
    /// - Returns: The number, or nil if missing or outside the range.
    func number(_ key: String, in range: ClosedRange<Double>) -> Double? {
        let value: Double
        switch contents[key] {
        case .number(let fraction): value = fraction
        case .integer(let whole): value = Double(whole)
        default: return nil
        }
        guard value.isFinite, range.contains(value) else { return nil }
        return value
    }

    /// Reads an integer within a closed range.
    ///
    /// - Parameters:
    ///   - key: The value's name.
    ///   - range: The accepted values.
    /// - Returns: The integer, or nil if missing or outside the range.
    func integer(_ key: String, in range: ClosedRange<Int64>) -> Int64? {
        guard case .integer(let value) = contents[key], range.contains(value) else { return nil }
        return value
    }

    /// Reads a Boolean.
    ///
    /// - Parameter key: The value's name.
    /// - Returns: The value, or nil if missing.
    func flag(_ key: String) -> Bool? {
        guard case .flag(let value) = contents[key] else { return nil }
        return value
    }

    /// Reads a URL the engine reported, which Plume checks again before trusting it.
    ///
    /// - Parameter key: The value's name.
    /// - Returns: The URL, or nil if missing, empty or too long.
    func url(_ key: String = "url") -> URL? {
        guard let text = string(key, limit: ChromiumMessage.address), !text.isEmpty else { return nil }
        return URL(string: text, encodingInvalidCharacters: false)
    }
}
