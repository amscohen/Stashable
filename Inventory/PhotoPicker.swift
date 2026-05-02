//
//  PhotoPicker.swift
//  Inventory
//
//  Created by Aaron Cohen on 3/31/26.
//

import SwiftUI
import PhotosUI
import Photos

struct PhotoPicker: UIViewControllerRepresentable {
    @Binding var selectedPhotos: [Data]
    var maxSelectionCount: Int = 5
    var allowsEditing: Bool = false
    
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = maxSelectionCount
        
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }
    
    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {
        // No updates needed
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    static func requestPhotoLibraryPermission() async -> PHAuthorizationStatus {
        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
    }
    
    class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: PhotoPicker
        
        init(_ parent: PhotoPicker) {
            self.parent = parent
        }
        
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)

            // Wait for every loadObject callback before publishing to
            // `selectedPhotos`. Without this the binding mutates once per
            // photo, which makes downstream `.onChange` observers
            // (notably the smart-analysis trigger in ItemDetailView)
            // fire repeatedly and only see one new image at a time.
            let group = DispatchGroup()
            let lock = NSLock()
            var collected: [Data] = []

            for result in results {
                guard result.itemProvider.canLoadObject(ofClass: UIImage.self) else {
                    continue
                }
                group.enter()
                result.itemProvider.loadObject(ofClass: UIImage.self) { image, _ in
                    defer { group.leave() }
                    guard let uiImage = image as? UIImage,
                          let imageData = uiImage.jpegData(compressionQuality: 0.8)
                    else { return }
                    lock.lock()
                    collected.append(imageData)
                    lock.unlock()
                }
            }

            group.notify(queue: .main) { [weak self] in
                guard let self else { return }
                guard !collected.isEmpty else { return }
                self.parent.selectedPhotos.append(contentsOf: collected)
            }
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    @Binding var selectedPhoto: Data?
    @Environment(\.dismiss) private var dismiss
    
    func makeUIViewController(context: Context) -> UIViewController {
        // Check if camera is available
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            return createUnavailableController()
        }
        
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }
    
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        // No updates needed
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    private func createUnavailableController() -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .systemBackground
        
        let alertController = UIAlertController(
            title: "Camera Unavailable",
            message: "Camera is not available on this device or in the simulator.",
            preferredStyle: .alert
        )
        
        alertController.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            self.dismiss()
        })
        
        DispatchQueue.main.async {
            controller.present(alertController, animated: true)
        }
        
        return controller
    }
    
    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        
        init(_ parent: CameraPicker) {
            self.parent = parent
        }
        
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            defer {
                picker.dismiss(animated: true)
                parent.dismiss()
            }
            
            guard let uiImage = info[.originalImage] as? UIImage else {
                print("No image found in picker result")
                return
            }
            
            guard let imageData = uiImage.jpegData(compressionQuality: 0.8) else {
                print("Failed to convert image to data")
                return
            }
            
            parent.selectedPhoto = imageData
        }
        
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            picker.dismiss(animated: true)
            parent.dismiss()
        }
    }
}

struct PhotoLibraryPicker: UIViewControllerRepresentable {
    @Binding var selectedPhoto: Data?
    @Environment(\.dismiss) private var dismiss
    
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }
    
    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {
        // No updates needed
    }
    
    func makeCoordinator() -> PhotoLibraryCoordinator {
        PhotoLibraryCoordinator(self)
    }
    
    class PhotoLibraryCoordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: PhotoLibraryPicker
        
        init(_ parent: PhotoLibraryPicker) {
            self.parent = parent
        }
        
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            defer {
                picker.dismiss(animated: true)
                parent.dismiss()
            }
            
            guard let result = results.first else { return }
            
            if result.itemProvider.canLoadObject(ofClass: UIImage.self) {
                result.itemProvider.loadObject(ofClass: UIImage.self) { image, error in
                    if let uiImage = image as? UIImage,
                       let imageData = uiImage.jpegData(compressionQuality: 0.8) {
                        DispatchQueue.main.async {
                            self.parent.selectedPhoto = imageData
                        }
                    }
                }
            }
        }
    }
}