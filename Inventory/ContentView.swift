//
//  ContentView.swift
//  Inventory
//
//  Thin shim around `MainTabView`. `@main` still points at
//  `ContentView` in `InventoryApp`, and `#Preview` in this file gives
//  the canvas a model container. All actual tab/list/detail UI lives
//  alongside in: MainTabView, InventoryListView, ItemRowView,
//  BinListView, BinRowView, BinDetailView.
//

import SwiftUI
import SwiftData

struct ContentView: View {
    var body: some View {
        MainTabView()
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [Item.self, Bin.self, ItemBinStorage.self], inMemory: true)
}
