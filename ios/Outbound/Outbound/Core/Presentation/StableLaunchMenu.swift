import SwiftUI
import UIKit

/// A value-only menu snapshot: callbacks never participate in menu identity.
struct StableLaunchMenuItem: Equatable {
    let id: String
    let title: String
    var symbol: String? = nil
    // Reuse one cached template image so identical snapshots retain menu identity.
    var image: UIImage? = nil
    var selected: Bool? = nil
    var disabled = false
    var inlineSection = false
    var children: [StableLaunchMenuItem] = []
    var singleSelection = false
    var subtitle: String? = nil
    var showsSubtitle = false
    var destructive = false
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
    var accessibilityHint = ""
    let accessibilityLabel: String
    var accessibilityValue: String = ""
    let accessibilityIdentifier: String
    let items: [StableLaunchMenuItem]
    var singleSelection = false
    var preservesItemOrder = false
    let onOpen: () -> Void
    let onAction: (String) -> Void
    @Environment(\.outboundTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(onOpen: onOpen, onAction: onAction) }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: StableMenuButton, context: Context) -> CGSize? {
        CGSize(width: 44, height: 44)
    }

    func makeUIView(context: Context) -> StableMenuButton {
        let button = StableMenuButton(type: .system)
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

    func updateUIView(_ button: StableMenuButton, context: Context) {
        let coordinator = context.coordinator
        coordinator.onOpen = onOpen
        coordinator.onAction = onAction
        coordinator.button = button
        button.isEnabled = isEnabled
        button.accessibilityLabel = accessibilityLabel
        button.accessibilityValue = accessibilityValue
        button.accessibilityHint = accessibilityHint
        button.accessibilityIdentifier = accessibilityIdentifier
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
        guard coordinator.items != items || coordinator.singleSelection != singleSelection || coordinator.preservesItemOrder != preservesItemOrder else { return }
        coordinator.items = items
        coordinator.singleSelection = singleSelection
        coordinator.preservesItemOrder = preservesItemOrder
        coordinator.refreshMenu()
    }

    final class Coordinator: NSObject {
        var onOpen: () -> Void
        var onAction: (String) -> Void
        var symbol: String?
        var glyphSize: CGFloat?
        var verticalDots = false
        var items: [StableLaunchMenuItem] = []
        var singleSelection = false
        weak var button: StableMenuButton?
        var preservesItemOrder = false

        func refreshMenu() {
            let menu = UIMenu(options: singleSelection ? .singleSelection : [], children: items.map(element))
            button?.applyMenu(menu, order: preservesItemOrder ? .fixed : .automatic)
        }

        // A visible snapshot may contain a now-removed or disabled action. Resolve
        // its stable identity against current data again at dispatch time.
        private func isEnabledAction(_ id: String, in items: [StableLaunchMenuItem]) -> Bool {
            for item in items where !item.disabled {
                if item.children.isEmpty, item.id == id { return true }
                if isEnabledAction(id, in: item.children) { return true }
            }
            return false
        }

        init(onOpen: @escaping () -> Void, onAction: @escaping (String) -> Void) {
            self.onOpen = onOpen
            self.onAction = onAction
        }

        @objc func menuOpened() {
            onOpen()
        }

        func element(_ item: StableLaunchMenuItem) -> UIMenuElement {
            let image = item.image ?? item.symbol.flatMap { UIImage(systemName: $0) }
            if !item.children.isEmpty {
                return UIMenu(title: item.title, image: image, identifier: UIMenu.Identifier(item.id),
                              options: item.inlineSection ? .displayInline : (item.singleSelection ? .singleSelection : []), children: item.children.map(element))
            }
            var attributes: UIMenuElement.Attributes = item.disabled ? .disabled : []
            if item.destructive { attributes.insert(.destructive) }
            let action = UIAction(title: item.title, image: image, identifier: UIAction.Identifier(item.id),
                            attributes: attributes, state: item.selected == true ? .on : .off) { [weak self] _ in
                // Leave the UIKit menu action turn before presenting a SwiftUI
                // sheet. Resolve through the latest dispatcher, never old state.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.button?.isEnabled == true,
                          self.isEnabledAction(item.id, in: self.items) else { return }
                    self.onAction(item.id)
                }
            }
            if item.showsSubtitle { action.subtitle = item.subtitle }
            return action
        }
    }
}

/// Retain a native menu anchor while SwiftUI owns the text button's layout and style.
/// Only a changed value snapshot replaces the menu; refreshed callbacks stay current.
struct StableActionMenu<Label: View>: View {
    let accessibilityLabel: String
    var accessibilityValue = ""
    var accessibilityIdentifier = ""
    var onOpen: () -> Void = {}
    var preservesItemOrder = false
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
                       accessibilityIdentifier: accessibilityIdentifier, onOpen: onOpen,
                       preservesItemOrder: preservesItemOrder, items: items, onAction: onAction, onHighlight: { value in
                           // UIKit can reset highlighting during an enabled-state update.
                           // Publish after the representable update has finished.
                           DispatchQueue.main.async { highlighted = value }
                       })
            }
    }

    private struct Anchor: UIViewRepresentable {
        let accessibilityLabel: String
        let accessibilityValue: String
        let accessibilityIdentifier: String
        let onOpen: () -> Void
        let preservesItemOrder: Bool
        let items: [StableLaunchMenuItem]
        let onAction: (String) -> Void
        let onHighlight: (Bool) -> Void
        @Environment(\.isEnabled) private var isEnabled

        func makeCoordinator() -> StableLaunchMenu.Coordinator {
            StableLaunchMenu.Coordinator(onOpen: onOpen, onAction: onAction)
        }

        func makeUIView(context: Context) -> StableMenuHighlightButton {
            let button = StableMenuHighlightButton(type: .system)
            button.showsMenuAsPrimaryAction = true
            button.isAccessibilityElement = true
            button.addTarget(context.coordinator, action: #selector(StableLaunchMenu.Coordinator.menuOpened), for: .menuActionTriggered)
            updateUIView(button, context: context)
            return button
        }

        func updateUIView(_ button: StableMenuHighlightButton, context: Context) {
            let coordinator = context.coordinator
            coordinator.onAction = onAction
            coordinator.onOpen = onOpen
            coordinator.button = button
            button.onHighlight = onHighlight
            button.isEnabled = isEnabled
            button.accessibilityLabel = accessibilityLabel
            button.accessibilityValue = accessibilityValue
            button.accessibilityIdentifier = accessibilityIdentifier
            guard coordinator.items != items || coordinator.preservesItemOrder != preservesItemOrder else { return }
            coordinator.items = items
            coordinator.preservesItemOrder = preservesItemOrder
            coordinator.refreshMenu()
        }

    }
}

/// Replacing UIButton.menu during presentation can recreate its popup. Keep the
/// installed snapshot frozen until dismissal; only the latest pending snapshot
/// is installed for the next opening. Interactive selection uses a popover instead.
class StableMenuButton: UIButton {
    private var menuPresented = false
    private var latestMenu: UIMenu?
    private var latestOrder: UIContextMenuConfiguration.ElementOrder = .automatic

    func applyMenu(_ menu: UIMenu, order: UIContextMenuConfiguration.ElementOrder) {
        latestMenu = menu
        latestOrder = order
        guard !menuPresented else { return }
        preferredMenuElementOrder = order
        self.menu = menu
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                        willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                        animator: (any UIContextMenuInteractionAnimating)?) {
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        menuPresented = true
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                        willEndFor configuration: UIContextMenuConfiguration,
                                        animator: (any UIContextMenuInteractionAnimating)?) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        let finish: () -> Void = { [weak self] in
            guard let self else { return }
            self.menuPresented = false
            if self.menu !== self.latestMenu {
                self.preferredMenuElementOrder = self.latestOrder
                self.menu = self.latestMenu
            }
        }
        if let animator { animator.addCompletion(finish) } else { finish() }
    }
}

private final class StableMenuHighlightButton: StableMenuButton {
    var onHighlight: ((Bool) -> Void)?
    override var isHighlighted: Bool {
        didSet {
            if oldValue != isHighlighted { onHighlight?(isHighlighted) }
        }
    }
}
