import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// Varsayılan: Dock simgesi gizli (yalnız menü çubuğu simgesiyle çalışır), efeTrack gibi.
app.setActivationPolicy(Prefs.shared.showDock ? .regular : .accessory)
app.run()
