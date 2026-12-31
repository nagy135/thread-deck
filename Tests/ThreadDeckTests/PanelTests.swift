import AppKit
import Carbon.HIToolbox
import XCTest

@testable import ThreadDeck

@MainActor
final class PanelTests: XCTestCase {
  private func press(_ panel: DeckPanel, _ code: Int, _ mods: NSEvent.ModifierFlags = [], repeats: Bool = false)
    -> Bool
  {
    panel.handle(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0,
        context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: repeats,
        keyCode: UInt16(code))!)
  }

  func testKeys() throws {
    let fake = try FakeT3()
    let actions = ["One", "Two"].map { Action(name: $0, thread: "thread-1", message: "go") }
    let deck = try fake.deck(actions)
    var ran: [String] = []
    var opened: [String] = []
    let panel = DeckPanel(deck: deck, run: { ran.append($0) }, open: { opened.append($0.id) })
    XCTAssertTrue(press(panel, kVK_ANSI_2))
    XCTAssertTrue(press(panel, kVK_ANSI_2, repeats: true))
    XCTAssertEqual(ran, [actions[1].id], "Holding a key must not run the action again")
    XCTAssertEqual(deck.selection, actions[1].id)
    XCTAssertFalse(press(panel, kVK_ANSI_3))
    XCTAssertTrue(press(panel, kVK_DownArrow))
    XCTAssertTrue(press(panel, kVK_Return))
    XCTAssertEqual(ran.last, actions[0].id)
    XCTAssertTrue(press(panel, kVK_ANSI_O, .command))
    XCTAssertEqual(opened, [actions[0].id])

    XCTAssertTrue(press(panel, kVK_ANSI_E, .command))
    XCTAssertFalse(press(panel, kVK_ANSI_2), "Digits are text while editing")
    XCTAssertEqual(ran.count, 2)
    deck.isRecording = true
    XCTAssertTrue(press(panel, kVK_ANSI_2, .shift))
    XCTAssertTrue(deck.isRecording, "A shortcut needs Command, Option or Control")
    XCTAssertTrue(press(panel, kVK_ANSI_2, [.option, .shift]))
    XCTAssertEqual(deck.draft?.shortcut, "alt+shift+2")
    XCTAssertTrue(press(panel, kVK_Escape))
    XCTAssertNil(deck.draft)
  }

  /// Set THREAD_DECK_RENDER to a folder to save pictures of each state.
  func testRender() async throws {
    let output = ProcessInfo.processInfo.environment["THREAD_DECK_RENDER"]
    let fake = try FakeT3()
    try fake.show(
      reply: """
        **2 threads are working**, with no subagents. The longest has been going for about 12 minutes.

        ## Open threads
        - 2 working, 1 active and 12 snoozed
        - The 24-hour peak is still **26**, at `00:37`

        Nothing is waiting for you.
        """, updated: Date(timeIntervalSinceNow: -720).formatted(.iso8601.year().month().day()
          .timeZone(separator: .omitted).time(includingFractionalSeconds: true)))
    try fake.hold(true)
    let deck = try fake.deck([
      Action(name: "Thread runtimes", thread: "thread-1", message: "rerun", shortcut: "alt+shift+1"),
      Action(name: "Morning inbox", thread: "thread-1", message: "/youtrack-inbox", fresh: true),
      Action(name: "Weekly recap", thread: "thread-1", message: "Summarize last week"),
    ])
    for card in deck.cards { await deck.refresh(card.id) }
    let busy = Task { await deck.run(deck.cards[1].id) }
    await eventually("the message went out") { !fake.text("sends").isEmpty }

    for look in [NSAppearance.Name.aqua, .darkAqua] {
      try await render(deck, look, "deck", to: output)
      deck.notice = "Weekly recap was not sent. Its thread is waiting for your answer."
      deck.edit(deck.cards[0].action)
      try await render(deck, look, "editor", to: output)
      deck.edit(nil)
      deck.notice = nil
    }
    try await render(try FakeT3().deck([]), .aqua, "empty", to: output)
    try fake.hold(false)
    _ = await busy.value
  }

  private func render(_ deck: Deck, _ look: NSAppearance.Name, _ name: String, to folder: String?) async throws {
    let panel = DeckPanel(deck: deck, run: { _ in }, open: { _ in })
    panel.appearance = NSAppearance(named: look)
    panel.backgroundColor = .windowBackgroundColor
    let view = try XCTUnwrap(panel.contentView)
    view.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(150))
    XCTAssertEqual(view.fittingSize, NSSize(width: 860, height: 520))
    guard let folder else { return }
    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let file = "\(folder)/\(name)-\(look == .aqua ? "light" : "dark").png"
    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: file))
  }
}
