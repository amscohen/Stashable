//
//  CameraView.swift
//  Inventory
//
//  Created by Aaron Cohen on 4/1/26.
//

import SwiftUI
import AVFoundation

struct SimpleCameraPicker: UIViewControllerRepresentable {
    @Binding var selectedPhoto: Data?
    @Environment(\.dismiss) private var dismiss
    @State private var flashMode: AVCaptureDevice.FlashMode = .auto
    
    func makeUIViewController(context: Context) -> FlashCameraViewController {
        let controller = FlashCameraViewController()
        controller.selectedPhoto = $selectedPhoto
        controller.onDismiss = { dismiss() }
        controller.flashMode = flashMode
        return controller
    }
    
    func updateUIViewController(_ uiViewController: FlashCameraViewController, context: Context) {
        uiViewController.flashMode = flashMode
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject {
        let parent: SimpleCameraPicker
        
        init(_ parent: SimpleCameraPicker) {
            self.parent = parent
        }
    }
}

// MARK: - Shared Flash Camera Controller

// Custom UIViewController that supports flash controls
class FlashCameraViewController: UIViewController, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    var selectedPhoto: Binding<Data?>?
    var onDismiss: (() -> Void)?
    var flashMode: AVCaptureDevice.FlashMode = .auto {
        didSet {
            updateFlashButton()
            updateCameraFlashMode()
        }
    }
    
    private var imagePicker: UIImagePickerController!
    private var flashButton: UIButton!
    private var flashModeLabel: UILabel!
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupCamera()
        setupFlashControls()
    }
    
    private func setupCamera() {
        imagePicker = UIImagePickerController()
        imagePicker.sourceType = .camera
        imagePicker.allowsEditing = false
        imagePicker.delegate = self
        updateCameraFlashMode()
        
        addChild(imagePicker)
        view.addSubview(imagePicker.view)
        imagePicker.view.frame = view.bounds
        imagePicker.didMove(toParent: self)
    }
    
    private func updateCameraFlashMode() {
        if let picker = imagePicker {
            picker.cameraFlashMode = UIImagePickerController.CameraFlashMode(rawValue: flashMode.rawValue) ?? .auto
        }
    }
    
    private func setupFlashControls() {
        // Create container view for flash controls
        let flashContainer = UIView()
        flashContainer.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        flashContainer.layer.cornerRadius = 8
        flashContainer.translatesAutoresizingMaskIntoConstraints = false
        
        // Flash button
        flashButton = UIButton(type: .system)
        flashButton.tintColor = .white
        flashButton.addTarget(self, action: #selector(toggleFlash), for: .touchUpInside)
        flashButton.translatesAutoresizingMaskIntoConstraints = false
        
        // Flash mode label
        flashModeLabel = UILabel()
        flashModeLabel.textColor = .white
        flashModeLabel.font = .systemFont(ofSize: 12, weight: .medium)
        flashModeLabel.textAlignment = .center
        flashModeLabel.translatesAutoresizingMaskIntoConstraints = false
        
        flashContainer.addSubview(flashButton)
        flashContainer.addSubview(flashModeLabel)
        view.addSubview(flashContainer)
        
        NSLayoutConstraint.activate([
            // Container constraints
            flashContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
            flashContainer.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            flashContainer.widthAnchor.constraint(equalToConstant: 60),
            flashContainer.heightAnchor.constraint(equalToConstant: 60),
            
            // Button constraints
            flashButton.topAnchor.constraint(equalTo: flashContainer.topAnchor, constant: 8),
            flashButton.centerXAnchor.constraint(equalTo: flashContainer.centerXAnchor),
            flashButton.widthAnchor.constraint(equalToConstant: 24),
            flashButton.heightAnchor.constraint(equalToConstant: 24),
            
            // Label constraints
            flashModeLabel.topAnchor.constraint(equalTo: flashButton.bottomAnchor, constant: 2),
            flashModeLabel.leadingAnchor.constraint(equalTo: flashContainer.leadingAnchor, constant: 4),
            flashModeLabel.trailingAnchor.constraint(equalTo: flashContainer.trailingAnchor, constant: -4),
            flashModeLabel.bottomAnchor.constraint(equalTo: flashContainer.bottomAnchor, constant: -4)
        ])
        
        updateFlashButton()
    }
    
    @objc private func toggleFlash() {
        switch flashMode {
        case .off:
            flashMode = .auto
        case .auto:
            flashMode = .on
        case .on:
            flashMode = .off
        @unknown default:
            flashMode = .off
        }
    }
    
    private func updateFlashButton() {
        guard flashButton != nil, flashModeLabel != nil else { return }
        let (iconName, text) = flashModeInfo(for: flashMode)
        flashButton.setImage(UIImage(systemName: iconName), for: .normal)
        flashModeLabel.text = text
    }
    
    private func flashModeInfo(for mode: AVCaptureDevice.FlashMode) -> (String, String) {
        switch mode {
        case .auto:
            return ("bolt.badge.a", "Auto")
        case .on:
            return ("bolt.fill", "On")
        case .off:
            return ("bolt.slash", "Off")
        @unknown default:
            return ("bolt.slash", "Off")
        }
    }
    
    // MARK: - UIImagePickerControllerDelegate
    
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        if let uiImage = info[.originalImage] as? UIImage,
           let imageData = uiImage.jpegData(compressionQuality: 0.8) {
            selectedPhoto?.wrappedValue = imageData
        }
        onDismiss?()
    }
    
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        onDismiss?()
    }
}

