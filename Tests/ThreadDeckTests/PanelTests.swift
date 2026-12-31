import AppKit
import Carbon.HIToolbox
import WebKit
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
    XCTAssertEqual(deck.selection, actions[1].id)
    XCTAssertEqual(ran, [], "Numbers only switch between actions")
    XCTAssertTrue(press(panel, kVK_ANSI_R))
    XCTAssertTrue(press(panel, kVK_ANSI_R, repeats: true))
    XCTAssertEqual(ran, [actions[1].id], "Holding a key must not run the action again")
    XCTAssertFalse(press(panel, kVK_ANSI_3))
    XCTAssertTrue(press(panel, kVK_DownArrow))
    XCTAssertFalse(press(panel, kVK_Return))
    XCTAssertTrue(press(panel, kVK_ANSI_R))
    XCTAssertEqual(ran.last, actions[0].id)
    XCTAssertTrue(press(panel, kVK_ANSI_O, .command))
    XCTAssertEqual(opened, [actions[0].id])

    XCTAssertTrue(press(panel, kVK_ANSI_E, .command))
    XCTAssertFalse(press(panel, kVK_ANSI_2), "Digits are text while editing")
    XCTAssertFalse(press(panel, kVK_ANSI_R), "r is text while editing")
    XCTAssertEqual(ran.count, 2)
    deck.isRecording = true
    XCTAssertTrue(press(panel, kVK_ANSI_2, .shift))
    XCTAssertTrue(deck.isRecording, "A shortcut needs Command, Option or Control")
    XCTAssertTrue(press(panel, kVK_ANSI_2, [.option, .shift]))
    XCTAssertEqual(deck.draft?.shortcut, "alt+shift+2")
    XCTAssertTrue(press(panel, kVK_Escape))
    XCTAssertNil(deck.draft)
  }

  func testCloseKeys() throws {
    let deck = try FakeT3().deck([Action(name: "One", thread: "thread-1", message: "go")])
    let panel = DeckPanel(deck: deck, run: { _ in }, open: { _ in })
    for key in [kVK_Escape, kVK_ANSI_Q] {
      panel.orderFront(nil)
      XCTAssertTrue(panel.isVisible)
      XCTAssertTrue(press(panel, key))
      XCTAssertFalse(panel.isVisible)
    }
    deck.edit(deck.cards[0].action)
    XCTAssertFalse(press(panel, kVK_ANSI_Q), "q is text while editing")
    XCTAssertNotNil(deck.draft)
  }

  /// Goes through the window's own event path, as a real key press does.
  func testClosesWhileRefreshing() async throws {
    let fake = try FakeT3()
    try fake.show()
    try fake.send(status: "completed", reply: "Done")
    try fake.hold(true)
    let file = fake.folder.appendingPathComponent("thread-1-00000000-0000-0000-0000-000000000001-html.html")
    try "<input type=checkbox autofocus>".write(to: file, atomically: true, encoding: .utf8)
    let deck = try fake.deck([Action(name: "One", thread: "thread-1", message: "go")])
    var running: Task<String?, Never>?
    let panel = DeckPanel(deck: deck, run: { id in running = Task { await deck.run(id) } }, open: { _ in })
    func send(_ code: Int) {
      panel.sendEvent(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
          context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(code))!)
    }
    func web(in view: NSView?) -> DeckWebView? {
      view as? DeckWebView ?? view?.subviews.lazy.compactMap { web(in: $0) }.first
    }
    panel.orderFront(nil)
    await deck.refresh(deck.cards[0].id)
    send(kVK_ANSI_R)
    await eventually("the thread works") { deck.cards[0].state == .working && !fake.text("sends").isEmpty }
    await eventually("the page is there") { web(in: panel.contentView) != nil }
    for clickedInPage in [false, true] {
      panel.orderFront(nil)
      panel.makeFirstResponder(clickedInPage ? web(in: panel.contentView) : nil)
      send(kVK_ANSI_Q)
      XCTAssertFalse(panel.isVisible, "Clicked in the page: \(clickedInPage)")
    }
    XCTAssertTrue(deck.cards[0].isRefreshing, "Closing the deck must not stop the run")
    try fake.hold(false)
    _ = await running?.value
  }

  func testPageLoadsKeepsItsKeysAndHandsOutLinks() async throws {
    let fake = try FakeT3()
    let file = fake.folder.appendingPathComponent("page.html")
    try """
      <style>:root{--background:#0a0a0a;--foreground:#f5f5f5}html{background:var(--background)}</style><a id=t href="https://app.t3.codes/threads/env-1/a%3Ab">t</a>
      <a id=w target=_blank href="https://example.com/x">w</a>
      <a id=f href="file:///etc/hosts">f</a><input id=box type=checkbox><input id=text><script>document.title = "ran"</script>
      """.write(to: file, atomically: true, encoding: .utf8)
    let coordinator = PageView.Coordinator()
    var links: [String] = []
    coordinator.openLink = { links.append($0.absoluteString) }
    let web = DeckWebView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    web.navigationDelegate = coordinator
    web.uiDelegate = coordinator
    web.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
    coordinator.show(Page(file: file, date: Date()), in: web)
    await eventually("the page ran its script") { web.title == "ran" }
    let color = try await web.evaluateJavaScript(
      "getComputedStyle(document.documentElement).backgroundColor") as? String
    XCTAssertEqual(color, "rgba(0, 0, 0, 0)", "The deck shows through the page")
    let surface = try await web.evaluateJavaScript(
      "getComputedStyle(document.documentElement).getPropertyValue('--background')") as? String
    XCTAssertNotEqual(surface, "#0a0a0a")
    for id in ["t", "w", "f"] {
      _ = try? await web.evaluateJavaScript("document.getElementById('\(id)').click(); 1")
    }
    _ = try? await web.evaluateJavaScript("location.href = 'https://example.com/elsewhere'; 1")
    await eventually("both links opened") { links.count >= 2 }
    try await Task.sleep(for: .milliseconds(200))
    XCTAssertEqual(links.sorted(), ["https://example.com/x", "t3code://threads/env-1/a%3Ab"])
    XCTAssertEqual(web.title, "ran", "The page must stay")

    var ran = 0
    let deck = try fake.deck([Action(name: "One", thread: "thread-1", message: "go")])
    let panel = DeckPanel(deck: deck, run: { _ in ran += 1 }, open: { _ in })
    panel.contentView?.addSubview(web)
    XCTAssertTrue(panel.makeFirstResponder(web))
    _ = try? await web.evaluateJavaScript("document.getElementById('box').focus(); 1")
    XCTAssertTrue(press(panel, kVK_ANSI_1))
    XCTAssertTrue(press(panel, kVK_ANSI_R))
    XCTAssertEqual(ran, 1, "R refreshes after a click in the page too")
    XCTAssertFalse(press(panel, kVK_DownArrow), "The page can scroll")
    _ = try? await web.evaluateJavaScript("document.getElementById('text').focus(); 1")
    await eventually("the deck knows that you type") { web.isTyping }
    for key in [kVK_ANSI_1, kVK_ANSI_R, kVK_ANSI_Q] { XCTAssertFalse(press(panel, key)) }
    XCTAssertEqual(ran, 1, "Text typed in a page must not run actions")
    _ = try? await web.evaluateJavaScript("document.getElementById('text').blur(); 1")
    await eventually("the field lost the focus") { !web.isTyping }
    XCTAssertTrue(press(panel, kVK_ANSI_R))
    XCTAssertEqual(ran, 2)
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
      Action(name: "Morning inbox", thread: "thread-1", message: "/youtrack-inbox\n\n"
        + (1...12).map { "\($0). Read every comment on the issue before you sum it up." }.joined(separator: "\n"), fresh: true),
      Action(name: "Weekly recap", thread: "thread-1", message: "Summarize last week"),
    ])
    for card in deck.cards { await deck.refresh(card.id) }
    let busy = Task { await deck.run(deck.cards[1].id) }
    await eventually("the message went out") { !fake.text("sends").isEmpty }

    for look in [NSAppearance.Name.aqua, .darkAqua] {
      try await render(deck, look, "deck", to: output)
      deck.showsMessage = true
      deck.select(deck.cards[1].id)
      try await render(deck, look, "message", to: output)
      deck.select(deck.cards[0].id)
      deck.showsMessage = false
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
    XCTAssertEqual(view.frame.size, DeckPanel.size)
    guard let folder else { return }
    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let file = "\(folder)/\(name)-\(look == .aqua ? "light" : "dark").png"
    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: file))
  }
}
