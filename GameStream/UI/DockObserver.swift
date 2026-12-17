import SwiftUI

extension EnvironmentValues {
    @Entry var reloadDockCompact: Binding<Bool>? = nil
}

extension View {
    func followsDockScroll() -> some View { modifier(DockObserver()) }
}

/// Attach to the primary vertical scroll view only. Horizontal shelves
/// and sheets don't participate, and travel doesn't invalidate the list.
private struct DockObserver: ViewModifier {
    @Environment(\.reloadDockCompact) private var compact
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scroll = DockScroll()

    @ViewBuilder func body(content: Content) -> some View {
        if let compact {
            content
                .onAppear { compact.wrappedValue = false }
                .onDisappear { scroll.tracking = false }
                .onScrollPhaseChange { _, phase in
                    scroll.tracking = phase == .interacting || phase == .decelerating
                }
                .onScrollGeometryChange(for: DockScroll.Sample.self) { geo in
                    DockScroll.Sample(offset: geo.contentOffset.y + geo.contentInsets.top,
                                      content: geo.contentSize.height + geo.contentInsets.top + geo.contentInsets.bottom,
                                      viewport: geo.containerSize.height)
                } action: { old, new in
                    let next = scroll.update(from: old, to: new, compact: compact.wrappedValue)
                    guard next != compact.wrappedValue else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        compact.wrappedValue = next
                    }
                }
        } else {
            content
        }
    }
}
