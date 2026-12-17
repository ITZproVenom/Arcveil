import SwiftUI

extension EnvironmentValues {
    @Entry var reloadDockCompact: Binding<Bool>? = nil
    @Entry var reloadDockClearance: CGFloat = 0
}

extension View {
    func followsDockScroll() -> some View { modifier(DockObserver()) }
}

/// Apply inside each NavigationStack, directly on the vertical ScrollView.
/// Content scrolls behind the floating dock and can finish above Continue.
private struct DockObserver: ViewModifier {
    @Environment(\.reloadDockCompact) private var compact
    @Environment(\.reloadDockClearance) private var clearance
    @State private var scroll = DockScroll()

    @ViewBuilder func body(content: Content) -> some View {
        if let compact {
            content
                .safeAreaPadding(.bottom, clearance)
                .onAppear {
                    scroll.visible = true
                    compact.wrappedValue = false
                }
                .onDisappear { scroll.visible = false }
                .onChange(of: compact.wrappedValue) { _, minimized in
                    // Tapping a tab during a fling should keep it expanded.
                    if !minimized && scroll.phase == .coast { scroll.phase = .idle }
                }
                .onScrollPhaseChange { _, phase in
                    switch phase {
                    case .interacting: scroll.phase = .drag
                    case .decelerating: scroll.phase = .coast
                    default: scroll.phase = .idle
                    }
                }
                .onScrollGeometryChange(for: DockScroll.Sample.self) { geo in
                    DockScroll.Sample(offset: geo.contentOffset.y + geo.contentInsets.top,
                                      content: geo.contentSize.height + geo.contentInsets.top + geo.contentInsets.bottom,
                                      viewport: geo.containerSize.height)
                } action: { old, new in
                    let next = scroll.update(from: old, to: new, compact: compact.wrappedValue)
                    if next != compact.wrappedValue { compact.wrappedValue = next }
                }
        } else {
            content
        }
    }
}
