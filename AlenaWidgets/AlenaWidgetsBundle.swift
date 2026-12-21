import SwiftUI
import WidgetKit

@main
struct AlenaWidgetsBundle: WidgetBundle {
    var body: some Widget {
        AlenaJobLiveActivity()
        AlenaClusterStatusWidget()
    }
}
