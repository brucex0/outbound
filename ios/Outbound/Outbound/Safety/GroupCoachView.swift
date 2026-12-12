import MapKit
import SwiftUI

struct GroupCoachView: View {
    let eventID: String
    let title: String
    let entrySource: String
    @Environment(\.analyticsManager) private var analyticsManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var coach = GroupCoachStore.shared
    @ObservedObject private var voice: LiveVoiceMessageStore
    @State private var position: MapCameraPosition = .automatic
    @State private var selectedID: String?
    @State private var followsSelection = false
    @State private var hasFittedInitialGroup = false
    @State private var showsOverview = false
    @State private var overviewMapInset: CGFloat?
    private var snapshot: GroupCoachSnapshot? { coach.snapshot?.activityEventId == eventID ? coach.snapshot : nil }

    init(eventID: String, title: String, entrySource: String = "event") {
        self.eventID = eventID; self.title = title; self.entrySource = entrySource
        self.voice = GroupCoachStore.shared.voice(for: eventID)
    }
    static var isFixtureLaunch: Bool {
#if DEBUG && targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("-OutboundDebugCoach")
#else
        false
#endif
    }
    private var isFixture: Bool { Self.isFixtureLaunch }

    var body: some View {
        NavigationStack {
          GeometryReader { geometry in
            Map(position: $position) {
                ForEach(snapshot?.participants ?? []) { person in
                    if let coordinate = person.mapParticipant.coordinate {
                        Annotation(person.displayName, coordinate: coordinate) {
                            Button { select(person) } label: {
                                SocialAvatar(name: person.displayName, avatarURL: nil, size: 34)
                                    .opacity(person.mapParticipant.isFresh ? 1 : 0.55)
                                    .padding(3).background(.regularMaterial, in: Circle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .safeAreaPadding(.bottom, overviewMapInset ?? GroupCoachSheet.collapsedHeight(for: dynamicTypeSize))
            .onMapCameraChange { _ in if position.positionedByUser { followsSelection = false } }
            .sheet(isPresented: $showsOverview) {
                GroupCoachSheet(eventID: eventID, coach: coach, voice: voice, selectedID: $selectedID,
                                onSelect: select, onFit: fitGroup,
                                onMapInsetChange: { overviewMapInset = $0 })
            }
            .overlay(alignment: .topLeading) {
                Text(title).font(.headline).padding(OutboundSpacing.standard)
                    .background(.regularMaterial, in: Capsule()).padding()
            }
            .connectionsToolbar()
            .navigationTitle(String(localized: "coach.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(String(localized: "coach.close")) { dismiss() } } }
            .background {
                if !isFixture { LiveVoiceControls(store: voice, contexts: [.init(kind: "group", id: eventID)], showsContent: false, coachMode: true) }
            }
            .task {
                showsOverview = true
#if DEBUG
                if isFixture {
                    coach.seedCoachFixture(); voice.seedCoachFixture()
                    if ProcessInfo.processInfo.arguments.contains("-CoachFixtureFocus"), let person = snapshot?.participants.first { select(person) }
                    return
                }
#endif
                await analyticsManager?.track(.init(.featureExposed, properties: [.feature: .string("group_coach_view"), .result: .string("opened"), .sourceType: .string(entrySource)]))
                voice.setCoachPresentation(true); voice.setForeground(true)
                while !Task.isCancelled {
                    if scenePhase == .active { await coach.refresh(eventID: eventID) }
                    if coach.terminal { break }
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                }
            }
            .task {
                guard !isFixture else { return }
                while !Task.isCancelled {
                    coach.expire(eventID: eventID)
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                }
            }
            .onChange(of: snapshot?.serverTime) { _, _ in
                if followsSelection, let person = snapshot?.participants.first(where: { $0.userId == selectedID }) { follow(person) }
                else if !hasFittedInitialGroup, snapshot?.participants.contains(where: { $0.mapParticipant.coordinate != nil }) == true { fitGroup() }
            }
            .onChange(of: scenePhase) { _, phase in
                guard !isFixture else { return }
                voice.setForeground(phase == .active)
                if phase == .active { Task { await coach.refresh(eventID: eventID) } }
            }
            .onDisappear { voice.suspendEvent() }
          }
        }
    }
    private func select(_ person: GroupCoachParticipant) {
        guard !voice.busy else { return }
        voice.clearOutgoing(); selectedID = person.userId; followsSelection = true
        follow(person)
    }
    private func follow(_ person: GroupCoachParticipant) {
        if let coordinate = person.mapParticipant.coordinate {
            position = .region(.init(center: coordinate, latitudinalMeters: 600, longitudinalMeters: 600))
        }
    }
    private func fitGroup() {
        guard !voice.busy else { return }
        voice.clearOutgoing(); selectedID = nil; followsSelection = false; hasFittedInitialGroup = true
        position = .automatic
    }
}

/// Native sheet keeps the map interactive while collapsed; the expanded roster and
/// voice composer share the same observed state, with no recording controls.
struct GroupCoachSheet: View {
    static let minimizedHeight: CGFloat = 64
    static let collapsedHeight: CGFloat = 220
    static func collapsedHeight(for size: DynamicTypeSize) -> CGFloat {
        size.isAccessibilitySize ? 360 : collapsedHeight
    }
    let eventID: String
    @ObservedObject var coach: GroupCoachStore
    @ObservedObject var voice: LiveVoiceMessageStore
    @Binding var selectedID: String?
    let onSelect: (GroupCoachParticipant) -> Void
    let onFit: () -> Void
    var onMapInsetChange: (CGFloat) -> Void = { _ in }
    @Environment(\.analyticsManager) private var analyticsManager
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var detent: PresentationDetent = .height(collapsedHeight)

    private var collapsedDetent: PresentationDetent { .height(Self.collapsedHeight(for: dynamicTypeSize)) }
    private var minimizedDetent: PresentationDetent { .height(Self.minimizedHeight) }
    private var isMinimized: Bool { detent == minimizedDetent }
    private var isExpanded: Bool { detent == .large }
    private var mapInset: CGFloat { isMinimized ? Self.minimizedHeight : Self.collapsedHeight(for: dynamicTypeSize) }
    var body: some View {
        VStack(spacing: 0) {
            if isMinimized {
                Button { detent = collapsedDetent } label: {
                    Image(systemName: "chevron.up")
                        .font(.headline)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .frame(maxWidth: .infinity)
                        .outboundTapTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "coach.restore"))
                .accessibilityIdentifier("coach.overview.restore")
            } else {
                VStack(spacing: OutboundSpacing.compact) {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                            overviewHeading
                            HStack { fitButton; minimizeButton }
                        }
                    } else {
                        HStack {
                            overviewHeading
                            Spacer(minLength: 0)
                            fitButton
                            minimizeButton
                        }
                    }
                    GroupCoachDrawer(eventID: eventID, coach: coach, voice: voice,
                                     selectedID: $selectedID, onSelect: onSelect, onFit: onFit,
                                     expanded: isExpanded)
                }
                .padding(OutboundSpacing.standard)
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .presentationDetents(voice.busy ? [.large] : [minimizedDetent, collapsedDetent, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled(upThrough: collapsedDetent))
        .interactiveDismissDisabled()
        .onAppear {
            if dynamicTypeSize.isAccessibilitySize || voice.outgoing != nil || voice.busy { detent = .large }
#if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-CoachFixtureExpanded") { detent = .large }
            if ProcessInfo.processInfo.arguments.contains("-CoachFixtureMinimized") { detent = minimizedDetent }
#endif
            onMapInsetChange(mapInset)
        }
        .onChange(of: detent) { _, value in
            onMapInsetChange(mapInset)
            let result = isMinimized ? "minimized" : value == .large ? "expanded" : "collapsed"
            Task { await analyticsManager?.track(.init(.featureExposed, properties: [
                .feature: .string("group_coach_overview"),
                .result: .string(result),
                .sourceType: .string("coach")
            ])) }
        }
        .onChange(of: voice.busy) { _, busy in
            if busy { detent = .large }
        }
        .onChange(of: dynamicTypeSize) { _, size in
            if voice.busy { detent = .large }
            else if !isMinimized {
                if size.isAccessibilitySize { detent = .large }
                else if detent != .large { detent = collapsedDetent }
            }
            onMapInsetChange(mapInset)
        }
        .onChange(of: voice.outgoing != nil) { _, _ in
            if voice.outgoing != nil { detent = .large }
        }
    }
    @ViewBuilder private var overviewHeading: some View {
        if voice.busy {
            Text(String(localized: "coach.group")).font(.headline)
        } else {
            Button { detent = isExpanded ? collapsedDetent : .large } label: {
                HStack {
                    Text(String(localized: "coach.group")).font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
                        .font(.caption.weight(.semibold))
                }.outboundTapTarget()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: isExpanded ? "coach.collapse" : "coach.expand"))
            .accessibilityIdentifier("coach.overview.expand")
        }
    }
    private var minimizeButton: some View {
        Button { detent = minimizedDetent } label: { Image(systemName: "arrow.down.to.line") }
            .buttonStyle(OutboundIconButtonStyle())
            .accessibilityLabel(String(localized: "coach.minimize"))
            .accessibilityIdentifier("coach.overview.minimize")
            .disabled(voice.busy)
    }
    private var fitButton: some View {
        Button(String(localized: "coach.fit_group"), action: onFit).outboundTapTarget()
            .disabled(voice.busy)
    }

}

/// Shared drawer for Coach mode and remote/post-save coaching. Camera remains owned by the map.
struct GroupCoachDrawer: View {
    let eventID: String
    @ObservedObject var coach: GroupCoachStore
    @ObservedObject var voice: LiveVoiceMessageStore
    @Binding var selectedID: String?
    let onSelect: (GroupCoachParticipant) -> Void
    let onFit: () -> Void
    var expanded = true
    @Environment(\.analyticsManager) private var analyticsManager

    private var snapshot: GroupCoachSnapshot? { coach.snapshot?.activityEventId == eventID ? coach.snapshot : nil }
    private var selected: GroupCoachParticipant? { snapshot?.participants.first { $0.userId == selectedID } }
    var body: some View {
        ScrollView { content }
            .accessibilityIdentifier("coach.overview.content")
    }
    private var content: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            if coach.terminal {
                Text(String(localized: "coach.unavailable")).font(.subheadline)
            } else if let snapshot {
                if coach.failure { Text(String(localized: "coach.reconnecting")).font(.caption).foregroundStyle(.secondary) }
                if snapshot.participants.isEmpty { Text(String(localized: "coach.waiting")).font(.subheadline).foregroundStyle(.secondary) }
                if let selected {
                    TimelineView(.periodic(from: .now, by: 1)) { clock in
                        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                            Text(selected.displayName).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            Text(selected.locationState == "finished" ? String(localized: "coach.finished") : LiveGroupLocationText.status(selected.mapParticipant, displayedAt: clock.date))
                            if let accuracy = LiveGroupLocationText.accuracy(selected.mapParticipant) { Text(accuracy) }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Group {
                        if expanded {
                            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                                ForEach(snapshot.participants) { person in participantButton(person) }
                            }
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: OutboundSpacing.standard) {
                                    ForEach(snapshot.participants) { person in participantButton(person) }
                                }
                            }
                        }
                    }
                }
            } else { Text(String(localized: coach.failure ? "coach.reconnecting" : "coach.waiting")).font(.subheadline).foregroundStyle(.secondary) }
            if !coach.terminal {
                if let target = voice.pinnedTarget ?? voice.outgoing {
                    InlineVoiceComposer(store: voice, target: target, allowsCloseDuringCapture: true) {
                        voice.cancelRecording(); voice.clearOutgoing()
                    }
                } else if let room = voice.rooms["group"], !voice.unavailableRooms.contains(room.id) {
                    if snapshot == nil {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: OutboundSpacing.compact) {
                                ForEach(room.participants) { person in
                                    Button(person.displayName) { voice.choose(person, room: room); track("private") }
                                        .outboundTapTarget().disabled(voice.busy)
                                }
                            }
                        }
                    }
                    if let selected, let person = room.participants.first(where: { $0.id == selected.userId }) {
                        Button { voice.choose(person, room: room); track("private") } label: {
                            Label(String(format: String(localized: "coach.voice_to_name"), person.displayName), systemImage: "mic.fill").outboundTapTarget()
                        }.disabled(voice.busy)
                    } else if selectedID == nil, room.canBroadcast {
                        Button { voice.choose(.init(id: "", displayName: "", isLeader: nil, avatarUrl: nil), room: room, broadcast: true); track("broadcast") } label: {
                            Label(String(localized: "coach.voice_group"), systemImage: "mic.fill").outboundTapTarget()
                        }.disabled(voice.busy)
                    } else { Text(String(localized: "voice.unavailable")).font(.caption).foregroundStyle(.secondary) }
                } else { Text(String(localized: "coach.voice_waiting")).font(.caption).foregroundStyle(.secondary) }
            }
            if let speaking = voice.speaking {
                HStack { Text(speaking.name).font(.subheadline); LiveVoiceSpeakingWaveform() }
            }
            ForEach(voice.missedClips) { item in
                Button { voice.playMissed(item) } label: {
                    Label(item.name + " · " + String(localized: "coach.tap_play"), systemImage: "play.fill").outboundTapTarget()
                }.disabled(voice.busy)
            }
        }
    }
    private func participantButton(_ person: GroupCoachParticipant) -> some View {
        Button { onSelect(person) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(person.displayName).font(.subheadline.weight(.semibold))
                TimelineView(.periodic(from: .now, by: 1)) { clock in
                    Text(person.locationState == "finished" ? String(localized: "coach.finished") : LiveGroupLocationText.status(person.mapParticipant, displayedAt: clock.date))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: expanded ? .infinity : nil, alignment: .leading).outboundTapTarget()
        }.buttonStyle(.plain).disabled(voice.busy)
    }
    private func track(_ audience: String) {
        Task { await analyticsManager?.track(.init(.liveVoiceMessage, properties: [.result: .string("participant_selected"), .selectionType: .string(audience), .sourceType: .string("coach")])) }
    }
}
