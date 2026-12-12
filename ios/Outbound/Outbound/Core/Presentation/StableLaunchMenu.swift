import SwiftUI
import UIKit

/// A value-only menu snapshot: callbacks never participate in menu identity.
struct StableLaunchMenuItem: Equatable {
    let id: String
    let title: String
    var symbol: String? = nil
    // Opt in to a semantic icon tint without creating images in SwiftUI bodies.
    var symbolTint: UIColor? = nil
    // Reuse one cached template image so identical snapshots retain menu identity.
    var image: UIImage? = nil
    var selected: Bool? = nil
    var disabled = false
    var inlineSection = false
    var children: [StableLaunchMenuItem] = []
    var singleSelection = false
    var returnsToParentOnSelection = false
    var subtitle: String? = nil
    var keepsMenuPresented = false
    var accessibilityIdentifier: String? = nil
    var accessibilityValue: String? = nil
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
    var returnsToParentAfterSelection = false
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
        coordinator.button = button
        coordinator.returnsToParentAfterSelection = returnsToParentAfterSelection
        button.accessibilityLabel = accessibilityLabel
        button.accessibilityValue = accessibilityValue
        button.accessibilityHint = accessibilityHint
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
        weak var button: UIButton?
        var returnsToParentAfterSelection = false
        private var visibleParentID: String?

        func refreshMenu() {
            let children: [UIMenuElement]
            if returnsToParentAfterSelection,
               let parent = items.first(where: { $0.id == visibleParentID }) {
                let back = UIAction(title: String(localized: "Back"),
                                    image: UIImage(systemName: "chevron.backward"),
                                    attributes: .keepsMenuPresented) { [weak self] _ in
                    self?.visibleParentID = nil
                    self?.refreshMenu()
                }
                children = [back] + parent.children.map(element)
            } else {
                visibleParentID = nil
                children = items.map(element)
            }
            let menu = UIMenu(options: singleSelection ? .singleSelection : [], children: children)
            if let button = button as? StableMenuButton {
                button.applyMenu(menu)
            } else {
                button?.menu = menu
                if returnsToParentAfterSelection {
                    button?.contextMenuInteraction?.updateVisibleMenu { _ in menu }
                }
            }
        }

        init(onOpen: @escaping () -> Void, onAction: @escaping (String) -> Void) {
            self.onOpen = onOpen
            self.onAction = onAction
        }

        @objc func menuOpened() {
            if returnsToParentAfterSelection {
                visibleParentID = nil
                refreshMenu()
            }
            onOpen()
        }

        func element(_ item: StableLaunchMenuItem) -> UIMenuElement {
            let image = item.image ?? item.symbol.flatMap { symbol in
                let image = UIImage(systemName: symbol)
                guard let tint = item.symbolTint else { return image }
                return image?.withTintColor(tint, renderingMode: .alwaysOriginal)
            }
            if !item.children.isEmpty {
                if returnsToParentAfterSelection {
                    let title = String.localizedStringWithFormat(String(localized: "record.setup.menu.disclosure", defaultValue: "%@ ›"), item.title)
                    let action = UIAction(title: title, image: image,
                                          identifier: UIAction.Identifier(item.id),
                                          attributes: .keepsMenuPresented) { [weak self] _ in
                        self?.visibleParentID = item.id
                        self?.refreshMenu()
                    }
                    action.accessibilityLabel = item.title
                    action.subtitle = item.subtitle
                    return action
                }
                return UIMenu(title: item.title, image: image, identifier: UIMenu.Identifier(item.id),
                              options: item.inlineSection ? .displayInline : (item.singleSelection ? .singleSelection : []), children: item.children.map(element))
            }
            let returnsToParent = returnsToParentAfterSelection && item.returnsToParentOnSelection
            let action = UIAction(title: item.title, image: image, identifier: UIAction.Identifier(item.id),
                            attributes: item.disabled ? .disabled : ((returnsToParent || item.keepsMenuPresented) ? .keepsMenuPresented : []), state: item.selected == true ? .on : .off) { [weak self] _ in
                // Leave the UIKit menu action turn before presenting a SwiftUI
                // sheet. Resolve through the latest dispatcher, never old state.
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.onAction(item.id)
                    if returnsToParent {
                        self.visibleParentID = nil
                        self.refreshMenu()
                    }
                }
            }
            action.accessibilityIdentifier = item.accessibilityIdentifier
            action.accessibilityValue = item.accessibilityValue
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
            button.preferredMenuElementOrder = preservesItemOrder ? .fixed : .automatic
            button.accessibilityLabel = accessibilityLabel
            button.accessibilityValue = accessibilityValue
            button.accessibilityIdentifier = accessibilityIdentifier
            guard coordinator.items != items else { return }
            coordinator.items = items
            coordinator.refreshMenu()
        }

    }
}

/// Replacing UIButton.menu during presentation can recreate its popup. Keep the
/// anchor and update the visible page, then install the latest snapshot on close.
private class StableMenuButton: UIButton {
    private var menuPresented = false
    private var latestMenu: UIMenu?

    func applyMenu(_ menu: UIMenu) {
        latestMenu = menu
        if menuPresented {
            contextMenuInteraction?.updateVisibleMenu { _ in menu }
        } else {
            self.menu = menu
        }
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
            self.menu = self.latestMenu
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
