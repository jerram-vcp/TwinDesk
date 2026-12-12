import AppIntents
import SwiftUI
import WidgetKit

struct TwinDeskEntry: TimelineEntry { let date: Date }
struct TwinDeskProvider: TimelineProvider {
    func placeholder(in context: Context) -> TwinDeskEntry { TwinDeskEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (TwinDeskEntry) -> Void) {
        completion(TwinDeskEntry(date: .now))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<TwinDeskEntry>) -> Void) {
        completion(Timeline(entries: [TwinDeskEntry(date: .now)], policy: .never))
    }
}
struct TwinDeskWidgetView: View {
    let entry: TwinDeskEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "rectangle.on.rectangle")
                .font(.system(size: 29, weight: .medium))
                .foregroundStyle(.blue)
                .accessibilityHidden(true)
            Text("TwinDesk").font(.headline)
            Button(intent: TwinDeskConnectIntent()) {
                Label("Connect", systemImage: "arrow.up.forward")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open TwinDesk Connect")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { Color.blue.opacity(0.07) }
    }
}
struct TwinDeskDesktopWidget: Widget {
    let kind = "local.twindesk.controls.desktop"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TwinDeskProvider()) { entry in
            TwinDeskWidgetView(entry: entry)
        }
        .configurationDisplayName("TwinDesk")
        .description("Open the Connect screen on your MacBook.")
        .supportedFamilies([.systemSmall])
    }
}
@available(macOS 26.0, *)
struct TwinDeskConnectControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "local.twindesk.controls.connect") {
            ControlWidgetButton(action: TwinDeskConnectIntent()) {
                Label("TwinDesk", systemImage: "rectangle.on.rectangle")
            } actionLabel: { _ in
                Text("Connect")
            }
        }
        .displayName("TwinDesk")
        .description("Open the TwinDesk Connect screen.")
    }
}
@main
struct TwinDeskWidgetBundle: WidgetBundle {
    var body: some Widget {
        TwinDeskDesktopWidget()
        if #available(macOS 26.0, *) {
            TwinDeskConnectControl()
        }
    }
}
