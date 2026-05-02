# Required Permissions for Inventory App

To fix the photo library and camera access issues, you need to add these permissions to your app's `Info.plist` file:

## Required Info.plist Entries

Add these key-value pairs to your `Info.plist`:

```xml
<key>NSCameraUsageDescription</key>
<string>This app uses the camera to take photos of inventory items for identification and tracking purposes.</string>

<key>NSPhotoLibraryUsageDescription</key>
<string>This app needs access to your photo library to select existing photos of inventory items.</string>

<key>NSPhotoLibraryAddUsageDescription</key>
<string>This app can save photos of inventory items to your photo library.</string>
```

## How to Add to Info.plist

### Method 1: Xcode Property List Editor
1. Open your project in Xcode
2. Select your app target
3. Go to the "Info" tab
4. Click the "+" button to add new entries
5. Add each key above with the corresponding description

### Method 2: Raw XML Editor
1. Right-click on `Info.plist` in Xcode
2. Select "Open As" → "Source Code"
3. Add the XML entries above inside the main `<dict>` tag

## Additional Troubleshooting for Simulator

If you're still getting the LaunchServices errors in the iOS Simulator:

1. **Reset Simulator**: Device → Erase All Content and Settings
2. **Reset Privacy Settings**: Settings → General → Reset → Reset Location & Privacy
3. **Use Real Device**: Test on a physical iOS device instead of simulator
4. **Clean Build**: Product → Clean Build Folder in Xcode

## Common Error Messages and Solutions

### `numANECores: Unknown aneSubType`
- This is a harmless warning related to Apple Neural Engine and can be ignored

### `process may not map database`
- Usually occurs in simulator
- Add proper privacy permissions (see above)
- Test on real device
- Reset simulator if needed

### Permission Denied Errors
- Make sure Info.plist entries are added correctly
- Check that you're requesting permissions before accessing camera/photos
- Verify app has been granted permissions in iOS Settings