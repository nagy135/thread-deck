import XCTest

@testable import ThreadDeck

@MainActor
final class DeckTests: XCTestCase {
  private func action(_ name: String = "Runtimes", fresh: Bool = false) -> Action {
    Action(name: name, thread: "thread-1", message: "-rerun \"$HOME\"\nnow", fresh: fresh)
  }

  func testRunSendsTheMessageOnceAndReportsTheReply() async throws {
    let fake = try FakeT3()
    try fake.show()
    try fake.send(status: "completed", reply: "2 threads")
    let deck = try fake.deck([action()])
    var results: [Outcome] = []
    deck.finished = { results.append($1) }
    let refusal = await deck.run(deck.cards[0].id)
    XCTAssertNil(refusal)
    XCTAssertEqual(fake.text("sends"), "thread send thread-1 - --wait --json\n")
    XCTAssertEqual(fake.text("messages"), "-rerun \"$HOME\"\nnow\n", "The message must arrive unchanged")
    XCTAssertEqual(results.map(\.reply), ["2 threads"])
    XCTAssertEqual(deck.cards[0].state, .ready)
    XCTAssertTrue(deck.cards[0].isUnread)
    XCTAssertEqual(deck.cards[0].snapshot?.appLink?.absoluteString, "t3code://threads/env-1/thread-1")
    XCTAssertNotNil(deck.cards[0].snapshot?.updated)
  }

  func testNeverAnswersAPendingQuestion() async throws {
    let fake = try FakeT3()
    try fake.show(status: "running", pending: 1, active: "run-1")
    try fake.send(status: "completed")
    let deck = try fake.deck([action()])
    let refusal = await deck.run(deck.cards[0].id)
    XCTAssertEqual(refusal, "Runtimes was not sent. Its thread is waiting for your answer.")
    XCTAssertEqual(fake.text("sends"), "")
    XCTAssertEqual(deck.cards[0].state, .needsAnswer)
    try fake.show()
    let second = await deck.run(deck.cards[0].id)
    XCTAssertNil(second, "Answering the question must unblock the action")
  }

  func testRepeatedPressesSendOnce() async throws {
    let fake = try FakeT3()
    try fake.show()
    try fake.send(status: "completed")
    try fake.hold(true)
    let deck = try fake.deck([action()])
    let id = deck.cards[0].id
    let first = Task { await deck.run(id) }
    let second = Task { await deck.run(id) }
    let refused = await second.value
    XCTAssertEqual(refused, "Runtimes is already running.")
    await eventually("the message went out") { !fake.text("sends").isEmpty }
    XCTAssertEqual(deck.cards[0].state, .working)
    let third = await deck.run(id)
    XCTAssertEqual(third, "Runtimes is already running.")
    try fake.hold(false)
    _ = await first.value
    XCTAssertNil(deck.notice, "The notice is out of date once the run ends")
    XCTAssertEqual(fake.text("sends").split(separator: "\n").count, 1)
  }

  func testShowsWhenTheMessageWaitsBehindAnotherTurn() async throws {
    let fake = try FakeT3()
    try fake.show(status: "running", active: "run-1")
    try fake.send(status: "completed")
    try fake.hold(true)
    let deck = try fake.deck([action()])
    let id = deck.cards[0].id
    let run = Task { await deck.run(id) }
    await eventually("the message went out") { !fake.text("sends").isEmpty }
    await deck.refresh(id)
    XCTAssertEqual(deck.cards[0].state, .queued)
    try fake.show(status: "running", active: "run-2")
    await deck.refresh(id)
    XCTAssertEqual(deck.cards[0].state, .working)
    try fake.show()
    try fake.hold(false)
    _ = await run.value
    XCTAssertEqual(deck.cards[0].state, .ready)
  }

  func testFailuresAreShownAndNeverRetried() async throws {
    let fake = try FakeT3()
    try fake.show()
    let deck = try fake.deck([action()])
    let id = deck.cards[0].id
    var results: [Outcome] = []
    deck.finished = { results.append($1) }
    await deck.run(id)
    XCTAssertEqual(results.last?.error, "Lost the connection to T3 Code.")
    XCTAssertEqual(fake.text("sends").split(separator: "\n").count, 1)
    XCTAssertEqual(deck.cards[0].state, .failed)
    await deck.refresh(id)
    XCTAssertEqual(deck.cards[0].state, .failed, "The error stays until the thread moves on")
    try fake.show(updated: "2026-12-31T14:00:00.000Z")
    await deck.refresh(id)
    XCTAssertEqual(deck.cards[0].state, .ready)

    // The real command exits 1 for a failed run and 2 for a question.
    try fake.send(status: "failed", error: "Model overloaded", code: 1)
    await deck.run(id)
    XCTAssertEqual(results.last?.error, "Model overloaded")
    try fake.send(status: "waiting", code: 2)
    await deck.run(id)
    XCTAssertEqual(results.last?.needsAnswer, true)
  }

  func testMissingThreadAndMissingCommand() async throws {
    let fake = try FakeT3()
    let deck = try fake.deck([action()])
    let refusal = await deck.run(deck.cards[0].id)
    XCTAssertEqual(
      refusal, "Runtimes was not sent. T3 Code on this Mac has no thread with this ID.")
    XCTAssertEqual(deck.cards[0].state, .unavailable)
    do {
      _ = try await T3(path: "/nowhere/t3", attachments: fake.folder).show("a-1")
      XCTFail("Expected an error")
    } catch { XCTAssertTrue("\(error)".contains("Cannot start /nowhere/t3"), "\(error)") }
  }

  func testSettlesOnlyAfterASuccessfulRun() async throws {
    let fake = try FakeT3()
    try fake.show()
    try fake.send(status: "completed")
    var keep = action("Keep")
    keep.settle = false
    let deck = try fake.deck([action(), keep])
    await deck.run(deck.cards[1].id)
    try fake.send(status: "failed", error: "Broken", code: 1)
    await deck.run(deck.cards[0].id)
    try fake.send(status: "waiting", code: 2)
    await deck.run(deck.cards[0].id)
    XCTAssertEqual(fake.text("settles"), "")
    try fake.send(status: "completed")
    await deck.run(deck.cards[0].id)
    XCTAssertEqual(fake.text("settles"), "thread-1\n")
  }

  func testDoesNotSettleAThreadThatMovedOn() async throws {
    let fake = try FakeT3()
    try fake.show()
    try fake.send(status: "completed")
    try fake.hold(true)
    let deck = try fake.deck([action()])
    let run = Task { await deck.run(deck.cards[0].id) }
    await eventually("the message went out") { !fake.text("sends").isEmpty }
    try fake.show(status: "running", active: "run-9")
    try fake.hold(false)
    _ = await run.value
    XCTAssertEqual(fake.text("settles"), "")
  }

  func testReportsAFailedSettle() async throws {
    let fake = try FakeT3()
    try fake.show()
    try fake.send(status: "completed", reply: "ok")
    try Data().write(to: fake.folder.appendingPathComponent("stuck"))
    let deck = try fake.deck([action()])
    await deck.run(deck.cards[0].id)
    XCTAssertEqual(
      deck.cards[0].runProblem, "The run finished, but the thread was not settled. No.")
  }

  func testFindsTheNewestPageOfThisThreadOnly() async throws {
    let fake = try FakeT3()
    let t3 = fake.t3
    func add(_ thread: String, _ age: Double, suffix: String = "-html.html") throws -> String {
      let name = "\(thread)-\(UUID().uuidString.lowercased())\(suffix)"
      let file = fake.folder.appendingPathComponent(name)
      try Data("<p>hi</p>".utf8).write(to: file)
      try FileManager.default.setAttributes(
        [.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: file.path)
      return name
    }
    let none = await t3.latestPage("thread-1")
    XCTAssertNil(none)
    _ = try add("thread-1", 60)
    let newest = try add("thread-1", 30)
    _ = try add("thread-1-2", 5)
    _ = try add("thread-1", 5, suffix: "-html.html.txt")
    _ = try add("thread-1", 5, suffix: ".png")
    let page = await t3.latestPage("thread-1")
    XCTAssertEqual(page?.file.lastPathComponent, newest)
    let launched = try add("mcp-launch-abc", 1)
    let other = await t3.latestPage("mcp:launch:abc")
    XCTAssertEqual(other?.file.lastPathComponent, launched)
    _ = try add(String(repeating: "a", count: 80), 1)
    let cut = await t3.latestPage(String(repeating: "a", count: 90))
    XCTAssertNil(cut, "A cut-off name could belong to another thread")
  }

  func testSaysWhenARunMadeNoNewPage() async throws {
    let fake = try FakeT3()
    func page(_ number: Int) -> URL {
      fake.folder.appendingPathComponent("thread-1-00000000-0000-0000-0000-00000000000\(number)-html.html")
    }
    try Data("old".utf8).write(to: page(1))
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: page(1).path)
    let deck = try fake.deck([action()])
    await deck.refresh(deck.cards[0].id)
    XCTAssertEqual(deck.cards[0].state, .unavailable)
    XCTAssertEqual(deck.cards[0].page?.file.lastPathComponent, page(1).lastPathComponent, "The last page needs no T3 Code")

    try fake.show()
    try fake.send(status: "completed", reply: "Done")
    await deck.run(deck.cards[0].id)
    XCTAssertEqual(deck.cards[0].runProblem, "The run made no new page. This is still the previous one.")
    XCTAssertEqual(fake.text("settles"), "", "A run without its page needs a look")

    try fake.hold(true)
    let run = Task { await deck.run(deck.cards[0].id) }
    await eventually("the run started") { fake.text("sends").split(separator: "\n").count == 2 }
    XCTAssertTrue(deck.cards[0].isRefreshing)
    try Data("new".utf8).write(to: page(2))
    try fake.hold(false)
    _ = await run.value
    XCTAssertFalse(deck.cards[0].isRefreshing)
    XCTAssertNil(deck.cards[0].runProblem)
    XCTAssertEqual(deck.cards[0].page?.file.lastPathComponent, page(2).lastPathComponent)
    XCTAssertEqual(fake.text("settles"), "thread-1\n")
  }

  func testTheSwitchKeepsTheThreadQuiet() async throws {
    let fake = try FakeT3()
    try fake.show()
    try fake.send(status: "completed", reply: "Done")
    let deck = try fake.deck([Action(name: "One", thread: "thread-1", message: "rerun")])
    let id = deck.cards[0].id
    await deck.run(id)
    XCTAssertEqual(fake.text("messages"), "rerun\n")
    deck.setNotify(false, for: id)
    XCTAssertFalse(deck.cards[0].action.notify)
    XCTAssertFalse(try Config.load(from: fake.config).actions[0].notify, "The switch stays as you left it")
    await deck.run(id)
    XCTAssertEqual(
      fake.text("messages"),
      "rerun\nrerun\n\nNo notifications for this run. Skip audio notification.\n")
    XCTAssertEqual(deck.cards[0].action.message, "rerun", "Your message itself doesn't change")
  }

  func testAStoppedThreadIsNotAFailure() async throws {
    let fake = try FakeT3()
    let deck = try fake.deck([action()])
    for (status, state) in [("interrupted", Card.State.ready), ("failed", .failed)] {
      try fake.show(status: status)
      await deck.refresh(deck.cards[0].id)
      XCTAssertEqual(deck.cards[0].state, state)
    }
  }

  func testFreshContextIsPassedOn() async throws {
    let fake = try FakeT3()
    try fake.show()
    try fake.send(status: "completed")
    let deck = try fake.deck([action(fresh: true)])
    await deck.run(deck.cards[0].id)
    XCTAssertEqual(fake.text("sends"), "thread send thread-1 - --wait --json --fresh\n")
  }

  func testEditorSavesChecksAndDeletes() async throws {
    let fake = try FakeT3()
    let deck = try fake.deck([])
    var draft = Action(name: "New", thread: "t3-thread://v2/env-1/thread-1", message: "go")
    deck.edit(draft)
    await deck.saveDraft()
    XCTAssertEqual(deck.draftProblem, "T3 Code on this Mac has no thread with this ID.")
    XCTAssertTrue(deck.cards.isEmpty)
    try fake.show()
    await deck.saveDraft()
    XCTAssertNil(deck.draft)
    XCTAssertEqual(try Config.load(from: fake.config).actions.map(\.thread), ["thread-1"])
    XCTAssertEqual(deck.selection, draft.id)
    draft.name = "Renamed"
    deck.edit(draft)
    await deck.saveDraft()
    XCTAssertEqual(deck.cards.map(\.action.name), ["Renamed"])
    deck.edit(deck.cards[0].action)
    deck.deleteDraft()
    XCTAssertTrue(deck.cards.isEmpty)
    XCTAssertTrue(try Config.load(from: fake.config).actions.isEmpty)
  }

  func testATakenShortcutKeepsTheOldSettings() async throws {
    let fake = try FakeT3()
    try fake.show()
    let deck = try fake.deck([action()])
    deck.register = { config in
      if config.actions.contains(where: { $0.shortcut != nil }) { throw Failure("Taken") }
    }
    var draft = deck.cards[0].action
    draft.shortcut = "alt+1"
    deck.edit(draft)
    await deck.saveDraft()
    XCTAssertEqual(deck.draftProblem, "Taken")
    XCTAssertNil(try Config.load(from: fake.config).actions[0].shortcut)
  }

  func testABrokenFileIsKeptAndReported() async throws {
    let fake = try FakeT3()
    try fake.show()
    let deck = try fake.deck([action()])
    try "{ broken".write(to: fake.config, atomically: true, encoding: .utf8)
    deck.reload()
    XCTAssertNotNil(deck.notice)
    XCTAssertEqual(deck.cards.count, 1)
    deck.edit(action("Other"))
    await deck.saveDraft()
    XCTAssertTrue(deck.draftProblem?.hasPrefix("Fix ") == true)
    XCTAssertEqual(try String(contentsOf: fake.config, encoding: .utf8), "{ broken")
    try Config(actions: [action("Fixed")]).save(to: fake.config)
    deck.reload()
    XCTAssertNil(deck.notice)
    XCTAssertEqual(deck.cards.map(\.action.name), ["Fixed"])
  }
}
