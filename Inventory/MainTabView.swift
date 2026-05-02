//
//  MainTabView.swift
//  Inventory
//
//  Root tab container. Handles cross-view navigation by listening for
//  `.navigateToItem` / `.navigateToBin` notifications and presenting the
//  corresponding detail sheet.
//

import SwiftUI
import SwiftData

struct MainTabView: View {
    /// Tag of the currently visible tab. Bound so `.switchToItemsTab` (and
    /// any future cross-tab nav) can move the user to a specific tab.
    @State private var selectedTab: Int = 0
    @State private var showingBarcodeManagement = false
    @State private var selectedItem: Item?
    @State private var selectedBin: Bin?
    @State private var selectedInstance: ItemInstance?

    var body: some View {
        TabView(selection: $selectedTab) {
            InventoryListView()
                .tabItem {
                    Label("Items", systemImage: "cube.box")
                }
                .tag(0)

            BinListView()
                .tabItem {
                    Label("Storage", systemImage: "archivebox")
                }
                .tag(1)

            BarcodeTabView()
                .tabItem {
                    Label("Barcodes", systemImage: "barcode")
                }
                .tag(2)

            TagManagementView()
                .tabItem {
                    Label("Tags", systemImage: "tag")
                }
                .tag(3)

            BackupSettingsView()
                .tabItem {
                    Label("Settings", systemImage: "gear")
                }
                .tag(4)
        }
        .onReceive(NotificationCenter.default.publisher(for: .navigateToItem)) { notification in
            if let item = notification.object as? Item {
                selectedItem = item
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .navigateToBin)) { notification in
            if let bin = notification.object as? Bin {
                selectedBin = bin
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .navigateToInstance)) { notification in
            if let inst = notification.object as? ItemInstance {
                selectedInstance = inst
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .switchToItemsTab)) { _ in
            selectedTab = 0
        }
        .sheet(item: $selectedItem) { item in
            ItemDetailView(item: item)
        }
        .sheet(item: $selectedBin) { bin in
            BinDetailView(bin: bin)
        }
        .sheet(item: $selectedInstance) { instance in
            NavigationStack {
                ItemInstanceDetailView(instance: instance)
            }
        }
    }
}

struct BarcodeTabView: View {
    var body: some View {
        BarcodeManagementView()
    }
}
