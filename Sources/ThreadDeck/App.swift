import AppKit
import Combine
import ServiceManagement
import UserNotifications

@MainActor
final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
  private let deck = Deck()
  private var keys: HotKeys?
  private var item: NSStatusItem?
  private var watcher: AnyCancellable?
  private lazy var control = Control { [weak self] in self?.answer($0) ?? "" }
  private lazy var panel = DeckPanel(
    deck: deck, run: { [weak self] in self?.run($0) }, open: { [weak self] in self?.open($0) })

  func applicationDidFinishLaunching(_ notification: Notification) {
    UNUserNotificationCenter.current().delegate = self
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.toolTip = "Thread Deck"
    let menu = NSMenu()
    menu.delegate = self
    item.menu = menu
    self.item = item
    do {
      let keys = try HotKeys()
      keys.pressed = { [weak self] key in MainActor.assumeIsolated { self?.press(key) } }
      self.keys = keys
    } catch { deck.notice = "\(error)" }
    deck.register = { [weak self] config in try self?.keys?.replace(with: config.shortcuts) }
    deck.finished = { [weak self] card, outcome in self?.finished(card, outcome) }
    deck.reload()
    // The icon is the only sign that a run started from another app went out.
    watcher = deck.$cards.map { $0.filter { $0.run != nil }.count }.removeDuplicates()
      .sink { [weak self] count in self?.updateIcon(running: count) }
    control.start()
    // Opening the app shows the deck. Starting with the Mac stays quiet unless
    // something is wrong, such as a shortcut taken by another app.
    let launch = NSAppleEventManager.shared().currentAppleEvent
    let atLogin =
      launch?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
      == OSType(keyAELaunchedAsLogInItem)
    if !atLogin || deck.notice != nil { panel.show() }
  }

  // Opening the app again from Finder, Raycast or a launcher works like its shortcut.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if panel.isKeyWindow { panel.hide() } else { panel.show() }
    return false
  }

  private func press(_ key: Shortcut) {
    if key.name == deck.config.shortcut {
      panel.toggle()
    } else if let action = deck.config.actions.first(where: { $0.shortcut == key.name }) {
      run(action.id)
    }
  }

  private func run(_ id: String) {
    // Ask when the first run starts, so it is clear what the notifications are for.
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    Task {
      if let reason = await deck.run(id), !panel.isVisible {
        notify(title: "Thread Deck", body: reason, action: id)
      }
    }
  }

  /// Reads the setting each time, because it can change in System Settings.
  private func notificationState() -> String {
    let done = DispatchSemaphore(value: 0)
    var state = "unknown"
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      switch settings.authorizationStatus {
      case .notDetermined: state = "not asked yet"
      case .denied: state = "off in System Settings"
      default: state = "allowed"
      }
      done.signal()
    }
    return done.wait(timeout: .now() + 1) == .success ? state : "unknown"
  }

  private func answer(_ request: String) -> String {
    if request == "show" {
      panel.show()
      return "Deck opened"
    }
    if request.hasPrefix("run ") {
      let name = request.dropFirst(4).lowercased()
      let matches = deck.cards.filter { $0.action.name.lowercased() == name }
      guard matches.count == 1 else {
        return matches.isEmpty ? "Error: No action has that name." : "Error: Several actions have that name."
      }
      run(matches[0].id)
      return "Starting \(matches[0].action.name)"
    }
    let lines = deck.cards.map { "\($0.state)\t\($0.action.name)\t\($0.action.thread)" }
    let window = panel.isVisible ? "open" : "closed"
    return (["Deck: \(window), shortcut: \(deck.config.shortcut), notifications: \(notificationState())"] + lines
      + (deck.notice.map { ["Notice: \($0)"] } ?? [])).joined(separator: "\n")
  }

  private func open(_ card: Card) {
    guard let link = card.snapshot?.appLink else { return }
    panel.hide()
    NSWorkspace.shared.open(link)
  }

  private func finished(_ card: Card, _ outcome: Outcome) {
    if panel.isVisible, card.id == deck.selection {
      deck.select(card.id)
      return
    }
    // Read the switch again. It can change while the thread works.
    guard deck.config.actions.first(where: { $0.id == card.id })?.notify != false else { return }
    let title =
      outcome.isComplete
      ? "\(card.action.name) finished"
      : outcome.needsAnswer ? "\(card.action.name) needs your answer" : "\(card.action.name) failed"
    notify(
      title: title, body: Reply.summary(outcome.reply ?? outcome.error ?? ""),
      action: card.id, link: outcome.needsAnswer ? card.snapshot?.appLink : nil)
  }

  private func notify(title: String, body: String, action: String, link: URL? = nil) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = .default
    content.userInfo = ["action": action, "link": link?.absoluteString ?? ""]
    let request = UNNotificationRequest(
      identifier: UUID().uuidString, content: content, trigger: nil)
    UNUserNotificationCenter.current().add(request) { [weak self] error in
      guard let error else { return }
      Task { @MainActor in
        self?.deck.notice = "Could not show a notification: \(error.localizedDescription)"
      }
    }
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
  ) async {
    let info = response.notification.request.content.userInfo
    let (link, action) = (info["link"] as? String ?? "", info["action"] as? String ?? "")
    await MainActor.run {
      // A question can only be answered in T3 Code. Results are in the deck.
      if let url = URL(string: link) { return _ = NSWorkspace.shared.open(url) }
      deck.select(action)
      panel.show()
    }
  }

  // MARK: Menu bar

  private func updateIcon(running: Int) {
    let name = running > 0 ? "rectangle.stack.fill" : "rectangle.stack"
    let label = running > 0 ? "Thread Deck, \(running) running" : "Thread Deck"
    item?.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: label)
    item?.button?.toolTip = label
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    let caps = (try? Shortcut(deck.config.shortcut).caps.joined()) ?? ""
    add(menu, "Show Deck   \(caps)", #selector(showDeck))
    if !deck.cards.isEmpty { menu.addItem(.separator()) }
    for card in deck.cards {
      let running = card.run != nil
      let entry = add(
        menu, running ? "\(card.action.name) (running)" : "Run \(card.action.name)",
        running ? nil : #selector(runItem))
      entry.representedObject = card.id
    }
    menu.addItem(.separator())
    let login = add(menu, "Open at Login", #selector(toggleLogin))
    login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    add(menu, "Quit Thread Deck", #selector(NSApplication.terminate), target: NSApp)
  }

  @discardableResult
  private func add(_ menu: NSMenu, _ title: String, _ action: Selector?, target: AnyObject? = nil)
    -> NSMenuItem
  {
    let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
    entry.target = target ?? self
    menu.addItem(entry)
    return entry
  }

  @objc private func showDeck() { panel.show() }
  @objc private func runItem(_ sender: NSMenuItem) {
    if let id = sender.representedObject as? String { run(id) }
  }
  @objc private func toggleLogin() {
    do {
      if SMAppService.mainApp.status == .enabled {
        try SMAppService.mainApp.unregister()
      } else {
        try SMAppService.mainApp.register()
      }
    } catch {
      deck.notice = "Cannot change Open at Login: \(error.localizedDescription)"
      panel.show()
    }
  }
}
