# Required Info.plist Permissions

To use all the features in this inventory app, you need to add the following permissions to your Info.plist file:

## Camera Access
```xml
<key>NSCameraUsageDescription</key>
<string>This app needs camera access to take photos of items and their locations.</string>
```

## Photo Library Access  
```xml
<key>NSPhotoLibraryUsageDescription</key>
<string>This app needs photo library access to select existing photos for items.</string>
```

## VisionKit Framework
The barcode scanning feature requires iOS 16.0+ and VisionKit framework. Make sure your deployment target is set to iOS 16.0 or later.

## Features Implemented

1. **Photo Management**: Take multiple photos of items or select from photo library
2. **Quantity Tracking**: Use stepper control to adjust item quantities  
3. **Barcode Scanning**: Use device camera to scan barcodes with VisionKit
4. **Location Memory**: Take photos of where you last placed items to help remember their location
5. **Search**: Search through items by name, notes, or barcode
6. **Rich Item Details**: Add names, notes, and comprehensive item information

The app uses SwiftData for persistence, so all your inventory data is stored locally on device.