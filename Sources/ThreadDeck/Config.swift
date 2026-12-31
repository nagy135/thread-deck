import Foundation

struct Action: Codable, Identifiable, Equatable {
  var id = UUID().uuidString
  var name: String
  var thread: String
  var message: String
  /// Starts a new provider session, so the message has to make sense on its own.
  var fresh = false
  /// Takes the thread off the active list after a successful run.
  var settle = true
  /// Off keeps the deck quiet about its runs and asks the thread to be quiet too.
  var notify = true
  var shortcut: String?

  /// What the thread gets. The wording covers threads that send their own notifications.
  var request: String {
    notify ? message : message + "\n\nNo notifications for this run. Skip audio notification."
  }

  init(name: String, thread: String, message: String, fresh: Bool = false, settle: Bool = true,
    notify: Bool = true, shortcut: String? = nil
  ) {
    self.name = name
    self.thread = thread
    self.message = message
    self.fresh = fresh
    self.settle = settle
    self.notify = notify
    self.shortcut = shortcut
  }

  // Hand-written entries may leave out the id and the optional settings.
  init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    name = try values.decode(String.self, forKey: .name)
    thread = try values.decode(String.self, forKey: .thread)
    message = try values.decode(String.self, forKey: .message)
    fresh = try values.decodeIfPresent(Bool.self, forKey: .fresh) ?? false
    settle = try values.decodeIfPresent(Bool.self, forKey: .settle) ?? true
    notify = try values.decodeIfPresent(Bool.self, forKey: .notify) ?? true
    shortcut = try values.decodeIfPresent(String.self, forKey: .shortcut)
    id = try values.decodeIfPresent(String.self, forKey: .id) ?? "\(name)|\(thread)"
  }

  /// A trimmed copy with a plain thread ID, or an error that says what to fix.
  func validated() throws -> Action {
    var copy = self
    copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    copy.message = message.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !copy.name.isEmpty else { throw Failure("Give the action a name.") }
    guard !copy.message.isEmpty else { throw Failure("\(copy.name) needs a message to send.") }
    guard let id = ThreadReference.parse(thread) else {
      throw Failure("\(copy.name) needs a T3 Code thread link or ID.")
    }
    copy.thread = id
    copy.shortcut = try shortcut.map { try Shortcut($0).name }
    return copy
  }
}

struct Config: Codable, Equatable {
  var shortcut = "alt+shift+t"
  var actions: [Action] = []

  init(shortcut: String = "alt+shift+t", actions: [Action] = []) {
    self.shortcut = shortcut
    self.actions = actions
  }

  init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    shortcut = try values.decodeIfPresent(String.self, forKey: .shortcut) ?? "alt+shift+t"
    actions = try values.decodeIfPresent([Action].self, forKey: .actions) ?? []
  }

  static let file = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".config/thread-deck/config.json")

  func validated() throws -> Config {
    let copy = Config(shortcut: try Shortcut(shortcut).name, actions: try actions.map { try $0.validated() })
    guard Set(copy.actions.map(\.id)).count == copy.actions.count else {
      throw Failure("Two actions share the same id.")
    }
    let keys = [copy.shortcut] + copy.actions.compactMap(\.shortcut)
    if let twice = Dictionary(grouping: keys, by: { $0 }).first(where: { $1.count > 1 })?.key {
      throw Failure("\(twice) is used twice.")
    }
    return copy
  }

  var shortcuts: [Shortcut] {
    get throws { try ([shortcut] + actions.compactMap(\.shortcut)).map { try Shortcut($0) } }
  }

  static func load(from file: URL = Config.file) throws -> Config {
    guard FileManager.default.fileExists(atPath: file.path) else { return Config() }
    do {
      return try JSONDecoder().decode(Config.self, from: Data(contentsOf: file)).validated()
    } catch let error as Failure {
      throw error
    } catch {
      throw Failure("Cannot read \(file.path): \(error)")
    }
  }

  func save(to file: URL = Config.file) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    // Write through a symlink instead of replacing it.
    let target = file.resolvingSymlinksInPath()
    try FileManager.default.createDirectory(
      at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    try encoder.encode(self).write(to: target, options: .atomic)
  }
}

enum ThreadReference {
  /// Turns a thread's web address into one the desktop app opens.
  static func appLink(_ address: String) -> URL? {
    let web = "https://app.t3.codes/threads/"
    guard address.hasPrefix(web) else { return nil }
    return URL(string: "t3code://threads/" + address.dropFirst(web.count))
  }

  /// Accepts a bare ID, a T3 Code link, or the Markdown link agents print.
  static func parse(_ text: String) -> String? {
    var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if let start = text.range(of: "](t3-thread://"), text.hasSuffix(")") {
      text = String(text[text.index(start.lowerBound, offsetBy: 2)...].dropLast())
    }
    var id = text
    if let scheme = text.range(of: "://") {
      let path = text[scheme.upperBound...].prefix { $0 != "?" && $0 != "#" }
      let parts = path.split(separator: "/").map(String.init)
      if text.hasPrefix("t3-thread://") {
        // These links carry the ID as it is, including any percent signs.
        guard parts.count == 3, parts[0] == "v2" else { return nil }
        id = parts[2]
      } else {
        guard let at = parts.firstIndex(of: "threads"), parts.count == at + 3,
          let decoded = parts[at + 2].removingPercentEncoding
        else { return nil }
        id = decoded
      }
    }
    // The ID becomes a command argument, so it must never look like a flag.
    guard id.range(of: "^[A-Za-z0-9][A-Za-z0-9_:%.-]*$", options: .regularExpression) != nil,
      id.contains("-") || id.contains(":")
    else { return nil }
    return id
  }
}
