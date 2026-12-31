import Foundation

/// The parts of `t3 thread show --json` the deck uses.
struct Snapshot: Decodable, Equatable {
  struct Thread: Decodable, Equatable {
    let title: String
    let link: String?
    let status: String
    let activeRunId: String?
    let pendingRequestCount: Int?
    let updatedAt: String
    let settled: Bool?
  }
  struct Message: Decodable, Equatable {
    let role: String
    let text: String
  }
  let thread: Thread
  let messages: [Message]
  let error: String?

  var needsAnswer: Bool { (thread.pendingRequestCount ?? 0) > 0 }
  var isWorking: Bool {
    ["preparing", "queued", "starting", "running", "waiting"].contains(thread.status)
  }
  var hasFailed: Bool { thread.status == "failed" }
  var wasStopped: Bool { ["interrupted", "cancelled"].contains(thread.status) }
  var reply: String? { messages.last { $0.role == "assistant" && !$0.text.isEmpty }?.text }
  var updated: Date? {
    try? Date(thread.updatedAt, strategy: .iso8601.year().month().day()
      .time(includingFractionalSeconds: true))
  }
  /// Opens the thread in the desktop app. The CLI prints the web address.
  var appLink: URL? {
    thread.link.flatMap(ThreadReference.appLink)
  }
}

/// What `t3 thread send --wait --json` prints once the run is over.
struct Outcome: Decodable, Equatable {
  let status: String
  let reply: String?
  let error: String?
  var isComplete: Bool { status == "completed" }
  var needsAnswer: Bool { status == "waiting" }
}

/// A page the thread showed, as saved by T3 Code.
struct Page: Equatable {
  let file: URL
  let date: Date
}

struct T3 {
  let path: String
  let attachments: URL

  static func locate() -> T3 {
    let home = NSHomeDirectory()
    let paths = [
      "\(home)/.t3/bin/t3", "/opt/homebrew/bin/t3", "/usr/local/bin/t3", "\(home)/.local/bin/t3",
    ]
    return T3(
      path: paths.first(where: FileManager.default.isExecutableFile) ?? paths[0],
      attachments: URL(fileURLWithPath: "\(home)/.t3/userdata/attachments"))
  }

  func show(_ thread: String) async throws -> Snapshot {
    let result = try await run(
      ["thread", "show", thread, "--messages", "6", "--json"], timeout: 20)
    guard result.code == 0 else { throw Failure(Self.explain(result.error)) }
    return try Self.decode(Snapshot.self, result.output)
  }

  func settle(_ thread: String) async throws {
    let result = try await run(["thread", "settle", thread], timeout: 20)
    guard result.code == 0 else { throw Failure(Self.explain(result.error)) }
  }

  /// The newest page the thread showed. The command line doesn't report pages,
  /// so this relies on how T3 Code names its files: `<thread>-<uuid>-html.html`.
  func latestPage(_ thread: String) async -> Page? {
    let name = thread.lowercased().replacingOccurrences(
      of: "[^a-z0-9]+", with: "-", options: .regularExpression)
    // Longer names are cut off and could belong to several threads.
    guard name.count < 80 else { return nil }
    let pattern = "^\(name)-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}-html\\.html$"
    let files = (try? FileManager.default.contentsOfDirectory(atPath: attachments.path)) ?? []
    return files.filter { $0.hasPrefix(name) && $0.range(of: pattern, options: .regularExpression) != nil }
      .compactMap { file -> Page? in
        let url = attachments.appendingPathComponent(file)
        let values = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (values?[.modificationDate] as? Date).map { Page(file: url, date: $0) }
      }
      .max { $0.date < $1.date }
  }

  /// Sends once and returns when the run ends. It never retries: a lost
  /// connection says nothing about whether the thread got the message.
  func send(_ message: String, to thread: String, fresh: Bool) async throws -> Outcome {
    let result = try await run(
      ["thread", "send", thread, "-", "--wait", "--json"] + (fresh ? ["--fresh"] : []),
      input: message)
    // Failed runs and questions exit nonzero but still print their outcome.
    if let outcome = try? Self.decode(Outcome.self, result.output) { return outcome }
    throw Failure(Self.explain(result.error))
  }

  private static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
    do { return try JSONDecoder().decode(type, from: data) } catch {
      throw Failure("T3 Code sent a reply this version of Thread Deck does not understand.")
    }
  }

  private static func explain(_ text: String) -> String {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { return "The t3 command stopped without saying why." }
    // The rest of this message is advice for agents.
    if text.contains("was not found") || text.contains("is no longer available") {
      return "T3 Code on this Mac has no thread with this ID."
    }
    return text
  }

  private struct Result {
    let code: Int32
    let output: Data
    let error: String
  }

  private func run(_ arguments: [String], input: String = "", timeout: TimeInterval? = nil)
    async throws -> Result
  {
    try await withCheckedThrowingContinuation { continuation in
      // A run can take an hour. Its own thread keeps the shared pool free.
      Thread.detachNewThread {
        let process = Process()
        let (stdin, stdout, stderr) = (Pipe(), Pipe(), Pipe())
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        do { try process.run() } catch {
          return continuation.resume(
            throwing: Failure("Cannot start \(path). Open T3 Code once to install its command."))
        }
        let limit = DispatchWorkItem { process.terminate() }
        if let timeout { DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: limit) }
        try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try? stdin.fileHandleForWriting.close()
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        let error = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        limit.cancel()
        if timeout != nil, process.terminationReason == .uncaughtSignal {
          return continuation.resume(throwing: Failure("T3 Code did not answer in time."))
        }
        continuation.resume(
          returning: Result(
            code: process.terminationStatus, output: output,
            error: String(decoding: error, as: UTF8.self)))
      }
    }
  }
}
