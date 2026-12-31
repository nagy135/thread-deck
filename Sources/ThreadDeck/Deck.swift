import Foundation

struct Card: Identifiable, Equatable {
  struct Run: Equatable {
    let started = Date()
    /// The turn that was already going when this one was sent.
    let behind: String?
    var isQueued: Bool
  }
  enum State: Equatable { case loading, ready, queued, working, needsAnswer, failed, unavailable }

  var action: Action
  var snapshot: Snapshot?
  var page: Page?
  /// Why the thread could not be read.
  var problem: String?
  /// Why the last run failed. Kept until the thread moves on.
  var runProblem: String?
  var run: Run?
  var isUnread = false
  var checked: Date?
  var id: String { action.id }

  /// The thread is making new output, no matter who asked for it.
  var isRefreshing: Bool { state == .queued || state == .working }

  var state: State {
    if let snapshot, snapshot.needsAnswer { return .needsAnswer }
    if let run { return run.isQueued ? .queued : .working }
    if problem != nil { return .unavailable }
    guard let snapshot else { return .loading }
    if snapshot.isWorking { return .working }
    return runProblem != nil || snapshot.hasFailed ? .failed : .ready
  }
}

/// Holds the actions, sends their messages and follows each run to its end.
@MainActor
final class Deck: ObservableObject {
  @Published private(set) var cards: [Card] = []
  @Published private(set) var config = Config()
  @Published var selection: String?
  @Published var notice: String?
  @Published var draft: Action?
  @Published var draftProblem: String?
  @Published var isRecording = false
  /// Reports a finished run. The app decides whether to notify.
  var finished: ((Card, Outcome) -> Void)?
  /// Claims the global shortcuts, or throws and keeps the previous set.
  var register: ((Config) throws -> Void)?

  private let t3: T3
  private let file: URL
  /// Whether the details of what an action sends are unfolded.
  @Published var showsMessage = false
  private var refreshing = Set<String>()
  private var preparing = Set<String>()
  private var configProblem: String?

  init(t3: T3 = .locate(), file: URL = Config.file) {
    self.t3 = t3
    self.file = file
  }

  var selected: Card? { cards.first { $0.id == selection } }

  // MARK: Configuration

  func reload() {
    do {
      let next = try Config.load(from: file)
      if next != config || configProblem != nil || cards.isEmpty {
        try register?(next)
        apply(next)
      }
      if notice == configProblem { notice = nil }
      configProblem = nil
    } catch {
      configProblem = "\(error)"
      notice = configProblem
    }
  }

  private func apply(_ next: Config) {
    config = next
    cards = next.actions.map { action in
      guard var card = cards.first(where: { $0.id == action.id }) else { return Card(action: action) }
      if card.action.thread != action.thread { card = Card(action: action) }
      card.action = action
      return card
    }
    if selected == nil { selection = cards.first?.id }
  }

  private func save(_ next: Config) throws {
    if configProblem != nil {
      throw Failure("Fix \(file.path) first. Saving now would replace it.")
    }
    let next = try next.validated()
    try register?(next)
    do { try next.save(to: file) } catch {
      try? register?(config)
      throw Failure("Cannot save \(file.path): \(error.localizedDescription)")
    }
    apply(next)
  }

  // MARK: Editing

  func edit(_ action: Action?) {
    draftProblem = nil
    isRecording = false
    draft = action
  }

  func saveDraft() async {
    guard let draft else { return }
    do {
      let action = try draft.validated()
      _ = try await t3.show(action.thread)
      // Cancelled or changed while T3 Code was looking the thread up.
      guard self.draft == draft else { return }
      var next = config
      if let index = next.actions.firstIndex(where: { $0.id == action.id }) {
        next.actions[index] = action
      } else {
        next.actions.append(action)
      }
      try save(next)
      selection = action.id
      edit(nil)
      await refresh(action.id)
    } catch {
      if self.draft == draft { draftProblem = "\(error)" }
    }
  }

  func deleteDraft() {
    guard let draft else { return }
    var next = config
    next.actions.removeAll { $0.id == draft.id }
    do {
      try save(next)
      edit(nil)
    } catch { draftProblem = "\(error)" }
  }

  func setNotify(_ on: Bool, for id: String) {
    var next = config
    guard let index = next.actions.firstIndex(where: { $0.id == id }) else { return }
    next.actions[index].notify = on
    do { try save(next) } catch { notice = "\(error)" }
  }

  // MARK: Selection

  func select(_ id: String) {
    selection = id
    update(id) { $0.isUnread = false }
  }

  func move(_ step: Int) {
    guard !cards.isEmpty else { return }
    let index = cards.firstIndex { $0.id == selection } ?? 0
    select(cards[(index + step + cards.count) % cards.count].id)
  }

  // MARK: Threads

  private func update(_ id: String, _ change: (inout Card) -> Void) {
    guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
    var card = cards[index]
    change(&card)
    if card != cards[index] { cards[index] = card }
  }

  /// Every read starts a process, so quiet threads are checked less often.
  func refreshDue(now: Date = Date()) {
    for card in cards {
      let interval: TimeInterval = [.ready, .failed, .unavailable].contains(card.state) ? 15 : 3
      if let checked = card.checked, now.timeIntervalSince(checked) < interval { continue }
      Task { await refresh(card.id) }
    }
  }

  func refresh(_ id: String) async {
    guard let card = cards.first(where: { $0.id == id }), refreshing.insert(id).inserted else { return }
    defer { refreshing.remove(id) }
    // The last page is on this Mac, so it shows before T3 Code answers.
    let page = await t3.latestPage(card.action.thread)
    update(id) { if $0.action.thread == card.action.thread { $0.page = page } }
    let result: Swift.Result<Snapshot, Error>
    do { result = .success(try await t3.show(card.action.thread)) } catch { result = .failure(error) }
    update(id) {
      // The action can point at another thread by now.
      guard $0.action.thread == card.action.thread else { return }
      $0.checked = Date()
      switch result {
      case .success(let snapshot):
        if snapshot.thread != $0.snapshot?.thread { $0.runProblem = nil }
        $0.snapshot = snapshot
        $0.problem = nil
        if let run = $0.run, run.isQueued, snapshot.thread.activeRunId != run.behind {
          $0.run?.isQueued = false
        }
      case .failure(let error):
        $0.problem = "\(error)"
      }
    }
  }

  /// Sends the action's message and waits for that exact run to end.
  /// Returns the reason if nothing was sent.
  @discardableResult
  func run(_ id: String) async -> String? {
    guard let card = cards.first(where: { $0.id == id }) else { return nil }
    guard card.run == nil, preparing.insert(id).inserted else {
      return refuse(Self.busy(card.action))
    }
    notice = nil
    let action = card.action
    let snapshot: Snapshot
    do {
      snapshot = try await t3.show(action.thread)
    } catch {
      preparing.remove(id)
      update(id) { $0.problem = "\(error)" }
      return refuse("\(action.name) was not sent. \(error)")
    }
    update(id) {
      $0.snapshot = snapshot
      $0.problem = nil
      $0.checked = Date()
    }
    // T3 Code would take the message as the answer to that question.
    guard !snapshot.needsAnswer else {
      preparing.remove(id)
      return refuse("\(action.name) was not sent. Its thread is waiting for your answer.")
    }
    update(id) {
      $0.isUnread = false
      $0.runProblem = nil
      $0.run = Card.Run(behind: snapshot.thread.activeRunId, isQueued: snapshot.thread.activeRunId != nil)
    }
    preparing.remove(id)
    let before = await t3.latestPage(action.thread)
    let outcome: Outcome
    do {
      outcome = try await t3.send(action.request, to: action.thread, fresh: action.fresh)
    } catch {
      outcome = Outcome(status: "unknown", reply: nil, error: "\(error)")
    }
    if notice == Self.busy(action) { notice = nil }
    update(id) {
      $0.run = nil
      $0.isUnread = true
    }
    await refresh(id)
    if !outcome.isComplete, !outcome.needsAnswer {
      update(id) { $0.runProblem = outcome.error ?? "The run ended as \(outcome.status)." }
    }
    // An old page must not pass for a new one.
    if outcome.isComplete, let before {
      update(id) {
        if $0.page == before { $0.runProblem = "The run made no new page. This is still the previous one." }
      }
    }
    if action.settle, outcome.isComplete { await settle(id) }
    if let card = cards.first(where: { $0.id == id }) { finished?(card, outcome) }
    return nil
  }

  private func settle(_ id: String) async {
    // Leave the thread alone if it has moved on since the reply.
    guard let card = cards.first(where: { $0.id == id }), card.state == .ready else { return }
    do {
      try await t3.settle(card.action.thread)
      await refresh(id)
    } catch {
      update(id) { $0.runProblem = "The run finished, but the thread was not settled. \(error)" }
    }
  }

  private static func busy(_ action: Action) -> String { "\(action.name) is already running." }

  private func refuse(_ reason: String) -> String {
    notice = reason
    return reason
  }
}
