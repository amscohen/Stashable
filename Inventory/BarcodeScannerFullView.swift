//
//  BarcodeScannerFullView.swift
//  Inventory
//
//  Created by Aaron Cohen on 4/2/26.
//

import SwiftUI
import AVFoundation
import UIKit

struct BarcodeScannerFullView: UIViewControllerRepresentable {
    let onBarcodeScanned: (String) -> Void
    var onCancel: (() -> Void)? = nil
    var limitToQR: Bool = false

    func makeUIViewController(context: Context) -> BarcodeScannerViewController {
        let scanner = BarcodeScannerViewController()
        scanner.onBarcodeScanned = onBarcodeScanned
        scanner.onCancel = onCancel
        scanner.limitToQR = limitToQR
        return scanner
    }

    func updateUIViewController(_ uiViewController: BarcodeScannerViewController, context: Context) {}
}

class BarcodeScannerViewController: UIViewController {
    var onBarcodeScanned: ((String) -> Void)?
    var onCancel: (() -> Void)?
    var limitToQR: Bool = false
    
    private var captureSession: AVCaptureSession!
    private var previewLayer: AVCaptureVideoPreviewLayer!
    private var scanningView: ScanningOverlayView!
    private var lastScannedCode: String?
    private var lastScanTime: Date = Date.distantPast
    /// Flips true the first time a scan resolves. Blocks every subsequent
    /// metadata callback until the host tears the scanner down, so a
    /// second barcode entering frame can't replace the first result and
    /// re-trigger upstream navigation.
    private var hasResolved = false

    override func viewDidLoad() {
        super.viewDidLoad()
        setupCamera()
        setupUI()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hasResolved = false
        startScanning()
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stopScanning()
    }
    
    private func setupCamera() {
        captureSession = AVCaptureSession()
        
        guard let videoCaptureDevice = AVCaptureDevice.default(for: .video) else {
            showCameraError()
            return
        }
        
        let videoInput: AVCaptureDeviceInput
        
        do {
            videoInput = try AVCaptureDeviceInput(device: videoCaptureDevice)
        } catch {
            showCameraError()
            return
        }
        
        if captureSession.canAddInput(videoInput) {
            captureSession.addInput(videoInput)
        } else {
            showCameraError()
            return
        }
        
        let metadataOutput = AVCaptureMetadataOutput()
        
        if captureSession.canAddOutput(metadataOutput) {
            captureSession.addOutput(metadataOutput)
            
            metadataOutput.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
            metadataOutput.metadataObjectTypes = limitToQR
                ? [.qr]
                : [.ean8, .ean13, .pdf417, .qr, .code128, .code93, .code39,
                   .aztec, .dataMatrix, .interleaved2of5, .itf14, .upce]
        } else {
            showCameraError()
            return
        }
        
        previewLayer = AVCaptureVideoPreviewLayer(session: captureSession)
        previewLayer.frame = view.layer.bounds
        previewLayer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(previewLayer)
    }
    
    private func setupUI() {
        // Add scanning overlay
        scanningView = ScanningOverlayView(frame: view.bounds)
        view.addSubview(scanningView)
        
        // Instructions label
        let instructionLabel = UILabel()
        instructionLabel.text = "Position barcode within the scanning area"
        instructionLabel.textColor = .white
        instructionLabel.font = UIFont.systemFont(ofSize: 16, weight: .medium)
        instructionLabel.textAlignment = .center
        instructionLabel.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        instructionLabel.layer.cornerRadius = 8
        instructionLabel.clipsToBounds = true
        instructionLabel.translatesAutoresizingMaskIntoConstraints = false
        
        view.addSubview(instructionLabel)
        
        NSLayoutConstraint.activate([
            instructionLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            instructionLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
            instructionLabel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40),
            instructionLabel.heightAnchor.constraint(equalToConstant: 44)
        ])
        
        // Flash toggle button
        let flashButton = UIButton(type: .system)
        flashButton.setImage(UIImage(systemName: "flashlight.off.fill"), for: .normal)
        flashButton.setImage(UIImage(systemName: "flashlight.on.fill"), for: .selected)
        flashButton.tintColor = .white
        flashButton.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        flashButton.layer.cornerRadius = 25
        flashButton.translatesAutoresizingMaskIntoConstraints = false
        flashButton.addTarget(self, action: #selector(toggleFlash), for: .touchUpInside)
        
        view.addSubview(flashButton)

        NSLayoutConstraint.activate([
            flashButton.widthAnchor.constraint(equalToConstant: 50),
            flashButton.heightAnchor.constraint(equalToConstant: 50),
            flashButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            flashButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20)
        ])

        // Cancel button (symmetric to the flash button, bottom-leading).
        var cancelConfig = UIButton.Configuration.plain()
        cancelConfig.title = "Cancel"
        cancelConfig.baseForegroundColor = .white
        cancelConfig.background.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        cancelConfig.background.cornerRadius = 22
        cancelConfig.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18)
        cancelConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.systemFont(ofSize: 16, weight: .semibold)
            return outgoing
        }
        let cancelButton = UIButton(configuration: cancelConfig)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)

        view.addSubview(cancelButton)

        NSLayoutConstraint.activate([
            cancelButton.heightAnchor.constraint(equalToConstant: 44),
            cancelButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            cancelButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20)
        ])
    }

    @objc private func cancelTapped() {
        onCancel?()
    }
    
    private func startScanning() {
        if !captureSession.isRunning {
            DispatchQueue.global(qos: .userInitiated).async {
                self.captureSession.startRunning()
            }
        }
        scanningView.startAnimating()
    }
    
    private func stopScanning() {
        if captureSession.isRunning {
            captureSession.stopRunning()
        }
        scanningView.stopAnimating()
    }
    
    @objc private func toggleFlash() {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        
        do {
            try device.lockForConfiguration()
            if device.torchMode == .off {
                device.torchMode = .on
            } else {
                device.torchMode = .off
            }
            device.unlockForConfiguration()
            
            // Update button appearance
            if let button = view.subviews.compactMap({ $0 as? UIButton }).first {
                button.isSelected = device.torchMode == .on
            }
        } catch {
            print("Torch could not be used")
        }
    }
    
    private func showCameraError() {
        let alert = UIAlertController(
            title: "Camera Error",
            message: "Unable to access camera for barcode scanning.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
    
    private func handleScannedCode(_ code: String) {
        if hasResolved { return }

        // Prevent duplicate scans within 2 seconds
        let now = Date()
        if code == lastScannedCode && now.timeIntervalSince(lastScanTime) < 2.0 {
            return
        }

        lastScannedCode = code
        lastScanTime = now
        hasResolved = true
        stopScanning()

        // Provide haptic feedback
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)

        // Visual feedback
        scanningView.showScanSuccess()

        // Call completion handler
        onBarcodeScanned?(code)
    }
}

// MARK: - AVCaptureMetadataOutputObjectsDelegate

extension BarcodeScannerViewController: AVCaptureMetadataOutputObjectsDelegate {
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        
        if let metadataObject = metadataObjects.first {
            guard let readableObject = metadataObject as? AVMetadataMachineReadableCodeObject else { return }
            guard let stringValue = readableObject.stringValue else { return }
            
            AudioServicesPlaySystemSound(SystemSoundID(kSystemSoundID_Vibrate))
            handleScannedCode(stringValue)
        }
    }
}

// MARK: - Scanning Overlay View

class ScanningOverlayView: UIView {
    private let scanLineView = UIView()
    private let cornerViews: [UIView] = []
    private var isAnimating = false
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        setupOverlay()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupOverlay()
    }
    
    private func setupOverlay() {
        backgroundColor = UIColor.black.withAlphaComponent(0.5)
        
        // Create scanning area
        let scanAreaSize: CGFloat = min(bounds.width, bounds.height) * 0.7
        let scanRect = CGRect(
            x: (bounds.width - scanAreaSize) / 2,
            y: (bounds.height - scanAreaSize) / 2,
            width: scanAreaSize,
            height: scanAreaSize * 0.6
        )
        
        // Clear the scanning area
        let maskLayer = CAShapeLayer()
        let path = UIBezierPath(rect: bounds)
        let scanPath = UIBezierPath(roundedRect: scanRect, cornerRadius: 12)
        path.append(scanPath.reversing())
        maskLayer.path = path.cgPath
        layer.mask = maskLayer
        
        // Add corner indicators
        addCornerIndicators(in: scanRect)
        
        // Add scan line
        setupScanLine(in: scanRect)
    }
    
    private func addCornerIndicators(in rect: CGRect) {
        let cornerLength: CGFloat = 30
        let cornerWidth: CGFloat = 4
        let cornerColor = UIColor.green
        
        // Top-left corner
        let topLeft = createCornerView(color: cornerColor, width: cornerWidth)
        topLeft.frame = CGRect(x: rect.minX, y: rect.minY, width: cornerLength, height: cornerLength)
        addCornerPaths(to: topLeft, position: .topLeft, length: cornerLength, width: cornerWidth)
        addSubview(topLeft)
        
        // Top-right corner
        let topRight = createCornerView(color: cornerColor, width: cornerWidth)
        topRight.frame = CGRect(x: rect.maxX - cornerLength, y: rect.minY, width: cornerLength, height: cornerLength)
        addCornerPaths(to: topRight, position: .topRight, length: cornerLength, width: cornerWidth)
        addSubview(topRight)
        
        // Bottom-left corner
        let bottomLeft = createCornerView(color: cornerColor, width: cornerWidth)
        bottomLeft.frame = CGRect(x: rect.minX, y: rect.maxY - cornerLength, width: cornerLength, height: cornerLength)
        addCornerPaths(to: bottomLeft, position: .bottomLeft, length: cornerLength, width: cornerWidth)
        addSubview(bottomLeft)
        
        // Bottom-right corner
        let bottomRight = createCornerView(color: cornerColor, width: cornerWidth)
        bottomRight.frame = CGRect(x: rect.maxX - cornerLength, y: rect.maxY - cornerLength, width: cornerLength, height: cornerLength)
        addCornerPaths(to: bottomRight, position: .bottomRight, length: cornerLength, width: cornerWidth)
        addSubview(bottomRight)
    }
    
    private func createCornerView(color: UIColor, width: CGFloat) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        return view
    }
    
    private func addCornerPaths(to view: UIView, position: CornerPosition, length: CGFloat, width: CGFloat) {
        let shapeLayer = CAShapeLayer()
        let path = UIBezierPath()
        
        switch position {
        case .topLeft:
            path.move(to: CGPoint(x: 0, y: length))
            path.addLine(to: CGPoint(x: 0, y: width))
            path.addLine(to: CGPoint(x: width, y: width))
            path.addLine(to: CGPoint(x: width, y: 0))
            path.addLine(to: CGPoint(x: length, y: 0))
            path.addLine(to: CGPoint(x: length, y: width))
            path.addLine(to: CGPoint(x: width, y: width))
            path.addLine(to: CGPoint(x: width, y: length))
            path.close()
            
        case .topRight:
            path.move(to: CGPoint(x: length, y: length))
            path.addLine(to: CGPoint(x: length, y: width))
            path.addLine(to: CGPoint(x: length - width, y: width))
            path.addLine(to: CGPoint(x: length - width, y: 0))
            path.addLine(to: CGPoint(x: 0, y: 0))
            path.addLine(to: CGPoint(x: 0, y: width))
            path.addLine(to: CGPoint(x: length - width, y: width))
            path.addLine(to: CGPoint(x: length - width, y: length))
            path.close()
            
        case .bottomLeft:
            path.move(to: CGPoint(x: 0, y: 0))
            path.addLine(to: CGPoint(x: 0, y: length - width))
            path.addLine(to: CGPoint(x: width, y: length - width))
            path.addLine(to: CGPoint(x: width, y: length))
            path.addLine(to: CGPoint(x: length, y: length))
            path.addLine(to: CGPoint(x: length, y: length - width))
            path.addLine(to: CGPoint(x: width, y: length - width))
            path.addLine(to: CGPoint(x: width, y: 0))
            path.close()
            
        case .bottomRight:
            path.move(to: CGPoint(x: length, y: 0))
            path.addLine(to: CGPoint(x: length, y: length - width))
            path.addLine(to: CGPoint(x: length - width, y: length - width))
            path.addLine(to: CGPoint(x: length - width, y: length))
            path.addLine(to: CGPoint(x: 0, y: length))
            path.addLine(to: CGPoint(x: 0, y: length - width))
            path.addLine(to: CGPoint(x: length - width, y: length - width))
            path.addLine(to: CGPoint(x: length - width, y: 0))
            path.close()
        }
        
        shapeLayer.path = path.cgPath
        shapeLayer.fillColor = UIColor.green.cgColor
        view.layer.addSublayer(shapeLayer)
    }
    
    private func setupScanLine(in rect: CGRect) {
        scanLineView.backgroundColor = UIColor.green.withAlphaComponent(0.8)
        scanLineView.frame = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 2)
        addSubview(scanLineView)
    }
    
    func startAnimating() {
        guard !isAnimating else { return }
        isAnimating = true
        animateScanLine()
    }
    
    func stopAnimating() {
        isAnimating = false
        scanLineView.layer.removeAllAnimations()
    }
    
    private func animateScanLine() {
        guard isAnimating else { return }

        // scanRect is computed directly from our own bounds; no need to
        // locate a child scan-area subview.
        let scanRect = CGRect(
            x: (bounds.width - min(bounds.width, bounds.height) * 0.7) / 2,
            y: (bounds.height - min(bounds.width, bounds.height) * 0.7 * 0.6) / 2,
            width: min(bounds.width, bounds.height) * 0.7,
            height: min(bounds.width, bounds.height) * 0.7 * 0.6
        )
        
        UIView.animate(withDuration: 2.0, delay: 0, options: [.repeat, .autoreverse], animations: {
            self.scanLineView.frame.origin.y = scanRect.maxY - 2
        }, completion: nil)
    }
    
    func showScanSuccess() {
        // Flash green briefly
        UIView.animate(withDuration: 0.2, animations: {
            self.backgroundColor = UIColor.green.withAlphaComponent(0.3)
        }) { _ in
            UIView.animate(withDuration: 0.2) {
                self.backgroundColor = UIColor.black.withAlphaComponent(0.5)
            }
        }
    }
    
    enum CornerPosition {
        case topLeft, topRight, bottomLeft, bottomRight
    }
}