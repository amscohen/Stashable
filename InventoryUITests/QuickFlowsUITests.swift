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
