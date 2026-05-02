//
//  TagSelector.swift
//  Inventory
//
//  Created by Aaron Cohen on 4/2/26.
//

import SwiftUI
import SwiftData

struct TagSelector: View {
    @Binding var selectedTags: [Tag]
    let allTags: [Tag]
    let onCreateTag: ((Tag) -> Void)?
    
    @State private var showingCreateTag = false
    @State private var searchText = ""
    
    var filteredTags: [Tag] {
        if searchText.isEmpty {
            return allTags
        } else {
            return allTags.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        }
    }
    
    var body: some View {
        VStack(spacing: 0) {
            // Search bar
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                
                TextField("Search tags", text: $searchText)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                
                if !searchText.isEmpty {
                    Button("Clear") {
                        searchText = ""
                    }
                    .font(.caption)
                }
            }
            .padding()
            
            // Selected tags section
            if !selectedTags.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Selected Tags")
                        .font(.headline)
                        .padding(.horizontal)
                    
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 8) {
                            ForEach(selectedTags) { tag in
                                TagChip(tag: tag, isSelected: true) {
                                    removeTag(tag)
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                }
                .padding(.bottom)
                
                Divider()
            }
            
            // Available tags
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if filteredTags.isEmpty && !searchText.isEmpty {
                        VStack(spacing: 12) {
                            Text("No tags found for '\(searchText)'")
                                .foregroundColor(.secondary)
                            
                            Button("Create '\(searchText)' tag") {
                                createNewTag(name: searchText)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding()
                    } else {
                        Text("All Tags")
                            .font(.headline)
                            .padding(.horizontal)
                        
                        LazyVGrid(columns: [
                            GridItem(.adaptive(minimum: 120, maximum: 200))
                        ], spacing: 8) {
                            ForEach(filteredTags) { tag in
                                let isSelected = selectedTags.contains { $0.id == tag.id }
                                TagChip(tag: tag, isSelected: isSelected) {
                                    if isSelected {
                                        removeTag(tag)
                                    } else {
                                        addTag(tag)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                }
            }
        }
        .sheet(isPresented: $showingCreateTag) {
            AddTagView()
        }
    }
    
    private func addTag(_ tag: Tag) {
        if !selectedTags.contains(where: { $0.id == tag.id }) {
            selectedTags.append(tag)
        }
    }
    
    private func removeTag(_ tag: Tag) {
        selectedTags.removeAll { $0.id == tag.id }
    }
    
    private func createNewTag(name: String) {
        let newTag = Tag(name: name.trimmingCharacters(in: .whitespacesAndNewlines), color: Tag.randomColor())
        onCreateTag?(newTag)
        addTag(newTag)
    }
}

struct TagChip: View {
    let tag: Tag
    let isSelected: Bool
    let onTap: () -> Void
    
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Circle()
                    .fill(tag.swiftUIColor)
                    .frame(width: 12, height: 12)
                
                Text(tag.name)
                    .font(.subheadline)
                    .lineLimit(1)
                
                if isSelected {
                    Image(systemName: "xmark")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(isSelected ? tag.swiftUIColor.opacity(0.2) : Color(.systemGray5))
            )
            .overlay(
                Capsule()
                    .stroke(isSelected ? tag.swiftUIColor : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(PlainButtonStyle())
    }
}

// Compact tag view for displaying in lists
struct TagBadge: View {
    let tag: Tag
    let compact: Bool
    
    init(tag: Tag, compact: Bool = false) {
        self.tag = tag
        self.compact = compact
    }
    
    var body: some View {
        HStack(spacing: compact ? 4 : 6) {
            Circle()
                .fill(tag.swiftUIColor)
                .frame(width: compact ? 8 : 12, height: compact ? 8 : 12)
            
            if !compact {
                Text(tag.name)
                    .font(.caption)
                    .fontWeight(.medium)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, compact ? 2 : 4)
        .background(
            Capsule()
                .fill(tag.swiftUIColor.opacity(0.15))
        )
    }
}

// Flow layout for tags
struct TagFlowLayout: View {
    let tags: [Tag]
    let compact: Bool
    
    init(tags: [Tag], compact: Bool = false) {
        self.tags = tags
        self.compact = compact
    }
    
    var body: some View {
        FlowLayout(spacing: 4) {
            ForEach(tags) { tag in
                TagBadge(tag: tag, compact: compact)
            }
        }
    }
}

// Custom flow layout for tags
struct FlowLayout: Layout {
    let spacing: CGFloat
    
    init(spacing: CGFloat = 8) {
        self.spacing = spacing
    }
    
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = FlowResult(
            in: proposal.replacingUnspecifiedDimensions(),
            subviews: subviews,
            spacing: spacing
        )
        return result.bounds
    }
    
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = FlowResult(
            in: proposal.replacingUnspecifiedDimensions(),
            subviews: subviews,
            spacing: spacing
        )
        
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(
                x: bounds.minX + result.frames[index].minX,
                y: bounds.minY + result.frames[index].minY
            ), proposal: ProposedViewSize(result.frames[index].size))
        }
    }
}

struct FlowResult {
    var bounds = CGSize.zero
    var frames: [CGRect] = []
    
    init(in bounds: CGSize, subviews: LayoutSubviews, spacing: CGFloat) {
        var origin = CGPoint.zero
        var lineHeight: CGFloat = 0
        var maxX: CGFloat = 0
        
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            
            if origin.x + size.width > bounds.width && origin.x > 0 {
                // Move to next line
                origin.x = 0
                origin.y += lineHeight + spacing
                lineHeight = 0
            }
            
            frames.append(CGRect(origin: origin, size: size))
            lineHeight = max(lineHeight, size.height)
            maxX = max(maxX, origin.x + size.width)
            
            origin.x += size.width + spacing
        }
        
        self.bounds = CGSize(width: maxX, height: origin.y + lineHeight)
    }
}

#Preview {
    @Previewable @State var selectedTags: [Tag] = []

    let sampleTags = [
        Tag(name: "Electronics", color: "#007AFF"),
        Tag(name: "Fragile", color: "#FF3B30"),
        Tag(name: "Office Supplies", color: "#34C759"),
        Tag(name: "Important", color: "#FF9500")
    ]

    TagSelector(selectedTags: $selectedTags, allTags: sampleTags, onCreateTag: nil)
}