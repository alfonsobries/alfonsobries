import SwiftUI
import WidgetKit

@main
struct AlfonsoWidgets: WidgetBundle {
    var body: some Widget {
        VPNWidget()
        ClimateWidget()
        BlockingWidget()
        VPNControl()
        ClimateOffControl()
    }
}
