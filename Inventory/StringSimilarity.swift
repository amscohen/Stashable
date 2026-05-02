//
//  StringSimilarity.swift
//  Inventory
//
//  Created by Aaron Cohen on 3/31/26.
//

extension String {
    /// Standard dynamic-programming Levenshtein edit distance.
    func levenshteinDistance(to other: String) -> Int {
        let a = Array(self)
        let b = Array(other)
        let m = a.count
        let n = b.count

        if m == 0 { return n }
        if n == 0 { return m }

        var matrix = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        for i in 0...m { matrix[i][0] = i }
        for j in 0...n { matrix[0][j] = j }

        for i in 1...m {
            for j in 1...n {
                let cost = a[i-1] == b[j-1] ? 0 : 1
                matrix[i][j] = Swift.min(
                    matrix[i-1][j] + 1,
                    Swift.min(matrix[i][j-1] + 1, matrix[i-1][j-1] + cost)
                )
            }
        }
        return matrix[m][n]
    }

    /// Normalized similarity score in [0, 1]. 1.0 means identical.
    func similarity(to other: String) -> Double {
        let longer = count > other.count ? self : other
        let shorter = count <= other.count ? self : other
        guard !longer.isEmpty else { return 1.0 }
        let distance = longer.levenshteinDistance(to: shorter)
        return Double(longer.count - distance) / Double(longer.count)
    }
}
