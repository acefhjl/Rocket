import SwiftUI

/// The top of a sheet or a page inside one: a round glass button, the title in the middle, and at most one action.
struct PageHeader: View {
    enum Leading { case none, back, close }
    /// The one thing to do here (Save, Add).
    struct Action {
        var title: String
        var enabled = true
        var busy = false
        var run: () -> Void
    }
    var title: String
    var leading: Leading = .close
    var action: Action? = nil
    /// What the round button does, when it isn't closing this page.
    var leave: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Text(title).tkFont(17, weight: .semibold).foregroundStyle(Color.ink).lineLimit(1)
                .padding(.horizontal, action == nil ? 54 : 92)
                .accessibilityAddTraits(.isHeader)
            HStack {
                switch leading {
                case .back: GlassCircle(ic: "back", label: "Back") { if let leave { leave() } else { dismiss() } }
                case .close: GlassCircle(ic: "close", label: "Close") { if let leave { leave() } else { dismiss() } }
                case .none: EmptyView()
                }
                Spacer()
                if let action {
                    if action.busy { ProgressView().frame(width: 44, height: 44) }
                    else { Button(action.title, action: action.run).buttonStyle(PillButtonStyle(prominent: true, height: 44)).disabled(!action.enabled) }
                }
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
    }
}

extension View {
    /// Pins the header above a scroll view; what scrolls up to it fades out just below it.
    func pageHeader(_ title: String, leading: PageHeader.Leading = .close, action: PageHeader.Action? = nil, leave: (() -> Void)? = nil) -> some View {
        modifier(PinnedHeader(header: PageHeader(title: title, leading: leading, action: action, leave: leave)))
    }
}

private struct PinnedHeader: ViewModifier {
    var header: PageHeader
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            // iOS turns a bar light when something white (a picture, a logo) comes near it, also in a dark app.
            .floatingBar(.top, into: .sheet) { header.environment(\.colorScheme, scheme) }
            .toolbar(.hidden, for: .navigationBar)
            .background { if header.leading == .back { SwipeBack().frame(width: 0, height: 0).accessibilityHidden(true) } }
    }
}

extension View {
    /// A bar at the top or the bottom that stays put while the page scrolls. The page ends just before the bar: behind the
    /// buttons and the clock it's one plain color, so no words show through them. iOS's own edge effect is off, because
    /// that one blurs words into the buttons at the top, and draws a line and a gray block at the bottom.
    /// At the top the page starts below the soft part, so a title or a first row is never dimmed before you scroll.
    func floatingBar<Bar: View>(_ edge: VerticalEdge, into color: Color = .ground, fade: CGFloat? = nil, @ViewBuilder _ bar: () -> Bar) -> some View {
        let fade = fade ?? (edge == .top ? 14 : 24)
        return scrollEdgeEffectHidden(true, for: edge == .top ? .top : .bottom)
            .safeAreaBar(edge: edge, spacing: edge == .top ? 10 : 0) { bar().background { BarFade(edge: edge, color: color, fade: fade) } }
    }
}

/// Plain behind the whole bar, out to the edge of the screen, and gone over the few points next to it.
private struct BarFade: View {
    var edge: VerticalEdge
    var color: Color
    var fade: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            if edge == .bottom { soft }
            color
            if edge == .top { soft }
        }
        .padding(edge == .top ? .bottom : .top, -fade)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var soft: some View {
        LinearGradient(stops: [.init(color: color, location: 0), .init(color: color.opacity(0.72), location: 0.35), .init(color: color.opacity(0.26), location: 0.7), .init(color: color.opacity(0), location: 1)],
                       startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
            .frame(height: fade)
    }
}

/// Keeps the swipe from the left edge working on pushed pages, which iOS turns off when its own bar is hidden.
private struct SwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Finder { Finder() }
    func updateUIViewController(_ c: Finder, context: Context) {}

    final class Finder: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let swipe = navigationController?.interactivePopGestureRecognizer else { return }
            swipe.delegate = self
            swipe.isEnabled = true
        }
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { (navigationController?.viewControllers.count ?? 0) > 1 }
    }
}
