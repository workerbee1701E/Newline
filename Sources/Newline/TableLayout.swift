import AppKit

extension NewlineTextView: NSTextStorageDelegate {
    func textStorage(_ storage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        // Changing paragraph styles inside a character edit makes TextKit move the
        // caret to the end of the expanded range. Reflow separately after the edit.
        pendingTableLayout = pendingTableLayout.map { NSUnionRange($0, editedRange) } ?? editedRange
    }

    func fitTables(all: Bool = false) {
        guard let storage = textStorage, let container = textContainer, storage.length > 0 else { return }
        let document = NSRange(location: 0, length: storage.length)
        guard var range = all ? document : pendingTableLayout else { return }
        defer { pendingTableLayout = nil }
        // Deleting the contents of a cell leaves a zero-length edit.
        range.location = min(range.location, storage.length - 1)
        range.length = min(max(1, range.length), storage.length - range.location)
        var tables: [ObjectIdentifier: (NSTextTable, Int)] = [:]
        storage.enumerateAttribute(.paragraphStyle, in: range) { value, run, _ in
            guard let cell = (value as? NSParagraphStyle)?.textBlocks.first as? NSTextTableBlock else { return }
            tables[ObjectIdentifier(cell.table)] = (cell.table, run.location)
        }
        guard !tables.isEmpty else { return }
        storage.beginEditing()
        defer { storage.endEditing() }
        let width = container.containerSize.width - 2 * container.lineFragmentPadding
        for (table, index) in tables.values where table.numberOfColumns > 1 {
            let cells = storage.range(of: table, at: index)
            guard cells.location != NSNotFound, cells.length >= table.numberOfColumns else { continue }
            TableLayout.fit(table, in: storage, range: cells, width: width)
        }
    }
}

private enum TableLayout {
    private static let words = try! NSRegularExpression(pattern: #"\S+"#)

    private struct Column {
        var minimum: CGFloat = 0
        var ideal: CGFloat = 0

        mutating func measure(_ text: NSAttributedString, range: NSRange, em: CGFloat) {
            func width(_ part: NSRange) -> CGFloat {
                let line = CTLineCreateWithAttributedString(text.attributedSubstring(from: part))
                return ceil(CTLineGetTypographicBounds(line, nil, nil, nil)) + 2
            }
            // Keep short values together. Bound the influence of long URLs and prose.
            let natural = min(40 * em, width(range))
            ideal = max(ideal, natural)
            if natural <= 5.5 * em {
                minimum = max(minimum, natural)
            } else {
                for word in words.matches(in: text.string, range: range) {
                    if minimum >= 12 * em { break }
                    minimum = max(minimum, min(12 * em, width(word.range)))
                }
            }
        }
    }

    static func fit(_ table: NSTextTable, in text: NSTextStorage, range: NSRange, width: CGFloat) {
        let count = table.numberOfColumns
        var columns = Array(repeating: Column(), count: count)
        var cells: [(NSRange, NSParagraphStyle, NSTextTableBlock)] = []
        let string = text.string as NSString
        var start = range.location
        while start < NSMaxRange(range) {
            var end = 0, contentsEnd = 0
            string.getParagraphStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: start, length: 0))
            defer { start = end }
            guard let style = text.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle,
                  let cell = style.textBlocks.first as? NSTextTableBlock,
                  cell.table === table, columns.indices.contains(cell.startingColumn) else { continue }
            let em = (text.attribute(.font, at: start, effectiveRange: nil) as? NSFont)?.pointSize ?? 16
            columns[cell.startingColumn].measure(text, range: NSRange(location: start, length: contentsEnd - start), em: em)
            cells.append((NSRange(location: start, length: end - start), style, cell))
        }

        // TextKit lays out each row independently. Give every row the same percentages.
        guard let first = cells.first?.2 else { return }
        let inset = first.width(for: .padding, edge: .minX) + first.width(for: .border, edge: .minX)
        let available = max(1, width - CGFloat(count) * 2 * inset)
        let percentages = columnPercentages(columns, available: available)
        for (range, style, cell) in cells {
            let percent = percentages[cell.startingColumn]
            guard abs(cell.value(for: .width) - percent) > 0.001 else { continue }
            let resized = cell.copy() as! NSTextTableBlock
            resized.setValue(percent, type: .percentageValueType, for: .width)
            let paragraph = style.mutableCopy() as! NSMutableParagraphStyle
            paragraph.textBlocks = [resized]
            text.addAttribute(.paragraphStyle, value: paragraph, range: range)
        }
    }

    private static func columnPercentages(_ columns: [Column], available: CGFloat) -> [CGFloat] {
        let floor = min(32, available / CGFloat(columns.count) * 0.8)
        let minima = columns.map { max(floor, $0.minimum) }
        let ideals = columns.map { max(floor, $0.ideal) }
        let minimumWidth = minima.reduce(0, +)
        let idealWidth = ideals.reduce(0, +)
        if available >= idealWidth {
            return ideals.map { 100 * $0 / idealWidth }
        }
        if available < minimumWidth {
            // In narrow windows only shrink the portion above the common floor.
            let base = CGFloat(columns.count) * floor
            let scale = (available - base) / (minimumWidth - base)
            return minima.map { 100 * (floor + ($0 - floor) * scale) / available }
        }
        // Give the remaining space to columns that would otherwise wrap.
        let growth = (available - minimumWidth) / (idealWidth - minimumWidth)
        return zip(minima, ideals).map { low, high in
            100 * (low + (high - low) * growth) / available
        }
    }
}
