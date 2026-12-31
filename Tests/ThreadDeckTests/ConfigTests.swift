import XCTest

@testable import ThreadDeck

final class ConfigTests: XCTestCase {
  func testThreadReferences() {
    let id = "0a1b2c3d-1111-2222-3333-444455556666"
    for text in [
      id, "  \(id)\n", "https://app.t3.codes/threads/env-1/\(id)", "t3code://threads/env-1/\(id)?a=1",
      "t3-thread://v2/env-1/\(id)", "[A (nice) title](t3-thread://v2/env-1/\(id))",
    ] { XCTAssertEqual(ThreadReference.parse(text), id, text) }
    XCTAssertEqual(
      ThreadReference.parse("t3-thread://v2/env/thread:task:command%3Amcp"), "thread:task:command%3Amcp")
    XCTAssertEqual(
      ThreadReference.parse("t3code://threads/env/thread%3Atask%3Acommand%253Amcp"),
      "thread:task:command%3Amcp")
    for text in ["", "hello", "--fresh", "-x-y", "two words-here", "https://example.com/a-b", "a-b;ls"] {
      XCTAssertNil(ThreadReference.parse(text), text)
    }
  }

  func testRoundTripAndHandWrittenDefaults() throws {
    let fake = try FakeT3()
    XCTAssertEqual(try Config.load(from: fake.config), Config())
    let config = Config(actions: [Action(name: "A", thread: "a-1", message: "go", shortcut: "alt+shift+1")])
    try config.save(to: fake.config)
    XCTAssertEqual(try Config.load(from: fake.config), config)
    try #"{"actions":[{"name":"A","thread":"t3-thread://v2/e/a-1","message":"go"}]}"#
      .write(to: fake.config, atomically: true, encoding: .utf8)
    let loaded = try Config.load(from: fake.config)
    XCTAssertEqual(loaded.actions[0].thread, "a-1")
    XCTAssertFalse(loaded.actions[0].fresh)
    XCTAssertEqual(loaded, try Config.load(from: fake.config), "IDs must be stable across reloads")
  }

  func testRejectsUnusableSettings() {
    func action(_ key: String? = nil, name: String = "A", message: String = "go") -> Action {
      Action(name: name, thread: "a-1", message: message, shortcut: key)
    }
    XCTAssertThrowsError(try Config(actions: [action("option+shift+T")]).validated(), "taken by the deck")
    XCTAssertThrowsError(try Config(actions: [action("alt+1"), action("alt+1")]).validated())
    XCTAssertThrowsError(try Config(actions: [action("shift+1")]).validated())
    XCTAssertThrowsError(try action(name: " ").validated())
    XCTAssertThrowsError(try action(message: "\n").validated())
  }

  func testSavingKeepsASymlink() throws {
    let fake = try FakeT3()
    let real = fake.folder.appendingPathComponent("real.json")
    let link = fake.folder.appendingPathComponent("link.json")
    try Config().save(to: real)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
    try Config(shortcut: "alt+1").save(to: link)
    XCTAssertEqual(try Config.load(from: real).shortcut, "alt+1")
    XCTAssertNoThrow(try FileManager.default.destinationOfSymbolicLink(atPath: link.path))
  }

  func testReplyText() {
    XCTAssertEqual(
      Reply.summary("## Title\n\n- **2 threads** are `working`"), "Title • 2 threads are working")
    XCTAssertEqual(Reply.summary(String(repeating: "a", count: 500)).count, 220)
  }
}
