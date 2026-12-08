import SwiftUI

// A signal, rather than inherited "is active" state: a newly presented editor
// starts with the current signal and can intentionally focus its own fields.
private struct InputDeactivationsKey: EnvironmentKey {
    static let defaultValue: [UUID: Int] = [:]
}

private struct EndInputEditingKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var outboundEndInputEditing: () -> Void {
        get { self[EndInputEditingKey.self] }
        set { self[EndInputEditingKey.self] = newValue }
    }

    fileprivate var inputDeactivations: [UUID: Int] {
        get { self[InputDeactivationsKey.self] }
        set { self[InputDeactivationsKey.self] = newValue }
    }
}

private struct InputBoundary: ViewModifier {
    @Environment(\.inputDeactivations) private var inherited
    @Environment(\.outboundEndInputEditing) private var endParentEditing
    @State private var id = UUID()
    @State private var generation = 0
    let isActive: Bool

    func body(content: Content) -> some View {
        content
            .environment(\.inputDeactivations, inherited.merging([id: generation]) { _, local in local })
            .environment(\.outboundEndInputEditing, {
                endParentEditing()
                generation += 1
            })
            .onChange(of: isActive) { wasActive, active in
                if wasActive && !active { generation += 1 }
            }
    }
}

private struct InputFocusLifecycle: ViewModifier {
    @Environment(\.inputDeactivations) private var deactivations
    let clearFocus: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: deactivations) { _, _ in clearFocus() }
            .onDisappear(perform: clearFocus)
    }
}

extension View {
    /// Put this at a retained tab or the content covered by a blocking presentation.
    /// Only departure signals; returning does not restore focus or mutate drafts.
    func outboundInputBoundary(isActive: Bool) -> some View {
        modifier(InputBoundary(isActive: isActive))
    }

    func outboundInputFocus(_ focus: FocusState<Bool>.Binding) -> some View {
        focused(focus)
            .modifier(InputFocusLifecycle { if focus.wrappedValue { focus.wrappedValue = false } })
    }

    func outboundInputFocus<Value: Hashable>(_ focus: FocusState<Value?>.Binding, equals value: Value) -> some View {
        focused(focus, equals: value)
            .modifier(InputFocusLifecycle { if focus.wrappedValue == value { focus.wrappedValue = nil } })
    }
}

private struct OwnedInputFocus: ViewModifier {
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content.outboundInputFocus($isFocused)
    }
}

extension View {
    /// For a native field that has no deliberate Next/Done/autofocus owner.
    func outboundInputFocus() -> some View {
        modifier(OwnedInputFocus())
    }
}
