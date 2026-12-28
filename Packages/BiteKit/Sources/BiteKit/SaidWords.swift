import Foundation

/// Words said into a page that come to it late: with no network, or Bite closed in the middle, a
/// recording's written on once there's one again, or Bite is opened, when the person may have gone on
/// with the page. They go on where the words before them are, wherever that is by now.
public enum SaidWords {
    /// How much of what was said before is looked for on the page, in characters, and with how few of
    /// them, it has to stand at a line's end to be what was said rather than the same word elsewhere.
    private static let needleLength = 24
    private static let shortest = 8

    /// `markdown` with all of `words` on it, said one after another onto one of its lines. All but the
    /// last `fresh` have been put there before; of those, the first ones may have been, the page saved
    /// with them or not before Bite was closed. What's missing goes on right after the words before
    /// it, in place of `unsure` if that comes next there: words left on the page as they were still
    /// being made out. `next` are the ones being made out now, to come after them. With the words
    /// before it gone from the page, or changed, it goes on a line of its own at the page's end. Nothing
    /// of several recordings may be there yet but the same `unsure`: `later` of them, made after this
    /// one, have theirs further down. The same Markdown when nothing's missing.
    public static func markdown(_ markdown: String, having words: [String], fresh: Int,
                                inPlaceOf unsure: String = "", followedBy next: String = "", before later: Int = 0) -> String {
        // One line, as they're written while they're said.
        let words = words.map { $0.replacingOccurrences(of: "\n", with: " ") }
        let old = words.count - min(max(0, fresh), words.count)
        let new = Array(words[old...])
        guard !new.isEmpty || unsure != next else { return markdown }
        var blocks = MarkdownParser.parse(markdown).blocks
        let page = blocks.map(\.text).joined(separator: "\n") as NSString
        if let place = place(after: words[..<old].joined(), on: page, for: new, inPlaceOf: unsure, followedBy: next)
            ?? placeOnItsOwn(on: page, for: new, inPlaceOf: unsure, followedBy: next, isFirst: old == 0, before: later) {
            guard place.range.length > 0 || !place.text.isEmpty else { return markdown }
            let start = lineRange(at: place.range.location, on: page).location
            let index = page.substring(to: place.range.location).count { $0 == "\n" }
            blocks[index] = blocks[index].replacing(NSRange(location: place.range.location - start, length: place.range.length), with: place.text)
            return MarkdownSerializer.markdown(from: BiteDocument(blocks: blocks))
        }
        let line = (new.joined() + next).trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return markdown }
        return PageAddition.markdown(markdown, adding: [[InlineRun(line)]], asToDo: false)
    }

    /// What goes on a page, and in place of what there: neither, if all of it is there.
    fileprivate struct Place {
        var range: NSRange
        var text = ""
    }

    /// Where words go after `said`, the ones before them. The same may have been said, or written,
    /// more than once: it's where `unsure` comes next, or else where the most of `said` is, and of
    /// several such places the last one. What comes next there otherwise doesn't tell: it would be
    /// the same after the first time, and the words taken to be there.
    private static func place(after said: String, on page: NSString, for words: [String],
                              inPlaceOf unsure: String, followedBy next: String) -> Place? {
        let before = said.trimmingCharacters(in: .whitespaces) as NSString
        guard before.length > 0 else { return nil }
        let needle = String((before as String).suffix(needleLength)).trimmingCharacters(in: .whitespaces)
        // The page has let go of a space after them, at a line's end.
        let space = String(said.reversed().prefix(while: \.isWhitespace))
        var best: (end: Int, space: String, isNext: Bool, length: Int)?
        for found in places(of: needle, on: page) {
            var end = NSMaxRange(found)
            let isWithSpace = !space.isEmpty && remainder(from: end, on: page).hasPrefix(space)
            if isWithSpace { end += (space as NSString).length }
            let line = remainder(from: end, on: page)
            let isNext = count(of: words, before: unsure, on: line) != nil
            guard needle.count >= shortest || isNext || isBlank(line) || starts(line, with: words.first ?? "") else { continue }
            let start = lineRange(at: end, on: page).location
            var length = 0
            while length < min(before.length, NSMaxRange(found) - start),
                  before.character(at: before.length - 1 - length) == page.character(at: NSMaxRange(found) - 1 - length) { length += 1 }
            // From the last one to the first.
            if best.map({ (isNext ? 1 : 0, length) > ($0.isNext ? 1 : 0, $0.length) }) ?? true {
                best = (end, isWithSpace ? "" : space, isNext, length)
            }
        }
        guard let best else { return nil }
        return place(at: best.end, on: page, for: words, inPlaceOf: unsure, followedBy: next, after: best.space)
    }

    /// What goes at `end`, `space` coming first if anything does: what's missing there.
    private static func place(at end: Int, on page: NSString, for words: [String], inPlaceOf unsure: String, followedBy next: String,
                              after space: String) -> Place {
        let line = remainder(from: end, on: page)
        let whole = words.joined() + next
        let here = NSRange(location: end, length: 0)
        if let count = count(of: words, before: unsure, on: line) {
            let first = words[..<count].joined()
            // All of it may be there after all, those that were being made out how it begins.
            if starts(line, with: whole), whole.count >= first.count + unsure.count { return Place(range: here) }
            let missing = words[count...].joined() + next
            let length = (line as NSString).length
            let start = min((first as NSString).length, length)
            return Place(range: NSRange(location: end + start, length: min(((first + unsure) as NSString).length, length) - start),
                         text: count == 0 && !missing.isEmpty ? space + missing : missing)
        }
        if starts(line, with: whole) { return Place(range: here) }
        let place = Place(range: here, text: whole.isEmpty ? "" : space + whole)
        // Words left while still being made out read much like the first ones heard for good, and
        // aren't told from them once they've been changed.
        return unsure.isEmpty ? place.after(words, next: next, on: line) : place
    }

    /// How many of `words` a line begins with, `unsure` coming after them; none, if it doesn't.
    private static func count(of words: [String], before unsure: String, on line: String) -> Int? {
        isBlank(unsure) ? nil : (0...words.count).first { starts(line, with: words[..<$0].joined() + unsure) }
    }

    /// Where words go with none before them on the page: where `unsure` is, or, as the first ones of
    /// all, after those of them that are there.
    private static func placeOnItsOwn(on page: NSString, for words: [String], inPlaceOf unsure: String, followedBy next: String,
                                      isFirst: Bool, before later: Int) -> Place? {
        /// Where `text` is, the last place but `later`. The first words of all began a line, and those
        /// after them didn't, which tells them from the same on another line, as three dots may be. The
        /// dots may have been typed on after since.
        func last(_ text: String, but later: Int = 0) -> NSRange? {
            let text = text.trimmingCharacters(in: .whitespaces)
            let places = places(of: text, on: page)
            let found = places.filter { text.count >= shortest || isBlank(remainder(from: NSMaxRange($0), on: page)) }
            func isOwn(_ range: NSRange) -> Bool {
                (lineRange(at: range.location, on: page).location == range.location) == isFirst
            }
            let own = found.filter(isOwn), typedOn = isFirst && text == "…" ? places.filter(isOwn) : []
            return own.dropFirst(later).first ?? typedOn.dropFirst(later).first ?? own.last ?? typedOn.last ?? found.first
        }
        if !unsure.isEmpty {
            return last(unsure, but: later).map { Place(range: $0, text: (words.joined() + next).trimmingCharacters(in: .whitespaces)) }
        }
        guard isFirst else { return nil }
        for count in stride(from: words.count, to: 0, by: -1) {
            guard let found = last(words[..<count].joined()) else { continue }
            let start = NSRange(location: found.location, length: 0)
            return Place(range: start).after(words, next: next, on: remainder(from: found.location, on: page))
        }
        return nil
    }

    // MARK: The page's text

    private static func lineRange(at location: Int, on page: NSString) -> NSRange {
        page.lineRange(for: NSRange(location: location, length: 0))
    }

    /// What a line has from `location` on.
    private static func remainder(from location: Int, on page: NSString) -> String {
        let end = NSMaxRange(lineRange(at: location, on: page))
        return page.substring(with: NSRange(location: location, length: end - location)).trimmingCharacters(in: .newlines)
    }

    /// Every place `text` is, the last one first.
    private static func places(of text: String, on page: NSString) -> [NSRange] {
        var found: [NSRange] = []
        var end = page.length
        while !text.isEmpty {
            let range = page.range(of: text, options: [.backwards, .literal], range: NSRange(location: 0, length: end))
            guard range.location != NSNotFound else { break }
            found.append(range)
            end = NSMaxRange(range) - 1
        }
        return found
    }

    /// Whether a line goes on with `text`, or ends with it but for the spaces at its end.
    fileprivate static func starts(_ line: String, with text: String) -> Bool {
        guard !isBlank(text) else { return false }
        return line.hasPrefix(text) || bare(line) == bare(text)
    }

    private static func bare(_ text: String) -> Substring {
        text.dropLast(text.reversed().prefix(while: \.isWhitespace).count)
    }

    private static func isBlank(_ text: String) -> Bool {
        text.allSatisfy(\.isWhitespace)
    }
}

private extension SaidWords.Place {
    /// After those of `words` that `line`, which starts here, begins with already, what's missing of
    /// them.
    func after(_ words: [String], next: String, on line: String) -> Self {
        for count in stride(from: words.count, to: 0, by: -1) {
            let first = words[..<count].joined()
            guard SaidWords.starts(line, with: first) else { continue }
            let there = min((first as NSString).length, (line as NSString).length)
            let missing = words[count...].joined() + next
            // A space at the line's end, let go of by the page.
            let space = String(first.dropFirst(line.count))
            return Self(range: NSRange(location: range.location + there, length: 0), text: missing.isEmpty ? "" : space + missing)
        }
        return self
    }
}

extension Block {
    /// The line with `text`, unstyled, in place of what's in `range` of its own, in UTF-16.
    func replacing(_ range: NSRange, with text: String) -> Block {
        var before: [InlineRun] = []
        var after: [InlineRun] = []
        var start = 0
        for run in runs {
            let characters = run.text as NSString
            let end = start + characters.length
            if start < range.location {
                var part = run
                part.text = characters.substring(to: min(characters.length, range.location - start))
                before.append(part)
            }
            if end > NSMaxRange(range) {
                var part = run
                part.text = characters.substring(from: max(0, NSMaxRange(range) - start))
                after.append(part)
            }
            start = end
        }
        var block = self
        block.runs = InlineRun.normalized(before + [InlineRun(text)] + after)
        return block
    }
}
