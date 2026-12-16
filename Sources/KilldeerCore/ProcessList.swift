import Foundation

public enum ProcessList {
    public struct TreeRow {
        public let finding: ProcessFinding
        public let depth: Int
        public let hasChildren: Bool
    }

    public static func matches(_ process: ProcessSnapshot, query: String) -> Bool {
        query.isEmpty
            || process.name.localizedStandardContains(query)
            || String(process.identity.pid).contains(query)
            || process.executablePath.localizedStandardContains(query)
    }

    /// Flattens a tree in display order, preserving the input order among siblings.
    /// A filtered tree keeps the ancestors of each match and opens their branches.
    public static func tree(
        _ findings: [ProcessFinding], matching: Set<ProcessIdentity>? = nil,
        collapsed: Set<ProcessIdentity> = []
    ) -> [TreeRow] {
        let byPID = Dictionary(findings.map { ($0.process.identity.pid, $0) }) {
            $0.process.identity.startTime >= $1.process.identity.startTime ? $0 : $1
        }
        var roots: [ProcessFinding] = []
        var parents: [ProcessIdentity: ProcessIdentity] = [:]
        var children: [ProcessIdentity: [ProcessFinding]] = [:]
        for finding in findings {
            let process = finding.process
            let id = process.identity
            // A parent that started later belongs to a different use of its PID.
            if let parent = byPID[process.parentPID]?.process.identity,
               parent.pid != id.pid, parent.startTime <= id.startTime {
                parents[id] = parent
                children[parent, default: []].append(finding)
            } else {
                roots.append(finding)
            }
        }

        var included = matching
        if let matching {
            var ancestors: Set<ProcessIdentity> = []
            for id in matching {
                var current: ProcessIdentity? = id
                while let node = current, ancestors.insert(node).inserted {
                    current = parents[node]
                }
            }
            included = ancestors
        }

        var rows: [TreeRow] = []
        var visited: Set<ProcessIdentity> = []
        func appendBranch(_ root: ProcessFinding) {
            var pending = [(finding: root, depth: 0, visible: true)]
            while let (finding, depth, visible) = pending.popLast() {
                let id = finding.process.identity
                guard included?.contains(id) ?? true, visited.insert(id).inserted else { continue }
                let descendants = (children[id] ?? []).filter {
                    let child = $0.process.identity
                    return !visited.contains(child) && (included?.contains(child) ?? true)
                }
                if visible {
                    rows.append(TreeRow(finding: finding, depth: depth, hasChildren: !descendants.isEmpty))
                }
                // Visit collapsed descendants as well so the cycle fallback
                // cannot mistake them for independent roots.
                let open = visible && (matching != nil || !collapsed.contains(id))
                pending.append(contentsOf: descendants.reversed().map { ($0, depth + 1, open) })
            }
        }
        for root in roots { appendBranch(root) }
        // A racing snapshot can leave a cycle with no root. Start within the
        // cycle so a descendant that sorts first keeps its place in the branch.
        for finding in findings {
            let id = finding.process.identity
            guard !visited.contains(id), included?.contains(id) ?? true else { continue }
            var root = finding
            var path: Set<ProcessIdentity> = []
            var branch: [ProcessFinding] = []
            while path.insert(root.process.identity).inserted,
                  let parent = parents[root.process.identity], let next = byPID[parent.pid] {
                branch.append(root)
                root = next
            }
            let cycle = branch.drop { $0.process.identity != root.process.identity }
            appendBranch(cycle.min { $0.process.identity.pid < $1.process.identity.pid } ?? root)
        }
        return rows
    }
}
