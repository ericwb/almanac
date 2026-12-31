import SwiftUI

@main
struct AlmanacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Almanac", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 860, minHeight: 560)
                .background(WindowFrameSaver(name: "mainWindowFrame"))
                .task {
                    delegate.model = model
                    await model.start()
                }
        }
        .defaultSize(width: 1240, height: 820)
        // Always open the calendar, even if restored state says no windows were open.
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Event") { model.newEvent() }.keyboardShortcut("n")
                    .disabled(model.events.writableCalendars.isEmpty)
            }
            // Cut, Copy, Paste and Delete are the standard items: see AppDelegate.
            CommandGroup(after: .pasteboard) {
                Button("Duplicate") {
                    if model.keysGoToEvents(in: NSApp.keyWindow) { model.perform(.duplicate) }
                }
                .keyboardShortcut("d")
                .disabled(!model.can(.duplicate))
                Divider()
                Button("Edit Event…") {
                    if model.keysGoToEvents(in: NSApp.keyWindow) { model.perform(.edit) }
                }
                .keyboardShortcut("e")
                .disabled(!model.can(.edit))
                Button("Get Info") {
                    if model.keysGoToEvents(in: NSApp.keyWindow) { model.perform(.info) }
                }
                .keyboardShortcut("i")
                .disabled(model.highlightedEvent == nil)
            }
            CommandGroup(after: .textEditing) {
                Button("Find…") { model.startSearch() }.keyboardShortcut("f")
            }
            CommandGroup(before: .sidebar) {
                ForEach(Array(ViewMode.allCases.enumerated()), id: \.element) { i, m in
                    Button("By \(m.rawValue)") { model.mode = m }
                        .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                }
                Divider()
                Button("Go to Today") { model.go(to: .now) }.keyboardShortcut("t")
                Button("Next") { model.step(1) }.keyboardShortcut(.rightArrow)
                Button("Previous") { model.step(-1) }.keyboardShortcut(.leftArrow)
                Divider()
                Button("Refresh Weather") { Task { await model.weather.refresh() } }.keyboardShortcut("r")
                Button("Weather Location…") { model.showsPlacePicker = true }
                Divider()
            }
        }

        Settings { SettingsView().environment(model) }
    }
}
