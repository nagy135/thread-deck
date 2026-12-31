import Carbon.HIToolbox
import Foundation

struct Failure: Error, CustomStringConvertible {
  let description: String
  init(_ message: String) { description = message }
}

struct Shortcut: Hashable {
  let code: UInt32
  let flags: UInt32

  static let modifiers: [(String, String, UInt32)] = [
    ("ctrl", "⌃", UInt32(controlKey)), ("alt", "⌥", UInt32(optionKey)),
    ("shift", "⇧", UInt32(shiftKey)), ("cmd", "⌘", UInt32(cmdKey)),
  ]

  // Carbon registers physical virtual key codes. Names follow the ANSI layout.
  static let codes: [String: UInt32] = {
    var map: [String: UInt32] = [
      "return": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53,
      "left": 123, "right": 124, "down": 125, "up": 126,
      "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
      "forwarddelete": 117,
    ]
    let letters: [UInt32] = [
      0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46,
      45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6,
    ]
    for (key, code) in zip("abcdefghijklmnopqrstuvwxyz", letters) { map[String(key)] = code }
    let symbols: [UInt32] = [
      29, 18, 19, 20, 21, 23, 22, 26, 28, 25, 24, 27, 30, 33, 39, 41, 42, 43, 44, 47, 50,
    ]
    for (key, code) in zip(#"0123456789=-][';\,/.`"#, symbols) { map[String(key)] = code }
    let functionKeys: [UInt32] = [
      122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
    ]
    for (i, code) in functionKeys.enumerated() { map["f\(i + 1)"] = code }
    return map
  }()

  static func normalize(_ token: String) -> String {
    switch token {
    case "control", "⌃": return "ctrl"
    case "command", "⌘": return "cmd"
    case "option", "opt", "⌥": return "alt"
    case "⇧": return "shift"
    case "enter": return "return"
    case "esc": return "escape"
    default: return token
    }
  }

  init(_ text: String) throws {
    var tokens = text.lowercased().components(separatedBy: "+").map {
      Self.normalize($0.trimmingCharacters(in: .whitespaces))
    }
    guard let key = tokens.popLast(), let code = Self.codes[key] else {
      throw Failure("Unknown key in '\(text)'")
    }
    var flags: UInt32 = 0
    for token in tokens {
      guard let (_, _, bit) = Self.modifiers.first(where: { $0.0 == token }),
        flags & bit == 0
      else { throw Failure("Invalid modifier in '\(text)'") }
      flags |= bit
    }
    guard
      flags & UInt32(cmdKey | controlKey | optionKey) != 0
        || (key.hasPrefix("f") && Int(key.dropFirst()) != nil)
    else {
      throw Failure("Use Command, Option or Control with '\(text)'")
    }
    self.flags = flags
    self.code = code
  }

  init?(code: UInt32, flags: UInt32) {
    guard Self.codes.values.contains(code) else { return nil }
    self.code = code
    self.flags = flags
  }

  var key: String { Self.codes.first { $0.value == code }!.key }
  var parts: [String] { Self.modifiers.filter { flags & $0.2 != 0 }.map { $0.0 } + [key] }
  var name: String { parts.joined(separator: "+") }
  var caps: [String] {
    Self.modifiers.filter { flags & $0.2 != 0 }.map { $0.1 } + [key.uppercased()]
  }
}
