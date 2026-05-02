//
//  ConsumedHistoryTests.swift
//  InventoryTests
//
//  Tests for the pure-Swift bucketer in `ConsumedHistoryView` plus a
//  round-trip check that consume → unconsume restores active counts
//  cleanly (the path the swipe-to-restore action takes).
//

import Foundation
import Testing
import SwiftData
@testable import Stashable

@Suite("Consumed History grouping")
struct ConsumedHistoryGroupingTests {

    /// Calendar pinned to a fixed reference frame so tests don't drift
    /// across DST transitions or whatever locale the runner is in.
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// Anchor "now" for relative-window tests. 2026-05-15 12:00 UTC —
    /// gives ample room on both sides of month + 90-day boundaries.
    private var now: Date {
        DateComponents(
            calendar: calendar,
            year: 2026, month: 5, day: 15, hour: 12
        ).date!
    }

    /// Build an unattached `ItemInstance` and immediately mark it
    /// consumed at `consumedAt`. Avoids dragging in a ModelContext for
    /// pure value-type tests.
    private func consumedInstance(
        consumedAt: Date,
        price: Double? = nil
    ) -> ItemInstance {
        let inst = ItemInstance()
        inst.status = .consumed
        inst.consumedDate = consumedAt
        inst.price = price
        return inst
    }

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        DateComponents(
            calendar: calendar, year: y, month: m, day: d, hour: 12
        ).date!
    }

    @Test("Empty input → no months, zero totals")
    func empty() {
        let groups = ConsumedHistoryGroups.from([], now: now, calendar: calendar)
        #expect(groups.months.isEmpty)
        #expect(groups.totalCount == 0)
        #expect(groups.totalSpend == 0)
        #expect(groups.thisMonthCount == 0)
        #expect(groups.last90Count == 0)
    }

    @Test("Active instances are ignored")
    func ignoresActive() {
        let active = ItemInstance()
        // Status defaults to .active; consumedDate stays nil.
        let groups = ConsumedHistoryGroups.from([active], now: now, calendar: calendar)
        #expect(groups.totalCount == 0)
    }

    @Test("Consumed without consumedDate is skipped (defensive)")
    func skipsConsumedWithoutDate() {
        let inst = ItemInstance()
        inst.status = .consumed
        inst.consumedDate = nil
        let groups = ConsumedHistoryGroups.from([inst], now: now, calendar: calendar)
        #expect(groups.totalCount == 0)
    }

    @Test("Single month bucket aggregates count and price")
    func singleMonthAggregates() {
        let a = consumedInstance(consumedAt: date(2026, 5, 3), price: 4.99)
        let b = consumedInstance(consumedAt: date(2026, 5, 10), price: 12.00)
        let c = consumedInstance(consumedAt: date(2026, 5, 14), price: nil)

        let groups = ConsumedHistoryGroups.from([a, b, c], now: now, calendar: calendar)

        #expect(groups.months.count == 1)
        let month = groups.months[0]
        #expect(month.units.count == 3)
        // 4.99 + 12.00 doesn't land exactly on 16.99 in IEEE 754 — compare
        // to the cent.
        #expect(abs(month.totalSpend - 16.99) < 0.0001)
        #expect(month.pricedCount == 2)
    }

    @Test("Cross-month inputs split into separate buckets, newest first")
    func crossMonthOrder() {
        let mar = consumedInstance(consumedAt: date(2026, 3, 20), price: 2.00)
        let apr = consumedInstance(consumedAt: date(2026, 4, 5), price: 3.00)
        let may = consumedInstance(consumedAt: date(2026, 5, 1), price: 5.00)

        let groups = ConsumedHistoryGroups.from([mar, apr, may], now: now, calendar: calendar)

        #expect(groups.months.count == 3)
        #expect(calendar.component(.month, from: groups.months[0].monthStart) == 5)
        #expect(calendar.component(.month, from: groups.months[1].monthStart) == 4)
        #expect(calendar.component(.month, from: groups.months[2].monthStart) == 3)
    }

    @Test("Within a month, units sort newest-first")
    func withinMonthSort() {
        let early = consumedInstance(consumedAt: date(2026, 5, 1))
        let late = consumedInstance(consumedAt: date(2026, 5, 14))

        // Pass them in the "wrong" order to verify sort happens.
        let groups = ConsumedHistoryGroups.from([early, late], now: now, calendar: calendar)
        let units = groups.months[0].units
        #expect(units.first === late)
        #expect(units.last === early)
    }

    @Test("This-month total covers calendar month, not rolling 30 days")
    func thisMonthBoundary() {
        // May 1 is in this month; April 30 is not, even though both
        // are within ~14 days of `now` (May 15).
        let in_ = consumedInstance(consumedAt: date(2026, 5, 1), price: 10.00)
        let out = consumedInstance(consumedAt: date(2026, 4, 30), price: 99.00)

        let groups = ConsumedHistoryGroups.from([in_, out], now: now, calendar: calendar)
        #expect(groups.thisMonthCount == 1)
        #expect(groups.thisMonthSpend == 10.00)
    }

    @Test("Last-90-days window is a rolling date subtraction")
    func ninetyDayBoundary() {
        // 90 days before 2026-05-15 12:00 UTC = 2026-02-14 12:00 UTC.
        // Anything on/after that date counts; before doesn't.
        let inside = consumedInstance(consumedAt: date(2026, 2, 16), price: 1.00)
        let outside = consumedInstance(consumedAt: date(2026, 2, 10), price: 1.00)
        let recent = consumedInstance(consumedAt: date(2026, 5, 14), price: 5.00)

        let groups = ConsumedHistoryGroups.from(
            [inside, outside, recent],
            now: now,
            calendar: calendar
        )
        #expect(groups.last90Count == 2)
        #expect(groups.last90Spend == 6.00)
    }

    @Test("Prices missing on some units → spend reflects only priced ones")
    func partialPrices() {
        let priced = consumedInstance(consumedAt: date(2026, 5, 5), price: 7.50)
        let unpriced = consumedInstance(consumedAt: date(2026, 5, 6), price: nil)

        let groups = ConsumedHistoryGroups.from([priced, unpriced], now: now, calendar: calendar)
        #expect(groups.thisMonthSpend == 7.50)
        #expect(groups.thisMonthCount == 2)
        #expect(groups.months[0].pricedCount == 1)
    }
}

@Suite("Consume → Restore round-trip")
@MainActor
struct ConsumedHistoryRestoreTests {

    @Test("unconsume after consume restores active count and clears consumedDate")
    func roundTrip() throws {
        let container = try TestUtilities.makeContainer()
        let context = container.mainContext

        let item = Item(name: "Test")
        let bin = Bin(name: "Shelf")
        context.insert(item)
        context.insert(bin)
        let instances = InventoryMutations.add(count: 3, of: item, to: bin, in: context)
        try context.save()

        let target = instances[0]
        InventoryMutations.consume(target, in: context)
        try context.save()

        #expect(target.isConsumed)
        #expect(target.consumedDate != nil)
        let activeAfterConsume = item.instances.filter { $0.isActive }.count
        #expect(activeAfterConsume == 2)

        InventoryMutations.unconsume(target, in: context)
        try context.save()

        #expect(target.isActive)
        #expect(target.consumedDate == nil)
        let activeAfterRestore = item.instances.filter { $0.isActive }.count
        #expect(activeAfterRestore == 3)
    }
}
