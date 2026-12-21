import ActivityKit
import SwiftUI
import WidgetKit

// Draws Echo's reply Live Activity on the Lock Screen and in the Dynamic
// Island. The app starts and updates it (see ReplyActivityBridge in
// Runner/AppDelegate.swift). Setup steps: ios/EchoLiveActivity/README.md.

// Must match the struct in Runner/AppDelegate.swift exactly: ActivityKit
// pairs them by name.
struct EchoReplyAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable {
    var step: String
    var body: String
    var progress: Double
  }

  var chatId: String
  var title: String
}

private let brand = Color(red: 0x2F / 255, green: 0x8C / 255, blue: 0xFF / 255)
private let brandLight = Color(red: 0x5A / 255, green: 0xC8 / 255, blue: 0xFA / 255)
private let green = Color(red: 0x34 / 255, green: 0xC7 / 255, blue: 0x59 / 255)

private extension EchoReplyAttributes.ContentState {
  var symbol: String {
    switch step {
    case "writing": return "text.bubble.fill"
    case "paused": return "pause.circle.fill"
    case "ready": return "checkmark.circle.fill"
    default: return "sparkles"
    }
  }

  var tint: Color {
    switch step {
    case "ready": return green
    case "paused": return .orange
    case "writing": return brand
    default: return brandLight
    }
  }

  var label: String {
    switch step {
    case "writing": return "Writing"
    case "paused": return "Paused"
    case "ready": return "Ready"
    default: return "Thinking"
    }
  }
}

private struct StepIcon: View {
  let state: EchoReplyAttributes.ContentState

  var body: some View {
    if #available(iOS 17.0, *) {
      Image(systemName: state.symbol)
        .foregroundStyle(state.tint)
        .symbolEffect(.pulse, isActive: state.step == "thinking")
    } else {
      Image(systemName: state.symbol).foregroundStyle(state.tint)
    }
  }
}

private struct StepBar: View {
  let state: EchoReplyAttributes.ContentState

  var body: some View {
    ProgressView(value: min(max(state.progress, 0), 1))
      .tint(LinearGradient(colors: [brandLight, state.tint], startPoint: .leading, endPoint: .trailing))
  }
}

struct EchoLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: EchoReplyAttributes.self) { context in
      // Lock Screen and banner.
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          StepIcon(state: context.state).font(.title3)
          Text(context.attributes.title).font(.headline).lineLimit(1)
          Spacer()
          Text(context.state.label).font(.subheadline.weight(.semibold))
            .foregroundStyle(context.state.tint)
        }
        Text(context.state.body).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
        StepBar(state: context.state)
      }
      .padding(16)
      .activityBackgroundTint(nil)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          StepIcon(state: context.state).font(.title2)
        }
        DynamicIslandExpandedRegion(.trailing) {
          Text(context.state.label).font(.caption.weight(.semibold))
            .foregroundStyle(context.state.tint)
        }
        DynamicIslandExpandedRegion(.center) {
          Text(context.attributes.title).font(.headline).lineLimit(1)
        }
        DynamicIslandExpandedRegion(.bottom) {
          VStack(alignment: .leading, spacing: 6) {
            Text(context.state.body).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            StepBar(state: context.state)
          }
        }
      } compactLeading: {
        StepIcon(state: context.state)
      } compactTrailing: {
        Text(context.state.label).font(.caption2.weight(.semibold))
          .foregroundStyle(context.state.tint)
      } minimal: {
        StepIcon(state: context.state)
      }
      .keylineTint(context.state.tint)
    }
  }
}

@main
struct EchoLiveActivityBundle: WidgetBundle {
  var body: some Widget {
    EchoLiveActivity()
  }
}
