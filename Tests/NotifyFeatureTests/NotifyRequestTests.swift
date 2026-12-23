import Foundation
import ShimsCore
import Testing
import UserNotifications
@testable import NotifyFeature

/// Without the notification center itself: it needs an app bundle.
@Suite struct NotifyRequestTests {
    private func request(_ extra: Message = [:]) -> NotifyRequest? {
        NotifyRequest(["id": 7, "title": "Hi"].merging(extra) { $1 })
    }

    @Test func defaults() throws {
        let plain = try #require(request())
        #expect(plain.id == "7")
        #expect(plain.lifetime == nil)
        #expect(plain.category == nil)
        #expect(!plain.isRemovedOnExpiry)
        #expect(NotifyRequest(["title": "Hi"]) == nil)
        #expect(request(["title": ""]) == nil)
    }

    @Test func expiry() throws {
        #expect(request(["expire_ms": 1_500])?.lifetime == 1.5)
        #expect(request(["expire_ms": 0])?.lifetime == nil)
        #expect(request(["transient": true])?.isRemovedOnExpiry == true)
        #expect(request(["wait": true])?.isRemovedOnExpiry == false)
        #expect(request(["wait": true, "actions": [["id": "a", "label": "A"]]])?.isRemovedOnExpiry == true)
    }

    @Test func buttons() throws {
        let actions = [["id": "default", "label": "Open"], ["id": "a", "label": "One"], ["id": "b", "label": "Two"]]
        let both = try #require(request(["wait": true, "actions": actions]))
        let category = try #require(both.category)
        #expect(category.actions.map(\.identifier) == ["a", "b"])
        #expect(category.actions.map(\.title) == ["One", "Two"])
        #expect(category.options.contains(.customDismissAction))
        #expect(category.identifier != request(["wait": true])?.category?.identifier)

        #expect(both.answer(to: "b") == "b")
        #expect(both.answer(to: UNNotificationDefaultActionIdentifier) == "default")
        #expect(both.answer(to: UNNotificationDismissActionIdentifier) == nil)
        #expect(request(["wait": true])?.answer(to: UNNotificationDefaultActionIdentifier) == nil)
    }
}
