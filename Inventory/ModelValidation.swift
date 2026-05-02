//
//  ModelValidation.swift
//  Inventory
//
//  Uniqueness helpers for Tag and Bin. Call these before inserting or
//  updating to avoid silent duplicates.
//

import SwiftData

extension Tag {
    /// Returns true if no other tag in the context already uses this name (case-sensitive).
    static func nameIsUnique(_ name: String, excluding tag: Tag? = nil, in context: ModelContext) -> Bool {
        let all = (try? context.fetch(FetchDescriptor<Tag>())) ?? []
        let matches = all.filter { $0.name == name }
        if let excluded = tag {
            return !matches.contains { $0.persistentModelID != excluded.persistentModelID }
        }
        return matches.isEmpty
    }
}

extension Bin {
    /// Returns true if no other bin in the context already uses this identifier.
    static func identifierIsUnique(_ identifier: String, excluding bin: Bin? = nil, in context: ModelContext) -> Bool {
        guard !identifier.isEmpty else { return true }
        let all = (try? context.fetch(FetchDescriptor<Bin>())) ?? []
        let matches = all.filter { $0.identifier == identifier }
        if let excluded = bin {
            return !matches.contains { $0.persistentModelID != excluded.persistentModelID }
        }
        return matches.isEmpty
    }
}
