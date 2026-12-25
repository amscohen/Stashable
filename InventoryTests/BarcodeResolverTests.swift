//
//  BarcodeResolverTests.swift
//  InventoryTests
//
//  Covers the single-source-of-truth mapping from a scanned string to
//  an Item / ItemInstance / Bin. The resolver's match precedence is
//  load-bearing — the Barcodes tab, Quick Add, and Barcode Management
//  all expect the same resolution rules.
//

import Testing
import Foundation
import SwiftData
@testable import Stashable

@Suite("BarcodeResolver")
@MainActor
struct BarcodeResolverTests {

    // MARK: - Fixtures

    private func makeContext() throws -> ModelContext {
        let container = try TestUtilities.makeContainer()
        return ModelContext(container)
    }

    // MARK: - Trivial cases

    @Test("Empty code resolves to .notFound")
    func emptyCode() throws {
        let ctx = try makeContext()
        let item = Item(name: "Thing", barcode: "")
        ctx.insert(item)
        if case .notFound = BarcodeResolver.resolve("", items: [item], bins: []) {} else {
            Issue.record("Empty code should be .notFound even when an item has an empty barcode")
        }
    }

    @Test("Unknown code against empty collections resolves to .notFound")
    func unknownAgainstEmpty() {
        if case .notFound = BarcodeResolver.resolve("ANYTHING", items: [], bins: []) {} else {
            Issue.record("Unknown code should be .notFound")
        }
    }

    @Test("Unknown code against populated collections still resolves to .notFound")
    func unknownAgainstPopulated() throws {
        let ctx = try makeContext()
        let item = Item(name: "Thing", barcode: "KNOWN")
        ctx.insert(item)
        let bin = Bin(name: "A", identifier: "BIN-A")
        ctx.insert(bin)

        if case .notFound = BarcodeResolver.resolve("MISS", items: [item], bins: [bin]) {} else {
            Issue.record("Expected .notFound for an unmatched code")
        }
    }

    // MARK: - Match paths

    @Test("Per-instance QR resolves to .instance")
    func instanceQRMatch() throws {
        let ctx = try makeContext()
        let item = Item(name: "Thing")
        ctx.insert(item)
        let bin = Bin(name: "A", identifier: "BIN-A")
        ctx.insert(bin)

        let instances = InventoryMutations.add(count: 2, of: item, to: bin, in: ctx)
        instances[0].qrCode = "INST-1"
        instances[1].qrCode = "INST-2"

        guard case .instance(let hit) = BarcodeResolver.resolve("INST-2", items: [item], bins: [bin]) else {
            Issue.record("Expected .instance match"); return
        }
        #expect(hit.persistentModelID == instances[1].persistentModelID)
    }

    @Test("Legacy item-level QR resolves to .item")
    func itemQRMatch() throws {
        let ctx = try makeContext()
        let item = Item(name: "Thing", qrCode: "SKU-QR")
        ctx.insert(item)

        guard case .item(let hit) = BarcodeResolver.resolve("SKU-QR", items: [item], bins: []) else {
            Issue.record("Expected .item match"); return
        }
        #expect(hit.persistentModelID == item.persistentModelID)
    }

    @Test("Legacy instanceQRDates map resolves to .item")
    func legacyMapMatch() throws {
        let ctx = try makeContext()
        let item = Item(name: "Thing")
        ctx.insert(item)
        let bin = Bin(name: "A", identifier: "BIN-A")
        ctx.insert(bin)
        let storage = ItemBinStorage(
            quantityInBin: 0,
            item: item,
            bin: bin,
            instanceQRDates: ["LEGACY-QR": Date()]
        )
        ctx.insert(storage)

        guard case .item(let hit) = BarcodeResolver.resolve("LEGACY-QR", items: [item], bins: [bin]) else {
            Issue.record("Expected .item match via instanceQRDates"); return
        }
        #expect(hit.persistentModelID == item.persistentModelID)
    }

    @Test("Manufacturer barcode resolves to .item")
    func manufacturerBarcodeMatch() throws {
        let ctx = try makeContext()
        let item = Item(name: "Thing", barcode: "012345678905")
        ctx.insert(item)

        guard case .item(let hit) = BarcodeResolver.resolve("012345678905", items: [item], bins: []) else {
            Issue.record("Expected .item match"); return
        }
        #expect(hit.persistentModelID == item.persistentModelID)
    }

    @Test("Bin identifier resolves to .bin")
    func binIdentifierMatch() throws {
        let ctx = try makeContext()
        let bin = Bin(name: "Shelf 1", identifier: "BIN-ALPHA")
        ctx.insert(bin)

        guard case .bin(let hit) = BarcodeResolver.resolve("BIN-ALPHA", items: [], bins: [bin]) else {
            Issue.record("Expected .bin match"); return
        }
        #expect(hit.persistentModelID == bin.persistentModelID)
    }

    // MARK: - Precedence

    @Test("Instance QR wins over colliding item QR")
    func instanceBeatsItemQR() throws {
        let ctx = try makeContext()
        let item = Item(name: "Thing", qrCode: "COLLIDE")
        ctx.insert(item)
        let bin = Bin(name: "A", identifier: "BIN-A")
        ctx.insert(bin)
        let instances = InventoryMutations.add(count: 1, of: item, to: bin, in: ctx)
        instances[0].qrCode = "COLLIDE"

        guard case .instance = BarcodeResolver.resolve("COLLIDE", items: [item], bins: [bin]) else {
            Issue.record("Instance QR match should take precedence over item-level QR"); return
        }
    }

    @Test("Item QR wins over colliding legacy instanceQRDates entry")
    func itemQRBeatsLegacyMap() throws {
        let ctx = try makeContext()
        let item = Item(name: "Thing", qrCode: "COLLIDE")
        ctx.insert(item)
        let bin = Bin(name: "A", identifier: "BIN-A")
        ctx.insert(bin)
        let storage = ItemBinStorage(
            quantityInBin: 0, item: item, bin: bin,
            instanceQRDates: ["COLLIDE": Date()]
        )
        ctx.insert(storage)

        if case .item(let hit) = BarcodeResolver.resolve("COLLIDE", items: [item], bins: [bin]) {
            #expect(hit.persistentModelID == item.persistentModelID)
        } else {
            Issue.record("Item.qrCode should outrank instanceQRDates on a collision")
        }
    }

    @Test("Legacy map wins over colliding barcode")
    func legacyMapBeatsBarcode() throws {
        let ctx = try makeContext()
        let bin = Bin(name: "A", identifier: "BIN-A")
        ctx.insert(bin)

        // Item A owns the legacy QR entry.
        let a = Item(name: "A")
        ctx.insert(a)
        let storage = ItemBinStorage(
            quantityInBin: 0, item: a, bin: bin,
            instanceQRDates: ["COLLIDE": Date()]
        )
        ctx.insert(storage)

        // Item B has the same code as its external barcode.
        let b = Item(name: "B", barcode: "COLLIDE")
        ctx.insert(b)

        guard case .item(let hit) = BarcodeResolver.resolve("COLLIDE", items: [a, b], bins: [bin]) else {
            Issue.record("Expected .item match"); return
        }
        #expect(hit.persistentModelID == a.persistentModelID,
                "Legacy per-unit map should outrank manufacturer barcode")
    }

    @Test("Manufacturer barcode wins over colliding bin identifier")
    func barcodeBeatsBinIdentifier() throws {
        let ctx = try makeContext()
        let item = Item(name: "Thing", barcode: "SHARED-ID")
        ctx.insert(item)
        let bin = Bin(name: "Weird Name", identifier: "SHARED-ID")
        ctx.insert(bin)

        guard case .item(let hit) = BarcodeResolver.resolve("SHARED-ID", items: [item], bins: [bin]) else {
            Issue.record("Barcode should outrank bin identifier"); return
        }
        #expect(hit.persistentModelID == item.persistentModelID)
    }
}
