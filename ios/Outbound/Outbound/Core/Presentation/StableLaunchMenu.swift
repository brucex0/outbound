import SwiftUI
import UIKit

/// A value-only menu snapshot: callbacks never participate in menu identity.
struct StableLaunchMenuItem: Equatable {
    let id: String
    let title: String
    var symbol: String? = nil
    var selected: Bool? = nil
    var children: [StableLaunchMenuItem] = []
    var singleSelection = false
}

/// Keep the same UIKit button/menu alive across the observable Today refreshes.
/// The coordinator always dispatches to the latest model, even for an open menu.
struct StableLaunchMenu: UIViewRepresentable {
    let symbol: String
    let configured: Bool
    var showsBackground = true
    var glyphSize: CGFloat = 20
    var visualDiameter: CGFloat = 44
    var verticalDots = false
    let accessibilityLabel: String
    var accessibilityValue: String = ""
    let accessibilityIdentifier: String
    let items: [StableLaunchMenuItem]
    var singleSelection = false
    var preservesItemOrder = false
    let onOpen: () -> Void
    let onAction: (String) -> Void
    @Environment(\.outboundTheme) private var theme

    func makeCoordinator() -> Coordinator { Coordinator(onOpen: onOpen, onAction: onAction) }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
        CGSize(width: 44, height: 44)
    }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.showsMenuAsPrimaryAction = true
        let fill = UIView()
        fill.tag = 1
        fill.isUserInteractionEnabled = false
        button.insertSubview(fill, at: 0)
        button.widthAnchor.constraint(equalToConstant: 44).isActive = true
        button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        button.addTarget(context.coordinator, action: #selector(Coordinator.menuOpened), for: .menuActionTriggered)
        updateUIView(button, context: context)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        let coordinator = context.coordinator
        coordinator.onOpen = onOpen
        coordinator.onAction = onAction
        button.accessibilityLabel = accessibilityLabel
        button.accessibilityValue = accessibilityValue
        button.accessibilityIdentifier = accessibilityIdentifier
        button.preferredMenuElementOrder = preservesItemOrder ? .fixed : .automatic
        let tint = configured ? UIColor(theme.actionForegroundColor) : UIColor.label
        let background = showsBackground ? (configured ? UIColor(theme.actionColor) : UIColor.systemFill) : UIColor.clear
        if button.tintColor != tint { button.tintColor = tint }
        if let fill = button.viewWithTag(1) {
            fill.frame = CGRect(x: (44 - visualDiameter) / 2, y: (44 - visualDiameter) / 2, width: visualDiameter, height: visualDiameter)
            fill.layer.cornerRadius = visualDiameter / 2
            if fill.backgroundColor != background { fill.backgroundColor = background }
        }
        if coordinator.symbol != symbol || coordinator.glyphSize != glyphSize || coordinator.verticalDots != verticalDots {
            coordinator.symbol = symbol
            coordinator.glyphSize = glyphSize
            coordinator.verticalDots = verticalDots
            let source = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: glyphSize, weight: .semibold))
            let image: UIImage?
            if verticalDots, let source {
                // Rotate the template artwork itself once. UIButton owns its
                // image-view layout and must never undo a view transform.
                let size = CGSize(width: source.size.height, height: source.size.width)
                image = UIGraphicsImageRenderer(size: size).image { context in
                    context.cgContext.translateBy(x: size.width / 2, y: size.height / 2)
                    context.cgContext.rotate(by: .pi / 2)
                    source.draw(at: CGPoint(x: -source.size.width / 2, y: -source.size.height / 2))
                }.withRenderingMode(.alwaysTemplate)
            } else { image = source }
            button.setImage(image, for: .normal)
        }
        button.imageView?.transform = .identity
        if let fill = button.viewWithTag(1) { button.sendSubviewToBack(fill) }
        guard coordinator.items != items || coordinator.singleSelection != singleSelection else { return }
        coordinator.items = items
        coordinator.singleSelection = singleSelection
        button.menu = UIMenu(options: singleSelection ? .singleSelection : [], children: items.map(coordinator.element))
    }

    final class Coordinator: NSObject {
        var onOpen: () -> Void
        var onAction: (String) -> Void
        var symbol: String?
        var glyphSize: CGFloat?
        var verticalDots = false
        var items: [StableLaunchMenuItem] = []
        var singleSelection = false

        init(onOpen: @escaping () -> Void, onAction: @escaping (String) -> Void) {
            self.onOpen = onOpen
            self.onAction = onAction
        }

        @objc func menuOpened() { onOpen() }

        func element(_ item: StableLaunchMenuItem) -> UIMenuElement {
            let image = item.symbol.flatMap { UIImage(systemName: $0) }
            if !item.children.isEmpty {
                return UIMenu(title: item.title, image: image, identifier: UIMenu.Identifier(item.id),
                              options: item.singleSelection ? .singleSelection : [], children: item.children.map(element))
            }
            return UIAction(title: item.title, image: image, identifier: UIAction.Identifier(item.id),
                            state: item.selected == true ? .on : .off) { [weak self] _ in
                // Leave the UIKit menu action turn before presenting a SwiftUI
                // sheet. Resolve through the latest dispatcher, never old state.
                DispatchQueue.main.async { [weak self] in self?.onAction(item.id) }
            }
        }
    }
}

/// Retain a native menu anchor while SwiftUI owns the text button's layout and style.
/// Only a changed value snapshot replaces the menu; refreshed callbacks stay current.
struct StableActionMenu<Label: View>: View {
    let accessibilityLabel: String
    var accessibilityValue = ""
    let items: [StableLaunchMenuItem]
    let onAction: (String) -> Void
    @ViewBuilder let label: () -> Label
    @State private var highlighted = false

    var body: some View {
        Button {} label: { label() }
            .opacity(highlighted ? 0.6 : 1)
            .accessibilityHidden(true)
            .overlay {
                Anchor(accessibilityLabel: accessibilityLabel, accessibilityValue: accessibilityValue,
                       items: items, onAction: onAction, onHighlight: { value in
                           // UIKit can reset highlighting during an enabled-state update.
                           // Publish after the representable update has finished.
                           DispatchQueue.main.async { highlighted = value }
                       })
            }
    }

    private struct Anchor: UIViewRepresentable {
        let accessibilityLabel: String
        let accessibilityValue: String
        let items: [StableLaunchMenuItem]
        let onAction: (String) -> Void
        let onHighlight: (Bool) -> Void
        @Environment(\.isEnabled) private var isEnabled

        func makeCoordinator() -> StableLaunchMenu.Coordinator {
            StableLaunchMenu.Coordinator(onOpen: {}, onAction: onAction)
        }

        func makeUIView(context: Context) -> StableMenuHighlightButton {
            let button = StableMenuHighlightButton(type: .system)
            button.showsMenuAsPrimaryAction = true
            button.isAccessibilityElement = true
            updateUIView(button, context: context)
            return button
        }

        func updateUIView(_ button: StableMenuHighlightButton, context: Context) {
            let coordinator = context.coordinator
            coordinator.onAction = onAction
            button.onHighlight = onHighlight
            button.isEnabled = isEnabled
            button.accessibilityLabel = accessibilityLabel
            button.accessibilityValue = accessibilityValue
            guard coordinator.items != items else { return }
            coordinator.items = items
            button.menu = UIMenu(children: items.map(coordinator.element))
        }

    }
}

private final class StableMenuHighlightButton: UIButton {
    var onHighlight: ((Bool) -> Void)?
    override var isHighlighted: Bool {
        didSet {
            if oldValue != isHighlighted { onHighlight?(isHighlighted) }
        }
    }
}
