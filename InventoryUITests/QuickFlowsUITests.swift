//
//  QuickFlowsUITests.swift
//  InventoryUITests
//
//  End-to-end flows for the most-used entry points. Each test wipes
//  the on-disk store before launching via the -UI_TEST_RESET_STORE
//  hook, so scenarios don't bleed into each other across runs.
//

import XCTest

final class QuickFlowsUITests: XCTestCase {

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
                      "Expected '\(name)' tab to be present")
        button.tap()
    }

    // MARK: - Smoke

    @MainActor
    func testTabBarShowsEveryTab() throws {
        let app = launchFreshApp()

        for name in ["Items", "Storage", "Barcodes", "Tags", "Settings"] {
            let button = app.tabBars.buttons[name]
            XCTAssertTrue(button.waitForExistence(timeout: 5),
                          "Expected tab '\(name)' in the tab bar")
        }
    }

    // MARK: - Tag flow

    @MainActor
    func testAddAndDeleteTag() throws {
        let app = launchFreshApp()
        tapTab(app, "Tags")

        let addButton = app.buttons["add-tag-button"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5),
                      "Tags toolbar should expose an 'Add Tag' button")
        addButton.tap()

        let nameField = app.textFields["Tag name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5),
                      "AddTagView should present a 'Tag name' text field")
        nameField.tap()
        let tagName = "UITest-Tag-\(UUID().uuidString.prefix(8))"
        nameField.typeText(tagName)

        app.buttons["Save"].tap()

        // Row shows up in the Tags list.
        let row = app.staticTexts[tagName]
        XCTAssertTrue(row.waitForExistence(timeout: 5),
                      "New tag '\(tagName)' should appear in the Tags list")

        // Swipe-to-delete, then confirm in the confirmationDialog.
        row.swipeLeft()
        let deleteButton = app.buttons["Delete"].firstMatch
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 3),
                      "Expected a 'Delete' action after swipe")
        deleteButton.tap()

        // Confirmation dialog has its own "Delete" destructive button.
        let confirmDelete = app.scrollViews.otherElements.buttons["Delete"]
            .firstMatch
        if confirmDelete.waitForExistence(timeout: 3) {
            confirmDelete.tap()
        } else if app.buttons["Delete"].waitForExistence(timeout: 3) {
            app.buttons["Delete"].tap()
        }

        XCTAssertFalse(
            app.staticTexts[tagName].waitForExistence(timeout: 3),
            "Tag '\(tagName)' should be gone after deletion"
        )
    }

    // MARK: - Item flow

    @MainActor
    func testAddAndDeleteItemManually() throws {
        let app = launchFreshApp()
        tapTab(app, "Items")

        // Fresh store → empty state shows a center button that opens
        // ItemDetailView directly (no camera). Toolbar's own menu-based
        // + button only appears once items exist.
        let manualAdd = app.buttons["Add Item Manually"]
        XCTAssertTrue(manualAdd.waitForExistence(timeout: 5),
                      "Empty-state Items tab should expose 'Add Item Manually'")
        manualAdd.tap()

        let nameField = app.textFields["Item Name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5),
                      "Add-item form should present an 'Item Name' text field")
        nameField.tap()
        let itemName = "UITest-Item-\(UUID().uuidString.prefix(8))"
        nameField.typeText(itemName)

        app.buttons["Save"].tap()

        // Row appears in the Items list.
        let row = app.staticTexts[itemName]
        XCTAssertTrue(row.waitForExistence(timeout: 5),
                      "New item '\(itemName)' should appear in the Items list")

        // Swipe-to-delete triggers the single-item confirmation path in
        // InventoryListView.deleteItems.
        row.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 3),
                      "Expected a 'Delete' action after swipe")
        delete.tap()

        // Confirmation alert: second 'Delete' is the destructive action.
        let confirmDelete = app.alerts.buttons["Delete"]
        if confirmDelete.waitForExistence(timeout: 3) {
            confirmDelete.tap()
        } else if app.buttons["Delete"].waitForExistence(timeout: 3) {
            app.buttons["Delete"].tap()
        }

        XCTAssertFalse(
            app.staticTexts[itemName].waitForExistence(timeout: 3),
            "Item '\(itemName)' should be gone after deletion"
        )
    }

    // MARK: - Editor flows

    @MainActor
    func testEditItemNameViaDetail() throws {
        let app = launchFreshApp()
        tapTab(app, "Items")

        // Seed an item through the empty-state entry so the detail view
        // has something to edit.
        app.buttons["Add Item Manually"].tap()
        let nameField = app.textFields["Item Name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        let original = "UITest-Edit-\(UUID().uuidString.prefix(6))"
        nameField.typeText(original)
        app.buttons["Save"].tap()

        // Drill in and go through the ellipsis → Edit path.
        let row = app.staticTexts[original]
        XCTAssertTrue(row.waitForExistence(timeout: 5),
                      "Seeded item '\(original)' should be in the list")
        row.tap()

        let actionsMenu = app.buttons["item-actions-menu"]
        XCTAssertTrue(actionsMenu.waitForExistence(timeout: 5),
                      "Item detail should expose the actions menu")
        actionsMenu.tap()
        app.buttons["Edit"].tap()

        // In edit mode the Name field becomes editable again.
        let editField = app.textFields["Item Name"]
        XCTAssertTrue(editField.waitForExistence(timeout: 5))
        editField.tap()
        // Clear existing text, then type a new name.
        if let existing = editField.value as? String, !existing.isEmpty {
            editField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count))
        }
        let renamed = "Renamed-\(UUID().uuidString.prefix(6))"
        editField.typeText(renamed)

        app.buttons["Save"].tap()

        // Back out to the list and verify the rename stuck.
        if app.navigationBars.buttons.firstMatch.exists {
            app.navigationBars.buttons.firstMatch.tap()
        }
        XCTAssertTrue(
            app.staticTexts[renamed].waitForExistence(timeout: 5),
            "List should show the renamed item '\(renamed)'"
        )
        XCTAssertFalse(
            app.staticTexts[original].waitForExistence(timeout: 2),
            "Original name '\(original)' should no longer appear"
        )
    }

    /// iOS 26 occasionally collapses trailing toolbar items into a
    /// "More" overflow when a keyboard is up in a sheet. Scoping the
    /// query to the navbar (and falling back through the overflow)
    /// handles both renders.
    @MainActor
    private func tapSaveInNavBar(_ app: XCUIApplication, title: String? = nil) {
        let bar: XCUIElement = {
            if let title { return app.navigationBars[title] }
            return app.navigationBars.firstMatch
        }()
        let direct = bar.buttons["Save"]
        if direct.waitForExistence(timeout: 2), direct.isHittable {
            direct.tap()
            return
        }
        let overflow = bar.buttons["More"]
        if overflow.waitForExistence(timeout: 2) {
            overflow.tap()
            app.buttons["Save"].tap()
            return
        }
        // Last-resort global match — fails the test visibly if missing.
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 2),
                      "Could not find a Save button in nav bar or overflow")
        app.buttons["Save"].tap()
    }

    @MainActor
    func testCreateAndRenameBin() throws {
        let app = launchFreshApp()
        tapTab(app, "Storage")

        let addMenu = app.buttons["add-storage-menu"]
        XCTAssertTrue(addMenu.waitForExistence(timeout: 5),
                      "Storage toolbar should expose the add-storage menu")
        addMenu.tap()

        // Menu contents include one entry per StorageKind; "Add Bin" is
        // the common path.
        let addBin = app.buttons["Add Bin"]
        XCTAssertTrue(addBin.waitForExistence(timeout: 3),
                      "Add-storage menu should include 'Add Bin'")
        addBin.tap()

        let nameField = app.textFields["Bin Name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5),
                      "New-bin form should present a 'Bin Name' field")
        nameField.tap()
        let original = "UITest-Bin-\(UUID().uuidString.prefix(6))"
        nameField.typeText(original)
        tapSaveInNavBar(app, title: "New Bin")

        // Verify it landed in the list, then drill in to rename.
        let row = app.staticTexts[original]
        XCTAssertTrue(row.waitForExistence(timeout: 5),
                      "New bin '\(original)' should appear in the Storage list")
        row.tap()

        let editField = app.textFields["Bin Name"]
        XCTAssertTrue(editField.waitForExistence(timeout: 5),
                      "Bin detail should be editable")
        editField.tap()
        if let existing = editField.value as? String, !existing.isEmpty {
            editField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count))
        }
        let renamed = "Renamed-Bin-\(UUID().uuidString.prefix(6))"
        editField.typeText(renamed)
        tapSaveInNavBar(app, title: "Edit Bin")

        // Back to the Storage list; rename should be visible.
        if app.navigationBars.buttons.firstMatch.exists {
            app.navigationBars.buttons.firstMatch.tap()
        }
        XCTAssertTrue(
            app.staticTexts[renamed].waitForExistence(timeout: 5),
            "Storage list should show the renamed bin '\(renamed)'"
        )
    }

    // MARK: - Tab persistence

    @MainActor
    func testTabSwitchingPreservesTagList() throws {
        let app = launchFreshApp()
        tapTab(app, "Tags")

        app.buttons["add-tag-button"].tap()
        let nameField = app.textFields["Tag name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        let tagName = "Keep-\(UUID().uuidString.prefix(6))"
        nameField.typeText(tagName)
        app.buttons["Save"].tap()

        XCTAssertTrue(app.staticTexts[tagName].waitForExistence(timeout: 5))

        tapTab(app, "Items")
        tapTab(app, "Barcodes")
        tapTab(app, "Tags")

        XCTAssertTrue(
            app.staticTexts[tagName].waitForExistence(timeout: 5),
            "Tag '\(tagName)' should still be in the Tags list after switching tabs"
        )
    }
}
