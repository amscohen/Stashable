//
//  ExpiringSoonTests.swift
//  InventoryTests
//
//  Coverage for the pure `ExpirationBuckets.from(_:now:)` bucketer
//  that drives the Expiring Soon view + toolbar badge. The view itself
//  is thin (just a `List` over the buckets), so testing the helper
//  exhaustively is enough — no SwiftUI hosting in tests.
//

import Testing
import Foundation
import SwiftData
@testable import Stashable

@Suite("ExpirationBuckets", .serialized)
@MainActor
struct ExpiringSoonTests {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            Item.self, FoodItem.self, Bin.self,
            ItemBinStorage.self, ItemInstance.self,
            CustomUnit.self, Tag.self,
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [config])
    }

    /// Build an instance whose `expirationDate` lands at `today + days`.
    /// Computed expiration is `dateAdded + parent.shelfLifeYears`, so we
    /// pin shelfLife=1 and back-date `dateAdded` to (today + days) − 1y.
    private func instance(
        daysFromToday days: Int,
        in context: ModelContext,
        now: Date,
        name: String = "Item"
    ) -> ItemInstance {
        let item = Item(name: name)
        context.insert(item)
        item.shelfLifeYears = 1

        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let target = cal.date(byAdding: .day, value: days, to: today)!
        let dateAdded = cal.date(byAdding: .year, value: -1, to: target)!

        let inst = ItemInstance(item: item, dateAdded: dateAdded)
        context.insert(inst)
        return inst
    }

    // MARK: - Boundaries

    @Test("Bucket boundaries: -1, 0, 30, 31, 90, 91")
    func bucketBoundaries() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let now = Date()

        let yesterday = instance(daysFromToday: -1, in: context, now: now, name: "Yesterday")
        let today     = instance(daysFromToday: 0,  in: context, now: now, name: "Today")
        let day30     = instance(daysFromToday: 30, in: context, now: now, name: "Day30")
        let day31     = instance(daysFromToday: 31, in: context, now: now, name: "Day31")
        let day90     = instance(daysFromToday: 90, in: context, now: now, name: "Day90")
        let day91     = instance(daysFromToday: 91, in: context, now: now, name: "Day91")

        let buckets = ExpirationBuckets.from(
            [yesterday, today, day30, day31, day90, day91],
            now: now
        )

        #expect(buckets.expired.contains(where: { $0 === yesterday }))
        #expect(buckets.soon.contains(where: { $0 === today }))
        #expect(buckets.soon.contains(where: { $0 === day30 }))
        #expect(buckets.upcoming.contains(where: { $0 === day31 }))
        #expect(buckets.upcoming.contains(where: { $0 === day90 }))
        #expect(buckets.later.contains(where: { $0 === day91 }))

        #expect(buckets.expired.count == 1)
        #expect(buckets.soon.count == 2)
        #expect(buckets.upcoming.count == 2)
        #expect(buckets.later.count == 1)
        #expect(buckets.totalTracked == 6)
    }

    // MARK: - Sorting within buckets

    @Test("Within a bucket, instances are sorted ascending by expirationDate")
    func sortedAscending() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let now = Date()

        // Inserted out of order on purpose.
        let day20 = instance(daysFromToday: 20, in: context, now: now, name: "Day20")
        let day5  = instance(daysFromToday: 5,  in: context, now: now, name: "Day5")
        let day15 = instance(daysFromToday: 15, in: context, now: now, name: "Day15")

        let buckets = ExpirationBuckets.from([day20, day5, day15], now: now)

        #expect(buckets.soon.count == 3)
        #expect(buckets.soon[0] === day5)
        #expect(buckets.soon[1] === day15)
        #expect(buckets.soon[2] === day20)
    }

    // MARK: - Exclusion

    @Test("Instances with no parent item are excluded (expirationDate is nil)")
    func excludesDetached() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let now = Date()

        let detached = ItemInstance(item: nil, dateAdded: now)
        context.insert(detached)
        let attached = instance(daysFromToday: 10, in: context, now: now)

        let buckets = ExpirationBuckets.from([detached, attached], now: now)

        #expect(buckets.totalTracked == 1)
        #expect(buckets.soon.count == 1)
        #expect(buckets.soon.first === attached)
    }

    // MARK: - Badge count

    @Test("attentionCount = expired + soon, ignores upcoming and later")
    func attentionCount() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let now = Date()

        let exp1 = instance(daysFromToday: -3, in: context, now: now)
        let exp2 = instance(daysFromToday: -1, in: context, now: now)
        let soonA = instance(daysFromToday: 7,  in: context, now: now)
        _ = instance(daysFromToday: 60, in: context, now: now)  // upcoming
        _ = instance(daysFromToday: 200, in: context, now: now) // later

        let buckets = ExpirationBuckets.from(
            [exp1, exp2, soonA] + [
                instance(daysFromToday: 60, in: context, now: now),
                instance(daysFromToday: 200, in: context, now: now),
            ],
            now: now
        )

        #expect(buckets.attentionCount == 3)
        #expect(buckets.expired.count == 2)
        #expect(buckets.soon.count == 1)
    }

    // MARK: - Empty input

    @Test("Empty input yields empty buckets")
    func emptyInput() {
        let buckets = ExpirationBuckets.from([], now: Date())
        #expect(buckets.totalTracked == 0)
        #expect(buckets.attentionCount == 0)
        #expect(buckets.expired.isEmpty)
        #expect(buckets.soon.isEmpty)
        #expect(buckets.upcoming.isEmpty)
        #expect(buckets.later.isEmpty)
    }

    // MARK: - Time-of-day stability

    @Test("Bucketing uses calendar days — time-of-day on `now` doesn't shift the boundary")
    func timeOfDayStability() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let cal = Calendar.current

        // An instance expiring at the start of "tomorrow" should always
        // be soon (1 day away) regardless of whether `now` is 1am or 11pm.
        let tomorrowStart = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!
        let item = Item(name: "Today-ish")
        context.insert(item)
        item.shelfLifeYears = 1
        let dateAdded = cal.date(byAdding: .year, value: -1, to: tomorrowStart)!
        let inst = ItemInstance(item: item, dateAdded: dateAdded)
        context.insert(inst)

        let earlyMorning = cal.date(bySettingHour: 1, minute: 0, second: 0, of: Date())!
        let lateNight    = cal.date(bySettingHour: 23, minute: 30, second: 0, of: Date())!

        let am = ExpirationBuckets.from([inst], now: earlyMorning)
        let pm = ExpirationBuckets.from([inst], now: lateNight)

        #expect(am.soon.count == 1)
        #expect(pm.soon.count == 1)
    }
}
