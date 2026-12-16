import SwiftUI
import WidgetKit

/// WidgetKit extension entry point exporting both the Dynamic Island / Lock Screen
/// Live Activity and the iOS 18 Control Center background voice session toggle.
@main
struct VoicePiWidgetBundle: WidgetBundle {
    var body: some Widget {
        VoicePiLiveActivityWidget()
        VoicePiSessionControlWidget()
    }
}
