//
//  Tag.swift
//  Inventory
//
//  Created by Aaron Cohen on 4/2/26.
//

import Foundation
import SwiftData
import SwiftUI

@Model
final class Tag {
    // Defaults on declarations are required for CloudKit record schema
    // generation — see Item for the rationale.
    var name: String = ""
    var color: String = "#007AFF" // Store color as hex string
    var timestamp: Date = Date()
    
    // Relationships
    @Relationship(deleteRule: .nullify, inverse: \Item.tags)
    var items: [Item] = []
    
    @Relationship(deleteRule: .nullify, inverse: \Bin.tags)
    var bins: [Bin] = []
    
    init(name: String, color: String = "#007AFF") {
        self.name = name
        self.color = color
        self.timestamp = Date()
    }
    
    // Computed properties
    var swiftUIColor: Color {
        Color(hex: color) ?? .blue
    }
    
    var itemCount: Int {
        items.count
    }
    
    var binCount: Int {
        bins.count
    }
    
    var totalUsageCount: Int {
        itemCount + binCount
    }
}

/// Compact, read-only badge for a `Tag`. Used by the USDA-lookup
/// status views in the Quick Add and Nutrition Facts editor flows so
/// the user can see exactly which tag landed on the item after an
/// API call.
struct TagPill: View {
    let tag: Tag

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tag.swiftUIColor)
                .frame(width: 8, height: 8)
            Text(tag.name)
                .font(.caption)
                .foregroundStyle(.primary)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 10)
        .background(
            Capsule()
                .fill(tag.swiftUIColor.opacity(0.15))
        )
        .overlay(
            Capsule()
                .stroke(tag.swiftUIColor.opacity(0.4), lineWidth: 0.5)
        )
    }
}

// Extension to convert hex string to Color
extension Color {
    init?(hex: String) {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexSanitized = hexSanitized.replacingOccurrences(of: "#", with: "")
        
        var rgb: UInt64 = 0
        
        guard Scanner(string: hexSanitized).scanHexInt64(&rgb) else { return nil }
        
        let red = Double((rgb & 0xFF0000) >> 16) / 255.0
        let green = Double((rgb & 0x00FF00) >> 8) / 255.0
        let blue = Double(rgb & 0x0000FF) / 255.0
        
        self.init(red: red, green: green, blue: blue)
    }
    
    func toHex() -> String? {
        let uic = UIColor(self)
        guard let components = uic.cgColor.components, components.count >= 3 else {
            return nil
        }
        let r = Float(components[0])
        let g = Float(components[1])
        let b = Float(components[2])
        return String(format: "#%02lX%02lX%02lX", lroundf(r * 255), lroundf(g * 255), lroundf(b * 255))
    }
}

// Predefined tag colors
extension Tag {
    static let predefinedColors = [
        "#007AFF", // Blue
        "#FF3B30", // Red
        "#34C759", // Green
        "#FF9500", // Orange
        "#AF52DE", // Purple
        "#FF2D92", // Pink
        "#5AC8FA", // Light Blue
        "#FFCC02", // Yellow
        "#FF6482", // Light Red
        "#30D158", // Light Green
        "#64D2FF", // Cyan
        "#BF5AF2", // Light Purple
        "#6AC4DC", // Teal
        "#FFD60A", // Amber
        "#32ADE6"  // Sky Blue
    ]
    
    static func randomColor() -> String {
        predefinedColors.randomElement() ?? "#007AFF"
    }
    
    // MARK: - Contextual Tag Creation
    static func findOrCreateTags(named tagNames: [String], in context: ModelContext) -> [Tag] {
        var resultTags: [Tag] = []
        // Multiple input names can collapse onto the same existing
        // tag — `localizedStandardContains` is a substring match, so
        // looking up "Cheese" and "Cheese, Hard" both resolve to the
        // existing "Cheese, Hard" tag. Dedupe by `persistentModelID`
        // here so callers (and SwiftUI ForEach) never see two
        // entries with the same identity.
        var seenIDs = Set<PersistentIdentifier>()

        for tagName in tagNames {
            let request = FetchDescriptor<Tag>(
                predicate: #Predicate { tag in
                    tag.name.localizedStandardContains(tagName)
                }
            )

            let resolved: Tag
            if let existingTag = try? context.fetch(request).first {
                resolved = existingTag
            } else {
                let newTag = Tag(name: tagName, color: colorForTagName(tagName))
                context.insert(newTag)
                resolved = newTag
            }

            if seenIDs.insert(resolved.persistentModelID).inserted {
                resultTags.append(resolved)
            }
        }

        return resultTags
    }
    
    private static func colorForTagName(_ tagName: String) -> String {
        let lowercased = tagName.lowercased()
        
        // Food-related colors
        if ["fruits", "fresh", "organic", "vegetables"].contains(lowercased) {
            return "#34C759" // Green
        } else if ["meat", "urgent", "important"].contains(lowercased) {
            return "#FF3B30" // Red
        } else if ["dairy", "beverages", "water sports"].contains(lowercased) {
            return "#5AC8FA" // Light Blue
        } else if ["grains", "baking", "snacks"].contains(lowercased) {
            return "#FFCC02" // Yellow
        } else if ["frozen", "winter"].contains(lowercased) {
            return "#64D2FF" // Cyan
        } else if ["electronics", "computer", "gaming"].contains(lowercased) {
            return "#007AFF" // Blue
        } else if ["tools", "automotive"].contains(lowercased) {
            return "#8E8E93" // Gray
        } else if ["sports", "fitness"].contains(lowercased) {
            return "#FF3B30" // Red
        } else if ["clothing", "accessories"].contains(lowercased) {
            return "#AF52DE" // Purple
        } else {
            return randomColor()
        }
    }
}