import Foundation

/// What a Chrome extension says about itself, read from its `manifest.json`.
///
/// Everything here is the developer’s word. Plume shows it, and the engine enforces access separately.
nonisolated struct ChromeExtension: Codable, Equatable, Identifiable, Sendable {
    /// The reason an unpacked extension can’t be used.
    enum Failure: Error {
        /// The manifest is missing, damaged or not for an extension.
        case manifest
        /// Made for an older extension system that Chromium has removed.
        case retired
        /// Needs a newer Chromium than Plume’s.
        case newer
        /// Needs control over connections, site settings or debugging, which Plume keeps for itself.
        case conflict
    }

    /// The store identifier.
    let id: String
    let name: String
    let version: String
    let summary: String
    /// Named permissions that need no further approval after installation.
    let permissions: [String]
    /// Sites the extension can read and change, as Chrome match patterns.
    let sites: [String]
    /// Paths of its popup, settings page and largest icon inside the extension.
    let popup: String?
    let options: String?
    let icon: String?

    /// Whether the extension may read and change an address.
    ///
    /// - Parameter url: A committed page address.
    /// - Returns: True when one of its declared site patterns covers the address.
    func reaches(_ url: URL) -> Bool { sites.contains { Self.pattern($0, covers: url) } }

    /// Whether this version asks for access that an earlier one didn’t have.
    ///
    /// - Parameter earlier: The version the person agreed to.
    /// - Returns: True when the person must agree again.
    func wantsMore(than earlier: ChromeExtension) -> Bool {
        let every = earlier.sites.contains { ["<all_urls>", "*://*/*"].contains($0) }
        return !Set(permissions).isSubset(of: earlier.permissions)
            || (!every && !Set(sites).isSubset(of: earlier.sites))
    }

    /// Compares an address with one Chrome match pattern.
    ///
    /// - Parameters:
    ///   - pattern: Text such as `https://*.example.com/*` or `<all_urls>`.
    ///   - url: The address to test. Ports are ignored unless the pattern names one, as in Chrome.
    /// - Returns: False for damaged patterns and for schemes that aren’t ordinary web addresses.
    static func pattern(_ pattern: String, covers url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = url.host(percentEncoded: true)?.lowercased()
        else { return false }
        if pattern == "<all_urls>" { return true }
        guard let match = pattern.wholeMatch(of: /(\*|https?):\/\/([^\/:]+)(?::(\*|\d+))?(\/.*)/.ignoresCase()) else {
            return false
        }
        guard match.1 == "*" || match.1.lowercased() == scheme else { return false }
        let name = match.2.lowercased()
        let named =
            name == "*" || name == host
            || (name.hasPrefix("*.") && (host == name.dropFirst(2) || host.hasSuffix(name.dropFirst())))
        if let port = match.3, port != "*", Int(port) != url.port ?? (scheme == "https" ? 443 : 80) { return false }
        guard named else { return false }
        let query = url.query(percentEncoded: true).map { "?" + $0 } ?? ""
        return wildcard(match.4, matches: (url.path(percentEncoded: true).nilIfEmpty ?? "/") + query)
    }

    // Only stars are special. Each piece must appear in order, which stays linear for hostile patterns.
    private static func wildcard(_ pattern: Substring, matches text: String) -> Bool {
        let pieces = pattern.split(separator: "*", omittingEmptySubsequences: false)
        guard let first = pieces.first, let last = pieces.last, text.hasPrefix(first) else { return false }
        guard pieces.count > 1 else { return text == first }
        var rest = text.dropFirst(first.count)
        for piece in pieces.dropFirst().dropLast() where !piece.isEmpty {
            guard let found = rest.firstRange(of: piece) else { return false }
            rest = rest[found.upperBound...]
        }
        return rest.hasSuffix(last)
    }

    /// The most bytes Plume reads from a manifest or a translation.
    static let limit = 4 << 20
    /// Permissions that would let an extension undo protection the person chose in Plume.
    static let reserved: Set<String> = ["contentSettings", "debugger", "proxy"]
    /// The script that supplies the browser functions Chromium leaves to its own windows.
    static let support = "plume-support.js"
    /// The address that script uses to reach the engine.
    ///
    /// The name can’t exist on the network.
    static let bridge = "https://plume-extension.invalid"

    /// Reads a manifest and prepares its extension for Plume’s engine.
    ///
    /// Adds the developer’s public key, which keeps the store identifier for an unpacked folder. Loads
    /// ``support`` ahead of the extension’s worker and in its pages, and lets those pages reach ``bridge``.
    /// The developer’s own scripts stay as they were signed.
    ///
    /// - Parameters:
    ///   - folder: The unpacked files. They change only when every check has passed.
    ///   - id: The identifier from the verified package.
    ///   - key: The developer’s public key from the same package.
    ///   - script: The contents of ``support``.
    ///   - chromium: The engine’s major version.
    /// - Returns: What to show and remember about the extension.
    /// - Throws: ``Failure`` or a file system error.
    static func prepare(
        _ folder: URL, id: String, key: Data, script: Data, chromium: Int
    ) throws -> ChromeExtension {
        let file = folder.appending(path: "manifest.json")
        var manifest = try object(at: file)
        guard manifest["theme"] == nil, manifest["app"] == nil, let version = text(manifest["version"], 64)
        else { throw Failure.manifest }
        guard manifest["manifest_version"] as? Int == 3 else { throw Failure.retired }
        let minimum = text(manifest["minimum_chrome_version"], 64)?.split(separator: ".").first.flatMap { Int($0) }
        guard (minimum ?? 0) <= chromium else { throw Failure.newer }

        // Chromium lets an extension’s choice override the browser’s, which would switch off Plume’s own rules.
        let required = strings(manifest["permissions"])
        guard reserved.isDisjoint(with: required) else { throw Failure.conflict }
        let kept = required.filter { $0 != "privacy" }
        if manifest["permissions"] != nil { manifest["permissions"] = kept }
        if manifest["optional_permissions"] != nil {
            manifest["optional_permissions"] = strings(manifest["optional_permissions"]).filter {
                $0 != "privacy" && !reserved.contains($0)
            }
        }
        // The support script then answers that these settings belong to the browser.
        if kept.count != required.count { manifest["plume"] = ["privacy": true] }

        let words = translation(folder, locale: text(manifest["default_locale"], 32))
        guard let name = localized(manifest["name"], words, 128) else { throw Failure.manifest }
        let action = manifest["action"] as? [String: Any]
        let settings = manifest["options_ui"] as? [String: Any]
        let icons = (manifest["icons"] as? [String: Any] ?? [:]).compactMap { size, path in
            Int(size).flatMap { size in Self.path(path, in: folder).map { (size, $0) } }
        }
        let scripts = (manifest["content_scripts"] as? [[String: Any]] ?? []).flatMap { strings($0["matches"]) }
        let result = ChromeExtension(
            id: id, name: name, version: version,
            summary: localized(manifest["description"], words, 512) ?? "",
            permissions: Array(Set(kept.filter { !$0.contains("://") })).sorted(),
            sites: Array(
                Set(strings(manifest["host_permissions"]) + scripts)
            ).sorted(),
            popup: path(action?["default_popup"], in: folder),
            options: path(settings?["page"], in: folder) ?? path(manifest["options_page"], in: folder),
            icon: icons.max { $0.0 < $1.0 }?.1)

        let taken = folder.appending(path: support).path(percentEncoded: false)
        guard !FileManager.default.fileExists(atPath: taken) else { throw Failure.manifest }
        manifest["key"] = key.base64EncodedString()
        // Plume updates the extension itself, from the same store.
        manifest["update_url"] = nil
        if var background = manifest["background"] as? [String: Any],
            let worker = path(background["service_worker"], in: folder)
        {
            background["service_worker"] = try wrap(worker, module: background["type"] as? String == "module", folder)
            manifest["background"] = background
        }
        if var policy = manifest["content_security_policy"] as? [String: Any],
            let pages = policy["extension_pages"] as? String
        {
            policy["extension_pages"] = allowingBridge(pages)
            manifest["content_security_policy"] = policy
        }
        try script.write(to: folder.appending(path: support), options: .withoutOverwriting)
        try addSupport(toPagesIn: folder)
        let changed = try JSONSerialization.data(
            withJSONObject: manifest, options: [.sortedKeys, .withoutEscapingSlashes])
        try changed.write(to: file, options: .atomic)
        return result
    }

    /// Adds ``bridge`` to a page policy that would otherwise stop the support script.
    ///
    /// - Parameter policy: The developer’s policy for extension pages.
    /// - Returns: The same policy, with one more address only where connections are restricted.
    static func allowingBridge(_ policy: String) -> String {
        var rules = policy.split(separator: ";").map { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
        func index(_ name: String) -> Int? { rules.firstIndex { $0.first?.lowercased() == name } }
        // `none` counts only when it stands alone.
        func adding(_ sources: ArraySlice<String>) -> [String] {
            sources.filter { $0.lowercased() != "'none'" } + [bridge]
        }
        if let connect = index("connect-src") {
            rules[connect] = [rules[connect][0]] + adding(rules[connect].dropFirst())
        } else if let fallback = index("default-src") {
            rules.append(["connect-src"] + adding(rules[fallback].dropFirst()))
        }
        return rules.filter { !$0.isEmpty }.map { $0.joined(separator: " ") }.joined(separator: "; ")
    }

    private static func wrap(_ worker: String, module: Bool, _ folder: URL) throws -> String {
        // Kept beside the original, because a worker resolves its other scripts from its own address.
        let parts = worker.split(separator: "/")
        guard let name = parts.last else { throw Failure.manifest }
        let path = (parts.dropLast() + ["plume-worker.js"]).joined(separator: "/")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let quoted = String(decoding: try encoder.encode("./" + name), as: UTF8.self)
        let code =
            module
            ? "import \"/\(support)\";\nimport \(quoted);\n" : "importScripts(\"/\(support)\", \(quoted));\n"
        try Data(code.utf8).write(to: folder.appending(path: path), options: .withoutOverwriting)
        return path
    }

    private static func addSupport(toPagesIn folder: URL) throws {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys))
        while let file = files?.nextObject() as? URL {
            guard ["html", "htm"].contains(file.pathExtension.lowercased()) else { continue }
            let values = try file.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, (values.fileSize ?? .max) <= limit else { continue }
            let page = try Data(contentsOf: file)
            guard let changed = supported(page) else { continue }
            try changed.write(to: file, options: .atomic)
        }
    }

    /// Places the support script ahead of a page’s own scripts.
    ///
    /// - Parameter page: The page’s bytes in any encoding that keeps ASCII.
    /// - Returns: The changed page, or nil for wide encodings that this can’t edit safely.
    static func supported(_ page: Data) -> Data? {
        guard !page.starts(with: [0xff, 0xfe]), !page.starts(with: [0xfe, 0xff]) else { return nil }
        // Latin-1 maps every byte to one character, so other encodings survive the round trip.
        guard let text = String(data: page, encoding: .isoLatin1) else { return nil }
        let tag = "<script src=\"/\(support)\"></script>"
        // Comments can hold markup that isn’t part of the page.
        let shown = text.replacing(/<!--[\s\S]*?-->/) { String(repeating: " ", count: $0.output.count) }
        let place =
            shown.firstRange(of: /<head(\s[^>]*)?>/.ignoresCase())
            ?? shown.firstRange(of: /<html(\s[^>]*)?>/.ignoresCase())
            ?? shown.firstRange(of: /<!doctype[^>]*>/.ignoresCase())
        let offset = place.map { shown.distance(from: shown.startIndex, to: $0.upperBound) } ?? 0
        let position = text.index(text.startIndex, offsetBy: offset)
        return (text[..<position] + tag + text[position...]).data(using: .isoLatin1)
    }

    private static func object(at file: URL) throws -> [String: Any] {
        guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else {
            throw Failure.manifest
        }
        var data = try Data(contentsOf: file)
        if data.starts(with: [0xef, 0xbb, 0xbf]) { data = data.dropFirst(3) }
        // Chromium accepts comments in manifests.
        guard let value = try? JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? [String: Any]
        else { throw Failure.manifest }
        return value
    }

    // Names are keys into the translation when written as __MSG_key__. Keys ignore case.
    private static func translation(_ folder: URL, locale: String?) -> [String: String] {
        guard let locale, locale.wholeMatch(of: /[A-Za-z0-9_]{1,32}/) != nil else { return [:] }
        let available: [String?] = [
            Locale.current.identifier, Locale.current.language.languageCode?.identifier, locale,
        ]
        var words: [String: String] = [:]
        for name in available.compactMap({ $0 }).reversed() where name.wholeMatch(of: /[A-Za-z0-9_]{1,32}/) != nil {
            let file = folder.appending(path: "_locales/\(name)/messages.json")
            for (key, value) in (try? object(at: file)) ?? [:] {
                if let message = (value as? [String: Any])?["message"] as? String { words[key.lowercased()] = message }
            }
        }
        return words
    }

    private static func localized(_ value: Any?, _ words: [String: String], _ limit: Int) -> String? {
        guard let value = value as? String else { return nil }
        let result = value.replacing(/__MSG_([A-Za-z0-9_@]+)__/) { words[$0.output.1.lowercased()] ?? "" }
        return text(result, limit)
    }

    // One line of ordinary text, since a developer could otherwise hide or reorder what Plume shows.
    private static func text(_ value: Any?, _ limit: Int) -> String? {
        guard let value = value as? String else { return nil }
        let shown = value.unicodeScalars.map { scalar -> Character in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate: " "
            default: Character(scalar)
            }
        }
        let clean = String(shown).split(separator: " ").joined(separator: " ").prefix(limit)
        return clean.isEmpty ? nil : String(clean)
    }

    private static func strings(_ value: Any?) -> [String] {
        (value as? [Any] ?? []).prefix(512).compactMap { text($0, 512) }
    }

    /// A path inside the extension that names an existing file, without its query.
    private static func path(_ value: Any?, in folder: URL) -> String? {
        guard let value = value as? String, let bare = value.split(whereSeparator: { "?#".contains($0) }).first
        else { return nil }
        let parts = bare.split(separator: "/").filter { $0 != "." }
        guard !parts.isEmpty, !parts.contains("..") else { return nil }
        let path = parts.joined(separator: "/")
        let file = folder.appending(path: path).path(percentEncoded: false)
        var directory = ObjCBool(false)
        guard unsafe FileManager.default.fileExists(atPath: file, isDirectory: &directory), !directory.boolValue
        else { return nil }
        return path
    }
}

nonisolated extension String {
    fileprivate var nilIfEmpty: String? { isEmpty ? nil : self }
}
