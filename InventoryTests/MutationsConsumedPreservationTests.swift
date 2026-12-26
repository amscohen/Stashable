//
//  MutationsConsumedPreservationTests.swift
//  InventoryTests
//
//  Regression tests for V7 audit findings #1, #2, #4: the mutation
//  helpers (and the one local candidate query in
//  `ItemStorageManagerView`) must filter to active instances so a
//  stepper tap on a bin that holds both active + consumed units
//  doesn't rewrite the consumed unit's historical bin or delete it
//  outright.
//

import Testing
import Foundation
import SwiftData
@testable import Stashable

@Suite("Consumed-preservation invariants", .serialized)
@MainActor
struct MutationsConsumedPreservationTests {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            Item.self, FoodItem.self, Bin.self,
            ItemInstance.self, CustomUnit.self, Tag.self,
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [config])
    }

    // MARK: - #13: remove() preserves consumed

    @Test("InventoryMutations.remove leaves consumed instances alone")
    func removeSkipsConsumed() throws {
        let container = try makeContainer()
        let ctx = container.mainContext

        let item = Item(name: "Beans")
        let bin = Bin(name: "Pantry")
        ctx.insert(item)
        ctx.insert(bin)

        // 3 active + 1 consumed in the same bin.
        let added = InventoryMutations.add(count: 4, of: item, to: bin, in: ctx)
        let victim = try #require(added.first)
        InventoryMutations.consume(victim, in: ctx)
        try ctx.save()

        #expect(item.activeCount(in: bin) == 3)
        #expect(item.instances.count == 4)

        // Decrement by 2 — must delete 2 active rows, not touch the consumed one.
        InventoryMutations.remove(count: 2, of: item, from: bin, in: ctx)
        try ctx.save()

        #expect(item.activeCount(in: bin) == 1)
        #expect(item.instances.filter(\.isConsumed).count == 1,
                "consumed unit must survive the decrement")
        #expect(item.instances.count == 2) // 1 active + 1 consumed
    }

    @Test("InventoryMutations.remove on unallocated preserves consumed unallocated")
    func removeUnallocatedSkipsConsumed() throws {
        let container = try makeContainer()
        let ctx = container.mainContext

        let item = Item(name: "Beans")
        ctx.insert(item)

        let added = InventoryMutations.add(count: 3, of: item, to: nil, in: ctx)
        let victim = try #require(added.first)
        InventoryMutations.consume(victim, in: ctx)
        try ctx.save()

        #expect(item.unallocatedInstanceCount == 2)

        InventoryMutations.remove(count: 1, of: item, from: nil, in: ctx)
        try ctx.save()

        #expect(item.unallocatedInstanceCount == 1)
        #expect(item.instances.filter(\.isConsumed).count == 1)
    }

    // MARK: - #14: moveUnallocated() skips consumed

    @Test("InventoryMutations.moveUnallocated doesn't rewrite consumed unit's bin")
    func moveUnallocatedSkipsConsumed() throws {
        let container = try makeContainer()
        let ctx = container.mainContext

        let item = Item(name: "Beans")
        let bin = Bin(name: "Pantry")
        ctx.insert(item)
        ctx.insert(bin)

        // 2 active unallocated + 1 consumed unallocated.
        let added = InventoryMutations.add(count: 3, of: item, to: nil, in: ctx)
        let victim = try #require(added.first)
        InventoryMutations.consume(victim, in: ctx)
        try ctx.save()

        #expect(item.unallocatedInstanceCount == 2)

        // Move 2 unallocated to the bin — must move the two ACTIVE ones.
        let moved = InventoryMutations.moveUnallocated(count: 2, of: item, to: bin, in: ctx)
        try ctx.save()

        #expect(moved.count == 2)
        #expect(moved.allSatisfy { $0.isActive })
        #expect(victim.isConsumed)
        #expect(victim.bin == nil, "consumed unit's historical bin (nil) must not be rewritten")
        #expect(item.activeCount(in: bin) == 2)
    }

    // MARK: - #15: decrement works in a mixed-status bin

    @Test("Bin decrement in a mixed active+consumed bin uses active-only count")
    func binDecrementActiveOnly() throws {
        let container = try makeContainer()
        let ctx = container.mainContext

        let item = Item(name: "Beans")
        let bin = Bin(name: "Pantry")
        ctx.insert(item)
        ctx.insert(bin)

        let added = InventoryMutations.add(count: 3, of: item, to: bin, in: ctx)
        let victim = try #require(added.first)
        InventoryMutations.consume(victim, in: ctx)
        try ctx.save()

        // UI reports 2 (active). Previously, the handler counted 3
        // (active + consumed) and would silently no-op on "+1"
        // (delta = 3 − 3 = 0). Verified via activeCount since the
        // handler itself lives inside QuantityAdjustmentView; this
        // test pins the invariant QAV now relies on.
        #expect(item.activeCount(in: bin) == 2)
        #expect(victim.bin === bin, "consumed unit's bin stays as its historical location")

        // Decrement by 1 via the mutation helper — active drops to 1,
        // consumed survives in the same bin.
        InventoryMutations.remove(count: 1, of: item, from: bin, in: ctx)
        try ctx.save()

        #expect(item.activeCount(in: bin) == 1)
        #expect(victim.isConsumed)
        #expect(victim.bin === bin)
    }
}
