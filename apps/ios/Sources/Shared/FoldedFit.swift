import SwiftUI
import UIKit

/// How many rows fit on a folded first screen, between where the rows begin and
/// where the ground begins. Rows are measured as they will be set (label
/// wrapping included), so the first screen never lets a row run onto the ground.
enum FoldedFit {
    struct Row: Equatable {
        var label: String
        var suffix: String?
        var note: String?
    }

    /// The number of leading rows that end above `bottom`.
    static func count(rows: [Row], top: CGFloat, bottom: CGFloat, pane: PaneGeometry, figureColumn: CGFloat? = nil) -> Int {
        let textWidth = pane.leftWidth - (figureColumn ?? pane.figureColumn)
        var y = top
        var fitting = 0
        for row in rows {
            let height = height(of: row, textWidth: textWidth, minHeight: pane.rowMinHeight)
            if y + height > bottom { break }
            y += height
            fitting += 1
        }
        return fitting
    }

    /// A row's height: its label and note at their line heights (22 and 20, one
    /// point apart), at least the pane's minimum.
    static func height(of row: Row, textWidth: CGFloat, minHeight: CGFloat) -> CGFloat {
        func lines(_ text: String, font: UIFont) -> Int {
            let box = (text as NSString).boundingRect(
                with: CGSize(width: max(textWidth, 1), height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin], attributes: [.font: font], context: nil)
            return max(1, Int((box.height / font.lineHeight).rounded()))
        }
        let label = row.label + (row.suffix.map { " " + $0 } ?? "")
        var height = CGFloat(lines(label, font: .systemFont(ofSize: 17, weight: .semibold))) * 22
        if let note = row.note, !note.isEmpty {
            height += 1 + CGFloat(lines(note, font: .systemFont(ofSize: 15))) * 20
        }
        return max(minHeight, height)
    }
}
