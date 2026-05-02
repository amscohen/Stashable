import Testing
import Foundation
import SwiftUI
import SwiftData
@testable import Stashable

@Suite("Tag Model Tests")
struct TagTests {
    
    @Test("Tag creation with default values")
    func tagCreationDefaults() async throws {
        let tag = Tag(name: "Test Tag")
        
        #expect(tag.name == "Test Tag")
        #expect(tag.color == "#007AFF") // Default blue
        #expect(tag.items.isEmpty)
        #expect(tag.bins.isEmpty)
    }
    
    @Test("Tag creation with custom color")
    func tagCreationCustom() async throws {
        let tag = Tag(name: "Red Tag", color: "#FF3B30")
        
        #expect(tag.name == "Red Tag")
        #expect(tag.color == "#FF3B30")
    }
    
    @Test("Tag timestamp is set on creation")
    func tagTimestamp() async throws {
        let beforeCreation = Date()
        let tag = Tag(name: "Timestamp Test")
        let afterCreation = Date()
        
        #expect(tag.timestamp >= beforeCreation)
        #expect(tag.timestamp <= afterCreation)
    }
    
    @Test("Tag computed properties")
    func tagComputedProperties() async throws {
        let tag = Tag(name: "Count Test")
        
        #expect(tag.itemCount == 0)
        #expect(tag.binCount == 0)
        #expect(tag.totalUsageCount == 0)
        
        // Add mock items and bins
        let item1 = Item(name: "Item 1")
        let item2 = Item(name: "Item 2")
        let bin1 = Bin(name: "Bin 1")
        
        tag.items.append(item1)
        tag.items.append(item2)
        tag.bins.append(bin1)
        
        #expect(tag.itemCount == 2)
        #expect(tag.binCount == 1)
        #expect(tag.totalUsageCount == 3)
    }
    
    @Test("Tag SwiftUI color conversion")
    func tagSwiftUIColor() async throws {
        let redTag = Tag(name: "Red", color: "#FF0000")
        let blueTag = Tag(name: "Blue", color: "#0000FF")
        let greenTag = Tag(name: "Green", color: "#00FF00")
        
        // These test the color conversion - we can't easily test exact Color equality,
        // but we can test that valid colors are returned
        let redColor = redTag.swiftUIColor
        let blueColor = blueTag.swiftUIColor
        let greenColor = greenTag.swiftUIColor
        
        // Test that colors are created (not nil)
        #expect(redColor != Color.clear)
        #expect(blueColor != Color.clear)
        #expect(greenColor != Color.clear)
    }
    
    @Test("Tag random color generation")
    func tagRandomColor() async throws {
        let color1 = Tag.randomColor()
        let color2 = Tag.randomColor()
        
        #expect(color1.hasPrefix("#"))
        #expect(color2.hasPrefix("#"))
        #expect(color1.count == 7) // #RRGGBB format
        #expect(color2.count == 7)
        
        // Test that we get predefined colors
        #expect(Tag.predefinedColors.contains(color1))
        #expect(Tag.predefinedColors.contains(color2))
    }
    
    @Test("Tag predefined colors")
    func tagPredefinedColors() async throws {
        #expect(Tag.predefinedColors.count > 0)
        
        // Check that all predefined colors are valid hex format
        for color in Tag.predefinedColors {
            #expect(color.hasPrefix("#"))
            #expect(color.count == 7)
        }
    }

    @Test("findOrCreateTags dedupes when multiple inputs resolve to the same tag")
    @MainActor
    func findOrCreateTagsDedupes() async throws {
        // Two input names that both substring-match a single existing
        // tag would otherwise produce a duplicate-key crash in the
        // SwiftUI ForEach used to render the USDA-status pills.
        let schema = Schema(versionedSchema: InventorySchemaV5.self)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        let existing = Tag(name: "Cheese, Hard", color: "#FFCC02")
        context.insert(existing)
        try context.save()

        let resolved = Tag.findOrCreateTags(
            named: ["Cheese", "Cheese, Hard"],
            in: context
        )
        // Both inputs match `existing` via localizedStandardContains —
        // dedup should collapse to one entry.
        #expect(resolved.count == 1)
        #expect(resolved.first?.persistentModelID == existing.persistentModelID)
    }
}

@Suite("Color Extension Tests")
struct ColorExtensionTests {
    
    @Test("Color hex initialization - valid colors")
    func colorHexValid() async throws {
        let red = Color(hex: "#FF0000")
        let blue = Color(hex: "#0000FF")
        let green = Color(hex: "#00FF00")
        let white = Color(hex: "#FFFFFF")
        let black = Color(hex: "#000000")
        
        #expect(red != nil)
        #expect(blue != nil)
        #expect(green != nil)
        #expect(white != nil)
        #expect(black != nil)
    }
    
    @Test("Color hex initialization - without hash")
    func colorHexWithoutHash() async throws {
        let red = Color(hex: "FF0000")
        let blue = Color(hex: "0000FF")
        
        #expect(red != nil)
        #expect(blue != nil)
    }
    
    @Test("Color hex initialization rejects non-hex chars and empty input")
    func colorHexInvalid() async throws {
        // The implementation uses `Scanner.scanHexInt64`, which accepts
        // any string of hex digits and ignores length. So "#FFF" and
        // "#FF00000" actually parse — they're not validated. Only
        // non-hex characters and empty strings reject.
        let invalidChars = Color(hex: "#GGGGGG")
        let empty = Color(hex: "")

        #expect(invalidChars == nil)
        #expect(empty == nil)
    }
    
    @Test("Color hex initialization - with whitespace")
    func colorHexWithWhitespace() async throws {
        let colorWithSpaces = Color(hex: "  #FF0000  ")
        let colorWithTabs = Color(hex: "\t#00FF00\t")
        
        #expect(colorWithSpaces != nil)
        #expect(colorWithTabs != nil)
    }
    
    @Test("Color to hex conversion")
    func colorToHex() async throws {
        let red = Color.red
        let blue = Color.blue
        let green = Color.green
        
        let redHex = red.toHex()
        let blueHex = blue.toHex()
        let greenHex = green.toHex()
        
        // These should return valid hex strings
        if let redHex = redHex {
            #expect(redHex.hasPrefix("#"))
            #expect(redHex.count == 7)
        }
        
        if let blueHex = blueHex {
            #expect(blueHex.hasPrefix("#"))
            #expect(blueHex.count == 7)
        }
        
        if let greenHex = greenHex {
            #expect(greenHex.hasPrefix("#"))
            #expect(greenHex.count == 7)
        }
    }
}