//
//  EnhancedPhotoLibraryPicker.swift
//  Inventory
//
//  UIImagePickerController wrapper for selecting an image from the
//  user's photo library. "Enhanced" over the default is modest:
//  restricted to still images (`public.image`), full-screen
//  presentation, and JPEG compression on the way out. The compressed
//  `Data?` binding is what QuickAddItemView consumes.
//

import SwiftUI
import UIKit

struct EnhancedPhotoLibraryPicker: UIViewControllerRepresentable {
    @Binding var selectedPhoto: Data?
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.delegate = context.coordinator
        picker.sourceType = .photoLibrary
        picker.allowsEditing = false
        picker.mediaTypes = ["public.image"]
        picker.modalPresentationStyle = .fullScreen
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: EnhancedPhotoLibraryPicker

        init(_ parent: EnhancedPhotoLibraryPicker) {
            self.parent = parent
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage,
               let imageData = image.jpegData(compressionQuality: 0.8) {
                DispatchQueue.main.async {
                    self.parent.selectedPhoto = imageData
                }
            }
            DispatchQueue.main.async {
                self.parent.dismiss()
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            DispatchQueue.main.async {
                self.parent.dismiss()
            }
        }
    }
}
