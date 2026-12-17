import Foundation

/// Caret and selection decisions for the composer's text view. UIKit counts text positions in UTF-16 units, so every
/// offset here does too: counting Characters selects the wrong range as soon as the text holds an emoji.
public enum TFComposerSelection {
    /// The last word of `text`, in UTF-16 offsets. nil if the text is empty or ends in whitespace.
    public static func lastWord(in text: String) -> Range<Int>? {
        var start = text.endIndex
        while start > text.startIndex {
            let previous = text.index(before: start)
            if text[previous].isWhitespace { break }
            start = previous
        }
        guard start < text.endIndex else { return nil }
        return start.utf16Offset(in: text)..<text.utf16.count
    }

    /// What to do when editing begins and the app has put text into the field since it was last edited.
    public enum EditingBegan: Equatable, Sendable {
        /// The field is not ready yet, or is another field. Ask again the next time editing begins.
        case wait
        /// The user already selected something. It is theirs: leave it, and do not ask again.
        case keepSelection
        case moveCaretToEnd
    }

    /// - Parameters:
    ///   - fieldText: what the text view that began editing holds.
    ///   - selectedLength: UTF-16 length of its selection, 0 for a caret.
    public static func editingBegan(draft: String, fieldText: String?, selectedLength: Int) -> EditingBegan {
        guard let fieldText, fieldText == draft else { return .wait }
        return selectedLength > 0 ? .keepSelection : .moveCaretToEnd
    }

    /// `location+length:selected text`, for the UI tests. A caret has length 0 and no text.
    public static func readout(text: String, selection: Range<Int>) -> String {
        let units = text.utf16
        guard selection.lowerBound >= 0, selection.upperBound <= units.count else { return "invalid" }
        let from = units.index(units.startIndex, offsetBy: selection.lowerBound)
        let to = units.index(from, offsetBy: selection.count)
        return "\(selection.lowerBound)+\(selection.count):" + String(decoding: units[from..<to], as: UTF16.self)
    }
}
