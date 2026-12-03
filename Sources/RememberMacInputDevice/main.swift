import AppKit

let app = NSApplication.shared
let controller = AppController()  // NSApplication holds its delegate weakly
app.delegate = controller
app.setActivationPolicy(.accessory)  // menu bar only, no Dock icon
app.run()
