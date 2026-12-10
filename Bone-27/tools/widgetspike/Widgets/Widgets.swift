//  Three identical widgets with a clear container background (an opaque one is drawn
//  over the glass). Only the background style Bone sets on their descriptors differs.

import SwiftUI
import WidgetKit
#if DEBUG
import Bone
#endif

@main struct Widgets: WidgetBundle {
    init() {
        #if DEBUG
        BoneWidget.background(["ClearWidget": .clear, "BlurWidget": .blurred])
        #endif
    }
    var body: some Widget {
        PlainWidget()
        ClearWidget()
        BlurWidget()
    }
}

struct Entry: TimelineEntry { let date = Date() }

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry() }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry()], policy: .never))
    }
}

struct Face: View {
    let name: String
    var body: some View {
        Text(name).font(.title2.bold())
            .containerBackground(for: .widget) { Color.clear }
    }
}

struct PlainWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PlainWidget", provider: Provider()) { _ in Face(name: "Plain") }
            .configurationDisplayName("Plain").supportedFamilies([.systemSmall])
    }
}
struct ClearWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ClearWidget", provider: Provider()) { _ in Face(name: "Clear") }
            .configurationDisplayName("Clear").supportedFamilies([.systemSmall])
    }
}
struct BlurWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BlurWidget", provider: Provider()) { _ in Face(name: "Blur") }
            .configurationDisplayName("Blur").supportedFamilies([.systemSmall])
    }
}
