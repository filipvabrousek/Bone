import SwiftUI
import WidgetKit

@main struct WidgetSpikeApp: App {
    init() { WidgetCenter.shared.reloadAllTimelines() }
    var body: some Scene { WindowGroup { Text("Add the Bone widgets to the Home Screen.") } }
}
