import AppKit
import NewlineCore

final class CodeLayoutManager: NSLayoutManager {
    // Keep the text markers for editing, copying and accessibility. Only replace their drawing.
    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let storage = textStorage, glyphsToShow.length > 0 else {
            super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
            return
        }
        let visible = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        var next = glyphsToShow.location
        storage.enumerateAttribute(.newlineGeneratedPrefix, in: visible) { value, range, _ in
            guard value as? Bool == true, let rect = self.taskRect(at: range.location) else { return }
            let glyph = self.glyphIndexForCharacter(at: range.location)
            guard NSLocationInRange(glyph, glyphsToShow) else { return }
            if glyph > next {
                super.drawGlyphs(forGlyphRange: NSRange(location: next, length: glyph - next), at: origin)
            }
            let checked = storage.attribute(.newlineTaskChecked, at: range.location, effectiveRange: nil) as? Bool == true
            self.drawTask(in: rect.offsetBy(dx: origin.x, dy: origin.y), checked: checked)
            next = glyph + 1
        }
        if next < NSMaxRange(glyphsToShow) {
            super.drawGlyphs(forGlyphRange: NSRange(location: next, length: NSMaxRange(glyphsToShow) - next), at: origin)
        }
    }

    func taskRect(at index: Int) -> NSRect? {
        guard let storage = textStorage, index < storage.length,
              storage.attribute(.newlineGeneratedPrefix, at: index, effectiveRange: nil) as? Bool == true,
              storage.attribute(.newlineListKind, at: index, effectiveRange: nil) as? String == "task",
              let font = storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont else { return nil }
        let marker = (storage.string as NSString).character(at: index)
        guard marker == 0x2610 || marker == 0x2611 else { return nil }
        let glyph = glyphIndexForCharacter(at: index)
        let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let position = location(forGlyphAt: glyph)
        let side = max(16, font.pointSize.rounded())
        return NSRect(x: line.minX + position.x, y: (line.minY + position.y - (font.capHeight + side) / 2).rounded(),
                      width: side, height: side)
    }

    private func drawTask(in rect: NSRect, checked: Bool) {
        let side = rect.width
        let stroke = max(1.5, side * 0.085)
        let bounds = checked ? rect : rect.insetBy(dx: stroke / 2, dy: stroke / 2)
        let shape = NSBezierPath(roundedRect: bounds,
                                 xRadius: side * 0.21, yRadius: side * 0.21)
        if checked {
            NSColor.controlAccentColor.setFill()
            shape.fill()
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: rect.minX + 0.25 * side, y: rect.minY + 0.51 * side))
            tick.line(to: NSPoint(x: rect.minX + 0.43 * side, y: rect.minY + 0.69 * side))
            tick.line(to: NSPoint(x: rect.minX + 0.76 * side, y: rect.minY + 0.32 * side))
            tick.lineWidth = side * 0.13
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            NSColor.white.setStroke()
            tick.stroke()
        } else {
            NSColor.secondaryLabelColor.setStroke()
            shape.lineWidth = stroke
            shape.stroke()
        }
    }

    /// Paint code per visual line, avoiding NSTextView's full line-height rectangles.
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        if let storage = textStorage, glyphsToShow.length > 0 {
            let visible = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
            storage.enumerateAttribute(.newlineInlineCode, in: visible) { value, range, _ in
                guard value as? Bool == true else { return }
                let glyphs = self.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                self.enumerateLineFragments(forGlyphRange: glyphs) { lineRect, _, container, line, _ in
                    let fragment = NSIntersectionRange(line, glyphs)
                    guard fragment.length > 0 else { return }
                    var rect = self.boundingRect(forGlyphRange: fragment, in: container)
                    let character = self.characterIndexForGlyph(at: fragment.location)
                    let font = storage.attribute(.font, at: character, effectiveRange: nil) as? NSFont
                        ?? NSFont.monospacedSystemFont(ofSize: 14.4, weight: .regular)
                    // Center around the visible letters, not the line box (which includes leading).
                    let baselineOffset = (storage.attribute(.baselineOffset, at: character, effectiveRange: nil) as? NSNumber)?.doubleValue ?? 0
                    let baseline = lineRect.minY + self.location(forGlyphAt: fragment.location).y - baselineOffset
                    let padding = font.pointSize * 0.18
                    rect.origin.y = baseline - font.capHeight - padding
                    rect.size.height = font.capHeight - font.descender + padding * 2
                    rect = rect.insetBy(dx: -3, dy: 0).offsetBy(dx: origin.x, dy: origin.y)
                    let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
                    NSColor.labelColor.withAlphaComponent(0.055).setFill()
                    path.fill()
                    NSColor.labelColor.withAlphaComponent(0.065).setStroke()
                    path.lineWidth = 0.5
                    path.stroke()
                }
            }
        }
        // Native selection and search highlighting stay on top.
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    }
}
