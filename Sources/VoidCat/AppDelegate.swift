import AppKit
import VoidCatCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: VoidStore!
    private var panelController: EdgePanelController!
    private var menuBarController: MenuBarController!
    private var screenshotWatcher: ScreenshotWatcher!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let store = VoidStore()
        self.store = store

        let panelController = EdgePanelController(store: store)
        self.panelController = panelController

        let menuBarController = MenuBarController(store: store)
        self.menuBarController = menuBarController

        let watcher = ScreenshotWatcher { [weak store] url in
            store?.swallowFiles([url], silentIfDuplicate: true)
        }
        self.screenshotWatcher = watcher
        watcher.updateEnabled(store.settings.autoCatchScreenshots)

        store.onSettingsChanged = { [weak watcher] newSettings in
            watcher?.updateEnabled(newSettings.autoCatchScreenshots)
        }

        panelController.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        screenshotWatcher?.stop()
    }
}
