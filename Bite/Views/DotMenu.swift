import SwiftUI
import UIKit
import BiteKit

/// The "…" button: recording what's said onto the page, settings, the page's statistics, copying it
/// as Markdown or plain text, clearing it, and sharing it: as text, or as a PDF, a picture or its
/// Markdown. Settings and Statistics come up from its window, as the window has them (see
/// `DotMenuSheets`), so they stay up as the button moves: on iPhone Duo, from the dot bar's end to
/// the status bar's column as it folds.
struct DotMenu: View {
    let dot: Int
    @Environment(DotStore.self) private var store
    /// Its window's, whose Settings the menu bar's Settings… asks for too, on an iPad.
    @Environment(PageWindow.self) private var window
    /// How big its glass is: the dot bar's height, or the status bar's column's on iPhone Duo.
    @Environment(\.barButtonSize) private var size
    private let voice = VoiceInput.shared
    /// Whether the dots are bars that go with the voice (see `RecordingWave`).
    @State private var showsWave = false

    var body: some View {
        button
            #if DEBUG
            .onAppear {
                // `-showSettings` opens Settings as the app launches, for a picture of it.
                if CommandLine.arguments.contains("-showSettings") { window.isShowingSettings = true }
                // `-showStatistics` opens Statistics as the app launches, for a picture of it.
                if CommandLine.arguments.contains("-showStatistics") { showStatistics() }
                // `-startLine` starts a line at the end of the page, the page being edited, for a
                // picture.
                if CommandLine.arguments.contains("-startLine") { store.startLine(on: dot, asToDo: false) }
                // `-showVoiceConsent` asks whether what's said may go to Soniox and Claude, as
                // Record does the first time, for a picture of it.
                if CommandLine.arguments.contains("-showVoiceConsent") { window.recordingAsked = RecordingAsked(page: dot) }
            }
            #endif
    }

    /// On an iPad a bar button of the system's own, as Aa is, which the pointer lights as it does
    /// a toolbar's (see `SystemBarButton`); on a phone the system's glass button.
    @ViewBuilder
    private var button: some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            SystemBarButton(symbol: "ellipsis", title: "More", edge: .trailing, tint: UIColor(DotPalette.colors[dot].color),
                            isRecording: showsRecording, menu: { menuElements() })
                .frame(width: DotSwitcher.height, height: DotSwitcher.height)
        } else {
            let isEmpty = store.isEmpty[dot]
            Menu {
                if voice.isAvailable {
                    Section {
                        recordButton
                    }
                }
                Section {
                    Button("Settings", systemImage: "gearshape") {
                        window.isShowingSettings = true
                    }
                    Button("Statistics", systemImage: "chart.bar") {
                        showStatistics()
                    }
                }
                Section {
                    Button("Copy Markdown", systemImage: "doc.on.doc") {
                        Clipboard.string = store.currentMarkdown(dot: dot)
                    }
                    .disabled(isEmpty)
                    Button("Copy Plain Text", systemImage: "doc.plaintext") {
                        Clipboard.string = store.currentPlainText(dot: dot)
                    }
                    .disabled(isEmpty)
                    // Neither red nor asked about: the page is cleared as an edit, which undo
                    // brings back.
                    Button("Clear Text", systemImage: "eraser") {
                        clear()
                    }
                    .disabled(isEmpty)
                }
                Section {
                    // A menu in a menu still opens when off, on its items all off: an empty page's
                    // Share is a button, off as the others are.
                    if isEmpty {
                        Button("Share", systemImage: "square.and.arrow.up") {}
                            .disabled(true)
                    } else {
                        Menu("Share", systemImage: "square.and.arrow.up") {
                            Button("Text", systemImage: "text.alignleft") {
                                ShareSheet.present(text: store.currentMarkdown(dot: dot), in: window.window)
                            }
                            Button("PDF", systemImage: "doc.richtext") { export(.pdf) }
                            Button("Image", systemImage: "photo") { export(.image) }
                            Button("Markdown", systemImage: "doc.text") { export(.markdown) }
                        }
                    }
                }
            } label: {
                Group {
                    // So it's plain that Bite is recording, on whichever page (user, 2026-11-01).
                    if showsWave {
                        RecordingWave(isOn: showsRecording)
                    } else {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 17, weight: .semibold))
                    }
                }
                .foregroundStyle(.primary)
                // Named as the symbol names it, which the bars drawn while recording don't.
                .accessibilityLabel("More")
                // The glass style pads this out by 7 points all round: to 44 points, the height
                // of the dot bar, or the status bar's column's 48 on iPhone Duo.
                .frame(width: size - 14, height: size - 14)
                // The bars stay till they've drawn back into dots.
                .task(id: showsRecording) {
                    if showsRecording {
                        showsWave = true
                    } else if (try? await Task.sleep(for: .seconds(RecordingWave.drawingBack))) != nil {
                        showsWave = false
                    }
                }
            }
            .menuOrder(.fixed)
            // The system's glass button, not a glass effect on the label: the menu grows out of it
            // and shrinks back into it. With a separate glass layer, closing the menu left a
            // second, broken rim around the button for a moment.
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
        }
    }

    /// Whether the dots show Bite recording. `-showRecordingLook` shows them so, for a picture.
    private var showsRecording: Bool {
        #if DEBUG
        if CommandLine.arguments.contains("-showRecordingLook") { return true }
        #endif
        return voice.isRecording
    }

    /// Record, or while it records, on whichever page, Stop Recording (see `VoiceInput`). Off while
    /// what was said is being tidied.
    @ViewBuilder
    private var recordButton: some View {
        if case .listening = voice.phase {
            Button("Stop Recording", systemImage: "stop.circle") {
                voice.toggle(page: dot, in: window)
            }
        } else {
            Button("Record", systemImage: "mic") {
                voice.toggle(page: dot, in: window)
            }
            .disabled(voice.phase != .idle)
        }
    }

    /// The same menu, for an iPad's bar button, made as it opens.
    private func menuElements() -> [UIMenuElement] {
        let isEmpty = store.isEmpty[dot]
        func action(_ title: LocalizedStringResource, _ symbol: String, isOff: Bool = false, _ handler: @escaping () -> Void) -> UIAction {
            UIAction(title: String(localized: title), image: UIImage(systemName: symbol), attributes: isOff ? .disabled : []) { _ in handler() }
        }
        var record: [UIMenuElement] = []
        if voice.isAvailable {
            let toggle = { voice.toggle(page: dot, in: window) }
            if case .listening = voice.phase {
                record = [UIMenu(options: .displayInline, children: [action("Stop Recording", "stop.circle", toggle)])]
            } else {
                record = [UIMenu(options: .displayInline, children: [action("Record", "mic", isOff: voice.phase != .idle, toggle)])]
            }
        }
        let share: UIMenuElement = isEmpty
            ? action("Share", "square.and.arrow.up", isOff: true) {}
            : UIMenu(title: String(localized: "Share"), image: UIImage(systemName: "square.and.arrow.up"), children: [
                action("Text", "text.alignleft") { ShareSheet.present(text: store.currentMarkdown(dot: dot), in: window.window) },
                action("PDF", "doc.richtext") { export(.pdf) },
                action("Image", "photo") { export(.image) },
                action("Markdown", "doc.text") { export(.markdown) },
            ])
        return record + [
            UIMenu(options: .displayInline, children: [
                action("Settings", "gearshape") { window.isShowingSettings = true },
                action("Statistics", "chart.bar") { showStatistics() },
            ]),
            UIMenu(options: .displayInline, children: [
                action("Copy Markdown", "doc.on.doc", isOff: isEmpty) { Clipboard.string = store.currentMarkdown(dot: dot) },
                action("Copy Plain Text", "doc.plaintext", isOff: isEmpty) { Clipboard.string = store.currentPlainText(dot: dot) },
                action("Clear Text", "eraser", isOff: isEmpty) { clear() },
            ]),
            UIMenu(options: .displayInline, children: [share]),
        ]
    }


    /// Clears the page in this window, whose undo brings it back: the store clears it in the
    /// window in front, which, with two side by side, may be the other one, typed in last.
    private func clear() {
        PageWindows.shared.makeCurrent(window)
        store.clear(dot: dot)
    }

    /// The page as a file, to the share sheet: to Files, a printer, or another app.
    private func export(_ format: PageExport.Format) {
        guard let file = PageExport.file(format, page: dot, markdown: store.currentMarkdown(dot: dot), scale: 3) else { return }
        ShareSheet.present(items: [file], in: window.window)
    }

    /// Counted as it opens, with typing from a moment ago, which changed the page just now.
    private func showStatistics() {
        let markdown = store.currentMarkdown(dot: dot)
        window.shownStatistics = ShownStatistics(statistics: PageStatistics(document: MarkdownParser.parse(markdown)),
                                                 modified: store.modified[dot])
    }
}

/// What Statistics shows for a page.
struct ShownStatistics: Identifiable {
    let id = UUID()
    let statistics: PageStatistics
    let modified: Date?
}

/// Settings and a page's statistics, from the "…" button (see `DotMenu`), up from its window: in the
/// page's colour, as they were from the button, a card in the middle of an iPad's window unless the
/// window's as narrow as a phone, where they're the phone's drawer (see `fittedSheet`); so on
/// iPhone Duo's inner display, as big as an iPad's, where the system puts its own sheets in the
/// middle too, but beside another app. And Record's question the first time (see
/// `VoiceConsentSheet`), which records once it's gone, if allowed.
struct DotMenuSheets: ViewModifier {
    let window: PageWindow
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass
    /// The page to record on once Record's question is gone, Allow tapped.
    @State private var recordsOn: Int?

    func body(content: Content) -> some View {
        @Bindable var window = window
        let tint = DotPalette.colors[window.page].color
        content
            .sheet(isPresented: $window.isShowingSettings) {
                SettingsView()
                    .environment(\.sheetIsCard, sheetIsCard)
                    .tint(tint)
            }
            .sheet(item: $window.shownStatistics) { shown in
                StatisticsView(statistics: shown.statistics, modified: shown.modified)
                    .environment(\.sheetIsCard, sheetIsCard)
                    .tint(tint)
            }
            .sheet(item: $window.recordingAsked, onDismiss: recordIfAllowed) { asked in
                VoiceConsentSheet { recordsOn = asked.page }
                    .tint(DotPalette.colors[asked.page].color)
            }
    }

    private func recordIfAllowed() {
        guard let page = recordsOn else { return }
        recordsOn = nil
        VoiceInput.shared.toggle(page: page, in: window)
    }

    private var sheetIsCard: Bool {
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: widthClass != .compact
        case .phone: widthClass == .regular && heightClass == .regular
        default: false
        }
    }
}
