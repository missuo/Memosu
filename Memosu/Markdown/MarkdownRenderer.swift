import UIKit

/// Lightweight Markdown → NSAttributedString renderer tuned for Memos content.
///
/// Supports headings, paragraphs, block quotes, ordered/unordered lists, task lists (tappable),
/// fenced code blocks, horizontal rules, inline emphasis/code/links/strikethrough (via Foundation's
/// inline Markdown parser) and `#tags` (tappable).
enum MarkdownRenderer {
    static let scheme = "memosu"

    enum Action {
        case tag(String)
        case toggleTask(line: Int)
        case open(URL)
    }

    static func action(for url: URL) -> Action {
        guard url.scheme == scheme else { return .open(url) }
        let value = url.path().removingPercentEncoding.map { String($0.drop { $0 == "/" }) } ?? ""
        switch url.host() {
        case "tag": return .tag(value)
        case "task": return .toggleTask(line: Int(value) ?? -1)
        default: return .open(url)
        }
    }

    /// Toggles the checkbox on `line` of `content`.
    static func toggleTask(in content: String, line: Int) -> String? {
        var lines = content.components(separatedBy: "\n")
        guard lines.indices.contains(line) else { return nil }
        let l = lines[line]
        guard let match = l.firstMatch(of: #/^(\s*(?:[-*+]|\d+[.)])\s+)\[( |x|X)\]/#) else { return nil }
        let checked = match.2 != " "
        lines[line] = l.replacingCharacters(in: match.range, with: "\(match.1)[\(checked ? " " : "x")]")
        return lines.joined(separator: "\n")
    }

    struct Style {
        var baseSize: CGFloat = UIFont.preferredFont(forTextStyle: .body).pointSize
        var textColor: UIColor = .label
        var interactiveTasks = true
    }

    static func render(_ markdown: String, style: Style = Style()) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var i = 0
        var first = true

        func newBlock() {
            if !first { out.append(NSAttributedString(string: "\n")) }
            first = false
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code block
            if trimmed.hasPrefix("```") {
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[i]); i += 1
                }
                i += 1 // closing fence
                newBlock()
                out.append(codeBlock(code.joined(separator: "\n"), style: style))
                continue
            }

            // Blank line: paragraph break (collapse runs)
            if trimmed.isEmpty {
                i += 1
                if !first, !(out.string.hasSuffix("\n\n")) {
                    out.append(NSAttributedString(string: "\n", attributes: [.font: UIFont.systemFont(ofSize: style.baseSize * 0.45)]))
                }
                continue
            }

            // Horizontal rule
            if trimmed.range(of: #"^([-*_])(\s*\1){2,}$"#, options: .regularExpression) != nil {
                newBlock()
                out.append(rule(style: style))
                i += 1
                continue
            }

            // Heading
            if let m = line.firstMatch(of: #/^(#{1,6})\s+(.*)$/#) {
                newBlock()
                let level = m.1.count
                let scale: [CGFloat] = [1.45, 1.28, 1.15, 1.05, 1.0, 1.0]
                let font = UIFont.systemFont(ofSize: style.baseSize * scale[level - 1], weight: level <= 2 ? .bold : .semibold)
                let para = paragraph(style, spacingBefore: 4, spacingAfter: 2)
                out.append(inline(String(m.2), font: font, color: style.textColor, para: para, style: style))
                i += 1
                continue
            }

            // Block quote (consecutive lines)
            if trimmed.hasPrefix(">") {
                var quote: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    var q = lines[i].trimmingCharacters(in: .whitespaces).dropFirst()
                    if q.hasPrefix(" ") { q = q.dropFirst() }
                    quote.append(String(q)); i += 1
                }
                newBlock()
                // Wrapped lines continue exactly under the text after the bar, not under the bar.
                let barIndent = ceil(("▍ " as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: style.baseSize)]).width)
                let para = paragraph(style, indent: barIndent, head: 0)
                let barAttrs: [NSAttributedString.Key: Any] = [
                    .foregroundColor: Theme.accent.withAlphaComponent(0.5),
                    .font: UIFont.systemFont(ofSize: style.baseSize),
                    .paragraphStyle: para,
                ]
                let quoted = NSMutableAttributedString()
                for (idx, qLine) in quote.enumerated() {
                    if idx > 0 { quoted.append(NSAttributedString(string: "\n", attributes: barAttrs)) }
                    quoted.append(NSAttributedString(string: "▍ ", attributes: barAttrs))
                    quoted.append(inline(qLine, font: .systemFont(ofSize: style.baseSize),
                                         color: .secondaryLabel, para: para, style: style))
                }
                out.append(quoted)
                continue
            }

            // Task list item
            if let m = line.firstMatch(of: #/^(\s*)(?:[-*+]|\d+[.)])\s+\[( |x|X)\]\s?(.*)$/#) {
                newBlock()
                let depth = m.1.count / 2
                let checked = m.2 != " "
                out.append(taskItem(String(m.3), checked: checked, line: i, depth: depth, style: style))
                i += 1
                continue
            }

            // Unordered list item
            if let m = line.firstMatch(of: #/^(\s*)[-*+]\s+(.*)$/#) {
                newBlock()
                let depth = m.1.count / 2
                let bullets = ["•", "◦", "▪︎"]
                out.append(listItem(String(m.2), marker: bullets[depth % bullets.count], depth: depth, style: style))
                i += 1
                continue
            }

            // Ordered list item
            if let m = line.firstMatch(of: #/^(\s*)(\d+)[.)]\s+(.*)$/#) {
                newBlock()
                let depth = m.1.count / 2
                out.append(listItem(String(m.3), marker: "\(m.2).", depth: depth, style: style))
                i += 1
                continue
            }

            // Paragraph: gather consecutive plain lines (soft breaks kept as line breaks, like Memos)
            var para: [String] = [line]
            i += 1
            while i < lines.count {
                let next = lines[i]
                let t = next.trimmingCharacters(in: .whitespaces)
                if t.isEmpty || t.hasPrefix("```") || t.hasPrefix(">") || next.firstMatch(of: #/^(#{1,6})\s+/#) != nil
                    || next.firstMatch(of: #/^\s*(?:[-*+]|\d+[.)])\s+/#) != nil { break }
                para.append(next); i += 1
            }
            newBlock()
            out.append(inline(para.joined(separator: "\n"), font: .systemFont(ofSize: style.baseSize),
                              color: style.textColor, para: paragraph(style), style: style))
        }

        // Trim trailing newlines
        while out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
        return out
    }

    // MARK: - Blocks

    private static func paragraph(_ style: Style, indent: CGFloat = 0, head: CGFloat? = nil,
                                  spacingBefore: CGFloat = 0, spacingAfter: CGFloat = 0) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = style.baseSize * 0.25
        p.paragraphSpacing = spacingAfter
        p.paragraphSpacingBefore = spacingBefore
        p.firstLineHeadIndent = head ?? indent
        p.headIndent = indent
        p.lineBreakMode = .byWordWrapping
        return p
    }

    private static func listItem(_ text: String, marker: String, depth: Int, style: Style) -> NSAttributedString {
        let base = CGFloat(depth) * 18
        let markerWidth: CGFloat = marker.count > 2 ? 26 : 18
        let para = paragraph(style, indent: base + markerWidth, head: base)
        let mutable = NSMutableParagraphStyle()
        mutable.setParagraphStyle(para)
        mutable.tabStops = [NSTextTab(textAlignment: .left, location: base + markerWidth)]
        let font = UIFont.systemFont(ofSize: style.baseSize)
        let result = NSMutableAttributedString(string: marker + "\t", attributes: [
            .font: font, .foregroundColor: UIColor.secondaryLabel, .paragraphStyle: mutable,
        ])
        result.append(inline(text, font: font, color: style.textColor, para: mutable, style: style))
        return result
    }

    private static func taskItem(_ text: String, checked: Bool, line: Int, depth: Int, style: Style) -> NSAttributedString {
        let base = CGFloat(depth) * 18
        let boxWidth: CGFloat = style.baseSize + 8
        let para = NSMutableParagraphStyle()
        para.setParagraphStyle(paragraph(style, indent: base + boxWidth, head: base))
        para.tabStops = [NSTextTab(textAlignment: .left, location: base + boxWidth)]

        let font = UIFont.systemFont(ofSize: style.baseSize)
        let color: UIColor = checked ? Theme.accent : .secondaryLabel
        let image: UIImage? = (checked ? Icon.checkboxOn : Icon.checkboxOff)
            .image(style.baseSize * 1.15, filled: checked)
            .withTintColor(color, renderingMode: .alwaysOriginal)
        let attachment = NSTextAttachment()
        attachment.image = image
        if let image {
            attachment.bounds = CGRect(x: 0, y: (font.capHeight - image.size.height) / 2, width: image.size.width, height: image.size.height)
        }
        let box = NSMutableAttributedString(attachment: attachment)
        var boxAttrs: [NSAttributedString.Key: Any] = [.paragraphStyle: para, .font: font]
        if style.interactiveTasks, let url = URL(string: "\(scheme)://task/\(line)") { boxAttrs[.link] = url }
        box.addAttributes(boxAttrs, range: NSRange(location: 0, length: box.length))

        let result = NSMutableAttributedString(attributedString: box)
        result.append(NSAttributedString(string: "\t", attributes: [.font: font, .paragraphStyle: para]))
        let body = NSMutableAttributedString(attributedString: inline(text, font: font, color: checked ? .secondaryLabel : style.textColor, para: para, style: style))
        if checked {
            body.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: body.length))
        }
        result.append(body)
        return result
    }

    private static func codeBlock(_ code: String, style: Style) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 2
        para.firstLineHeadIndent = 10
        para.headIndent = 10
        para.tailIndent = -10
        para.paragraphSpacingBefore = 4
        para.paragraphSpacing = 4
        let font = UIFont.monospacedSystemFont(ofSize: style.baseSize * 0.86, weight: .regular)
        return NSAttributedString(string: code.isEmpty ? " " : code, attributes: [
            .font: font,
            .foregroundColor: UIColor.label,
            .backgroundColor: UIColor.tertiarySystemFill,
            .paragraphStyle: para,
        ])
    }

    private static func rule(style: Style) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        return NSAttributedString(string: "·  ·  ·", attributes: [
            .font: UIFont.systemFont(ofSize: style.baseSize), .foregroundColor: UIColor.tertiaryLabel, .paragraphStyle: para,
        ])
    }

    // MARK: - Inline

    static func inline(_ text: String, font: UIFont, color: UIColor, para: NSParagraphStyle, style: Style) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        let parsed = (try? AttributedString(markdown: escapeLeadingTags(text), options: options)) ?? AttributedString(text)

        for run in parsed.runs {
            let piece = String(parsed[run.range].characters)
            var traits: UIFontDescriptor.SymbolicTraits = []
            var runFont = font
            var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: color, .paragraphStyle: para]
            if let intent = run.inlinePresentationIntent {
                if intent.contains(.stronglyEmphasized) { traits.insert(.traitBold) }
                if intent.contains(.emphasized) { traits.insert(.traitItalic) }
                if intent.contains(.strikethrough) {
                    attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                }
                if intent.contains(.code) {
                    runFont = UIFont.monospacedSystemFont(ofSize: font.pointSize * 0.88, weight: .regular)
                    attrs[.backgroundColor] = UIColor.tertiarySystemFill
                    attrs[.foregroundColor] = style.textColor
                }
            }
            if !traits.isEmpty, let d = runFont.fontDescriptor.withSymbolicTraits(runFont.fontDescriptor.symbolicTraits.union(traits)) {
                runFont = UIFont(descriptor: d, size: runFont.pointSize)
            }
            attrs[.font] = runFont
            if let link = run.link {
                attrs[.link] = link
            } else if run.imageURL != nil {
                // Inline images are shown as attachments below the text; keep a compact label inline.
                attrs[.foregroundColor] = Theme.accent
            }
            let isCode = run.inlinePresentationIntent?.contains(.code) ?? false
            let display = (run.imageURL != nil) ? "🖼 " + (piece.isEmpty ? L("Image") : piece) : piece
            let chunk = NSMutableAttributedString(string: display, attributes: attrs)
            if !isCode, run.link == nil { highlightTags(in: chunk) }
            result.append(chunk)
        }
        return result
    }

    /// A line starting with `#tag` would otherwise be fine inline, but `\#` sequences must stay intact.
    private static func escapeLeadingTags(_ text: String) -> String { text }

    static let tagRegex = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_/&#])#([\p{L}\p{N}_\-/]+)"#)

    private static func highlightTags(in s: NSMutableAttributedString) {
        let string = s.string
        let matches = tagRegex.matches(in: string, range: NSRange(location: 0, length: (string as NSString).length))
        for m in matches.reversed() {
            let tag = (string as NSString).substring(with: m.range(at: 1))
            // Pure numbers like "#1" are issue refs, not tags.
            if tag.allSatisfy(\.isNumber) { continue }
            guard let url = URL(string: "\(scheme)://tag/\(tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? tag)") else { continue }
            var attrs: [NSAttributedString.Key: Any] = [.link: url, .foregroundColor: Theme.accent]
            if let existing = s.attribute(.font, at: m.range.location, effectiveRange: nil) as? UIFont {
                attrs[.font] = UIFont.systemFont(ofSize: existing.pointSize, weight: .medium)
            }
            s.addAttributes(attrs, range: m.range)
        }
    }

    /// Image URLs referenced inline via `![alt](url)`.
    static func inlineImageURLs(in markdown: String) -> [String] {
        markdown.matches(of: #/!\[[^\]]*\]\(([^)\s]+)(?:\s+"[^"]*")?\)/#).map { String($0.1) }
    }
}
