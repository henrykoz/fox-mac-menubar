import AppKit

enum MenuBarDisplayMode: Equatable, Sendable {
    case setup
    case offline
    case standby
    case reading(solarText: String, loadText: String)
}

/// Renders the menu bar label (SF Symbols + monospaced-digit text) into an
/// `NSImage` for `MenuBarExtra`: crisp monochrome template images for normal
/// and setup states, and high-contrast pill badges for Offline and Standby.
enum MenuBarImageRenderer {
    private static let barHeight: CGFloat = 22

    static func render(mode: MenuBarDisplayMode) -> NSImage {
        switch mode {
        case .offline:
            return renderPillBadge(
                title: "Offline",
                symbolName: "sun.max.fill",
                backgroundColor: NSColor(srgbRed: 0.80, green: 0.19, blue: 0.18, alpha: 1.0),
                accessibilityDescription: "Fox Solar Monitor Offline"
            )
        case .standby:
            return renderPillBadge(
                title: "Standby",
                symbolName: "sun.max.fill",
                backgroundColor: NSColor(srgbRed: 0.22, green: 0.45, blue: 0.78, alpha: 1.0),
                accessibilityDescription: "Fox Solar Monitor Standby"
            )
        case .setup:
            return renderTemplateLabel(isConfigured: false, solarText: "", loadText: "")
        case .reading(let solarText, let loadText):
            return renderTemplateLabel(isConfigured: true, solarText: solarText, loadText: loadText)
        }
    }

    private static func renderTemplateLabel(
        isConfigured: Bool,
        solarText: String,
        loadText: String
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
            segments.append(.text(NSAttributedString(string: loadText, attributes: attrs)))
        }

        let height = barHeight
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
        image.accessibilityDescription = !isConfigured
            ? "Fox Solar Monitor Setup"
            : "Solar \(solarText), Consumption \(loadText)"
        return image
    }

    private static func renderPillBadge(
        title: String,
        symbolName: String,
        backgroundColor: NSColor,
        accessibilityDescription: String
    ) -> NSImage {
        let height = barHeight
        let pillHeight: CGFloat = 17
        let horizontalInset: CGFloat = 1
        let pillPaddingLeading: CGFloat = 6
        let pillPaddingTrailing: CGFloat = 7
        let iconSpacing: CGFloat = 3.5

        let font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        let text = NSAttributedString(
            string: title,
            attributes: [
                .font: font,
                .foregroundColor: NSColor.white
            ]
        )
        let textSize = text.size()

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        let icon = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityDescription)?
            .withSymbolConfiguration(symbolConfig)
        let iconWidth = icon?.size.width ?? 0
        let contentSpacing = icon != nil ? iconSpacing : 0

        let pillWidth = pillPaddingLeading + iconWidth + contentSpacing + ceil(textSize.width) + pillPaddingTrailing
        let totalWidth = pillWidth + horizontalInset * 2

        let image = NSImage(size: NSSize(width: totalWidth, height: height), flipped: false) { _ in
            let pillY = (height - pillHeight) / 2.0
            let pillRect = NSRect(x: horizontalInset, y: pillY, width: pillWidth, height: pillHeight)
            let pillPath = NSBezierPath(
                roundedRect: pillRect,
                xRadius: pillHeight / 2.0,
                yRadius: pillHeight / 2.0
            )
            backgroundColor.setFill()
            pillPath.fill()

            var x = horizontalInset + pillPaddingLeading
            if let icon {
                let iconY = (height - icon.size.height) / 2.0
                icon.draw(
                    in: NSRect(x: x, y: iconY, width: icon.size.width, height: icon.size.height),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1.0
                )
                x += icon.size.width + iconSpacing
            }

            // Visually center badge text using capHeight + descender.
            let textY = (height - font.capHeight) / 2.0 + font.descender
            text.draw(at: NSPoint(x: x, y: textY))
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = accessibilityDescription
        return image
    }
}
