//
//  SafeCameraView.swift
//  Inventory
//
//  Created by Aaron Cohen on 4/1/26.
//

import SwiftUI
import AVFoundation
import Combine

/// A modern camera implementation using AVCaptureSession directly
struct SafeCameraView: View {
    @Binding var selectedPhoto: Data?
    @Environment(\.dismiss) private var dismiss
    
    @StateObject private var cameraManager = CameraManager()
    @State private var showingPermissionAlert = false
    
    var body: some View {
        NavigationView {
            ZStack {
                // Camera preview
                CameraPreview(session: cameraManager.session)
                    .ignoresSafeArea()
                
                // Camera UI overlay
                VStack {
                    Spacer()
                    
                    HStack {
                        // Cancel button
                        Button("Cancel") {
                            dismiss()
                        }
                        .foregroundColor(.white)
                        .padding()
                        .background(Color.black.opacity(0.6))
                        .cornerRadius(8)
                        
                        Spacer()
                        
                        // Capture button
                        Button(action: {
                            cameraManager.capturePhoto { imageData in
                                if let data = imageData {
                                    selectedPhoto = data
                                    dismiss()
                                }
                            }
                        }) {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 70, height: 70)
                                .overlay(
                                    Circle()
                                        .stroke(Color.black, lineWidth: 2)
                                        .frame(width: 60, height: 60)
                                )
                        }
                        .disabled(!cameraManager.isReady)
                        
                        Spacer()
                        
                        // Flash mode control
                        Button(action: {
                            cameraManager.toggleFlash()
                        }) {
                            VStack(spacing: 4) {
                                Image(systemName: cameraManager.flashModeIcon)
                                    .foregroundColor(.white)
                                    .font(.title2)
                                Text(cameraManager.flashModeText)
                                    .foregroundColor(.white)
                                    .font(.caption)
                                    .fontWeight(.medium)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.6))
                        .cornerRadius(8)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 30)
                }
                
                // Permission denied overlay
                if cameraManager.showingPermissionDenied {
                    Color.black.ignoresSafeArea()
                    
                    VStack(spacing: 20) {
                        Image(systemName: "camera.slash")
                            .font(.system(size: 60))
                            .foregroundColor(.white)
                        
                        Text("Camera Access Required")
                            .font(.title)
                            .foregroundColor(.white)
                        
                        Text("Please enable camera access in Settings to take photos.")
                            .multilineTextAlignment(.center)
                            .foregroundColor(.gray)
                        
                        Button("Open Settings") {
                            if let settingsUrl = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(settingsUrl)
                            }
                        }
                        .foregroundColor(.blue)
                        .padding()
                        .background(Color.white)
                        .cornerRadius(8)
                    }
                    .padding()
                }
            }
            .navigationBarHidden(true)
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .onAppear {
            cameraManager.checkPermissions()
        }
        .onDisappear {
            cameraManager.stopSession()
        }
    }
}

// MARK: - Camera Manager
@MainActor
class CameraManager: NSObject, ObservableObject {
    @Published var isReady = false
    @Published var showingPermissionDenied = false
    @Published var flashMode: AVCaptureDevice.FlashMode = .auto
    
    let session = AVCaptureSession()
    private var photoOutput = AVCapturePhotoOutput()
    private var videoDevice: AVCaptureDevice?
    private var photoCompletion: ((Data?) -> Void)?
    
    var flashModeIcon: String {
        switch flashMode {
        case .auto:
            return "bolt.badge.a"
        case .on:
            return "bolt.fill"
        case .off:
            return "bolt.slash"
        @unknown default:
            return "bolt.slash"
        }
    }
    
    var flashModeText: String {
        switch flashMode {
        case .auto:
            return "Auto"
        case .on:
            return "On"
        case .off:
            return "Off"
        @unknown default:
            return "Off"
        }
    }
    
    func checkPermissions() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            setupCamera()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if granted {
                        self.setupCamera()
                    } else {
                        self.showingPermissionDenied = true
                    }
                }
            }
        default:
            showingPermissionDenied = true
        }
    }
    
    private func setupCamera() {
        guard !session.isRunning else { return }
        
        session.beginConfiguration()
        
        // Add video input
        guard let videoDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let videoInput = try? AVCaptureDeviceInput(device: videoDevice) else {
            session.commitConfiguration()
            return
        }
        
        self.videoDevice = videoDevice
        
        if session.canAddInput(videoInput) {
            session.addInput(videoInput)
        }
        
        // Add photo output
        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            // `isHighResolutionCaptureEnabled` was deprecated in iOS 16 in
            // favor of `maxPhotoDimensions`. Opt into the largest dimensions
            // the active format supports (last entry is the highest-res).
            if let maxDimensions = videoDevice.activeFormat.supportedMaxPhotoDimensions.last {
                photoOutput.maxPhotoDimensions = maxDimensions
            }
        }
        
        session.commitConfiguration()
        
        // Start session on background queue
        Task {
            session.startRunning()
            await MainActor.run {
                self.isReady = true
            }
        }
    }
    
    func capturePhoto(completion: @escaping (Data?) -> Void) {
        guard isReady else { return }
        
        self.photoCompletion = completion
        
        let settings = AVCapturePhotoSettings()
        settings.flashMode = flashMode
        
        photoOutput.capturePhoto(with: settings, delegate: self)
    }
    
    func toggleFlash() {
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
    
    func stopSession() {
        if session.isRunning {
            session.stopRunning()
        }
    }
}

// MARK: - Photo Capture Delegate
extension CameraManager: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        
        Task { @MainActor in
            if let error = error {
                print("Photo capture error: \(error.localizedDescription)")
                photoCompletion?(nil)
                return
            }
            
            guard let imageData = photo.fileDataRepresentation() else {
                print("Failed to get image data")
                photoCompletion?(nil)
                return
            }
            
            photoCompletion?(imageData)
            photoCompletion = nil
        }
    }
}

// MARK: - Camera Preview
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    
    func makeUIView(context: Context) -> UIView {
        // Frame is immaterial here — SwiftUI's layout system (and
        // `updateUIView` below) resizes the view to its container. Using
        // `.zero` avoids the `UIScreen.main` deprecation in iOS 26.
        let view = UIView(frame: .zero)

        let previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.frame = view.bounds
        previewLayer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(previewLayer)

        return view
    }
    
    func updateUIView(_ uiView: UIView, context: Context) {
        if let previewLayer = uiView.layer.sublayers?.first as? AVCaptureVideoPreviewLayer {
            previewLayer.frame = uiView.bounds
        }
    }
}

#Preview {
    SafeCameraView(selectedPhoto: .constant(nil))
}