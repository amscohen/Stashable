//
//  ConsumedHistoryView.swift
//  Inventory
//
//  Lists `ItemInstance`s with `status == .consumed`, grouped by the
//  month of `consumedDate`, with rolling-window totals at the top.
//  Counterpart to `ExpiringSoonView` — same toolbar entry pattern,
//  same pure-Swift bucketing in a value type so the view body stays
//  thin and the bucketer is unit-testable.
//
//  Two product uses, both reflected in the UI:
//   1. Trends — section headers and the summary block surface
//      consumption count + total spend per month / rolling window.
//   2. Undo — leading swipe restores a row via
//      `InventoryMutations.unconsume`, which flips the instance's
//      `status` back to `.active` and clears its `consumedDate`.
//

import SwiftUI
import SwiftData

/// Pure-value bucketing of consumed `ItemInstance`s by month, with
/// rolling-window aggregates. Built off `ConsumedHistoryGroups.from`
/// so the view body and any future analytics callers run the same
/// reducer.
///
/// Month grouping uses `Calendar.startOfDay(for:)` on the first day
/// of the consumedDate's month — stable across times of day and
/// across daylight-saving transitions inside a month.
struct ConsumedHistoryGroups {
    struct Month: Identifiable {
        /// First-of-month date used as the section anchor and id.
        let monthStart: Date
        /// Consumed instances within the month, sorted newest first.
        let units: [ItemInstance]
        /// Sum of `price` across `units`. Instances with `price == nil`
        /// contribute zero — display copy should not imply this is the
        /// authoritative spend if any units are unpriced.
        let totalSpend: Double
        /// Count of `units` whose `price` is non-nil. Lets the view
        /// caveat the spend ("X of Y priced") when partial.
        let pricedCount: Int

        var id: Date { monthStart }
    }

    let months: [Month]

    /// Rolling-window aggregate for "this calendar month" — used in
    /// the summary header. Distinct from `months.first`, which tracks
    /// the most recent month with data (could be older if the user
    /// hasn't consumed anything this month).
    let thisMonthCount: Int
    let thisMonthSpend: Double

    /// Rolling-window aggregate for the trailing 90 days.
    let last90Count: Int
    let last90Spend: Double

    /// Total consumed units across the entire history.
    var totalCount: Int { months.reduce(0) { $0 + $1.units.count } }
    var totalSpend: Double { months.reduce(0) { $0 + $1.totalSpend } }

    static func from(
        _ instances: [ItemInstance],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ConsumedHistoryGroups {
        var byMonth: [Date: [ItemInstance]] = [:]
        var thisMonthCount = 0
        var thisMonthSpend = 0.0
        var last90Count = 0
        var last90Spend = 0.0

        let nowMonthStart = startOfMonth(for: now, calendar: calendar)
        let ninetyDaysAgo = calendar.date(byAdding: .day, value: -90, to: now) ?? now

        for inst in instances {
            guard inst.isConsumed else { continue }
            // Defensive: a consumed instance with no consumedDate
            // shouldn't happen (consume() always stamps it), but if
            // a future restore path or a manual edit ever leaves one,
            // skip it rather than crash on grouping.
            guard let consumedAt = inst.consumedDate else { continue }

            let bucket = startOfMonth(for: consumedAt, calendar: calendar)
            byMonth[bucket, default: []].append(inst)

            if bucket == nowMonthStart {
                thisMonthCount += 1
                thisMonthSpend += inst.effectivePrice ?? 0
            }
            if consumedAt >= ninetyDaysAgo {
                last90Count += 1
                last90Spend += inst.effectivePrice ?? 0
            }
        }

        let sortedKeys = byMonth.keys.sorted(by: >)
        var months: [Month] = []
        months.reserveCapacity(sortedKeys.count)
        for monthStart in sortedKeys {
            let raw = byMonth[monthStart] ?? []
            months.append(Self.makeMonth(monthStart: monthStart, raw: raw))
        }

        return ConsumedHistoryGroups(
            months: months,
            thisMonthCount: thisMonthCount,
            thisMonthSpend: thisMonthSpend,
            last90Count: last90Count,
            last90Spend: last90Spend
        )
    }

    private static func startOfMonth(for date: Date, calendar: Calendar) -> Date {
        let comps = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: comps) ?? calendar.startOfDay(for: date)
    }

    /// Builds a `Month` from its raw bucketed instances. Pulled out of
    /// the main reducer so the type-checker doesn't time out on a single
    /// long expression chain.
    private static func makeMonth(monthStart: Date, raw: [ItemInstance]) -> Month {
        let units = raw.sorted { a, b in
            (a.consumedDate ?? .distantPast) > (b.consumedDate ?? .distantPast)
        }
        var spend = 0.0
        var priced = 0
        for unit in units {
            if let price = unit.effectivePrice {
                spend += price
                priced += 1
            }
        }
        return Month(
            monthStart: monthStart,
            units: units,
            totalSpend: spend,
            pricedCount: priced
        )
    }
}

struct ConsumedHistoryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var allInstances: [ItemInstance]

    @State private var now: Date = Date()

    private var groups: ConsumedHistoryGroups {
        ConsumedHistoryGroups.from(allInstances, now: now)
    }

    var body: some View {
        Group {
            if groups.totalCount == 0 {
                ContentUnavailableView {
                    Label("Nothing Consumed Yet", systemImage: "clock.arrow.circlepath")
                } description: {
                    Text("Units you consume will appear here, grouped by month. Swipe to restore an entry made by mistake.")
                }
            } else {
                List {
                    summarySection
                    ForEach(groups.months) { month in
                        monthSection(month)
                    }
                }
            }
        }
        .navigationTitle("Consumed")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { now = Date() }
    }

    private var summarySection: some View {
        Section {
            summaryRow(
                label: "This Month",
                count: groups.thisMonthCount,
                spend: groups.thisMonthSpend
            )
            summaryRow(
                label: "Last 90 Days",
                count: groups.last90Count,
                spend: groups.last90Spend
            )
        } header: {
            Text("Summary")
        }
    }

    private func summaryRow(label: String, count: Int, spend: Double) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text("\(count) \(count == 1 ? "unit" : "units")")
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if spend > 0 {
                Text(spend, format: .currency(code: Locale.current.currency?.identifier ?? "USD"))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    @ViewBuilder
    private func monthSection(_ month: ConsumedHistoryGroups.Month) -> some View {
        Section {
            ForEach(month.units) { inst in
                NavigationLink {
                    ItemInstanceDetailView(instance: inst)
                } label: {
                    ConsumedRow(instance: inst)
                }
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button {
                        restore(inst)
                    } label: {
                        Label("Restore", systemImage: "arrow.uturn.backward.circle.fill")
                    }
                    .tint(.green)
                }
            }
        } header: {
            HStack {
                Text(month.monthStart, format: .dateTime.month(.wide).year())
                Spacer()
                Text("\(month.units.count)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if month.totalSpend > 0 {
                    Text(month.totalSpend, format: .currency(code: Locale.current.currency?.identifier ?? "USD"))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
    }

    private func restore(_ instance: ItemInstance) {
        InventoryMutations.unconsume(instance, in: modelContext)
        try? modelContext.save()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

private struct ConsumedRow: View {
    let instance: ItemInstance

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(instance.item?.name ?? "Detached unit")
                    .font(.body)
                HStack(spacing: 6) {
                    if let consumedAt = instance.consumedDate {
                        Text(consumedAt, format: .dateTime.month(.abbreviated).day())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    if let bin = instance.bin?.name {
                        Label(bin, systemImage: "archivebox")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .labelStyle(.titleAndIcon)
                    }
                }
            }
            Spacer()
            if let price = instance.effectivePrice {
                Text(price, format: .currency(code: Locale.current.currency?.identifier ?? "USD"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 2)
    }
}
