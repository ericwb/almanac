import AppKit

/// Makes Edit > Cut, Copy, Paste and Delete work on the selected event.
///
/// Those menu items send their action to whatever has the keyboard, and on along
/// the responder chain, which ends at the application's delegate. So a text field
/// that is being edited still gets them first, and they only arrive here when
/// nothing nearer wants them. The items are the standard ones: this doesn't
/// replace them, it answers them.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    weak var model: AppModel?

    @objc func cut(_ sender: Any?) { perform(.cut) }
    @objc func copy(_ sender: Any?) { perform(.copy) }
    @objc func paste(_ sender: Any?) { perform(.paste) }
    @objc func delete(_ sender: Any?) { perform(.delete) }

    static func key(for action: Selector?) -> AppModel.EventKey? {
        switch action {
        case #selector(cut(_:)): .cut
        case #selector(copy(_:)): .copy
        case #selector(paste(_:)): .paste
        case #selector(delete(_:)): .delete
        default: nil
        }
    }

    /// The same rule as for the keys: only with the calendar in front, and no sheet over it.
    private func allows(_ key: AppModel.EventKey) -> Bool {
        guard let model else { return false }
        return model.keysGoToEvents(in: NSApplication.shared.keyWindow) && model.can(key)
    }

    private func perform(_ key: AppModel.EventKey) {
        if allows(key) { model?.perform(key) }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        Self.key(for: item.action).map(allows) ?? true
    }
}
