import SwiftUI

/// A scoped native segmented control: SwiftUI Picker ignores its title font.
/// Match the retained native-control pattern used by Activity Options without
/// changing UISegmentedControl appearance anywhere else in the app.
struct RouteFinderModeControl: UIViewRepresentable {
    private enum Segment: Int {
        case find, create, importRoute

        init(isCreating: Bool) { self = isCreating ? .create : .find }
    }

    let isCreating: Binding<Bool>
    let onImport: (() -> Void)?
    @ScaledMetric(relativeTo: .body) private var fontSize: CGFloat = 17

    func makeCoordinator() -> Coordinator { Coordinator(selection: isCreating, onImport: onImport) }
    func makeUIView(context: Context) -> UISegmentedControl {
        var titles = [
            String(localized: "route.mode.find", defaultValue: "Find"),
            String(localized: "route.mode.create", defaultValue: "Create")
        ]
        if onImport != nil { titles.append(RouteImportText.importRoute) }
        let control = UISegmentedControl(items: titles)
        control.apportionsSegmentWidthsByContent = true
        // Opaque semantic colors keep map detail out of both segment surfaces.
        control.backgroundColor = .secondarySystemBackground
        control.selectedSegmentTintColor = .label
        control.accessibilityIdentifier = "loop.route_mode"
        control.accessibilityLabel = String(localized: "record.setup.route", defaultValue: "Route")
        control.addTarget(context.coordinator, action: #selector(Coordinator.selectMode(_:)), for: .valueChanged)
        return control
    }
    func updateUIView(_ control: UISegmentedControl, context: Context) {
        context.coordinator.selection = isCreating
        context.coordinator.onImport = onImport
        let importIndex = Segment.importRoute.rawValue
        let hasImport = control.numberOfSegments > importIndex
        if onImport == nil, hasImport {
            control.removeSegment(at: importIndex, animated: false)
        } else if onImport != nil, !hasImport {
            control.insertSegment(withTitle: RouteImportText.importRoute, at: importIndex, animated: false)
        }
        if context.coordinator.fontSize != fontSize {
            context.coordinator.fontSize = fontSize
            let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
            control.setTitleTextAttributes([.font: font, .foregroundColor: UIColor.label], for: .normal)
            control.setTitleTextAttributes([.font: font, .foregroundColor: UIColor.systemBackground], for: .selected)
            control.invalidateIntrinsicContentSize()
        }
        let selected = Segment(isCreating: isCreating.wrappedValue).rawValue
        if control.selectedSegmentIndex != selected { control.selectedSegmentIndex = selected }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context: Context) -> CGSize? {
        let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        let titlesWidth = (0..<uiView.numberOfSegments).reduce(CGFloat.zero) { width, index in
            width + ((uiView.titleForSegment(at: index) ?? "") as NSString).size(withAttributes: [.font: font]).width + 24
        }
        return CGSize(width: max(uiView.intrinsicContentSize.width, ceil(titlesWidth)),
            height: max(44, ceil(font.lineHeight + 16)))
    }
    final class Coordinator: NSObject {
        var selection: Binding<Bool>
        var onImport: (() -> Void)?
        var fontSize: CGFloat?

        init(selection: Binding<Bool>, onImport: (() -> Void)?) {
            self.selection = selection
            self.onImport = onImport
        }
        @objc func selectMode(_ sender: UISegmentedControl) {
            switch Segment(rawValue: sender.selectedSegmentIndex) {
            case .find: selection.wrappedValue = false
            case .create: selection.wrappedValue = true
            case .importRoute:
                sender.selectedSegmentIndex = Segment(isCreating: selection.wrappedValue).rawValue
                onImport?()
            case nil: break
            }
        }
    }
}
