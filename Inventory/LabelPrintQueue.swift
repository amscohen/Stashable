//
//  LabelPrintQueue.swift
//  Inventory
//
//  A persistent in-memory queue of `LabelJob`s waiting to be printed. The
//  workflow: when a user generates a QR label from an item/bin, they can
//  either print it immediately (old flow) or drop it into this queue and
//  keep working. When enough labels have accumulated to fill a sheet —
//  or whenever the user feels like it — they open the queue, pick a
//  template, optionally set "skip first N" for partially-used sheets,
//  and print everything in one job.
//
//  Persistence uses UserDefaults so the queue survives app relaunches.
//  `LabelJob` was made `Codable` for this purpose; if that ever picks up
//  non-Codable fields, this storage will need to move to a file or
//  SwiftData-backed model.
//

import Foundation
import SwiftUI
import Combine

@MainActor
final class LabelPrintQueue: ObservableObject {
    static let shared = LabelPrintQueue()

    @Published private(set) var jobs: [LabelJob] = []

    private let storageKey = "labelPrintQueue.v1"

    private init() {
        load()
    }

    var count: Int { jobs.count }
    var isEmpty: Bool { jobs.isEmpty }

    /// Append a single job. Duplicates are allowed — each call adds one label.
    func enqueue(_ job: LabelJob) {
        jobs.append(job)
        save()
    }

    /// Append N copies of the same job.
    func enqueue(_ job: LabelJob, copies: Int) {
        guard copies > 0 else { return }
        for _ in 0..<copies {
            jobs.append(LabelJob(name: job.name, qr: job.qr, date: job.date))
        }
        save()
    }

    func remove(id: UUID) {
        jobs.removeAll { $0.id == id }
        save()
    }

    /// Drop the first `count` jobs — used after a successful print to clear
    /// the labels that just went to paper.
    func removeFirst(_ count: Int) {
        let n = min(max(count, 0), jobs.count)
        jobs.removeFirst(n)
        save()
    }

    func clear() {
        jobs.removeAll()
        save()
    }

    // MARK: - Persistence

    private func save() {
        do {
            let data = try JSONEncoder().encode(jobs)
            UserDefaults.standard.set(data, forKey: storageKey)
        } catch {
            Swift.print("LabelPrintQueue: failed to encode queue: \(error)")
        }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else {
            return
        }
        do {
            jobs = try JSONDecoder().decode([LabelJob].self, from: data)
        } catch {
            Swift.print("LabelPrintQueue: failed to decode queue: \(error)")
            jobs = []
        }
    }
}
