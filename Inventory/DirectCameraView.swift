//
//  DirectCameraView.swift
//  Inventory
//
//  Created by Aaron Cohen on 4/1/26.
//

import SwiftUI
import PhotosUI
import AVFoundation

/// A direct camera implementation using UIImagePickerController
struct DirectCameraView: View {
    @Binding var selectedPhoto: Data?
    @Environment(\.dismiss) private var dismiss
    
    @State private var selectedItem: PhotosPickerItem?
    @State private var showingPhotoPicker = false
    @State private var showingImagePicker = false
    
    var body: some View {
        NavigationView {
            VStack(spacing: 24) {
                Image(systemName: "camera.fill")
                    .font(.system(size: 60))
                    .foregroundColor(.blue)
                
                VStack(spacing: 8) {
                    Text("Add Photo")
                        .font(.title2)
                        .fontWeight(.semibold)
                    
                    Text("Take a new photo or select from your photo library.")
                        .multilineTextAlignment(.center)
                        .foregroundColor(.secondary)
                }
                
                VStack(spacing: 12) {
                    Button("Take Photo") {
                        requestCameraAccess()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    
                    Button("Choose from Library") {
                        showingPhotoPicker = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    
                    Button("Cancel") {
                        dismiss()
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.secondary)
                }
                
                Spacer()
            }
            .padding()
            .navigationTitle("Add Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
        }
        .photosPicker(
            isPresented: $showingPhotoPicker,
            selection: $selectedItem,
            matching: .images,
            photoLibrary: .shared()
        )
        .onChange(of: selectedItem) { _, newItem in
            if let newItem = newItem {
                loadPhoto(from: newItem)
            }
        }
        .sheet(isPresented: $showingImagePicker) {
            ImagePickerView(selectedPhoto: $selectedPhoto)
        }
    }
    
    private func requestCameraAccess() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                showingImagePicker = true
            } else {
                showingPhotoPicker = true // Fallback
            }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if granted && UIImagePickerController.isSourceTypeAvailable(.camera) {
                        showingImagePicker = true
                    } else {
                        showingPhotoPicker = true // Fallback
                    }
                }
            }
        default:
            showingPhotoPicker = true // Fallback to library
        }
    }
    
    private func loadPhoto(from item: PhotosPickerItem) {
        Task {
            do {
                if let data = try await item.loadTransferable(type: Data.self) {
                    await MainActor.run {
                        selectedPhoto = data
                        dismiss()
                    }
                }
            } catch {
                print("Failed to load photo: \(error)")
            }
        }
    }
}

struct ImagePickerView: UIViewControllerRepresentable {
    @Binding var selectedPhoto: Data?
    @Environment(\.dismiss) private var dismiss
    
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }
    
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: ImagePickerView
        
        init(_ parent: ImagePickerView) {
            self.parent = parent
        }
        
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let uiImage = info[.originalImage] as? UIImage,
               let imageData = uiImage.jpegData(compressionQuality: 0.8) {
                parent.selectedPhoto = imageData
            }
            parent.dismiss()
        }
        
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

#Preview {
    DirectCameraView(selectedPhoto: .constant(nil))
}