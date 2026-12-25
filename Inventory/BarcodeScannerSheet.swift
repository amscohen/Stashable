//
//  BarcodeScannerSheet.swift
//  Inventory
//
//  Full-screen cover wrapping `BarcodeScannerFullView` with a Cancel
//  pill overlaid in the top-left. Used by Quick Add's barcode and QR
//  scan entry points, which need a user-dismissable scanner even when
//  the scanner itself never fires a result.
//

import SwiftUI

struct BarcodeScannerSheet: View {
    var limitToQR: Bool = false
    let onScanned: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            BarcodeScannerFullView(onBarcodeScanned: onScanned, limitToQR: limitToQR)
                .ignoresSafeArea()

            Button("Cancel") {
                onCancel()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
            .clipShape(Capsule())
            .padding(.top, 16)
            .padding(.leading, 16)
        }
    }
}
