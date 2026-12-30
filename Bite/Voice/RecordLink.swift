import BiteKit
import Foundation

/// The link that leads to recording, which Bite's event on the App Store opens it with:
/// `com.chenyeni.bite://record`. Bite comes up on the page it was last on, its "…" menu open with
/// Record at the top (see `PageWindow.openMenu`). Nothing's recorded till Record is tapped: any app
/// can open a link, and any web page have one.
enum RecordLink {
    static let url = URL(string: "\(PageTurns.scheme)://record")!

    static func isOne(_ link: URL) -> Bool {
        link.scheme == PageTurns.scheme && link.host() == "record"
    }
}
