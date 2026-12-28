import AppKit

/// Loaded by the Dock itself while Almanac is kept there, so the date stays
/// right when the app isn't running. Built by scripts/build-app.sh together
/// with Sources/DockIcon.
@objc(AlmanacDockTile)
final class AlmanacDockTile: NSObject, NSDockTilePlugIn {
    private var observer: DayObserver?

    func setDockTile(_ tile: NSDockTile?) {
        observer = nil
        guard let tile else { return }       // nil means the app left the Dock
        let view = NSImageView()
        tile.contentView = view
        let draw = {
            view.image = DockIcon.image()
            tile.display()
        }
        draw()
        observer = DayObserver(draw)
    }
}
