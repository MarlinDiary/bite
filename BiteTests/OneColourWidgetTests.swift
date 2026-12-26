import SwiftUI
import Testing
import WidgetKit
import BiteKit
@testable import Bite

/// A page's card where the system draws a widget in one colour: on a Clear or Tinted Home Screen,
/// the Lock Screen, a tinted watch face. Nothing can be erased there, and white on a colour comes
/// out as the colour does.
@MainActor
struct OneColourWidgetTests {
    /// A view as a widget has it in `mode`: red, green, blue and how opaque, pixel by pixel.
    private func pixels(_ view: some View, _ size: CGSize, _ mode: WidgetRenderingMode) throws -> [UInt8] {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height).environment(\.widgetRenderingMode, mode))
        renderer.scale = 3
        let image = try #require(renderer.cgImage)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
                                             bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    @Test("The line going on under the edge fades as it does in the usual look", arguments: [
        "# Today\n- [ ] Water the plants\n- [ ] Pick up the bread\n- [ ] Call Grandma\n- [ ] Book the train\n- [ ] Fix the lamp",
        "# This week\n1. Call the plumber\n2. Book the dentist\n---\n**Saturday:** brunch with Mia\n\n## Later",
        "# Venice\nDrop the bags, find an espresso, then walk without a map until the street ends in water. Take the boat.",
        "> Start small, keep going, and write it down before it is gone, since a thought that comes at night is rarely there.",
        "```\nlet page = 1\nprint(page)\nfor line in page {\n    print(line)\n}\nprint(2)\nprint(3)\nprint(4)\n```",
        "# Short\nAll of it fits.",
    ])
    func fades(markdown: String) throws {
        let size = CGSize(width: 138, height: 120)
        let card = PageGlanceView(glance: PageGlance(markdown: markdown), page: 0, ink: DotPalette.colors[0],
                                  metrics: GlanceMetrics(scale: 0.76), ticks: false, safeBottom: 14)
        // How much is seen of each row of pixels, in whole pixels: one of them may well come out a
        // little different, a row can't, but for a faint wash across it, rounded to 255ths.
        let across = Int(size.width) * 3 * 4
        func seen(_ mode: WidgetRenderingMode) throws -> [Double] {
            let bytes = try pixels(card, size, mode)
            return stride(from: 0, to: bytes.count, by: across).map { row in
                stride(from: row + 3, to: row + across, by: 4).reduce(0) { $0 + Double(bytes[$1]) } / 255
            }
        }
        let usual = try seen(.fullColor), oneColour = try seen(.accented)
        #expect(usual.contains { $0 > 20 })
        for (row, (usual, oneColour)) in zip(usual, oneColour).enumerated() {
            #expect(abs(usual - oneColour) <= 2.5 + usual * 0.02, "row \(row): \(usual) and \(oneColour)")
        }
    }

    @Test("A done to-do's tick is cut out of its box")
    func tick() throws {
        let side = 19.0
        let box = Checkbox(isChecked: true, ink: DotPalette.colors[0], size: side, scale: 1)
        // The tick's corner, and a spot of the box beside it.
        let corner = (x: 0.44, y: 0.70), beside = (x: 0.2, y: 0.25)
        func alpha(_ spot: (x: Double, y: Double), _ bytes: [UInt8]) -> UInt8 {
            let across = Int(side * 3)
            return bytes[(Int(spot.y * side * 3) * across + Int(spot.x * side * 3)) * 4 + 3]
        }
        let usual = try pixels(box, CGSize(width: side, height: side), .fullColor)
        #expect(alpha(corner, usual) == 255 && alpha(beside, usual) == 255)
        let oneColour = try pixels(box, CGSize(width: side, height: side), .accented)
        #expect(alpha(corner, oneColour) == 0 && alpha(beside, oneColour) == 255)
    }
}
