import Foundation
import Observation
import UserNotifications

/// Manages short-lived grants and limits activity across documents in an ordinary space.
@Observable final class SiteNotificationsModel {
    /// Maximum number of tab watchers sharing this space.
    static let limit = 12

    /// Whether another tab can request alerts in this space.
    var hasRoom: Bool { grants.count < Self.limit }

    private var grants: [UUID: String] = [:]
    private var last: [String: ContinuousClock.Instant] = [:]
    private var recent: [ContinuousClock.Instant] = []

    /// How many tabs are kept awake by this feature in the current space.
    var count: Int { grants.count }

    /// Asks macOS only from the owner's action on a verified page.
    ///
    /// - Parameter page: The selected page in the current ordinary window.
    func allow(_ page: PageNavigation) async {
        guard page.showingAlerts, page.canStartAlerts, let site = page.secureSite, let install = page.installSignals,
            hasRoom
        else { page.alertsDenied = true; return }
        let token = UUID()
        page.alertToken = token
        page.alertsDenied = false
        page.stopAlerts = { [weak self] in self?.remove(token) }
        #if DEBUG
            let authorized = true
        #else
            let authorized =
                (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) == true
        #endif
        guard page.alertToken == token else { return }
        guard authorized, page.showingAlerts, !Task.isCancelled, page.secureSite == site, page.canAnswerDevice,
            hasRoom, await install(site, { [weak self] in self?.post(token) }),
            page.alertToken == token, page.showingAlerts, page.secureSite == site, page.canAnswerDevice,
            !Task.isCancelled,
            hasRoom
        else {
            if page.alertToken == token { page.endAlerts(); page.alertsDenied = true }
            return
        }
        grants[token] = site
        page.alertsActive = true
    }

    /// Limits each site to one event per minute and the whole space to four.
    ///
    /// - Parameters:
    ///   - site: A verified site.
    ///   - now: The monotonic arrival time.
    /// - Returns: Whether this event fits both budgets.
    func admit(site: String, now: ContinuousClock.Instant) -> Bool {
        recent.removeAll { $0.duration(to: now) >= .seconds(60) }
        guard recent.count < 4 else { return false }
        last = last.filter { $0.value.duration(to: now) < .seconds(60) }
        guard last[site] == nil else { return false }
        last[site] = now
        recent.append(now)
        return true
    }

    private func post(_ token: UUID) {
        guard let site = grants[token], admit(site: site, now: .now) else { return }
        #if !DEBUG
            Task {
                guard grants[token] == site else { return }
                let content = UNMutableNotificationContent()
                content.title = site
                content.body = String(localized: "The unread count increased in your open tab.")
                let request = UNNotificationRequest(identifier: token.uuidString, content: content, trigger: nil)
                do { try await UNUserNotificationCenter.current().add(request) } catch { return }
                if grants[token] == nil { remove(token) }
            }
        #endif
    }

    private func remove(_ token: UUID) {
        grants[token] = nil
        #if !DEBUG
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: [token.uuidString])
            center.removeDeliveredNotifications(withIdentifiers: [token.uuidString])
        #endif
    }
}
