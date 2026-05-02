//
//  PhotoGuideView.swift
//  Inventory
//
//  Created by Aaron Cohen on 4/2/26.
//

import SwiftUI

struct PhotoGuideView: View {
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    headerSection
                    
                    lightingSection
                    
                    compositionSection
                    
                    qualitySection
                    
                    troubleshootingSection
                    
                    tipsSection
                }
                .padding()
            }
            .navigationTitle("Photo Tips")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }
    
    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "camera.fill")
                .font(.system(size: 50))
                .foregroundColor(.blue)
            
            Text("Taking Better Photos for Recognition")
                .font(.title2)
                .fontWeight(.bold)
            
            Text("Follow these tips to get the best object recognition results when adding items to your inventory.")
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
    }
    
    private var lightingSection: some View {
        GuideSection(
            title: "Lighting",
            icon: "lightbulb.fill",
            color: .yellow,
            tips: [
                "Use natural daylight when possible - it provides the best color accuracy",
                "Avoid harsh shadows by using diffused lighting",
                "Don't use direct flash - it can create glare and wash out details",
                "Take photos near a window with indirect sunlight",
                "Avoid mixing different light sources (daylight + artificial)"
            ]
        )
    }
    
    private var compositionSection: some View {
        GuideSection(
            title: "Composition",
            icon: "viewfinder",
            color: .blue,
            tips: [
                "Fill the frame - the object should take up most of the photo",
                "Use a plain, contrasting background (white or solid color works best)",
                "Keep the object centered in the frame",
                "Include the entire object - don't crop important parts",
                "Take photos from multiple angles if the object has distinct features"
            ]
        )
    }
    
    private var qualitySection: some View {
        GuideSection(
            title: "Image Quality",
            icon: "diamond.fill",
            color: .green,
            tips: [
                "Keep the camera steady - use a tripod or stable surface if needed",
                "Ensure the object is in focus before taking the photo",
                "Use the highest resolution available on your device",
                "Clean your camera lens before taking photos",
                "Take multiple photos and choose the best one"
            ]
        )
    }
    
    private var troubleshootingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                Text("Common Issues")
                    .font(.headline)
                    .fontWeight(.semibold)
            }
            
            VStack(alignment: .leading, spacing: 8) {
                TroubleshootingItem(
                    problem: "Object not recognized",
                    solutions: [
                        "Try different angles and distances",
                        "Ensure object is well-lit and in focus",
                        "Use a plain background",
                        "Make sure the entire object is visible"
                    ]
                )
                
                TroubleshootingItem(
                    problem: "Wrong object detected",
                    solutions: [
                        "Remove other objects from the frame",
                        "Get closer to the main object",
                        "Try a different angle or lighting",
                        "Use manual entry if automatic detection fails"
                    ]
                )
                
                TroubleshootingItem(
                    problem: "Blurry or dark photos",
                    solutions: [
                        "Clean your camera lens",
                        "Use better lighting or move closer to a light source",
                        "Hold the camera steady and tap to focus",
                        "Avoid using digital zoom"
                    ]
                )
            }
        }
    }
    
    private var tipsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "lightbulb")
                    .foregroundColor(.blue)
                Text("Pro Tips")
                    .font(.headline)
                    .fontWeight(.semibold)
            }
            
            VStack(alignment: .leading, spacing: 8) {
                ProTipItem(
                    icon: "tag.fill",
                    tip: "For small objects, include a common reference item (like a coin) for size context"
                )
                
                ProTipItem(
                    icon: "doc.text",
                    tip: "If the object has text or labels, make sure they're clearly readable"
                )
                
                ProTipItem(
                    icon: "barcode",
                    tip: "Include barcodes or QR codes in the photo for automatic detection"
                )
                
                ProTipItem(
                    icon: "square.grid.3x3",
                    tip: "Use your camera's grid lines to help with composition"
                )
                
                ProTipItem(
                    icon: "rectangle.3.group",
                    tip: "Take 2-3 photos from different angles for better recognition"
                )
            }
        }
    }
}

struct GuideSection: View {
    let title: String
    let icon: String
    let color: Color
    let tips: [String]
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: icon)
                    .foregroundColor(color)
                Text(title)
                    .font(.headline)
                    .fontWeight(.semibold)
            }
            
            VStack(alignment: .leading, spacing: 6) {
                ForEach(tips, id: \.self) { tip in
                    HStack(alignment: .top) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                            .font(.caption)
                            .padding(.top, 2)
                        
                        Text(tip)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                        
                        Spacer()
                    }
                }
            }
        }
    }
}

struct TroubleshootingItem: View {
    let problem: String
    let solutions: [String]
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(problem)
                .font(.subheadline)
                .fontWeight(.medium)
                .foregroundColor(.primary)
            
            VStack(alignment: .leading, spacing: 4) {
                ForEach(solutions, id: \.self) { solution in
                    HStack(alignment: .top) {
                        Text("•")
                            .foregroundColor(.secondary)
                        Text(solution)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                    }
                }
            }
            .padding(.leading, 8)
        }
        .padding(.vertical, 4)
    }
}

struct ProTipItem: View {
    let icon: String
    let tip: String
    
    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: icon)
                .foregroundColor(.blue)
                .font(.caption)
                .padding(.top, 2)
            
            Text(tip)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            
            Spacer()
        }
    }
}

#Preview {
    PhotoGuideView()
}