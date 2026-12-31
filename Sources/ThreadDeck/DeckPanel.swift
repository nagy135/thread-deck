import AppKit
import Carbon.HIToolbox
import SwiftUI

final class DeckPanel: NSPanel {
  private let deck: Deck
  private let run: (String) -> Void
  private let open: (Card) -> Void
  private var timer: Timer?
  static let size = NSSize(width: 1120, height: 800)
  override var canBecomeKey: Bool { true }

  init(deck: Deck, run: @escaping (String) -> Void, open: @escaping (Card) -> Void) {
    self.deck = deck
    self.run = run
    self.open = open
    super.init(
      contentRect: NSRect(origin: .zero, size: Self.size),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    title = "Thread Deck"
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    level = .floating
    isReleasedWhenClosed = false
    hidesOnDeactivate = false
    isMovableByWindowBackground = true
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    let host = NSHostingView(
      rootView: DeckView(deck: deck, run: run, open: open, add: { [weak self] in self?.add() }))
    host.sizingOptions = []
    contentView = host
  }

  func toggle() { if isVisible { hide() } else { show() } }

  func show() {
    deck.reload()
    if let id = deck.selection { deck.select(id) }
    let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    if !isVisible, let frame = screen?.visibleFrame {
      let size = NSSize(
        width: min(Self.size.width, frame.width - 40), height: min(Self.size.height, frame.height - 40))
      setFrame(
        NSRect(
          x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width,
          height: size.height), display: true)
    }
    if focusedPage != nil { makeFirstResponder(nil) }
    if NSApp.isHidden { NSApp.unhideWithoutActivation() }
    makeKeyAndOrderFront(nil)
    deck.refreshDue()
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.deck.refreshDue() }
    }
  }

  func hide() {
    timer?.invalidate()
    timer = nil
    orderOut(nil)
    // Opening the app from a launcher makes it active. Hand that back, or the
    // launcher takes the next press as a switch away from an app without windows.
    if NSApp.isActive { NSApp.hide(nil) }
  }

  private func add() {
    // Copying a thread link first is the usual way to get here.
    let copied = NSPasteboard.general.string(forType: .string) ?? ""
    let link = copied.contains("://") && ThreadReference.parse(copied) != nil ? copied : ""
    deck.edit(Action(name: "", thread: link, message: ""))
  }

  // An open editor stays up while you fetch a link from T3 Code.
  override func resignKey() {
    super.resignKey()
    if isVisible, deck.draft == nil { hide() }
  }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, handle(event) { return }
    // Clicking beside a page gives the keys back to the deck.
    if event.type == .leftMouseDown, focusedPage != nil,
      Self.page(around: contentView?.hitTest(event.locationInWindow)) == nil
    {
      makeFirstResponder(nil)
    }
    super.sendEvent(event)
  }

  private var focusedPage: DeckWebView? { Self.page(around: firstResponder as? NSView) }

  private static func page(around view: NSView?) -> DeckWebView? {
    sequence(first: view, next: { $0?.superview }).prefix { $0 != nil }
      .lazy.compactMap { $0 as? DeckWebView }.first
  }

  private static func digit(_ code: Int) -> Int? {
    Shortcut.codes.first { $0.value == UInt32(code) }.flatMap { Int($0.key) }
  }

  /// Returns true when the deck used the key.
  func handle(_ event: NSEvent) -> Bool {
    let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
    let code = Int(event.keyCode)
    if deck.draft != nil { return handleEditing(code, mods) }
    guard !event.isARepeat || [kVK_DownArrow, kVK_UpArrow].contains(code) else { return true }
    // After a click in a page, it gets the keys the deck has no use for, and all of them while you type.
    if let page = focusedPage, code != kVK_Escape, !mods.contains(.command) {
      let isDeckKey = [kVK_ANSI_R, kVK_ANSI_Q].contains(code) || Self.digit(code) != nil
      if page.isTyping || !mods.isEmpty || !isDeckKey { return false }
    }
    switch (code, mods) {
    case (kVK_Escape, []), (kVK_ANSI_Q, []): hide()
    case (kVK_DownArrow, []), (kVK_ANSI_J, .control), (kVK_ANSI_N, .control): deck.move(1)
    case (kVK_UpArrow, []), (kVK_ANSI_K, .control), (kVK_ANSI_P, .control): deck.move(-1)
    case (kVK_ANSI_R, []): if let id = deck.selection { run(id) }
    case (kVK_ANSI_O, .command): if let card = deck.selected { open(card) }
    case (kVK_ANSI_E, .command): if let card = deck.selected { deck.edit(card.action) }
    case (kVK_ANSI_N, .command): add()
    case (_, []):
      guard let number = Self.digit(code), deck.cards.indices.contains(number - 1) else { return false }
      deck.select(deck.cards[number - 1].id)
    // The reply text can be selected and copied.
    case (kVK_ANSI_C, .command): return edit(#selector(NSText.copy(_:)))
    default: return false
    }
    return true
  }

  private func handleEditing(_ code: Int, _ mods: NSEvent.ModifierFlags) -> Bool {
    if deck.isRecording {
      if code == kVK_Escape, mods.isEmpty {
        deck.isRecording = false
      } else if let key = Shortcut(code: UInt32(code), flags: Self.carbon(mods)),
        (try? Shortcut(key.name)) != nil
      {
        deck.draft?.shortcut = key.name
        deck.isRecording = false
      }
      return true
    }
    switch (code, mods) {
    case (kVK_Escape, []): deck.edit(nil)
    case (kVK_Return, .command): Task { await deck.saveDraft() }
    // A menu bar app has no Edit menu to provide these.
    case (kVK_ANSI_V, .command): return edit(#selector(NSText.paste(_:)))
    case (kVK_ANSI_C, .command): return edit(#selector(NSText.copy(_:)))
    case (kVK_ANSI_X, .command): return edit(#selector(NSText.cut(_:)))
    case (kVK_ANSI_A, .command): return edit(#selector(NSText.selectAll(_:)))
    case (kVK_ANSI_Z, .command): firstResponder?.undoManager?.undo()
    case (kVK_ANSI_Z, [.command, .shift]): firstResponder?.undoManager?.redo()
    default: return false
    }
    return true
  }

  private func edit(_ action: Selector) -> Bool {
    firstResponder?.tryToPerform(action, with: nil) ?? false
  }

  private static func carbon(_ mods: NSEvent.ModifierFlags) -> UInt32 {
    var flags = 0
    if mods.contains(.command) { flags |= cmdKey }
    if mods.contains(.option) { flags |= optionKey }
    if mods.contains(.control) { flags |= controlKey }
    if mods.contains(.shift) { flags |= shiftKey }
    return UInt32(flags)
  }
}
