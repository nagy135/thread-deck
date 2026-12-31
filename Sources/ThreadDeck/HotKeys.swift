import Carbon.HIToolbox

final class HotKeys {
  private static let signature: OSType = 0x5444_434B
  private var references: [Shortcut: EventHotKeyRef] = [:]
  private var shortcuts: [UInt32: Shortcut] = [:]
  private var nextID: UInt32 = 0
  private var handler: EventHandlerRef?
  private var held = Set<UInt32>()
  var pressed: ((Shortcut) -> Void)?

  init() throws {
    var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
    }
    let status = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, context in
        var id = EventHotKeyID()
        guard let context, let event,
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size,
            nil, &id) == noErr, id.signature == HotKeys.signature
        else {
          return OSStatus(eventNotHandledErr)
        }
        let keys = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
        if GetEventKind(event) == kEventHotKeyReleased {
          keys.held.remove(id.id)
        } else if let shortcut = keys.shortcuts[id.id], keys.held.insert(id.id).inserted {
          keys.pressed?(shortcut)
        }
        return noErr
      }, 2, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
    guard status == noErr else { throw Failure("Cannot install hotkey handler (\(status))") }
  }

  // Acquire every new shortcut before releasing any of the working set.
  func replace(with requested: [Shortcut]) throws {
    let previous = Set(references.keys)
    for shortcut in requested where references[shortcut] == nil {
      nextID &+= 1
      var ref: EventHotKeyRef?
      let status = RegisterEventHotKey(
        shortcut.code, shortcut.flags,
        EventHotKeyID(signature: Self.signature, id: nextID),
        GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
      guard status == noErr, let ref else {
        retainOnly(previous)
        throw Failure(
          "Cannot register \(shortcut.name) (\(status)). Check other apps and system shortcuts.")
      }
      references[shortcut] = ref
      shortcuts[nextID] = shortcut
    }
    retainOnly(Set(requested))
  }

  private func retainOnly(_ wanted: Set<Shortcut>) {
    for (id, shortcut) in shortcuts where !wanted.contains(shortcut) {
      if let ref = references.removeValue(forKey: shortcut) { UnregisterEventHotKey(ref) }
      shortcuts[id] = nil
      held.remove(id)
    }
  }

  deinit {
    if let handler { RemoveEventHandler(handler) }
    retainOnly([])
  }
}
