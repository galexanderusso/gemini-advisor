// macOS notifications, without sound: every change of mode, and the cap at 80 and 100 per cent. macOS asks the user once
// whether to allow them, and holds them back during Focus by itself. In the self-test mode they go to a file of the run.
import Foundation
import UserNotifications

enum Notify {
  static func post(_ title: String, _ body: String) {
    #if PICTURE
    return
    #else
    if let t = selfTest {
      mkdir(t.standIns, 0o700)
      let fd = open(t.standIns + "/notifications.txt", O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
      if fd >= 0 { _ = "\(title) | \(body)\n".withCString { write(fd, $0, strlen($0)) }; close(fd) }
      return
    }
    let centre = UNUserNotificationCenter.current()
    centre.requestAuthorization(options: [.alert]) { granted, _ in
      guard granted else { return }
      let c = UNMutableNotificationContent(); c.title = title; c.body = body; c.sound = nil
      centre.add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
    #endif
  }
}
