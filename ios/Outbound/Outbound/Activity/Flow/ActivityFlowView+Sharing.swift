import SwiftUI
import PhotosUI
import CoreLocation
import MapKit

extension ActivityFlowView {
    var sessionOptionsCard: some View {
        DisclosureGroup(isExpanded: binding(\.setup.isSessionOptionsExpanded)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                setupOptionButton(
                    title: String(localized: "record.setup.cheer_me_on", defaultValue: "Cheer me on"),
                    subtitle: model.dependencies.liveShareStore.isArmedForNextActivity ? (model.dependencies.liveShareStore.selectedConnections.first?.person.displayName ?? String(localized: "common.on", defaultValue: "On")) : String(localized: "common.off", defaultValue: "Off"),
                    systemImage: model.dependencies.liveShareStore.isArmedForNextActivity ? "waveform.circle.fill" : "waveform.circle",
                    isSelected: model.dependencies.liveShareStore.isArmedForNextActivity
                ) {
                    model.setup.showsTrustedContacts = true
                }
                .accessibilityLabel(model.dependencies.liveShareStore.invitationLabel)

                setupOptionButton(
                    title: String(localized: "record.setup.treadmill", defaultValue: "Treadmill"),
                    subtitle: model.setup.isIndoorSession
                        ? String(localized: "record.setup.indoor", defaultValue: "Indoor")
                        : String(localized: "record.setup.outdoor", defaultValue: "Outdoor"),
                    systemImage: "figure.run.treadmill",
                    isSelected: model.setup.isIndoorSession
                ) {
                    model.setup.isIndoorSession.toggle()
                }
                .accessibilityLabel(String(localized: "record.setup.treadmill", defaultValue: "Treadmill"))
                .accessibilityValue(model.setup.isIndoorSession
                    ? String(localized: "common.on", defaultValue: "On")
                    : String(localized: "common.off", defaultValue: "Off"))
                }

                Divider()

                gearSetupMenu

            if model.dependencies.liveShareStore.isArmedForNextActivity {
                Label(
                    model.dependencies.liveShareStore.invitationLabel,
                    systemImage: "person.crop.circle.badge.checkmark"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            }
            if let message = model.dependencies.liveShareStore.lastErrorMessage {
                Text(message)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }
                Divider()
                liveGroupSetup
            }
            .padding(.top, 12)
        } label: {
            compactSetupLabel(
                title: String(localized: "record.setup.run_options", defaultValue: "Run options"),
                value: model.setup.sessionOptionsSummary,
                systemImage: "slider.horizontal.3"
            )
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: model.startSetupCardCornerRadius, style: .continuous))
    }

    var usesDirectGroupSetup: Bool {
        !((model.setup.plannedIntent?.activityEvent != nil || model.dependencies.liveGroupStore.activeSession?.isActive == true)
            && !model.dependencies.liveGroupStore.isDirectInviteEvent)
    }

    var groupRunSetupSheet: some View {
        Group {
            if !usesDirectGroupSetup {
                ScrollView { liveGroupSetup.padding(OutboundSpacing.screen) }
            } else {
                LiveGroupDirectInviteView(store: model.dependencies.liveGroupStore, intent: model.setup.plannedIntent)
            }
        }
    }

    var liveGroupSetup: some View {
        LiveGroupLobbyView(
            store: model.dependencies.liveGroupStore,
            intent: model.setup.plannedIntent,
            isSubmittingInvite: $isGroupInviteSubmitting
        )
    }

    func setupOptionButton(
        title: String,
        subtitle: String,
        systemImage: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.headline)
                    .foregroundStyle(isSelected ? .white : .orange)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isSelected ? .white : .primary)
                    Text(subtitle)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(isSelected ? .white.opacity(0.82) : .secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 54)
            .background(isSelected ? Color.orange : Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    var gearSetupMenu: some View {
        if model.dependencies.gearStore.activeShoes.isEmpty {
            Button {
                model.openAddShoe()
            } label: {
                compactSetupLabel(title: "Shoes", value: "Add shoes", systemImage: "shoeprints.fill")
            }
            .buttonStyle(.plain)
        } else {
            StableActionMenu(
                accessibilityLabel: String(localized: "record.shoes.change", defaultValue: "Change shoes"),
                preservesItemOrder: true, items: sessionShoeMenuItems, onAction: performSessionShoeMenuAction
            ) {
                compactSetupLabel(title: "Shoes", value: model.setup.selectedSessionShoe?.displayName ?? "None", systemImage: "shoeprints.fill")
            }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "record.shoes.change", defaultValue: "Change shoes"))
        }
    }

    var sessionShoeMenuItems: [StableLaunchMenuItem] {
        [
            .init(id: "shoes", title: "", inlineSection: true, children: model.setup.sessionShoeMenuItems.map { shoe in
                .init(id: shoe.id.uuidString, title: shoe.displayName, selected: shoe.id == model.setup.selectedSessionShoe?.id)
            }),
            .init(id: "new", title: "", inlineSection: true, children: [
                .init(id: "new-shoe", title: String(localized: "record.shoes.new", defaultValue: "New Shoe"), symbol: "plus")
            ])
        ]
    }

    func performSessionShoeMenuAction(_ action: String) {
        if action == "new-shoe" { model.openAddShoe() }
        else if let shoe = model.setup.sessionShoeMenuItems.first(where: { $0.id.uuidString == action }) {
            model.setup.selectedSessionShoeID = shoe.id
            model.track(.init(.shoeSelected, properties: [.selectionType: .string("active_shoe")]))
        }
    }
}
