import AppKit
import SwiftUI
import TipKit

/// True while a text field (search) is being edited: then ⌘⌫ / ⌘Z belong to the text.
@MainActor private var isEditingText: Bool { NSApp.keyWindow?.firstResponder is NSTextView }

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    /// Quitting right after a trash/undo must not lose its cache and widget update: queue the
    /// debounced save, then quit once the io queue has written everything queued before (never
    /// waiting for it on main). A write stuck on a stalled volume must not block quitting: quit
    /// once the io queue made no progress for 5 seconds (outside CPU-only stages), at most after 60.
    @MainActor private var terminateReplied = false
    @MainActor private func replyTerminate() {
        guard !terminateReplied else { return }
        terminateReplied = true
        NSApp.reply(toApplicationShouldTerminate: true)
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppModel.current?.flushPendingSave()
        terminateReplied = false
        AppModel.ioQueue.async { DispatchQueue.main.async { MainActor.assumeIsolated { self.replyTerminate() } } }
        watchQuit(stamp: ScanCache.progress.load(ordering: .relaxed), started: Date())
        return .terminateLater
    }
    @MainActor private func watchQuit(stamp: Int, started: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            MainActor.assumeIsolated {
                guard !self.terminateReplied else { return }
                let now = ScanCache.progress.load(ordering: .relaxed)
                let busy = now != stamp || ScanCache.computing.load(ordering: .relaxed) > 0
                if busy && Date().timeIntervalSince(started) < 60 { self.watchQuit(stamp: now, started: started) }
                else { self.replyTerminate() }
            }
        }
    }
}

@main
struct SpaceTreeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var model = AppModel()

    init() {
        if UserDefaults.standard.bool(forKey: "resetTips") {
            try? Tips.resetDatastore()
            UserDefaults.standard.set(false, forKey: "resetTips")
        }
        Tour.configure()
    }

    var body: some Scene {
        Window("SpaceTree", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 960, minHeight: 600)
        }
        .defaultSize(width: 1280, height: 800)
        .commands { AppCommands(model: model) }

        Settings {
            SettingsView().environment(model)
        }
    }
}

struct AppCommands: Commands {
    let model: AppModel
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Analyze Folder…") { model.chooseFolder() }.keyboardShortcut("o")
            Button("Rescan") { model.rescan() }.keyboardShortcut("r")
                .disabled(model.root == nil || model.isScanning)
            Button("Stop Scan") { model.stop() }.keyboardShortcut(".")
                .disabled(!model.isScanning)
        }
        CommandGroup(after: .textEditing) {
            Button("Find") { model.focusSearch = true }.keyboardShortcut("f")
        }
        CommandGroup(replacing: .undoRedo) {
            Button(model.canUndoTrash ? String(localized: "Undo Move to Trash") : String(localized: "Undo")) {
                if isEditingText { NSApp.sendAction(Selector(("undo:")), to: nil, from: nil) }
                else { model.undoTrash() }
            }
            .keyboardShortcut("z")
            Button("Redo") { NSApp.sendAction(Selector(("redo:")), to: nil, from: nil) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandMenu("Item") {
            Button("Show in Finder") { model.reveal(Array(model.selection)) }.keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model.selection.isEmpty)
            Button("Quick Look") { model.toggleQuickLook() }.keyboardShortcut("y")
                .disabled(model.selection.isEmpty)
            Button("Copy Path") { model.copyPath(Array(model.selection)) }.keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(model.selection.isEmpty)
            Button(model.selection.allSatisfy(model.isCollected) && !model.selection.isEmpty
                   ? String(localized: "Remove from Collector") : String(localized: "Add to Collector")) {
                model.toggleCollect(Array(model.selection))
            }
            .keyboardShortcut("l")
            .disabled(model.selection.isEmpty)
            Button("Show Collector") { model.showShelfList = true }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(model.collected.isEmpty)
            Divider()
            Button("Move to Trash") {
                if isEditingText {
                    NSApp.sendAction(#selector(NSResponder.deleteToBeginningOfLine(_:)), to: nil, from: nil)
                } else if model.mainWindowIsKey && (model.mode != .types || !model.searchText.isEmpty)
                            && !model.selection.isEmpty {   // Types shows no selection, its search results do
                    model.requestTrash(Array(model.selection))
                } else {
                    NSSound.beep()   // never act on a selection the user can't see
                }
            }
            .keyboardShortcut(.delete)
        }
        CommandGroup(replacing: .help) {
            Button("Show Introduction") { UserDefaults.standard.set(false, forKey: "onboarded") }
            Button("Show Tips Again on Next Launch") { UserDefaults.standard.set(true, forKey: "resetTips") }
            Divider()
            Button("Set Up Full Disk Access…") { model.openFullDiskAccessSettings() }
        }
        CommandGroup(after: .sidebar) {
            Divider()
            ForEach(Array(ViewMode.allCases.enumerated()), id: \.element) { i, m in
                Button(m.title) { model.mode = m }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
            Divider()
            Button(model.showInspector ? String(localized: "Hide Info") : String(localized: "Show Info")) { model.showInspector.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Divider()
            // While typing in the search field these keys belong to the text, not the navigation.
            Button("Back") { if !isEditingText { model.goBack() } }.keyboardShortcut("[").disabled(model.back.isEmpty)
            Button("Forward") { if !isEditingText { model.goForward() } }.keyboardShortcut("]").disabled(model.forward.isEmpty)
            Button("Enclosing Folder") {
                if isEditingText { NSApp.sendAction(#selector(NSResponder.moveToBeginningOfDocument(_:)), to: nil, from: nil) }
                else { model.goUp() }
            }
            .keyboardShortcut(.upArrow).disabled(!model.canGoUp)
        }
    }
}
