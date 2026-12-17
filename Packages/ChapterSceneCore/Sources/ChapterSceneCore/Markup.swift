import Foundation

/// Just enough XML and XHTML reading for EPUB: tag attributes, and body text with paragraph breaks.
enum Markup {
    private static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "mdash": "—", "ndash": "–",
        "hellip": "…", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "shy": "", "eacute": "é",
        "egrave": "è", "auml": "ä", "ouml": "ö", "uuml": "ü", "aring": "å", "ccedil": "ç", "copy": "©",
    ]

    private static let blocks: Set<String> = [
        "p", "div", "br", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote", "section", "article", "tr",
        "hr", "ul", "ol", "table", "figure", "figcaption", "header", "footer", "body",
    ]

    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var rest = text[...]
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            rest = rest[amp...]
            if let semi = rest.prefix(12).firstIndex(of: ";") {
                let name = String(rest[rest.index(after: rest.startIndex)..<semi])
                if let value = entities[name] ?? numeric(name) {
                    out += value
                    rest = rest[rest.index(after: semi)...]
                    continue
                }
            }
            out += "&"
            rest = rest.dropFirst()
        }
        return out + rest
    }

    private static func numeric(_ name: String) -> String? {
        guard name.hasPrefix("#") else { return nil }
        let digits = name.dropFirst()
        let value = digits.hasPrefix("x") || digits.hasPrefix("X")
            ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
        return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
    }

    /// The next tag: what comes before it, what is inside the brackets, and what is left.
    private static func nextTag(_ rest: inout Substring) -> (before: Substring, tag: Substring)? {
        guard let open = rest.firstIndex(of: "<") else { return nil }
        let before = rest[..<open]
        let after = rest[rest.index(after: open)...]
        if after.hasPrefix("!--") {
            let end = after.range(of: "-->")?.upperBound ?? after.endIndex
            rest = after[end...]
            return (before, "!")
        }
        var quote: Character?
        var index = after.startIndex
        while index < after.endIndex {
            let character = after[index]
            if let open = quote {
                if character == open { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == ">" {
                break
            }
            index = after.index(after: index)
        }
        let tag = after[..<index]
        rest = index < after.endIndex ? after[after.index(after: index)...] : after[index...]
        return (before, tag)
    }

    /// Tag name without any namespace prefix, lowercased; "/p" for a closing tag.
    private static func name(of tag: Substring) -> String {
        let closing = tag.hasPrefix("/")
        let body = closing ? tag.dropFirst() : tag
        let full = body.prefix { !$0.isWhitespace && $0 != "/" }
        let local = full.split(separator: ":").last.map(String.init) ?? ""
        return (closing ? "/" : "") + local.lowercased()
    }

    static func tags(named wanted: String, in xml: String) -> [[String: String]] {
        var rest = xml[...]
        var found: [[String: String]] = []
        while let next = nextTag(&rest) {
            if name(of: next.tag) == wanted.lowercased() { found.append(attributes(next.tag)) }
        }
        return found
    }

    private static func attributes(_ tag: Substring) -> [String: String] {
        var result: [String: String] = [:]
        var rest = tag.drop { !$0.isWhitespace }
        while let equals = rest.firstIndex(of: "=") {
            let key = rest[..<equals].trimmingCharacters(in: .whitespacesAndNewlines)
            rest = rest[rest.index(after: equals)...].drop { $0.isWhitespace }
            guard let quote = rest.first, quote == "\"" || quote == "'" else { break }
            rest = rest.dropFirst()
            guard let end = rest.firstIndex(of: quote) else { break }
            result[key] = decode(String(rest[..<end]))
            rest = rest[rest.index(after: end)...]
        }
        return result
    }

    static func plainText(_ html: String) -> (title: String?, text: String) {
        var rest = html[...]
        var text = ""
        var heading = ""
        var title: String?
        var skipping: String?
        var inHeading = false

        func take(_ piece: Substring) {
            guard skipping == nil else { return }
            // Source line breaks inside markup are only spacing; paragraph breaks come from block tags.
            let clean = decode(String(piece.map { $0.isNewline ? " " : $0 }))
            text += clean
            if inHeading { heading += clean }
        }

        while let next = nextTag(&rest) {
            take(next.before)
            let tag = name(of: next.tag)
            if let open = skipping {
                if tag == "/" + open { skipping = nil }
                continue
            }
            if ["script", "style", "head"].contains(tag), !next.tag.hasSuffix("/") {
                skipping = tag
                continue
            }
            let bare = tag.hasPrefix("/") ? String(tag.dropFirst()) : tag
            if ["h1", "h2", "h3"].contains(bare) {
                if tag.hasPrefix("/") {
                    let found = heading.trimmingCharacters(in: .whitespacesAndNewlines)
                    if title == nil, !found.isEmpty { title = found }
                    inHeading = false
                } else {
                    heading = ""
                    inHeading = true
                }
            }
            if blocks.contains(bare) { text += "\n\n" }
        }
        take(rest)
        return (title, text)
    }
}
