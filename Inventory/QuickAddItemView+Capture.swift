//
//  QuickAddItemView+Capture.swift
//  Inventory
//
//  The first step of the Quick Add flow — a landing screen with four
//  entry points: take a photo, pick from library, scan a barcode,
//  scan a QR. Each entry sets state and advances `currentStep` either
//  directly or through a scanner callback handled in +Methods.
//

import SwiftUI
import AVFoundation

extension QuickAddItemView {
    @ViewBuilder
    var cameraView: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "photo.on.rectangle")
                .font(.system(size: 80))
                .foregroundColor(.blue)

            Text("Add a Photo")
                .font(.title2)
                .fontWeight(.semibold)

            Text("Take a picture or select from your photo library to add to your inventory")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)

            VStack(spacing: 12) {
                Button("Take Photo") {
                    switch AVCaptureDevice.authorizationStatus(for: .video) {
                    case .authorized:
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            showingCamera = true
                        } else {
                            requestPhotoLibraryAccess()
                        }
                    case .notDetermined:
                        AVCaptureDevice.requestAccess(for: .video) { granted in
                            DispatchQueue.main.async {
                                if granted && UIImagePickerController.isSourceTypeAvailable(.camera) {
                                    showingCamera = true
                                } else {
                                    requestPhotoLibraryAccess()
                                }
                            }
                        }
                    default:
                        requestPhotoLibraryAccess()
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button("Choose from Library") {
                    requestPhotoLibraryAccess()
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Button("Scan Barcode") {
                    showingBarcodeScanner = true
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Button("Scan QR Code") {
                    showingQRScanner = true
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }

            Spacer()
        }
    }
}
