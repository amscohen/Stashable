# Quantity Management Guide

This document outlines the enhanced quantity management features in the Inventory app that handle zero quantities and automatic item cleanup.

## Overview

The app now provides comprehensive quantity management with automatic cleanup when quantities reach zero:

- **Zero Bin Quantity**: Automatically removes items from bins when bin quantity reaches 0
- **Zero Total Quantity**: Prompts user to delete the entire item when total quantity reaches 0
- **Visual Indicators**: Shows warning indicators for zero quantities
- **Quick Adjustments**: Provides multiple ways to adjust quantities

## Features

### 1. **Automatic Bin Cleanup**
When an item's quantity in a specific bin is reduced to 0:
- The item is automatically removed from that bin
- The `ItemBinStorage` record is deleted
- No confirmation dialog is shown (seamless cleanup)

### 2. **Zero Total Quantity Detection**
When an item's total quantity across all locations reaches 0:
- An alert appears asking "Would you like to delete the item completely?"
- User can choose to:
  - **Delete Item**: Removes the item entirely from inventory
  - **Keep Item**: Retains the item with zero quantity

### 3. **Visual Indicators**
- **Red quantity text**: Items with zero quantity display in red
- **Warning icon**: Triangle exclamation mark appears next to zero quantities
- **Color coding**: 
  - Blue: Normal quantities
  - Orange: Unallocated quantities  
  - Red: Zero quantities
  - Green: Quantities in bins

### 4. **Quantity Adjustment Methods**

#### **ItemDetailView**
- **Stepper controls**: Direct quantity adjustment with steppers
- **Zero quantity monitoring**: Automatic alerts when total reaches zero
- **Quick adjuster**: Compact +/- buttons for unallocated quantity

#### **ItemStorageManagerView** 
- **Stepper controls**: Adjust quantities for specific bins
- **Edit storage**: Detailed editing of bin storage quantities
- **Automatic removal**: Setting bin quantity to 0 removes item from bin

#### **QuantityAdjustmentView**
- **Comprehensive management**: Adjust all quantities in one place  
- **Real-time totals**: Live calculation of total quantities
- **Zero quantity alerts**: Immediate feedback when reaching zero

#### **Context Menu**
- **Quick access**: Long-press any item for "Adjust Quantities" option
- **One-tap adjustment**: Direct access to quantity management

#### **QuickQuantityAdjuster**
- **Embedded controls**: Compact +/- buttons in item details
- **Instant feedback**: Immediate quantity updates
- **Smart disabling**: Minus button disabled when quantity is 0

## User Experience Flow

### Normal Quantity Adjustment
1. User opens any quantity control (stepper, +/- buttons, etc.)
2. Adjusts quantity up or down
3. Changes save automatically
4. Visual indicators update immediately

### Zero Bin Quantity
1. User reduces bin quantity to 0
2. Item is automatically removed from that bin
3. No confirmation needed - seamless experience
4. Quantity is added back to unallocated if applicable

### Zero Total Quantity
1. User reduces total quantity to 0 (across all locations)
2. Alert appears: "This item has zero quantity in all locations. Would you like to delete the item completely?"
3. User choices:
   - **Delete Item**: Item is permanently removed
   - **Keep Item**: Item remains with zero quantity

## Technical Implementation

### Data Model Updates
```swift
// Automatic monitoring in steppers
.onChange(of: quantity) { _, newValue in
    checkForZeroQuantity()
}

// Zero quantity detection
private func checkForZeroQuantity() {
    if item.totalQuantity == 0 {
        showingZeroQuantityAlert = true
    }
}
```

### Automatic Bin Removal
```swift
private func updateBinQuantity(storage: ItemBinStorage, to newValue: Int) {
    if newValue == 0 {
        removeFromBin(storage)
    } else {
        storage.quantityInBin = newValue
    }
}
```

### Data Integrity
- **Cascade cleanup**: Related storage records are properly removed
- **Quantity conservation**: Quantities are transferred back to unallocated when removed from bins
- **Model context**: All changes are properly saved to SwiftData

## Interface Guidelines

### Visual Feedback
- **Immediate updates**: All quantity changes reflect immediately
- **Color coding**: Consistent color scheme throughout the app
- **Warning indicators**: Clear visual cues for problematic states

### Confirmation Patterns
- **No confirmation**: Routine adjustments (changing quantities)
- **Confirmation required**: Destructive actions (deleting entire items)
- **Smart defaults**: Sensible default actions for common scenarios

### Accessibility
- **Clear labels**: All controls have descriptive labels
- **Voice Over support**: Compatible with accessibility features
- **Large touch targets**: Easy to use controls

## Best Practices

### For Users
1. **Monitor zero quantities**: Keep an eye on red quantity indicators
2. **Use context menus**: Long-press for quick access to quantity controls
3. **Review before deleting**: Consider if zero-quantity items should be kept for future use

### For Developers
1. **Consistent patterns**: Use the same quantity adjustment patterns throughout
2. **Immediate feedback**: Always update UI immediately after quantity changes
3. **Proper cleanup**: Ensure related data is cleaned up when items are removed