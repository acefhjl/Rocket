import SwiftUI
import RocketCore

/// The AI's steps in the chat: its thinking, what each step was for ("Testing the reader on an iPhone") and the short lines
/// it wrote between steps. Used live and on the reply.
struct StepRows: View {
    struct Item: Identifiable { let id: String; let step: ChatStep }
    let items: [Item]
    /// Older steps fold away past this many; a tap shows a hundred more.
    @State private var visible = 40
    @Environment(Appearance.self) private var appearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = TK(scheme: scheme, appearance: appearance)
        let hidden = max(0, items.count - visible)
        VStack(alignment: .leading, spacing: 12) {
            if hidden > 0 {
                Button { withAnimation(.snappy) { visible += 100 } } label: {
                    HStack(spacing: 10) {
                        StepIcon(name: "more", t: t)
                        Text("\(hidden) earlier \(hidden == 1 ? "step" : "steps")").tkFont(14, weight: .medium).foregroundStyle(t.secondary)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            ForEach(items.dropFirst(hidden)) { StepRow(step: $0.step).equatable() }
        }
    }
}

/// The steps in a box of their own that keeps the newest line in view (it scrolls once it's full).
struct StepBox: View {
    let items: [StepRows.Item]
    /// The run that's going, for the thought that's coming in right now.
    var live: LiveRunState? = nil
    var maxHeight: CGFloat = 360
    @Environment(Appearance.self) private var appearance
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = TK(scheme: scheme, appearance: appearance)
        AtMost(height: maxHeight) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    StepRows(items: items)
                    if let live { LiveThought(run: live) }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .scrollBounceBehavior(.basedOnSize)
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.line, lineWidth: 1))
    }
}

/// As tall as what's in it, up to this much; a list scrolls from there. Known at once: measuring it first and growing a
/// moment later made the chat jump, and left the newest step below the edge.
struct AtMost: Layout {
    var height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// What the AI thinks right now, word by word. Only this line is drawn again as it comes in.
struct LiveThought: View {
    let run: LiveRunState

    var body: some View {
        // The end of a long thought: that's what is being read, and drawing all of it for every word is slow.
        let words = StepLines.tidyThought(run.thought)
        if !StepLines.isBlank(ChatStep(kind: "thought", text: words)) {
            Text(MessageRow.plain(words.count > 1200 ? "…" + words.suffix(1200) : words)).tkFont(15).lineSpacing(2).foregroundStyle(Color.soft)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Thinking")
        }
    }
}

/// One step. A thought is its own words; long notes open with a tap. Every step looks the same whether or not it has
/// details to open: the ones without used to be drawn as switched off (27 Dec: "half the shit is blacked out").
struct StepRow: View, Equatable {
    let step: ChatStep
    @State private var open = false
    @Environment(Appearance.self) private var appearance
    @Environment(\.colorScheme) private var scheme

    static func == (a: StepRow, b: StepRow) -> Bool { a.step == b.step }

    var body: some View {
        let t = TK(scheme: scheme, appearance: appearance)
        switch step.kind {
        case "thought":
            Text(MessageRow.rich(step.text ?? "")).tkFont(15).lineSpacing(2).foregroundStyle(t.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Thought: \(step.text ?? "")")
        case "tool":
            VStack(alignment: .leading, spacing: 8) {
                if step.input != nil || step.output != nil {
                    Button { withAnimation(.snappy) { open.toggle() } } label: { line(t, opens: true) }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityHint(open ? "Hides the details" : "Shows the command and what came back")
                    if open { StepDetail(input: step.input, output: step.output, command: step.name == "bash" || step.name == "run_command", t: t) }
                } else {
                    line(t, opens: false).accessibilityElement(children: .combine)
                }
            }
        default:
            Text(MessageRow.rich(step.text ?? "")).tkFont(15).lineSpacing(2).foregroundStyle(t.text)
                .lineLimit(open ? nil : 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.snappy) { open.toggle() } }
        }
    }

    private func line(_ t: TK, opens: Bool) -> some View {
        let l = StepLines.line(step)
        return HStack(spacing: 10) {
            StepIcon(name: step.ok == false ? "warn" : StepLines.verb(tool: step.name ?? "").icon, t: t)
            Text(l.words).tkFont(15, weight: .medium).foregroundStyle(t.text).lineLimit(2).multilineTextAlignment(.leading).layoutPriority(1)
            if let d = l.detail { Text(d).tkFont(14).foregroundStyle(t.secondary).lineLimit(1).truncationMode(.middle) }
            if step.ok == false { Text("didn’t work").tkFont(13).foregroundStyle(t.secondary).fixedSize() }
            Spacer(minLength: 0)
            if opens { Image(ic: "go").icon(14).foregroundStyle(t.tertiary).rotationEffect(.degrees(open ? 90 : 0)) }
        }
        .frame(minHeight: 28)
        .contentShape(Rectangle())
    }
}

/// An opened tool step: the whole command (or what it was given) and what came back, in a code box you can copy from.
struct StepDetail: View {
    let input: String?
    let output: String?
    var command = false
    let t: TK

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let input, !input.isEmpty { block(command ? "$ \(input)" : input, title: command ? "Command" : "Input") }
            if let output, !output.isEmpty { block(output, title: "Output") }
        }
        .padding(.leading, 32)
        .transition(.opacity)
    }

    private func block(_ text: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).tkFont(13).foregroundStyle(t.tertiary)
            // Wrapped, all of it: the step list itself scrolls.
            Text(text).font(.system(size: 12, design: .monospaced)).foregroundStyle(t.text.opacity(0.85))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.ink.opacity(0.06)))
        }
    }
}

struct StepIcon: View {
    let name: String
    let t: TK
    var body: some View {
        Image(ic: name).icon(18).foregroundStyle(t.secondary)
            .frame(width: 22, height: 22)
    }
}
