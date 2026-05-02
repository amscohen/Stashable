# Delete Functionality Guide

This document outlines all the delete functionality available in the Inventory app.

## Items

### 1. **List View Deletion (InventoryListView)**
- **Swipe to Delete**: Swipe left on any item in the inventory list and tap "Delete"
- **Edit Mode**: Tap "Edit" in the toolbar, then tap the red minus button next to items
- **Context Menu**: Long press on any item and select "Delete Item" from the context menu
- **Confirmation**: Single item deletions show a confirmation alert with item name

### 2. **Detail View Deletion (ItemDetailView)**
- **Menu Button**: When viewing an item, tap the ellipsis (⋯) button in the top-right
- **Delete Option**: Select "Delete Item" from the dropdown menu
- **Confirmation**: Shows an alert asking "Are you sure you want to delete '[Item Name]'? This action cannot be undone."

### 3. **Data Cleanup**
- When deleting an item, all associated `ItemBinStorage` records are automatically cleaned up
- This ensures data integrity and prevents orphaned storage records

## Bins

### 1. **List View Deletion (BinListView)**
- **Swipe to Delete**: Swipe left on any bin in the bin list and tap "Delete"
- **Edit Mode**: Tap "Edit" in the toolbar, then tap the red minus button next to bins
- **Context Menu**: Long press on any bin and select "Delete Bin" from the context menu
- **Confirmation**: Single bin deletions show a confirmation alert with bin name

### 2. **Detail View Deletion (BinDetailView)**
- **Menu Button**: When editing an existing bin, tap the ellipsis (⋯) button in the top-right
- **Delete Option**: Select "Delete Bin" from the dropdown menu (only available when editing existing bins, not when creating new ones)
- **Confirmation**: Shows an alert asking "Are you sure you want to delete '[Bin Name]'? This will also remove all items stored in this bin. This action cannot be undone."

### 3. **Data Cleanup**
- When deleting a bin, all associated `ItemBinStorage` records are automatically cleaned up
- Items themselves are NOT deleted - only their storage associations with the bin
- This preserves item data while properly cleaning up storage relationships

## User Experience Features

### Confirmation Alerts
- **Single Item Deletion**: Always shows confirmation with specific item/bin name
- **Multiple Selection**: Bulk deletions proceed without individual confirmations
- **Destructive Role**: All delete buttons are marked with `.destructive` role for clear visual indication

### Visual Feedback
- **Red Color**: Delete buttons and options appear in red
- **System Icons**: Uses standard system delete iconography
- **Animation**: Deletions include smooth animations when removing from lists

### Data Integrity
- **Cascade Deletion**: Related data is properly cleaned up
- **SwiftData Integration**: Deletions respect SwiftData relationships and constraints
- **Model Context**: All deletions properly save to the model context

## Technical Implementation

### SwiftData Relationships
```swift
// Items have cascade delete on bin storages
@Relationship(deleteRule: .cascade)
var binStorages: [ItemBinStorage] = []

// Bins have cascade delete on item storages
@Relationship(deleteRule: .cascade)  
var itemStorages: [ItemBinStorage] = []
```

### Manual Cleanup
For additional safety, manual cleanup is performed in delete functions:
```swift
// When deleting items
for storage in item.binStorages {
    modelContext.delete(storage)
}

// When deleting bins  
for storage in bin.itemStorages {
    modelContext.delete(storage)
}
```

This ensures data consistency even if SwiftData relationships don't handle all cases perfectly.