import Foundation

/// Lets the command line talk to the running app. Only this user's session can reach it.
@MainActor
final class Control {
  private nonisolated static let name = "io.github.nagy135.thread-deck.control" as CFString
  private let handle: (String) -> String
  private var port: CFMessagePort?

  init(_ handle: @escaping (String) -> String) { self.handle = handle }

  func start() {
    var context = CFMessagePortContext(
      version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
      retain: nil, release: nil, copyDescription: nil)
    port = CFMessagePortCreateLocal(
      nil, Self.name,
      { _, _, data, info in
        guard let data, let info else { return nil }
        let request = String(decoding: data as Data, as: UTF8.self)
        let control = Unmanaged<Control>.fromOpaque(info).takeUnretainedValue()
        let reply = MainActor.assumeIsolated { control.handle(request) }
        return Unmanaged.passRetained(Data(reply.utf8) as CFData)
      }, &context, nil)
    if let port { CFMessagePortSetDispatchQueue(port, .main) }
  }

  nonisolated static func send(_ request: String) throws -> String {
    guard let remote = CFMessagePortCreateRemote(nil, name) else {
      throw Failure("Thread Deck is not running. Open it from Applications.")
    }
    var reply: Unmanaged<CFData>?
    let status = CFMessagePortSendRequest(
      remote, 0, Data(request.utf8) as CFData, 2, 5, CFRunLoopMode.defaultMode.rawValue, &reply)
    guard status == kCFMessagePortSuccess, let reply else {
      throw Failure("Thread Deck did not respond (\(status)).")
    }
    let text = String(decoding: reply.takeRetainedValue() as Data, as: UTF8.self)
    if text.hasPrefix("Error: ") { throw Failure(String(text.dropFirst(7))) }
    return text
  }
}
