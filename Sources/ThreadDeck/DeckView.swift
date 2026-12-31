import SwiftUI

struct DeckView: View {
  @ObservedObject var deck: Deck
  let run: (String) -> Void
  let open: (Card) -> Void
  let add: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      if let notice = deck.notice {
        HStack(spacing: 8) {
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
          Text(notice).lineLimit(3).textSelection(.enabled)
          Spacer()
          Button("Dismiss") { deck.notice = nil }.buttonStyle(.plain).foregroundStyle(.secondary)
        }
        .font(.callout).padding(.horizontal, 18).padding(.vertical, 10)
        .background(.orange.opacity(0.12))
        Divider()
      }
      if let draft = deck.draft {
        Editor(deck: deck, isNew: !deck.config.actions.contains { $0.id == draft.id })
      } else if deck.cards.isEmpty {
        empty
      } else {
        HStack(spacing: 0) {
          list.frame(width: 268)
          Divider()
          if let card = deck.selected {
            Detail(card: card, run: run, open: open, showsMessage: $deck.showsMessage,
              setNotify: { deck.setNotify($0, for: card.id) })
          } else {
            Spacer()
          }
        }
      }
      Divider()
      footer
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.13)))
    .clipShape(RoundedRectangle(cornerRadius: 18))
  }

  private var empty: some View {
    VStack(spacing: 12) {
      Text("No actions yet").font(.title2.weight(.semibold))
      Text("An action sends a saved message to one of your T3 Code threads.")
        .foregroundStyle(.secondary)
      Button("New action", action: add).controlSize(.large)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var list: some View {
    ScrollViewReader { reader in
      ScrollView {
        LazyVStack(spacing: 2) {
          ForEach(Array(deck.cards.enumerated()), id: \.element.id) { index, card in
            row(card, number: index + 1)
          }
        }
        .padding(8)
      }
      .onChange(of: deck.selection) { _, id in if let id { reader.scrollTo(id) } }
    }
  }

  private func row(_ card: Card, number: Int) -> some View {
    HStack(spacing: 10) {
      Text(number < 10 ? "\(number)" : "")
        .font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
        .frame(width: 22, height: 22)
        .background(.primary.opacity(number < 10 ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 6))
      VStack(alignment: .leading, spacing: 2) {
        Text(card.action.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
        StatusLabel(card: card)
      }
      Spacer(minLength: 0)
      if card.isUnread {
        Circle().fill(Color.accentColor).frame(width: 8, height: 8).accessibilityLabel("New reply")
      }
    }
    .padding(.horizontal, 10).frame(height: 52)
    .background(
      card.id == deck.selection ? Color.accentColor.opacity(0.2) : .clear,
      in: RoundedRectangle(cornerRadius: 10)
    )
    .contentShape(Rectangle())
    .onTapGesture { deck.select(card.id) }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(card.id == deck.selection ? [.isButton, .isSelected] : .isButton)
  }

  private var footer: some View {
    HStack(spacing: 18) {
      if deck.draft != nil {
        Text(deck.isRecording ? "Press a shortcut, or esc to cancel" : "⌘↩  Save")
        if !deck.isRecording { Text("esc  Cancel") }
        Spacer()
      } else {
        Text("1–9  Show")
        Text("↑ ↓  Select")
        Text("R  Refresh")
        Text("⌘O  Open thread")
        Spacer()
        Text("⌘E  Edit")
        Button("⌘N  New action", action: add).buttonStyle(.plain)
      }
    }
    .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
    .padding(.horizontal, 18).frame(height: 36)
  }
}

private struct StatusLabel: View {
  let card: Card

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      HStack(spacing: 5) {
        if card.isRefreshing {
          Spinner(color: .secondaryLabelColor).frame(width: 10, height: 10)
        } else {
          Circle().fill(color).frame(width: 7, height: 7)
        }
        Text(text(at: context.date)).font(.system(size: 12)).foregroundStyle(.secondary)
          .monospacedDigit().lineLimit(1)
      }
    }
  }

  private var color: Color {
    switch card.state {
    case .working, .queued: .blue
    case .needsAnswer: .orange
    case .failed, .unavailable: .red
    case .ready: card.snapshot?.wasStopped == true ? .gray : .green
    case .loading: .gray
    }
  }

  private func text(at now: Date) -> String {
    let elapsed = card.run.map { " · " + Self.duration(now.timeIntervalSince($0.started)) } ?? ""
    switch card.state {
    case .loading: return "Checking"
    case .queued: return "Queued" + elapsed
    case .working: return "Working" + elapsed
    case .needsAnswer: return "Needs your answer"
    case .failed: return "Failed"
    case .unavailable: return "Can’t reach thread"
    case .ready:
      if card.snapshot?.wasStopped == true { return "Stopped" }
      guard let updated = card.snapshot?.updated else { return "Ready" }
      let age = now.timeIntervalSince(updated)
      let word = card.snapshot?.thread.settled == true ? "Settled" : "Active"
      return age < 60 ? "\(word) just now" : "\(word) \(Self.age(age)) ago"
    }
  }

  static func duration(_ seconds: TimeInterval) -> String {
    let seconds = max(0, Int(seconds))
    let clock = String(format: "%02d:%02d", seconds / 60 % 60, seconds % 60)
    return seconds < 3600 ? clock : "\(seconds / 3600):" + clock
  }

  static func age(_ seconds: TimeInterval) -> String {
    let minutes = Int(seconds) / 60
    if minutes < 60 { return "\(minutes)m" }
    return minutes < 1440 ? "\(minutes / 60)h" : "\(minutes / 1440)d"
  }
}

private struct Detail: View {
  let card: Card
  let run: (String) -> Void
  let open: (Card) -> Void
  @Binding var showsMessage: Bool
  let setNotify: (Bool) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          Text(card.action.name).font(.system(size: 19, weight: .semibold)).lineLimit(1)
          let title = card.snapshot?.thread.title ?? card.action.thread
          if title != card.action.name {
            Text(title).foregroundStyle(.secondary).lineLimit(1)
          }
        }
        Spacer()
        Button { open(card) } label: {
          HStack(spacing: 6) {
            Text("T3")
            Image(systemName: "arrow.up.forward").font(.system(size: 11, weight: .semibold))
          }
        }
        .help("Open the thread in T3 Code (⌘O)").accessibilityLabel("Open thread in T3 Code")
        .disabled(card.snapshot?.appLink == nil)
        Group {
          if card.isRefreshing {
            Spinner(color: .labelColor).frame(width: 14, height: 14)
              .frame(width: 29, height: 28)
              .background(.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
              .help("Refreshing").accessibilityElement().accessibilityLabel("Refreshing")
          } else {
            Button { run(card.id) } label: {
              Image(systemName: "arrow.clockwise").fontWeight(.semibold)
            }
            .buttonStyle(.borderedProminent).help("Refresh (R)").accessibilityLabel("Refresh")
            .disabled(card.state == .needsAnswer)
          }
        }
        // Keeps the button beside it in place.
        .frame(width: 30, alignment: .trailing)
      }
      .controlSize(.large).padding(18)
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 12) {
          Button { showsMessage.toggle() } label: {
            HStack(spacing: 5) {
              Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                .rotationEffect(.degrees(showsMessage ? 90 : 0))
              Text("Message")
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain).help("What a refresh sends to the thread")
          .accessibilityValue(showsMessage ? "Unfolded" : "Folded")
          if let page = card.page {
            Text("Page from \(page.date.formatted(Self.when(page.date)))")
          }
          Spacer(minLength: 0)
          if let key = card.action.shortcut, let shortcut = try? Shortcut(key) {
            Text(shortcut.caps.joined())
          }
          Toggle("Notifications", isOn: Binding(get: { card.action.notify }, set: setNotify))
            .toggleStyle(.switch).controlSize(.mini).fixedSize().foregroundStyle(.primary)
            .help("Off also asks the thread not to notify you. Applies from the next refresh.")
        }
        .foregroundStyle(.secondary)
        if showsMessage {
          VStack(alignment: .leading, spacing: 6) {
            ScrollView {
              Text(card.action.message).font(.system(size: 12, design: .monospaced))
                .lineSpacing(2).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 120).fixedSize(horizontal: false, vertical: true)
            if card.action.fresh { Text("Sent with fresh context").foregroundStyle(.secondary) }
          }
          .padding(.leading, 14)
        }
      }
      .font(.system(size: 12)).padding(.horizontal, 18).padding(.bottom, 12)
      Divider()
      if let page = card.page {
        PageView(page: page)
        Divider()
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if let problem {
            Text(problem).foregroundStyle(.red).textSelection(.enabled)
          }
          if let reply = card.snapshot?.reply {
            Text(Reply.styled(reply)).lineSpacing(3).textSelection(.enabled)
              .opacity(card.run == nil ? 1 : 0.6)
          } else if card.snapshot != nil {
            Text("No reply yet.").foregroundStyle(.secondary)
          }
        }
        .font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading).padding(18)
      }
      .id(card.id)
      .frame(maxHeight: card.page == nil ? .infinity : 132)
    }
  }

  private static func when(_ date: Date) -> Date.FormatStyle {
    let time = Date.FormatStyle().hour().minute()
    return Calendar.current.isDateInToday(date) ? time : time.day().month(.abbreviated)
  }

  private var problem: String? {
    if card.state == .needsAnswer {
      return "This thread asked a question. Open it to answer before you run the action again."
    }
    return card.problem ?? card.runProblem ?? card.snapshot?.error
  }
}

/// Turns while something is really running. The system animates the layer by
/// itself, so the deck doesn't draw every frame.
private struct Spinner: NSViewRepresentable {
  let color: NSColor
  func makeNSView(context: Context) -> SpinnerView { SpinnerView(color) }
  func updateNSView(_ view: SpinnerView, context: Context) {}
}

private final class SpinnerView: NSView {
  private let color: NSColor
  private let arc = CAShapeLayer()

  init(_ color: NSColor) {
    self.color = color
    super.init(frame: .zero)
    wantsLayer = true
    arc.fillColor = nil
    arc.lineWidth = 2
    arc.lineCap = .round
    arc.strokeEnd = 0.7
    layer?.addSublayer(arc)
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    let turn = CABasicAnimation(keyPath: "transform.rotation.z")
    turn.toValue = -2 * Double.pi
    turn.duration = 0.9
    turn.repeatCount = .infinity
    // It has to keep turning after the deck was closed and opened again.
    turn.isRemovedOnCompletion = false
    arc.add(turn, forKey: "turn")
  }

  required init?(coder: NSCoder) { fatalError("Not used") }

  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() { arc.strokeColor = color.cgColor }
  override func layout() {
    super.layout()
    arc.frame = bounds
    arc.path = CGPath(ellipseIn: bounds.insetBy(dx: 1, dy: 1), transform: nil)
  }
}

enum Reply {
  /// Inline Markdown only. Headings and bullets keep their line, tables stay as text.
  static func styled(_ text: String) -> AttributedString {
    var result = AttributedString()
    for (index, line) in text.components(separatedBy: "\n").enumerated() {
      if index > 0 { result += AttributedString("\n") }
      var line = line
      var isHeading = false
      if let marks = line.range(of: "^#{1,6} ", options: .regularExpression) {
        line.removeSubrange(marks)
        isHeading = true
      } else if let bullet = line.range(of: "^\\s*[-*] ", options: .regularExpression) {
        let indent = line[bullet].prefix { $0 == " " }
        line.replaceSubrange(bullet, with: indent + "•  ")
      }
      var part =
        (try? AttributedString(
          markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
        ?? AttributedString(line)
      if isHeading { part.font = .system(size: 15, weight: .semibold) }
      result += part
    }
    return result
  }

  static func summary(_ text: String, limit: Int = 220) -> String {
    let plain = String(styled(text).characters)
      .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return plain.count <= limit ? plain : plain.prefix(limit - 1) + "…"
  }
}
