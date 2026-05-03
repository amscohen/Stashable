//
//  ExpiringSoonView.swift
//  Inventory
//
//  Lists `ItemInstance`s sorted by their computed `expirationDate`,
//  bucketed into Expired / Next 30 days / Next 90 days / Later. Reached
//  from the Items tab toolbar; the same toolbar entry shows a badge
//  counting (expired + ≤30d) so the user knows when to look without
//  having to open the view.
//
//  Why bucketing happens in Swift, not via `#Predicate`:
//  `expirationDate` is computed (`dateAdded + parent.shelfLifeYears`)
//  and `shelfLifeYears` lives in the notes-marker JSON, not as a stored
//  attribute. Neither is reachable from a SwiftData predicate. This is
//  the trigger noted in the V5 deferral plan in `ENHANCEMENTS.md` —
//  if the in-memory bucketer becomes a bottleneck, that's the cue to
//  promote `expirationDate` and `shelfLifeYears` to stored attributes.
//

import SwiftUI
import SwiftData

/// Result of bucketing a list of `ItemInstance`s by how soon they
/// expire. Pure value type, built off `ExpirationBuckets.from(_:now:)`,
/// kept stateless so the view body and the badge count both run it.
///
/// Day comparisons use `Calendar.startOfDay` so a unit expiring "today
/// at 11pm" is still 0 days away (not -1) — matches user expectation
/// that "today" doesn't flip to "expired" until tomorrow.
struct ExpirationBuckets {
    let expired: [ItemInstance]
    let soon: [ItemInstance]
    let upcoming: [ItemInstance]
    let later: [ItemInstance]

    var totalTracked: Int {
        expired.count + soon.count + upcoming.count + later.count
    }

    /// Count surfaced in the toolbar badge. Items the user should look
    /// at *now* — already expired, plus anything inside the 30-day
    /// window. Upcoming/later don't bump the badge so the indicator
    /// stays meaningful.
    var attentionCount: Int { expired.count + soon.count }

    static func from(
        _ instances: [ItemInstance],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ExpirationBuckets {
        var expired: [ItemInstance] = []
        var soon: [ItemInstance] = []
        var upcoming: [ItemInstance] = []
        var later: [ItemInstance] = []

        let today = calendar.startOfDay(for: now)

        for inst in instances {
            // Consumed units are out of inventory — never bucket them.
            // The "Consumed History" view (future enhancement) is the
            // place to look at them.
            guard inst.isActive else { continue }
            guard let exp = inst.expirationDate else { continue }
            let expDay = calendar.startOfDay(for: exp)
            let days = calendar.dateComponents([.day], from: today, to: expDay).day ?? 0

            if days < 0 {
                expired.append(inst)
            } else if days <= 30 {
                soon.append(inst)
            } else if days <= 90 {
                upcoming.append(inst)
            } else {
                later.append(inst)
            }
        }

        let byExpiration: (ItemInstance, ItemInstance) -> Bool = { a, b in
            (a.expirationDate ?? .distantFuture) < (b.expirationDate ?? .distantFuture)
        }
        expired.sort(by: byExpiration)
        soon.sort(by: byExpiration)
        upcoming.sort(by: byExpiration)
        later.sort(by: byExpiration)

        return ExpirationBuckets(
            expired: expired,
            soon: soon,
            upcoming: upcoming,
            later: later
        )
    }
}

struct ExpiringSoonView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var allInstances: [ItemInstance]

    /// Snapshot taken once per body render. Stable across the row
    /// labels so "5 days" doesn't drift between header and row text.
    @State private var now: Date = Date()

    /// Set by the swipe action; non-nil presents the confirm alert.
    /// Cleared on either user choice via the binding adapter below.
    @State private var pendingConsume: ItemInstance?

    private var consumeAlertBinding: Binding<Bool> {
        Binding(
            get: { pendingConsume != nil },
            set: { if !$0 { pendingConsume = nil } }
        )
    }

    private var buckets: ExpirationBuckets {
        ExpirationBuckets.from(allInstances, now: now)
    }

    var body: some View {
        Group {
            if buckets.totalTracked == 0 {
                ContentUnavailableView {
                    Label("Nothing Tracked", systemImage: "calendar.badge.clock")
                } description: {
                    Text("Set a Shelf Life on an item in its detail view, then add units to see expirations here.")
                }
            } else {
                List {
                    bucketSection("Expired", color: .red, items: buckets.expired)
                    bucketSection("Next 30 Days", color: .orange, items: buckets.soon)
                    bucketSection("Next 90 Days", color: .secondary, items: buckets.upcoming)
                    bucketSection("Later", color: .secondary, items: buckets.later)
                }
            }
        }
        .navigationTitle("Expiring")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { now = Date() }
        .alert(
            "Consume this unit?",
            isPresented: consumeAlertBinding,
            presenting: pendingConsume
        ) { instance in
            Button("Consume", role: .destructive) {
                consume(instance)
            }
            Button("Cancel", role: .cancel) {}
        } message: { instance in
            Text("\(instance.item?.name ?? "Detached unit") will be marked used. The row stays in history; tap Restore from there to undo.")
        }
    }

    @ViewBuilder
    private func bucketSection(_ title: String, color: Color, items: [ItemInstance]) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { inst in
                    NavigationLink {
                        ItemInstanceDetailView(instance: inst)
                    } label: {
                        ExpiringRow(instance: inst, now: now)
                    }
                    // Disabled full-swipe so an accidental long swipe
                    // can't bypass the confirmation alert.
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            pendingConsume = inst
                        } label: {
                            Label("Consume", systemImage: "minus.circle.fill")
                        }
                    }
                }
            } header: {
                HStack {
                    Text(title)
                    Spacer()
                    Text("\(items.count)")
                        .foregroundStyle(color)
                        .monospacedDigit()
                }
            }
        }
    }

    /// V5 soft-delete via `InventoryMutations.consume` — flips status,
    /// decrements legacy counts, leaves the row in the store for
    /// analytics. Haptic on success; the destructive intent was already
    /// confirmed via the alert so no second prompt here.
    private func consume(_ instance: ItemInstance) {
        InventoryMutations.consume(instance, in: modelContext)
        try? modelContext.save()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

/// Toolbar entry-point label. A clock-with-exclamation icon plus a
/// red count badge when one or more units are already expired or due
/// within 30 days. Hidden badge when the count is zero — keeps the
/// toolbar quiet during normal operation.
struct ExpiringToolbarLabel: View {
    let attentionCount: Int

    var body: some View {
        Image(systemName: "clock.badge.exclamationmark")
            .overlay(alignment: .topTrailing) {
                if attentionCount > 0 {
                    Text("\(attentionCount)")
                        .font(.system(size: 10, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.red, in: Capsule())
                        .offset(x: 8, y: -6)
                        .accessibilityLabel("\(attentionCount) needing attention")
                }
            }
    }
}

private struct ExpiringRow: View {
    let instance: ItemInstance
    let now: Date

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(instance.item?.name ?? "Detached unit")
                    .font(.body)
                HStack(spacing: 6) {
                    if let bin = instance.bin?.name {
                        Label(bin, systemImage: "archivebox")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .labelStyle(.titleAndIcon)
                    } else {
                        Label("Unallocated", systemImage: "tray")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .labelStyle(.titleAndIcon)
                    }
                    if instance.isLabeled {
                        Image(systemName: "qrcode")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(daysLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(daysColor)
                if let exp = instance.expirationDate {
                    Text(exp, format: .dateTime.month(.abbreviated).day().year())
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var daysFromToday: Int? {
        guard let exp = instance.expirationDate else { return nil }
        let cal = Calendar.current
        return cal.dateComponents(
            [.day],
            from: cal.startOfDay(for: now),
            to: cal.startOfDay(for: exp)
        ).day
    }

    private var daysLabel: String {
        guard let days = daysFromToday else { return "—" }
        if days < 0 {
            let n = abs(days)
            return n == 1 ? "Expired yesterday" : "Expired \(n)d ago"
        }
        if days == 0 { return "Today" }
        if days == 1 { return "Tomorrow" }
        return "\(days) days"
    }

    private var daysColor: Color {
        guard let days = daysFromToday else { return .secondary }
        if days < 0 { return .red }
        if days <= 30 { return .orange }
        return .secondary
    }
}
