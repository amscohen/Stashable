//
//  InstanceReaderCountsUITests.swift
//  InventoryUITests
//
//  Enforces the "readers count instances, not mirrors" invariant for the
//  four screens whose read paths were switched to instance-based counts
//  in the V7-prep sweep: Items list, Item Detail, Manage Units, and
//  Adjust Quantities. Seeds one item with three units in one bin, then
//  checks each screen renders the expected count. If a reader ever
//  reverts to a legacy mirror (e.g. `storage.quantityInBin`) and the
//  mirror diverges from the instance graph, this test catches it.
//

import XCTest

final class InstanceReaderCountsUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    @MainActor
    private func launchFreshApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UI_TEST_RESET_STORE"]
        app.launch()
        return app
    }

    @MainActor
    private func tapTab(_ app: XCUIApplication, _ name: String) {
        let button = app.tabBars.buttons[name]
        XCTAssertTrue(button.waitForExistence(timeout: 5),
                      "Expected '\(name)' tab in tab bar")
        button.tap()
    }

    @MainActor
    private func seedBin(_ app: XCUIApplication, named name: String) {
        tapTab(app, "Storage")
        let addMenu = app.buttons["add-storage-menu"]
        XCTAssertTrue(addMenu.waitForExistence(timeout: 5))
        addMenu.tap()
        app.buttons["Add Bin"].tap()

        let field = app.textFields["Bin Name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)

        let nav = app.navigationBars["New Bin"]
        if nav.buttons["Save"].waitForExistence(timeout: 2) {
            nav.buttons["Save"].tap()
        } else {
            app.buttons["Save"].tap()
        }

        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 5),
                      "Seeded bin should appear in Storage list")
    }

    @MainActor
    private func seedItem(_ app: XCUIApplication, named name: String) {
        tapTab(app, "Items")
        let manualAdd = app.buttons["Add Item Manually"]
        XCTAssertTrue(manualAdd.waitForExistence(timeout: 5))
        manualAdd.tap()

        let field = app.textFields["Item Name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        app.buttons["Save"].tap()

        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 5),
                      "Seeded item should appear in Items list")
    }

    /// From the item-detail screen, insert `count` unallocated units of
    /// the current item via QuickQuantityAdjuster → QuickAddQuantitySheet.
    /// Skips the Container picker (unreliable under XCTest on iOS 26
    /// because SwiftUI's Form Picker renders as a popUpButton whose
    /// automation-type attributes conflict). Units land Unallocated;
    /// move them with `moveUnitsToBin(_:count:)` after reaching
    /// ItemStorageManagerView.
    @MainActor
    private func addUnallocatedFromDetail(
        _ app: XCUIApplication,
        count: Int
    ) {
        let addBtn = app.collectionViews.buttons["Add"].firstMatch
        let button = addBtn.waitForExistence(timeout: 3)
            ? addBtn
            : app.buttons["Add"]
        XCTAssertTrue(button.waitForExistence(timeout: 5),
                      "QuickQuantityAdjuster should show an 'Add' button")
        button.tap()

        let nav = app.navigationBars["Add Quantity"]
        XCTAssertTrue(nav.waitForExistence(timeout: 5))

        let stepper = app.steppers.firstMatch
        XCTAssertTrue(stepper.waitForExistence(timeout: 3))
        for _ in 1..<count {
            stepper.buttons["Increment"].tap()
        }

        // Default container selection is Unallocated — just commit.
        nav.buttons["Add"].tap()
        XCTAssertFalse(nav.waitForExistence(timeout: 2),
                       "Add Quantity sheet should dismiss on Add")
    }

    /// Opens Manage Units from Item Detail, moves one unallocated unit
    /// into `binName` (which creates a Distribution row with a stepper),
    /// then uses that stepper's Increment to climb from 1 to `count`.
    /// Leaves the sheet open for caller assertions.
    @MainActor
    private func moveUnitsFromDetail(
        _ app: XCUIApplication,
        binName: String,
        count: Int
    ) {
        let manage = app.buttons["Manage Units"]
        XCTAssertTrue(manage.waitForExistence(timeout: 5),
                      "ItemDetailView should expose a 'Manage Units' button")
        if !manage.isHittable {
            app.swipeUp()
        }
        manage.tap()

        let nav = app.navigationBars["Manage Units"]
        XCTAssertTrue(nav.waitForExistence(timeout: 5))

        // First Move creates a Distribution row for binName and the
        // "Move to a Bin" section disappears, so a loop of Move taps
        // won't work — step from 1 up via the per-bin stepper.
        let move = app.buttons["Move"].firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 3),
                      "Expected 'Move' button on an available-bin row")
        move.tap()

        // Bin row now reads "Quantity in \(binName): 1" with its own
        // stepper. Climb to `count` via Increment, refetching the
        // stepper by its current-value label each iteration — the label
        // (and its a11y identifier) changes with every increment.
        for currentValue in 1..<count {
            let label = "Quantity in \(binName): \(currentValue)"
            let stepper = app.steppers[label]
            XCTAssertTrue(stepper.waitForExistence(timeout: 3),
                          "Expected '\(label)' stepper")
            stepper.buttons["Increment"].tap()
        }
    }

    // MARK: - Test

    @MainActor
    func test_fourReaderScreensReflectSeededInstanceCounts() throws {
        let app = launchFreshApp()

        let binName = "Pantry"
        let itemName = "Beans"
        let count = 3

        seedBin(app, named: binName)
        seedItem(app, named: itemName)

        // Drill into the item and seed 3 unallocated units.
        app.staticTexts[itemName].tap()
        addUnallocatedFromDetail(app, count: count)

        // Move them into Pantry via ItemStorageManagerView's Move button.
        moveUnitsFromDetail(app, binName: binName, count: count)

        // --- (B) ItemStorageManagerView: stepper label "Quantity in Pantry: 3"
        let stepperLabel = "Quantity in \(binName): \(count)"
        XCTAssertTrue(
            app.staticTexts[stepperLabel].waitForExistence(timeout: 5)
                || app.steppers[stepperLabel].waitForExistence(timeout: 2),
            "ItemStorageManagerView should show '\(stepperLabel)' — per-bin count must come from item.activeCount(in:)"
        )

        // Dismiss the Manage Units sheet.
        let manageNav = app.navigationBars["Manage Units"]
        let done = manageNav.buttons["Done"]
        if done.exists {
            done.tap()
        } else {
            manageNav.buttons.firstMatch.tap()
        }

        // --- (A) ItemDetailView: Units section shows "Pantry" / 3 ---
        XCTAssertTrue(app.staticTexts[binName].waitForExistence(timeout: 5),
                      "ItemDetailView Units section should list '\(binName)'")
        XCTAssertTrue(app.staticTexts["\(count)"].waitForExistence(timeout: 5),
                      "ItemDetailView Units section should render count \(count)")

        // --- (D) QuantityAdjustmentView: Unallocated: 0, Pantry present ---
        // Reach it via QuickQuantityAdjuster → Adjust All on this same
        // screen; avoids the list-context-menu sheet's itemToAdjust race.
        let adjustAll = app.buttons["Adjust All"]
        XCTAssertTrue(adjustAll.waitForExistence(timeout: 5),
                      "ItemDetailView should expose 'Adjust All'")
        if !adjustAll.isHittable { app.swipeUp() }
        adjustAll.tap()

        let adjNav = app.navigationBars["Adjust Quantities"]
        XCTAssertTrue(adjNav.waitForExistence(timeout: 5),
                      "'Adjust Quantities' nav bar should appear")

        XCTAssertTrue(
            app.staticTexts["Unallocated: 0"].waitForExistence(timeout: 5)
                || app.steppers["Unallocated: 0"].waitForExistence(timeout: 2),
            "QuantityAdjustmentView should show 'Unallocated: 0' — comes from item.unallocatedInstanceCount"
        )
        XCTAssertTrue(
            app.staticTexts[binName].waitForExistence(timeout: 5),
            "QuantityAdjustmentView should list '\(binName)' as a per-bin row from instancesGroupedByBin"
        )

        // Dismiss the Adjust Quantities sheet so we can return to list.
        let adjCancel = adjNav.buttons["Cancel"]
        if adjCancel.exists { adjCancel.tap() } else { adjNav.buttons.firstMatch.tap() }

        // Pop back to Items list.
        if app.navigationBars.buttons.firstMatch.exists {
            app.navigationBars.buttons.firstMatch.tap()
        }

        // --- (C) InventoryListView: row shows "Qty: 3" ---
        let listNav = app.navigationBars["Inventory"]
        XCTAssertTrue(listNav.waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts["Qty: \(count)"].waitForExistence(timeout: 5),
            "ItemRowView should render 'Qty: \(count)' from item.totalQuantity"
        )
    }
}
