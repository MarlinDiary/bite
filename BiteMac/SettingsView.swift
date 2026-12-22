import AppKit
import SwiftUI
import ServiceManagement
import BiteKit

final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(store: DotStore) {
        let window = window ?? makeWindow(store: store)
        self.window = window
        if !window.isVisible { window.centreOnScreenInUse() }
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow(store: DotStore) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(store: store)))
        window.title = String(localized: "Settings")
        window.styleMask = [.titled, .closable]
        window.level = PanelController.levelAbove
        window.isReleasedWhenClosed = false
        window.delegate = self
        return window
    }

    /// Back to the app that was in use, as Bite has no other window to be in. Bite gives it back
    /// by hiding: told to deactivate, it stayed active with nothing on screen.
    func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.post(name: .settingsWillClose, object: nil)
        if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeKey && $0 !== window }) {
            NSApp.hide(nil)
        }
    }

    #if DEBUG
    func windowForTesting(store: DotStore) -> NSWindow {
        makeWindow(store: store)
    }
    #endif
}

extension Notification.Name {
    /// Settings is closing. Its window is kept for next time, views and all, so they aren't told
    /// they've gone: a shortcut still being recorded stops on this, not to go on taking every key
    /// Bite gets, with the shortcut itself held off.
    static let settingsWillClose = Notification.Name("BiteSettingsWillClose")
}

extension NSWindow {
    /// In the middle of the screen in use, the one with the pointer, below its menu bar and above
    /// its Dock. AppKit's `center()` puts a window higher than the middle.
    func centreOnScreenInUse() {
        // Sized first: SwiftUI sizes the window only once it's laid out, and centred before, the
        // window's corner went in the middle.
        if let content = contentViewController?.view {
            setContentSize(content.fittingSize)
        }
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main else {
            center()
            return
        }
        let area = screen.visibleFrame
        let size = frame.size
        setFrameOrigin(NSPoint(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded()))
    }
}

struct SettingsView: View {
    let store: DotStore
    @State private var shortcut = GlobalShortcut.shared.saved
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var syncsWithICloud = Preferences.syncsWithICloud
    @State private var showsInSpotlight = Preferences.showsInSpotlight
    @State private var checksSpelling = Preferences.checksSpelling
    @State private var panelIsGlass = Preferences.panelIsGlass
    @State private var dotGlows = Preferences.dotGlows
    @State private var textSize = Double(Preferences.textSize)
    @State private var isConfirmingReset = false
    /// Whether the command for the `bite` tool was copied, which its button says.
    @State private var copiedCommand = false

    /// The switches are in the colour of the page on screen, as the rest of Bite is. The buttons
    /// stay as the Mac's are.
    private var pageColour: Color {
        DotPalette.colors[store.selection].color
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Open Bite") {
                    ShortcutRecorder(shortcut: $shortcut)
                }
                Toggle("Open at Login", isOn: $opensAtLogin)
                    .tint(pageColour)
            }
            Section {
                // As Notes' Default Text Size: a step each way per tick, ⌘+ and ⌘− the same. Its
                // small and big A are grey, as the system's are, the slider in the page's colour.
                Slider(value: $textSize, in: Double(TextSizes.offsets.lowerBound)...Double(TextSizes.offsets.upperBound), step: 1) {
                    Text("Text Size")
                } minimumValueLabel: {
                    Text(verbatim: "A")
                        .font(.system(size: 10))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .accessibilityHidden(true)
                } maximumValueLabel: {
                    Text(verbatim: "A")
                        .font(.system(size: 17))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .accessibilityHidden(true)
                }
                .tint(pageColour)
                .accessibilityValue(Text(TextSizes(step: Int(textSize.rounded())).scale, format: .percent.precision(.fractionLength(0))))
                Toggle("Glass Panel", isOn: $panelIsGlass)
                    .tint(pageColour)
                Toggle("Glowing Dot", isOn: $dotGlows)
                    .tint(pageColour)
                Toggle("Check Spelling", isOn: $checksSpelling)
                    .tint(pageColour)
            }
            Section {
                Toggle("Sync with iCloud", isOn: $syncsWithICloud)
                    .tint(pageColour)
                Toggle("Show in Spotlight", isOn: $showsInSpotlight)
                    .tint(pageColour)
            }
            Section {
                LabeledContent("Command Line Tool") {
                    Button(copiedCommand ? String(localized: "Copied") : String(localized: "Copy Command")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(CommandLineTool.installCommand(), forType: .string)
                        copiedCommand = true
                    }
                }
            } footer: {
                Text("Paste it into Terminal. You, or an AI such as Claude Code, can then read and change your pages with bite.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                LabeledContent("Reset All Pages") {
                    Button("Reset…", role: .destructive) {
                        isConfirmingReset = true
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 400)
        .fixedSize()
        .alert("Reset all pages?", isPresented: $isConfirmingReset) {
            Button("Reset All Pages", role: .destructive) {
                store.resetAllPages()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(PageReset.message)
        }
        .onChange(of: syncsWithICloud) {
            Preferences.syncsWithICloud = syncsWithICloud
        }
        .onChange(of: showsInSpotlight) {
            Preferences.showsInSpotlight = showsInSpotlight
        }
        .onChange(of: checksSpelling) {
            Preferences.checksSpelling = checksSpelling
        }
        .onChange(of: panelIsGlass) {
            Preferences.panelIsGlass = panelIsGlass
        }
        .onChange(of: dotGlows) {
            Preferences.dotGlows = dotGlows
        }
        .onChange(of: textSize) {
            Preferences.textSize = Int(textSize.rounded())
        }
        // Spelling can be turned on and off from the Edit menu too, and the text size with ⌘+
        // and ⌘−.
        .onReceive(NotificationCenter.default.publisher(for: Preferences.didChange)) { _ in
            checksSpelling = Preferences.checksSpelling
            syncsWithICloud = Preferences.syncsWithICloud
            textSize = Double(Preferences.textSize)
        }
        .onChange(of: shortcut) {
            GlobalShortcut.shared.saved = shortcut
        }
        .onChange(of: opensAtLogin) {
            do {
                if opensAtLogin {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                opensAtLogin = SMAppService.mainApp.status == .enabled
            }
        }
    }
}

/// Click, then type the shortcut. Esc cancels; the button beside it clears the shortcut.
private struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button(isRecording ? String(localized: "Type Shortcut") : shortcut?.title ?? String(localized: "Record Shortcut")) {
                isRecording ? stopRecording() : startRecording()
            }
            .frame(minWidth: 120)
            if shortcut != nil, !isRecording {
                Button {
                    shortcut = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Shortcut")
            }
        }
        .onDisappear(perform: stopRecording)
        .onReceive(NotificationCenter.default.publisher(for: .settingsWillClose)) { _ in stopRecording() }
    }

    private func startRecording() {
        isRecording = true
        GlobalShortcut.shared.pause()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if Int(event.keyCode) == 53 {
                // Esc
                stopRecording()
            } else if let typed = Shortcut(event) {
                shortcut = typed
                stopRecording()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        if isRecording {
            isRecording = false
            GlobalShortcut.shared.registerSaved()
        }
    }
}
