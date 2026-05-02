//
//  CustomUnitTests.swift
//  InventoryTests
//
//  Coverage for the `CustomUnit` model and `UnitRegistry`. The registry
//  is the single resolution path for unit identifiers app-wide — a
//  regression here would mean per-instance measurements render with
//  the wrong dimension or fail to display at all.
//

import Testing
import Foundation
import SwiftData
@testable import Stashable

@Suite("CustomUnit + UnitRegistry", .serialized)
@MainActor
struct CustomUnitTests {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            Item.self, FoodItem.self, Bin.self,
            ItemBinStorage.self, ItemInstance.self,
            CustomUnit.self, Tag.self,
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [config])
    }

    // MARK: - Built-in collisions

    @Test("isReservedIdentifier flags every built-in unit")
    func reservedIdentifiers() {
        for unit in BuiltInUnit.all {
            #expect(UnitRegistry.isReservedIdentifier(unit.identifier),
                    "\(unit.identifier) should be reserved")
        }
    }

    @Test("isReservedIdentifier returns false for arbitrary user strings")
    func userStringsNotReserved() {
        #expect(!UnitRegistry.isReservedIdentifier("stick"))
        #expect(!UnitRegistry.isReservedIdentifier("can"))
        #expect(!UnitRegistry.isReservedIdentifier("ream"))
        #expect(!UnitRegistry.isReservedIdentifier(""))
    }

    // MARK: - Resolution

    @Test("Built-in units resolve through the registry without a context lookup")
    func resolveBuiltIn() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let resolved = UnitRegistry.resolve("g", in: context)
        #expect(resolved?.identifier == "g")
        #expect(resolved?.dimension == .weight)
        #expect(resolved?.isCustom == false)
    }

    @Test("Custom units resolve from the model context")
    func resolveCustom() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let unit = CustomUnit(
            identifier: "stick",
            displayName: "Stick",
            abbreviation: "stk",
            dimension: .other
        )
        context.insert(unit)
        try context.save()

        let resolved = UnitRegistry.resolve("stick", in: context)
        #expect(resolved?.identifier == "stick")
        #expect(resolved?.displayName == "Stick")
        #expect(resolved?.abbreviation == "stk")
        #expect(resolved?.dimension == .other)
        #expect(resolved?.isCustom == true)
    }

    @Test("Unknown identifiers resolve to nil")
    func resolveUnknown() throws {
        let container = try makeContainer()
        let context = container.mainContext
        #expect(UnitRegistry.resolve("xyzzy", in: context) == nil)
    }

    @Test("Built-in shadows a colliding custom unit")
    func builtInShadowsCustom() throws {
        // The settings UI rejects this collision at save time, but the
        // registry must also be defensive — if a stale row somehow
        // exists with a built-in identifier, the built-in wins. A
        // future migration that drops the row is then safe.
        let container = try makeContainer()
        let context = container.mainContext

        let stale = CustomUnit(
            identifier: "g",
            displayName: "Grams (stale)",
            abbreviation: "?",
            dimension: .other
        )
        context.insert(stale)
        try context.save()

        let resolved = UnitRegistry.resolve("g", in: context)
        #expect(resolved?.isCustom == false)
        #expect(resolved?.displayName == "Grams")
    }

    // MARK: - allByDimension

    @Test("allByDimension groups built-ins and customs together")
    func allByDimensionGrouping() throws {
        let container = try makeContainer()
        let context = container.mainContext

        context.insert(CustomUnit(
            identifier: "stick",
            displayName: "Stick",
            abbreviation: "stk",
            dimension: .count
        ))
        try context.save()

        let grouped = UnitRegistry.allByDimension(in: context)
        let count = grouped[.count] ?? []
        #expect(count.contains(where: { $0.identifier == "ct" && !$0.isCustom }))
        #expect(count.contains(where: { $0.identifier == "stick" && $0.isCustom }))

        // Other dimensions remain populated by built-ins only.
        let weight = grouped[.weight] ?? []
        #expect(weight.contains(where: { $0.identifier == "kg" }))
        #expect(weight.allSatisfy { !$0.isCustom })
    }

    // MARK: - dimension typed accessor

    @Test("CustomUnit.dimension getter falls back to .other on unknown raw")
    func dimensionFallback() {
        let unit = CustomUnit(
            identifier: "x",
            displayName: "X",
            abbreviation: "x",
            dimension: .weight
        )
        // Set the raw string to a value MeasurementDimension doesn't know.
        unit.dimensionRaw = "made-up"
        #expect(unit.dimension == .other)
    }
}
