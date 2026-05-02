//
//  BarcodeScannerView.swift
//  Inventory
//
//  Created by Aaron Cohen on 3/31/26.
//

import SwiftUI
import VisionKit

struct BarcodeScannerView: UIViewControllerRepresentable {
    @Binding var scannedCode: String?
    @Environment(\.dismiss) private var dismiss
    
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scannerViewController = DataScannerViewController(
            recognizedDataTypes: [.barcode()],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: true,
            isHighlightingEnabled: true
        )
        
        scannerViewController.delegate = context.coordinator
        return scannerViewController
    }
    
    func updateUIViewController(_ uiViewController: DataScannerViewController, context: Context) {
        // No updates needed
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let parent: BarcodeScannerView
        
        init(_ parent: BarcodeScannerView) {
            self.parent = parent
        }
        
        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            switch item {
            case .barcode(let barcode):
                parent.scannedCode = barcode.payloadStringValue
                parent.dismiss()
            default:
                break
            }
        }
    }
}

struct BarcodeScannerWrapper: View {
    @Binding var scannedCode: String?
    @State private var isShowingScanner = false
    
    var body: some View {
        VStack {
            if DataScannerViewController.isSupported {
                Button("Scan Barcode") {
                    isShowingScanner = true
                }
                .buttonStyle(.borderedProminent)
            } else {
                Text("Barcode scanning not available on this device")
                    .foregroundColor(.secondary)
            }
        }
        .fullScreenCover(isPresented: $isShowingScanner) {
            BarcodeScannerView(scannedCode: $scannedCode)
        }
    }
}