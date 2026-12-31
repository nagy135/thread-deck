import XCTest

@testable import ThreadDeck

/// A stand-in for the t3 command, so tests never reach a real thread.
/// `show.json`, `send.json` and `send.code` in its folder set the answers.
struct FakeT3 {
  let folder: URL
  var t3: T3 { T3(path: folder.appendingPathComponent("t3").path, attachments: folder) }
  var config: URL { folder.appendingPathComponent("config/config.json") }

  init() throws {
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("thread-deck-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let script = """
      #!/bin/sh
      cd "\(folder.path)"
      if [ "$2" = show ]; then
        [ -f show.json ] || { echo "Thread $3 was not found. Thread ids belong to one environment" >&2; exit 1; }
        cat show.json; exit 0
      fi
      if [ "$2" = settle ]; then echo "$3" >> settles; [ ! -f stuck ] || { echo "No." >&2; exit 1; }; exit 0; fi
      echo "$@" >> sends; cat >> messages; echo >> messages
      while [ -f hold ]; do sleep 0.02; done
      [ -f send.json ] || { echo "Lost the connection to T3 Code." >&2; exit 1; }
      cat send.json; exit "$(cat send.code 2>/dev/null || echo 0)"
      """
    let path = folder.appendingPathComponent("t3").path
    try script.write(toFile: path, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
  }

  func show(
    status: String = "completed", pending: Int = 0, active: String? = nil, reply: String = "Done.",
    title: String = "Thread runtimes", updated: String = "2026-12-31T13:19:52.441Z"
  ) throws {
    let thread: [String: Any] = [
      "title": title, "status": status, "pendingRequestCount": pending,
      "activeRunId": active ?? NSNull(), "updatedAt": updated,
      "link": "https://app.t3.codes/threads/env-1/thread-1",
    ]
    let messages = [["role": "user", "text": "rerun"], ["role": "assistant", "text": reply]]
    try write("show.json", ["thread": thread, "messages": messages, "error": NSNull()])
  }

  func send(status: String, reply: String? = nil, error: String? = nil, code: Int = 0) throws {
    try write(
      "send.json", ["status": status, "reply": reply ?? NSNull(), "error": error ?? NSNull()])
    try "\(code)".write(to: folder.appendingPathComponent("send.code"), atomically: true, encoding: .utf8)
  }

  func hold(_ on: Bool) throws {
    let file = folder.appendingPathComponent("hold")
    if on { try Data().write(to: file) } else { try FileManager.default.removeItem(at: file) }
  }

  func text(_ name: String) -> String {
    (try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)) ?? ""
  }

  private func write(_ name: String, _ value: [String: Any]) throws {
    try JSONSerialization.data(withJSONObject: value)
      .write(to: folder.appendingPathComponent(name), options: .atomic)
  }

  @MainActor func deck(_ actions: [Action]) throws -> Deck {
    try Config(actions: actions).save(to: config)
    let deck = Deck(t3: t3, file: config)
    deck.reload()
    return deck
  }
}

@MainActor
func eventually(
  _ what: String, file: StaticString = #filePath, line: UInt = #line, _ check: () -> Bool
) async {
  for _ in 0..<250 {
    if check() { return }
    try? await Task.sleep(for: .milliseconds(20))
  }
  XCTFail("Never happened: \(what)", file: file, line: line)
}
