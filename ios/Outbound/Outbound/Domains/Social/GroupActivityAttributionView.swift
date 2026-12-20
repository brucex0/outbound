import SwiftUI

struct GroupActivityAttribution: Codable, Sendable, Equatable {
    struct Participant: Codable, Sendable, Equatable {
        let person: TogetherPersonDTO
        let attendanceMode: String?
    }
    let id: String?
    let title: String?
    let groupName: String?
    let participants: [Participant]
}

struct GroupActivityAttributionView: View {
    enum Presentation {
        case standard
        case subtitle
    }

    var eventID: String? = nil
    let activityType: String
    var attribution: GroupActivityAttribution? = nil
    var presentation: Presentation = .standard
    var onOpenFailure: (() -> Void)? = nil
    @Environment(\.socialDestinationAction) private var destinationAction
    @EnvironmentObject private var appNavigationStore: AppNavigationStore
    @EnvironmentObject private var authStore: AuthStore
    @State private var navigationFailed = false
    @State private var resolved: GroupActivityAttribution?

    private var context: GroupActivityAttribution? { resolved ?? attribution }
    private var companionText: String? {
        guard let context, !context.participants.isEmpty else { return nil }
        let people = context.participants
        let isRunSubtitle = presentation == .subtitle && (activityType == "running" || activityType == "trail_running")
        let previewNames = people.prefix(2).map { participant in
            let displayName = participant.person.displayName
            guard isRunSubtitle else { return displayName }
            return displayName.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? displayName
        }
        var names = previewNames.joined(separator: ", ")
        if people.count > 2 { names += " +\(people.count - 2)" }
        if isRunSubtitle {
            return String(format: String(localized: "group.activity.run_with", table: "GroupActivity"), names)
        }
        if people.contains(where: { $0.attendanceMode != "in_person" }) {
            return String(format: String(localized: "group.activity.joined_with", table: "GroupActivity"), names)
        }
        let key: String.LocalizationValue = switch activityType {
        case "running", "trail_running": "group.activity.ran_with"
        case "walking": "group.activity.walked_with"
        case "hiking": "group.activity.hiked_with"
        case "cycling": "group.activity.rode_with"
        case "swimming": "group.activity.swam_with"
        default: "group.activity.worked_out_with"
        }
        return String(format: String(localized: key, table: "GroupActivity"), names)
    }

    var body: some View {
        Group {
            if presentation == .subtitle {
                if context?.id != nil || eventID != nil {
                    Button(action: openEvent) {
                        subtitle.outboundTapTarget()
                    }
                    .buttonStyle(.plain)
                } else {
                    subtitle
                }
            } else {
                standardAttribution
                    .accessibilityAddTraits(context?.id != nil || eventID != nil ? .isButton : [])
                    .contentShape(Rectangle())
                    .onTapGesture(perform: openEvent)
            }
        }
        .overlay(alignment: .bottom) {
            if navigationFailed {
                Text(String(localized: "group.activity.open_error", table: "GroupActivity"))
                    .font(.caption).padding(10)
                    .background(.regularMaterial, in: Capsule())
            }
        }
        .task(id: eventID) {
            guard let eventID else { return }
            do {
                let detail = try await APIClient.shared.fetchActivityEvent(id: eventID)
                resolved = GroupActivityAttribution(id: detail.id, title: detail.title, groupName: detail.group?.name,
                    participants: (detail.participants ?? []).filter { $0.startedAt != nil && $0.person.id != authStore.user?.id }.map {
                        .init(person: $0.person, attendanceMode: $0.attendanceMode)
                    })
            } catch {
                if Task.isCancelled { return }
                ActivityDiagnosticLog.error(.persistence, "Group activity attribution fetch failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            }
        }
    }

    private var subtitle: some View {
        Label(companionText ?? String(localized: "group.activity.label", table: "GroupActivity"),
              systemImage: "person.2.fill")
            .outboundTextStyle(.supporting)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var standardAttribution: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label {
                Text(context?.groupName.map { String(format: String(localized: "group.activity.named", table: "GroupActivity"), $0) }
                     ?? String(localized: "group.activity.label", table: "GroupActivity"))
            } icon: { Image(systemName: "person.2.fill") }
            .font(.caption.weight(.semibold))
            if let title = context?.title { Text(title).font(.caption) }
            if let companionText { Text(companionText).font(.caption).foregroundStyle(.secondary) }
        }
        .foregroundStyle(OutboundPalette.companion)
    }

    private func openEvent() {
        guard let id = context?.id ?? eventID else { return }
        Task {
            do {
                let detail = try await APIClient.shared.fetchActivityEvent(id: id)
                let event = detail.activityEvent
                if let destinationAction { destinationAction(.plannedActivity(event, entrySource: "activity_detail")) }
                else { appNavigationStore.openSharedDestination(.plannedActivity(event, entrySource: "activity_detail")) }
            } catch {
                if Task.isCancelled { return }
                ActivityDiagnosticLog.error(.persistence, "Group activity navigation failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                if let onOpenFailure {
                    onOpenFailure()
                    return
                }
                navigationFailed = true
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                navigationFailed = false
            }
        }
    }
}

struct GroupActivityPresenceView: View {
    @Environment(\.analyticsManager) private var analyticsManager
    let eventID: String
    var title: String? = nil
    var isSharingLiveMap = false
    var isLiveMapBusy = false
    var onToggleLiveMap: (() -> Void)? = nil
    var onParticipantsLoaded: (([ActivityEventParticipantDTO]) -> Void)? = nil
    var onSelectParticipant: ((ActivityEventParticipantDTO) -> Void)? = nil
    var showsParticipantRoster = true
    var onEventLoaded: ((ActivityEventDetailDTO) -> Void)? = nil
    @State private var participants: [ActivityEventParticipantDTO] = []
    @State private var isExpanded = false
    @State private var hasTrackedPresence = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { isExpanded.toggle() } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Label(title ?? String(localized: "group.activity.label", table: "GroupActivity"), systemImage: "person.2.fill")
                            .font(.subheadline.weight(.semibold))
                        Text(String(format: String(localized: "group.activity.counts", table: "GroupActivity"),
                                    participants.filter { $0.status == "going" }.count, participants.filter { $0.startedAt != nil }.count,
                                    participants.filter { $0.outcome == "completed" || $0.outcome == "no_recording" }.count))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("live.group.activity")
            .accessibilityValue(isExpanded ? "1" : "0")
            if isExpanded {
                if showsParticipantRoster {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(participants) { participant in
                            participantRow(participant)
                                .accessibilityIdentifier("live.group.activity.participant.\(participant.id)")
                        }
                    }
                }
                .frame(maxHeight: 180)
                }
                if let onToggleLiveMap {
                    Toggle(String(localized: "group.activity.share_location", table: "GroupActivity"),
                           isOn: Binding(get: { isSharingLiveMap }, set: { if $0 != isSharingLiveMap { onToggleLiveMap() } }))
                        .accessibilityIdentifier("live.group.shareLocation")
                        .font(.caption.weight(.semibold))
                        .disabled(isLiveMapBusy)
                }
            }
        }
        .task(id: eventID) {
            while !Task.isCancelled {
                do {
                    let detail = try await APIClient.shared.fetchActivityEvent(id: eventID)
                    participants = (detail.participants ?? []).filter { $0.person.isGuest != true }
                    onEventLoaded?(detail)
                    onParticipantsLoaded?(participants)
                    if !hasTrackedPresence {
                        hasTrackedPresence = true
                        await analyticsManager?.track(.init(.groupActivityPresenceViewed, properties: [
                            .participantCountBucket: .string(ProductAnalyticsBucket.count(participants.count))
                        ]))
                    }
                } catch {
                    if Task.isCancelled || (error as NSError).code == NSURLErrorCancelled { return }
                    ActivityDiagnosticLog.error(.persistence, "Group activity presence fetch failed error=\(ActivityDiagnosticLog.errorCategory(error)) code=\((error as NSError).code)")
                }
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            }
        }
    }

    private func participantRow(_ participant: ActivityEventParticipantDTO) -> some View {
        HStack {
            SocialProfileAvatar(person: participant.person, entrySource: "group_activity_participants")
            if let onSelectParticipant {
                Button { onSelectParticipant(participant) } label: {
                    participantDetails(participant).outboundTapTarget()
                }.buttonStyle(.plain)
            } else {
                participantDetails(participant)
            }
        }
        .font(.caption)
        .contentShape(Rectangle())
    }

    private func participantDetails(_ participant: ActivityEventParticipantDTO) -> some View {
        HStack {
            Text(participant.person.displayName)
            Spacer()
            Text(status(participant)).foregroundStyle(.secondary)
        }
    }

    private func status(_ participant: ActivityEventParticipantDTO) -> String {
        if participant.outcome == "completed" || participant.outcome == "no_recording" {
            return String(localized: "group.activity.finished", table: "GroupActivity")
        }
        if participant.isRecording == true { return String(localized: "group.activity.recording", table: "GroupActivity") }
        return participant.startedAt != nil
            ? String(localized: "group.activity.started", table: "GroupActivity")
            : String(localized: "group.activity.not_started", table: "GroupActivity")
    }
}
