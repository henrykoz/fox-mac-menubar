import AppKit

/// Renders the menu bar label (SF Symbols + monospaced-digit text) into a
/// template `NSImage` so `MenuBarExtra` displays crisp monochrome icons
/// (white on dark menu bars, black on light menu bars) without emoji fallback.
enum MenuBarImageRenderer {
    static func render(
        isConfigured: Bool,
        solarText: String,
        loadText: String,
        isStale: Bool
    ) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black
        ]
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)

        enum Segment {
            case symbol(NSImage)
            case text(NSAttributedString)
            case spacer(CGFloat)
        }

        var segments: [Segment] = []

        if !isConfigured {
            if let sun = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: "Solar")?
                .withSymbolConfiguration(symbolConfig) {
                segments.append(.symbol(sun))
                segments.append(.spacer(4))
            }
            segments.append(.text(NSAttributedString(string: "Setup", attributes: attrs)))
        } else {
            if let sun = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: "Solar")?
                .withSymbolConfiguration(symbolConfig) {
                segments.append(.symbol(sun))
                segments.append(.spacer(3))
            }
            segments.append(.text(NSAttributedString(string: solarText, attributes: attrs)))
            segments.append(.spacer(8))
            if let bolt = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: "Consumption")?
                .withSymbolConfiguration(symbolConfig) {
                segments.append(.symbol(bolt))
                segments.append(.spacer(3))
            }
            let suffix = isStale ? " !" : ""
            segments.append(.text(NSAttributedString(string: loadText + suffix, attributes: attrs)))
        }

        let height: CGFloat = 22
        var totalWidth: CGFloat = 2
        for seg in segments {
            switch seg {
            case .symbol(let img):
                totalWidth += img.size.width
            case .text(let str):
                totalWidth += ceil(str.size().width)
            case .spacer(let w):
                totalWidth += w
            }
        }
        totalWidth += 2

        let image = NSImage(size: NSSize(width: totalWidth, height: height), flipped: false) { _ in
            var x: CGFloat = 2
            for seg in segments {
                switch seg {
                case .symbol(let img):
                    let y = floor((height - img.size.height) / 2.0)
                    img.draw(
                        in: NSRect(x: x, y: y, width: img.size.width, height: img.size.height),
                        from: .zero,
                        operation: .sourceOver,
                        fraction: 1.0
                    )
                    x += img.size.width
                case .text(let str):
                    let size = str.size()
                    let y = floor((height - size.height) / 2.0)
                    str.draw(at: NSPoint(x: x, y: y))
                    x += ceil(size.width)
                case .spacer(let w):
                    x += w
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
