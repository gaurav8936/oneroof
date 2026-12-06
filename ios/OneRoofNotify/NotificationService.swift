import UserNotifications

// LAB-2807 · iPhone 1.1: the Notification Service Extension. An alert through the relay arrives as "One Roof · A
// session needs you" with `sealed` = the real text sealed to this iPhone's device key; this opens it with the key from
// the shared Keychain group and shows the real title and body (and keeps sid / choices / risky for the tap and the
// Allow / Deny buttons, exactly like an alert the Mac signs itself). If it can't open it: the generic text stays.

final class NotificationService: UNNotificationServiceExtension {
    private var handler: ((UNNotificationContent) -> Void)?
    private var best: UNMutableNotificationContent?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        handler = contentHandler
        let c = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        best = c
        let info = request.content.userInfo
        guard let sealed = info["sealed"] as? String else { return contentHandler(c) }   // a local (Mac-signed) alert
        if let key = SharedDeviceKey.load(), let a = SealedAlert.open(sealed, key: key) {
            Self.apply(a, to: c)
        } else {
            c.title = "One Roof"
            c.body = SealedAlert.generic(kind: info["kind"] as? String)
            SharedDeviceKey.noteFailure()
        }
        contentHandler(c)
    }

    /// The opened alert onto the notification (also used by the tests' description of what the extension does).
    static func apply(_ a: SealedAlert, to c: UNMutableNotificationContent) {
        c.title = a.title
        c.body = a.body
        var ui = c.userInfo
        ui["sealed"] = nil
        ui["sid"] = a.sid
        ui["mac"] = a.mac
        if let n = a.choices { ui["choices"] = n }
        if a.risky { ui["risky"] = true }
        if let f = a.file { ui["file"] = f }   // LAB-2830
        c.userInfo = ui
        c.threadIdentifier = a.file != nil ? "files" : a.sid
        if !a.category.isEmpty { c.categoryIdentifier = a.category }
    }

    override func serviceExtensionTimeWillExpire() {
        if let handler, let best {
            if best.userInfo["sealed"] != nil { best.title = "One Roof"; best.body = SealedAlert.generic(kind: best.userInfo["kind"] as? String) }
            handler(best)
        }
    }
}
