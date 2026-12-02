import Carbon
import Cocoa

/// Global shortcuts: they work even when Crocuta isn't the active app.
///
/// With Carbon's `RegisterEventHotKey`, and not an event tap: the tap
/// asks for the Accessibility permission (or Input Monitoring), this
/// doesn't. It's still the API used by Rectangle, Raycast and the like.
///
/// The combinations are all ⌃⌥⌘ + key, and were chosen against what is
/// really on this Mac, not by eye:
///
/// - ⌃⌥Space is "Select next source in Input menu" (on by default), and
///   ⌃Space the previous one: Space with ⌃⌥ is already taken.
/// - ⌃⌥←/→ and ⌃⌥⌘←/→ belong to Rectangle (installed) in both of its
///   default sets: screen thirds and previous/next display. With a Carbon
///   hot key whoever registers first wins, and the other stays silent: the
///   arrows are ruled out, and so are ⌃←/→ (Spaces) and ⌥⌘←/→
///   (Spectacle/Chrome).
/// - ⌃⌥⌘ is used by default neither by macOS nor by almost any app, and
///   the chosen keys sit in the same position on the Italian and the
///   American keyboard (the codes are positional).
///
/// Result:
/// - ⌃⌥⌘Space  play / pause
/// - ⌃⌥⌘.      next song   (the ">" key)
/// - ⌃⌥⌘,      previous song   (the "<" key)
/// - ⌃⌥⌘M      mini player
///
/// Only known overlap: ⌃⌥⌘, and ⌃⌥⌘. are also "Decrease/Increase
/// contrast" in the Accessibility shortcuts, off by default.
///
/// The media keys F7–F9 don't go through here: they stay with
/// MPRemoteCommandCenter in NowPlayingController.
final class GlobalHotKeys {
  static let shared = GlobalHotKeys()

  private struct HotKey {
    let keyCode: Int
    let name: String
    let action: () -> Void
  }

  /// Four-letter signature that marks our hot keys in events.
  private static let signature: OSType = 0x4352_4354  // "CRCT"

  private var hotKeys: [UInt32: HotKey] = [:]
  private var refs: [EventHotKeyRef] = []
  private var handler: EventHandlerRef?

  func register() {
    guard handler == nil else { return }

    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard),
      eventKind: UInt32(kEventHotKeyPressed))
    // A C function with no context: the singleton acts as the context.
    let status = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, _ in
        guard let event else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        let err = GetEventParameter(
          event, EventParamName(kEventParamDirectObject),
          EventParamType(typeEventHotKeyID), nil,
          MemoryLayout<EventHotKeyID>.size, nil, &id)
        guard err == noErr, id.signature == GlobalHotKeys.signature else {
          return OSStatus(eventNotHandledErr)
        }
        GlobalHotKeys.shared.fire(id.id)
        return noErr
      },
      1, &spec, nil, &handler)
    guard status == noErr else {
      NSLog("Crocuta: global hot keys not installed (%d)", status)
      return
    }

    add(kVK_Space, "play/pausa") { NowPlayingController.shared?.send("toggle") }
    add(kVK_ANSI_Period, "successivo") { NowPlayingController.shared?.send("next") }
    add(kVK_ANSI_Comma, "precedente") {
      NowPlayingController.shared?.send("previous")
    }
    add(kVK_ANSI_M, "mini player") { MiniPlayerController.shared.toggle() }
  }

  private func add(_ keyCode: Int, _ name: String, _ action: @escaping () -> Void) {
    let id = UInt32(hotKeys.count + 1)
    let modifiers = UInt32(controlKey | optionKey | cmdKey)
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(
      UInt32(keyCode), modifiers,
      EventHotKeyID(signature: Self.signature, id: id),
      GetApplicationEventTarget(), 0, &ref)
    guard status == noErr, let ref else {
      // eventHotKeyExistsErr: another app already has the same combination.
      // Carry on with the others instead of giving up on all of them.
      NSLog("Crocuta: hot key %@ not registered (%d)", name, status)
      return
    }
    refs.append(ref)
    hotKeys[id] = HotKey(keyCode: keyCode, name: name, action: action)
  }

  private func fire(_ id: UInt32) {
    hotKeys[id]?.action()
  }
}
