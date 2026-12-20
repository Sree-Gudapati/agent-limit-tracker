import GaugeCore
import SwiftUI

struct MenuBarLabel: View {
    @ObservedObject var coordinator: UsageCoordinator

    private static let robot: NSImage? = {
        let url = Bundle.main.url(forResource: "robot-excited", withExtension: "svg")
            ?? Bundle.module.url(forResource: "robot-excited", withExtension: "svg")
        guard let url, let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }()

    var body: some View {
        let icon = Self.robot.map { Image(nsImage: $0) } ?? Image(systemName: "cpu")
        let title = QuotaSummary.title(for: coordinator.states)
        HStack {
            icon.renderingMode(.template)
            Text(title)
        }
        .accessibilityLabel("Gauge: \(title) remaining")
    }
}
