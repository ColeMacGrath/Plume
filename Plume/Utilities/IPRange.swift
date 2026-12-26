import Foundation

/// A static IPv4 or IPv6 address or CIDR network range, evaluated purely locally with zero DNS lookups.
nonisolated struct IPRange: Codable, Hashable, Sendable {
    /// IP address family and prefix representation.
    nonisolated enum Address: Codable, Hashable, Sendable {
        /// IPv4 network address in host byte order and prefix length `0...32`.
        case v4(network: UInt32, prefix: UInt8)
        /// IPv6 network address split into high and low 64-bit halves and prefix length `0...128`.
        case v6(high: UInt64, low: UInt64, prefix: UInt8)
    }

    /// Canonical normalized CIDR text, e.g. `"192.0.2.0/24"` or `"2001:db8::/32"`.
    let canonical: String
    /// Parsed network address and mask length.
    let address: Address

    /// Reads the IPv4 address that a mapped or NAT64 IPv6 address stands for.
    ///
    /// - Parameters:
    ///   - high: Upper half of the IPv6 address.
    ///   - low: Lower half of the IPv6 address.
    /// - Returns: The IPv4 address, or nil for any other IPv6 address.
    static func embeddedIPv4(high: UInt64, low: UInt64) -> UInt32? {
        let mapped = high == 0 && low >> 32 == 0xFFFF
        let translated = high == 0x0064_FF9B_0000_0000 && low >> 32 == 0
        return mapped || translated ? UInt32(truncatingIfNeeded: low) : nil
    }

    /// Strictly parses a dotted-quad decimal IPv4 literal without octal or shorthand forms.
    ///
    /// - Parameter text: Candidate IPv4 string.
    /// - Returns: 32-bit unsigned IPv4 address, or `nil` if invalid.
    static func parseIPv4(_ text: String) -> UInt32? {
        let octets = text.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in octets {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            if part.count > 1 && part.first == "0" { return nil }
            guard let byte = UInt8(part) else { return nil }
            value = (value << 8) | UInt32(byte)
        }
        return value
    }

    /// Strictly parses an IPv6 literal (with optional `::` compression and optional embedded IPv4 tail).
    ///
    /// - Parameter text: Candidate IPv6 string without brackets.
    /// - Returns: High and low 64-bit halves, or `nil` if invalid.
    static func parseIPv6(_ text: String) -> (high: UInt64, low: UInt64)? {
        guard text.contains(":"), text.utf8.count <= 45, !text.contains("%") else { return nil }
        let compressed = text.components(separatedBy: "::")
        guard compressed.count <= 2 else { return nil }

        func parseGroups(_ segment: String) -> [UInt16]? {
            guard !segment.isEmpty else { return [] }
            let parts = segment.split(separator: ":", omittingEmptySubsequences: false)
            var groups: [UInt16] = []
            for (index, part) in parts.enumerated() {
                if part.contains(".") {
                    guard index == parts.count - 1, let ip4 = parseIPv4(String(part)) else { return nil }
                    groups.append(UInt16(ip4 >> 16))
                    groups.append(UInt16(ip4 & 0xFFFF))
                } else {
                    guard (1...4).contains(part.count),
                        part.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                        let number = UInt16(part, radix: 16)
                    else { return nil }
                    groups.append(number)
                }
            }
            return groups
        }

        guard let head = parseGroups(compressed[0]) else { return nil }
        let tail: [UInt16]
        if compressed.count == 2 {
            guard let parsedTail = parseGroups(compressed[1]) else { return nil }
            tail = parsedTail
        } else {
            tail = []
        }

        let fill = 8 - head.count - tail.count
        if compressed.count == 1 {
            guard fill == 0 else { return nil }
        } else {
            guard fill >= 1 else { return nil }
        }
        let all = head + Array(repeating: UInt16(0), count: fill) + tail
        guard all.count == 8 else { return nil }
        let high =
            (UInt64(all[0]) << 48) | (UInt64(all[1]) << 32) | (UInt64(all[2]) << 16) | UInt64(all[3])
        let low =
            (UInt64(all[4]) << 48) | (UInt64(all[5]) << 32) | (UInt64(all[6]) << 16) | UInt64(all[7])
        return (high, low)
    }

    /// Writes an IPv4 address in dotted decimal form.
    ///
    /// - Parameter ip: The address.
    /// - Returns: Four numbers separated by dots.
    static func formatIPv4(_ ip: UInt32) -> String {
        "\((ip >> 24) & 0xFF).\((ip >> 16) & 0xFF).\((ip >> 8) & 0xFF).\(ip & 0xFF)"
    }

    /// Writes an IPv6 address the way web browsers do in a page’s origin.
    ///
    /// The first longest run of zeros becomes `::` and digits are lowercase. An IPv4 tail stays hexadecimal.
    ///
    /// - Parameters:
    ///   - high: Upper half of the address.
    ///   - low: Lower half of the address.
    /// - Returns: The one accepted spelling, without brackets.
    static func canonicalIPv6(high: UInt64, low: UInt64) -> String {
        let groups = [high, low].flatMap { half in [48, 32, 16, 0].map { UInt16(truncatingIfNeeded: half >> $0) } }
        var longest = 0..<0
        var start = 0
        for index in 0...groups.count where index == groups.count || groups[index] != 0 {
            if index - start > longest.count { longest = start..<index }
            start = index + 1
        }
        func text(_ part: ArraySlice<UInt16>) -> String {
            part.map { String($0, radix: 16) }.joined(separator: ":")
        }
        guard longest.count > 1 else { return text(groups[...]) }
        return text(groups[..<longest.lowerBound]) + "::" + text(groups[longest.upperBound...])
    }
}
