//
//  TagManagementView.swift
//  Inventory
//
//  Created by Aaron Cohen on 4/2/26.
//

import SwiftUI
import SwiftData

struct TagManagementView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    
    @Query(sort: \Tag.name) private var tags: [Tag]
    
    @State private var showingAddTag = false
    @State private var tagToDelete: Tag?
    @State private var showingDeleteConfirmation = false
    @State private var searchText = ""
    @State private var showingTagGenerator = false
    
    var filteredTags: [Tag] {
        if searchText.isEmpty {
            return tags
        } else {
            return tags.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        }
    }
    
    var body: some View {
        NavigationView {
            List {
                if filteredTags.isEmpty {
                    if searchText.isEmpty {
                        VStack(spacing: 16) {
                            Image(systemName: "tag")
                                .font(.system(size: 50))
                                .foregroundColor(.secondary)
                            Text("No Tags")
                                .font(.headline)
                                .foregroundColor(.secondary)
                            Text("Create tags to organize your items and containers")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                            
                            Button("Generate Sample Tags") {
                                showingTagGenerator = true
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding()
                        .frame(maxWidth: .infinity)
                    } else {
                        Text("No tags found")
                            .foregroundColor(.secondary)
                    }
                } else {
                    ForEach(filteredTags) { tag in
                        // Row taps push EditTagView. Swipe-to-delete
                        // and the context-menu Delete still work — both
                        // routes route through `deleteTag` below.
                        NavigationLink {
                            EditTagView(tag: tag)
                        } label: {
                            TagRowView(tag: tag) {
                                deleteTag(tag)
                            }
                        }
                    }
                    .onDelete(perform: deleteTags)
                }
            }
            .navigationTitle("Tags")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Search tags")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack {
                        if tags.isEmpty {
                            Button("Generate Tags") {
                                showingTagGenerator = true
                            }
                            .font(.caption)
                        }
                        
                        Button(action: { showingAddTag = true }) {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("Add Tag")
                        .accessibilityIdentifier("add-tag-button")
                    }
                }
            }
        }
        .sheet(isPresented: $showingAddTag) {
            AddTagView()
        }
        .sheet(isPresented: $showingTagGenerator) {
            TagGeneratorView()
        }
        .confirmationDialog(
            "Delete Tag",
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible,
            presenting: tagToDelete
        ) { tag in
            Button("Delete", role: .destructive) {
                deleteTag(tag)
            }
            Button("Cancel", role: .cancel) { }
        } message: { tag in
            Text("Are you sure you want to delete '\(tag.name)'? This will remove it from all \(tag.totalUsageCount) items and containers.")
        }
    }
    
    private func deleteTags(offsets: IndexSet) {
        for index in offsets {
            let tag = filteredTags[index]
            deleteTag(tag)
        }
    }
    
    private func deleteTag(_ tag: Tag) {
        modelContext.delete(tag)
        try? modelContext.save()
    }
}

struct TagRowView: View {
    let tag: Tag
    let onDelete: () -> Void
    
    var body: some View {
        HStack {
            // Tag color indicator
            Circle()
                .fill(tag.swiftUIColor)
                .frame(width: 20, height: 20)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(tag.name)
                    .font(.headline)
                
                HStack {
                    if tag.itemCount > 0 {
                        Text("\(tag.itemCount) item\(tag.itemCount == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    
                    if tag.binCount > 0 {
                        if tag.itemCount > 0 {
                            Text("•")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Text("\(tag.binCount) container\(tag.binCount == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    
                    if tag.totalUsageCount == 0 {
                        Text("Unused")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            
            Spacer()
            
            // Usage count badge
            if tag.totalUsageCount > 0 {
                Text("\(tag.totalUsageCount)")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(tag.swiftUIColor)
                    .clipShape(Capsule())
            }
        }
        .contextMenu {
            Button("Delete", role: .destructive) {
                onDelete()
            }
        }
    }
}

struct AddTagView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    
    @State private var tagName = ""
    @State private var selectedColor = Tag.randomColor()
    
    private var colorSelectionGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 16) {
            ForEach(Tag.predefinedColors, id: \.self) { colorHex in
                ColorSelectionButton(
                    colorHex: colorHex,
                    isSelected: selectedColor == colorHex
                ) {
                    selectedColor = colorHex
                }
            }
        }
        .padding(.vertical, 8)
    }
    
    private var tagPreviewView: some View {
        HStack {
            Circle()
                .fill(Color(hex: selectedColor) ?? .blue)
                .frame(width: 20, height: 20)
            
            Text(tagName.isEmpty ? "Tag name" : tagName)
                .font(.headline)
            
            Spacer()
        }
    }
    
    var body: some View {
        NavigationView {
            Form {
                Section("Tag Details") {
                    TextField("Tag name", text: $tagName)
                        .textInputAutocapitalization(.words)
                }
                
                Section("Color") {
                    colorSelectionGrid
                }
                
                Section("Preview") {
                    tagPreviewView
                }
            }
            .navigationTitle("New Tag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Save") {
                        saveTag()
                    }
                    .disabled(tagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
    
    private func saveTag() {
        let newTag = Tag(name: tagName.trimmingCharacters(in: .whitespacesAndNewlines), color: selectedColor)
        modelContext.insert(newTag)
        try? modelContext.save()
        dismiss()
    }
}

/// Edit-an-existing-tag counterpart to `AddTagView`. Same form
/// (name + color grid + preview), but the Save action mutates the
/// passed-in `Tag` instead of inserting a new one. Reached by tapping
/// a row in `TagManagementView`.
struct EditTagView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Bindable var tag: Tag

    @State private var draftName: String
    @State private var draftColor: String

    init(tag: Tag) {
        self._tag = Bindable(tag)
        self._draftName = State(initialValue: tag.name)
        self._draftColor = State(initialValue: tag.color)
    }

    private var trimmedName: String {
        draftName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasChanges: Bool {
        trimmedName != tag.name || draftColor != tag.color
    }

    private var colorSelectionGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 16) {
            ForEach(Tag.predefinedColors, id: \.self) { colorHex in
                ColorSelectionButton(
                    colorHex: colorHex,
                    isSelected: draftColor == colorHex
                ) {
                    draftColor = colorHex
                }
            }
        }
        .padding(.vertical, 8)
    }

    private var tagPreviewView: some View {
        HStack {
            Circle()
                .fill(Color(hex: draftColor) ?? .blue)
                .frame(width: 20, height: 20)

            Text(trimmedName.isEmpty ? "Tag name" : trimmedName)
                .font(.headline)

            Spacer()
        }
    }

    var body: some View {
        Form {
            Section("Tag Details") {
                TextField("Tag name", text: $draftName)
                    .textInputAutocapitalization(.words)
            }

            Section("Color") {
                colorSelectionGrid
            }

            Section("Preview") {
                tagPreviewView
            }

            // Surface the count so users see the blast radius before
            // they rename — renaming a tag carries through every item
            // and bin it's attached to (relationship, not denormalised
            // string).
            if tag.totalUsageCount > 0 {
                Section {
                    Text("Used by \(tag.itemCount) item\(tag.itemCount == 1 ? "" : "s") and \(tag.binCount) container\(tag.binCount == 1 ? "" : "s"). Renaming or recoloring updates them all.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Edit Tag")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
                    .disabled(trimmedName.isEmpty || !hasChanges)
            }
        }
    }

    private func save() {
        tag.name = trimmedName
        tag.color = draftColor
        try? modelContext.save()
        dismiss()
    }
}

struct ColorSelectionButton: View {
    let colorHex: String
    let isSelected: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Color(hex: colorHex) ?? .blue)
                .frame(width: 40, height: 40)
                .overlay(
                    Circle()
                        .stroke(isSelected ? .primary : Color.clear, lineWidth: 3)
                )
        }
    }
}

struct TagGeneratorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    
    @Query(sort: \Tag.name) private var existingTags: [Tag]
    
    @State private var selectedCategories: Set<TagCategory> = []
    @State private var isGenerating = false
    
    private var existingTagNames: Set<String> {
        Set(existingTags.map { $0.name.lowercased() })
    }
    
    var body: some View {
        NavigationView {
            List {
                Section {
                    Text("Select categories to generate useful tags for organizing your inventory")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                
                ForEach(TagCategory.allCases, id: \.self) { category in
                    TagCategoryRow(
                        category: category,
                        isSelected: selectedCategories.contains(category),
                        existingTagNames: existingTagNames
                    ) {
                        if selectedCategories.contains(category) {
                            selectedCategories.remove(category)
                        } else {
                            selectedCategories.insert(category)
                        }
                    }
                }
            }
            .navigationTitle("Generate Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Generate") {
                        generateTags()
                    }
                    .disabled(selectedCategories.isEmpty || isGenerating)
                }
            }
        }
    }
    
    private func generateTags() {
        isGenerating = true
        
        for category in selectedCategories {
            for tagData in category.tags {
                let tagName = tagData.name.lowercased()
                // Only create tag if it doesn't already exist
                if !existingTagNames.contains(tagName) {
                    let newTag = Tag(name: tagData.name, color: tagData.color)
                    modelContext.insert(newTag)
                }
            }
        }
        
        try? modelContext.save()
        dismiss()
    }
}

struct TagCategoryRow: View {
    let category: TagCategory
    let isSelected: Bool
    let existingTagNames: Set<String>
    let onToggle: () -> Void
    
    private var newTagsCount: Int {
        category.tags.filter { !existingTagNames.contains($0.name.lowercased()) }.count
    }
    
    private var existingTagsCount: Int {
        category.tags.filter { existingTagNames.contains($0.name.lowercased()) }.count
    }
    
    var body: some View {
        Button(action: onToggle) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Image(systemName: category.icon)
                            .foregroundColor(category.iconColor)
                            .frame(width: 20)
                        
                        Text(category.title)
                            .font(.headline)
                            .foregroundColor(.primary)
                    }
                    
                    Text(category.description)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.leading)
                    
                    HStack {
                        if newTagsCount > 0 {
                            Text("\(newTagsCount) new tag\(newTagsCount == 1 ? "" : "s")")
                                .font(.caption2)
                                .foregroundColor(.green)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.green.opacity(0.1))
                                .clipShape(Capsule())
                        }
                        
                        if existingTagsCount > 0 {
                            Text("\(existingTagsCount) existing")
                                .font(.caption2)
                                .foregroundColor(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.orange.opacity(0.1))
                                .clipShape(Capsule())
                        }
                    }
                }
                
                Spacer()
                
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(isSelected ? .blue : .secondary)
                    .font(.title2)
            }
        }
        .buttonStyle(PlainButtonStyle())
    }
}

enum TagCategory: CaseIterable {
    case general
    case rooms
    case electronics
    case clothing
    case kitchen
    case tools
    case sports
    case books
    case seasonal
    case priority
    case condition
    case size
    
    var title: String {
        switch self {
        case .general: return "General Categories"
        case .rooms: return "Rooms & Locations"
        case .electronics: return "Electronics"
        case .clothing: return "Clothing & Accessories"
        case .kitchen: return "Kitchen & Dining"
        case .tools: return "Tools & Hardware"
        case .sports: return "Sports & Recreation"
        case .books: return "Books & Media"
        case .seasonal: return "Seasonal Items"
        case .priority: return "Priority Levels"
        case .condition: return "Item Condition"
        case .size: return "Size Categories"
        }
    }
    
    var description: String {
        switch self {
        case .general: return "Basic categories for common items"
        case .rooms: return "Organize by location in your home"
        case .electronics: return "Devices, cables, and tech accessories"
        case .clothing: return "Apparel and fashion accessories"
        case .kitchen: return "Cooking tools and dining items"
        case .tools: return "Hardware, tools, and repair items"
        case .sports: return "Exercise and outdoor equipment"
        case .books: return "Books, documents, and media"
        case .seasonal: return "Holiday and seasonal decorations"
        case .priority: return "Importance and urgency levels"
        case .condition: return "Quality and condition status"
        case .size: return "Physical size classifications"
        }
    }
    
    var icon: String {
        switch self {
        case .general: return "tag.fill"
        case .rooms: return "house.fill"
        case .electronics: return "bolt.fill"
        case .clothing: return "tshirt.fill"
        case .kitchen: return "fork.knife"
        case .tools: return "hammer.fill"
        case .sports: return "sportscourt.fill"
        case .books: return "book.fill"
        case .seasonal: return "snowflake"
        case .priority: return "exclamationmark.triangle.fill"
        case .condition: return "star.fill"
        case .size: return "ruler.fill"
        }
    }
    
    var iconColor: Color {
        switch self {
        case .general: return .blue
        case .rooms: return .green
        case .electronics: return .yellow
        case .clothing: return .purple
        case .kitchen: return .orange
        case .tools: return .gray
        case .sports: return .red
        case .books: return .brown
        case .seasonal: return .cyan
        case .priority: return .red
        case .condition: return .yellow
        case .size: return .indigo
        }
    }
    
    var tags: [(name: String, color: String)] {
        switch self {
        case .general:
            return [
                ("Personal", "#007AFF"),
                ("Work", "#34C759"),
                ("Important", "#FF3B30"),
                ("Miscellaneous", "#8E8E93"),
                ("Collectibles", "#AF52DE"),
                ("Gifts", "#FF2D92"),
                ("Household", "#5AC8FA")
            ]
            
        case .rooms:
            return [
                ("Bedroom", "#FF9500"),
                ("Living Room", "#34C759"),
                ("Kitchen", "#FF3B30"),
                ("Bathroom", "#5AC8FA"),
                ("Garage", "#8E8E93"),
                ("Basement", "#AF52DE"),
                ("Attic", "#FFCC02"),
                ("Office", "#007AFF"),
                ("Closet", "#FF2D92")
            ]
            
        case .electronics:
            return [
                ("Cables", "#007AFF"),
                ("Chargers", "#34C759"),
                ("Audio", "#FF3B30"),
                ("Gaming", "#AF52DE"),
                ("Computer", "#8E8E93"),
                ("Phone", "#FF9500"),
                ("Camera", "#5AC8FA"),
                ("Smart Home", "#FFCC02")
            ]
            
        case .clothing:
            return [
                ("Shirts", "#007AFF"),
                ("Pants", "#34C759"),
                ("Shoes", "#FF3B30"),
                ("Accessories", "#AF52DE"),
                ("Formal", "#8E8E93"),
                ("Casual", "#FF9500"),
                ("Winter", "#5AC8FA"),
                ("Summer", "#FFCC02")
            ]
            
        case .kitchen:
            return [
                ("Cookware", "#FF3B30"),
                ("Utensils", "#34C759"),
                ("Appliances", "#007AFF"),
                ("Dishes", "#5AC8FA"),
                ("Glassware", "#AF52DE"),
                ("Bakeware", "#FF9500"),
                ("Storage", "#FFCC02")
            ]
            
        case .tools:
            return [
                ("Hand Tools", "#8E8E93"),
                ("Power Tools", "#FF3B30"),
                ("Fasteners", "#34C759"),
                ("Electrical", "#FFCC02"),
                ("Plumbing", "#5AC8FA"),
                ("Garden Tools", "#30D158"),
                ("Automotive", "#FF9500")
            ]
            
        case .sports:
            return [
                ("Fitness", "#FF3B30"),
                ("Outdoor", "#34C759"),
                ("Water Sports", "#5AC8FA"),
                ("Winter Sports", "#AF52DE"),
                ("Ball Sports", "#FF9500"),
                ("Exercise Equipment", "#8E8E93")
            ]
            
        case .books:
            return [
                ("Fiction", "#AF52DE"),
                ("Non-Fiction", "#34C759"),
                ("Reference", "#007AFF"),
                ("Textbooks", "#FF9500"),
                ("Magazines", "#5AC8FA"),
                ("Documents", "#8E8E93")
            ]
            
        case .seasonal:
            return [
                ("Christmas", "#FF3B30"),
                ("Halloween", "#FF9500"),
                ("Summer", "#FFCC02"),
                ("Winter", "#5AC8FA"),
                ("Spring", "#34C759"),
                ("Fall", "#AF52DE"),
                ("Holiday Decor", "#FF2D92")
            ]
            
        case .priority:
            return [
                ("High Priority", "#FF3B30"),
                ("Medium Priority", "#FF9500"),
                ("Low Priority", "#34C759"),
                ("Urgent", "#FF2D92"),
                ("Optional", "#8E8E93")
            ]
            
        case .condition:
            return [
                ("New", "#34C759"),
                ("Like New", "#30D158"),
                ("Good", "#FFCC02"),
                ("Fair", "#FF9500"),
                ("Poor", "#FF3B30"),
                ("Broken", "#8E8E93"),
                ("Needs Repair", "#AF52DE")
            ]
            
        case .size:
            return [
                ("Small", "#5AC8FA"),
                ("Medium", "#007AFF"),
                ("Large", "#AF52DE"),
                ("Extra Large", "#FF3B30"),
                ("Compact", "#34C759"),
                ("Oversized", "#FF9500")
            ]
        }
    }
}

// MARK: - Contextual Tag Suggestions
struct TagSuggestionEngine {
    static func suggestTags(for text: String) -> [String] {
        let lowercasedText = text.lowercased()
        var suggestions: [String] = []
        
        // Food items
        for (keywords, tags) in foodKeywords {
            if containsAny(lowercasedText, keywords: keywords) {
                suggestions.append(contentsOf: tags)
            }
        }
        
        // Electronics
        for (keywords, tags) in electronicsKeywords {
            if containsAny(lowercasedText, keywords: keywords) {
                suggestions.append(contentsOf: tags)
            }
        }
        
        // Tools
        for (keywords, tags) in toolsKeywords {
            if containsAny(lowercasedText, keywords: keywords) {
                suggestions.append(contentsOf: tags)
            }
        }
        
        // Clothing
        for (keywords, tags) in clothingKeywords {
            if containsAny(lowercasedText, keywords: keywords) {
                suggestions.append(contentsOf: tags)
            }
        }
        
        // Sports
        for (keywords, tags) in sportsKeywords {
            if containsAny(lowercasedText, keywords: keywords) {
                suggestions.append(contentsOf: tags)
            }
        }
        
        // Books
        for (keywords, tags) in booksKeywords {
            if containsAny(lowercasedText, keywords: keywords) {
                suggestions.append(contentsOf: tags)
            }
        }
        
        // Remove duplicates and return
        return Array(Set(suggestions))
    }
    
    private static func containsAny(_ text: String, keywords: [String]) -> Bool {
        return keywords.contains { keyword in
            text.contains(keyword)
        }
    }
    
    // Food keyword mappings
    private static let foodKeywords: [[String]: [String]] = [
        ["apple", "banana", "orange", "grape", "berry", "fruit"]: ["Fruits", "Fresh", "Organic"],
        ["carrot", "lettuce", "tomato", "onion", "potato", "vegetable", "veggie"]: ["Vegetables", "Fresh", "Organic"],
        ["chicken", "beef", "pork", "fish", "salmon", "meat", "turkey"]: ["Meat", "Fresh"],
        ["milk", "cheese", "yogurt", "butter", "dairy"]: ["Dairy", "Fresh"],
        ["rice", "pasta", "bread", "cereal", "oats", "grain"]: ["Grains", "Pantry"],
        ["chips", "cookies", "crackers", "candy", "chocolate", "snack"]: ["Snacks", "Pantry"],
        ["juice", "soda", "water", "coffee", "tea", "beer", "wine", "drink", "beverage"]: ["Beverages"],
        ["frozen", "ice cream", "popsicle"]: ["Frozen"],
        ["canned", "can", "jar", "jarred"]: ["Canned", "Pantry"],
        ["salt", "pepper", "spice", "seasoning", "herb"]: ["Spices", "Pantry"],
        ["flour", "sugar", "baking powder", "vanilla"]: ["Baking", "Pantry"],
        ["ketchup", "mustard", "sauce", "dressing", "mayo"]: ["Condiments", "Pantry"],
        ["organic", "natural"]: ["Organic"]
    ]
    
    // Electronics keyword mappings
    private static let electronicsKeywords: [[String]: [String]] = [
        ["cable", "usb", "hdmi", "ethernet", "wire"]: ["Cables"],
        ["charger", "adapter", "power"]: ["Chargers"],
        ["headphones", "speakers", "microphone", "audio"]: ["Audio"],
        ["xbox", "playstation", "nintendo", "game", "gaming"]: ["Gaming"],
        ["computer", "laptop", "desktop", "pc", "mac"]: ["Computer"],
        ["phone", "iphone", "android", "smartphone"]: ["Phone"],
        ["camera", "lens", "photography"]: ["Camera"],
        ["smart", "alexa", "google", "home automation"]: ["Smart Home"]
    ]
    
    // Tools keyword mappings
    private static let toolsKeywords: [[String]: [String]] = [
        ["screwdriver", "wrench", "hammer", "pliers"]: ["Hand Tools"],
        ["drill", "saw", "grinder", "power tool"]: ["Power Tools"],
        ["screw", "nail", "bolt", "nut", "fastener"]: ["Fasteners"],
        ["wire", "electrical", "outlet", "switch"]: ["Electrical"],
        ["pipe", "plumbing", "faucet", "toilet"]: ["Plumbing"],
        ["shovel", "rake", "hoe", "garden"]: ["Garden Tools"],
        ["car", "auto", "vehicle", "engine"]: ["Automotive"]
    ]
    
    // Clothing keyword mappings
    private static let clothingKeywords: [[String]: [String]] = [
        ["shirt", "blouse", "top", "tshirt", "polo"]: ["Shirts"],
        ["pants", "jeans", "trousers", "shorts"]: ["Pants"],
        ["shoes", "boots", "sneakers", "sandals"]: ["Shoes"],
        ["hat", "scarf", "gloves", "jewelry", "belt", "bag"]: ["Accessories"],
        ["suit", "dress", "formal", "tie"]: ["Formal"],
        ["casual", "everyday", "loungewear"]: ["Casual"],
        ["coat", "jacket", "winter", "warm"]: ["Winter"],
        ["summer", "light", "swimwear", "shorts"]: ["Summer"]
    ]
    
    // Sports keyword mappings
    private static let sportsKeywords: [[String]: [String]] = [
        ["gym", "workout", "fitness", "exercise"]: ["Fitness"],
        ["hiking", "camping", "outdoor", "backpack"]: ["Outdoor"],
        ["swimming", "surf", "water", "beach"]: ["Water Sports"],
        ["ski", "snowboard", "winter sports", "snow"]: ["Winter Sports"],
        ["ball", "basketball", "soccer", "tennis", "baseball"]: ["Ball Sports"],
        ["treadmill", "weights", "equipment"]: ["Exercise Equipment"]
    ]
    
    // Books keyword mappings
    private static let booksKeywords: [[String]: [String]] = [
        ["novel", "story", "fiction"]: ["Fiction"],
        ["biography", "history", "science", "non-fiction"]: ["Non-Fiction"],
        ["dictionary", "encyclopedia", "reference"]: ["Reference"],
        ["textbook", "study", "school"]: ["Textbooks"],
        ["magazine", "periodical"]: ["Magazines"],
        ["document", "paper", "file"]: ["Documents"]
    ]
}

#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: Tag.self, configurations: config)
    
    // Add sample tags
    let sampleTags = [
        Tag(name: "Electronics", color: "#007AFF"),
        Tag(name: "Fragile", color: "#FF3B30"),
        Tag(name: "Office", color: "#34C759")
    ]
    
    for tag in sampleTags {
        container.mainContext.insert(tag)
    }
    
    return TagManagementView()
        .modelContainer(container)
}