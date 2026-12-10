import Foundation
import CoreGraphics

/// A node used by `ArchitectureLayoutEngine`. These models intentionally contain
/// no view or rendering concerns; a renderer can translate the result to any UI.
nonisolated public struct ArchitectureNode: Identifiable, Equatable, Sendable {
    public let id: String
    public var size: CGSize
    public var layerHint: Int?

    public init(id: String, size: CGSize = CGSize(width: 120, height: 56), layerHint: Int? = nil) {
        self.id = id
        self.size = CGSize(width: max(1, size.width), height: max(1, size.height))
        self.layerHint = layerHint
    }
}

nonisolated private func same(_ lhs: CGSize, _ rhs: CGSize) -> Bool { lhs.width == rhs.width && lhs.height == rhs.height }
nonisolated private func same(_ lhs: CGPoint, _ rhs: CGPoint) -> Bool { lhs.x == rhs.x && lhs.y == rhs.y }
nonisolated private func same(_ lhs: CGRect, _ rhs: CGRect) -> Bool { same(lhs.origin, rhs.origin) && same(lhs.size, rhs.size) }

nonisolated extension ArchitectureNode {
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && same(lhs.size, rhs.size) && lhs.layerHint == rhs.layerHint }
}

nonisolated public struct ArchitectureEdge: Identifiable, Equatable, Sendable {
    public let id: String
    public let source: String
    public let destination: String

    public init(id: String? = nil, source: String, destination: String) {
        self.source = source
        self.destination = destination
        self.id = id ?? "\(source)->\(destination)"
    }
}

nonisolated public struct ArchitectureGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public var nodeIDs: [String]
    public var groupIDs: [String]
    public var padding: CGFloat

    public init(id: String, groupIDs: [String] = [], nodeIDs: [String] = [], padding: CGFloat = 24) {
        self.id = id
        self.nodeIDs = nodeIDs
        self.groupIDs = groupIDs
        self.padding = max(0, padding)
    }
}

nonisolated public struct ArchitectureGraph: Equatable, Sendable {
    public var nodes: [ArchitectureNode]
    public var edges: [ArchitectureEdge]
    public var groups: [ArchitectureGroup]

    public init(nodes: [ArchitectureNode] = [], edges: [ArchitectureEdge] = [], groups: [ArchitectureGroup] = []) {
        self.nodes = nodes
        self.edges = edges
        self.groups = groups
    }
}

nonisolated public struct ArchitectureNodeLayout: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let frame: CGRect
    public let layer: Int

    public var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && same(lhs.frame, rhs.frame) && lhs.layer == rhs.layer }
}

nonisolated public struct ArchitectureGroupLayout: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let frame: CGRect

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && same(lhs.frame, rhs.frame) }
}

nonisolated public struct ArchitectureEdgeLayout: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let source: String
    public let destination: String
    public let points: [CGPoint]

    public init(id: String, source: String, destination: String, points: [CGPoint]) {
        self.id = id
        self.source = source
        self.destination = destination
        self.points = points
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.source == rhs.source && lhs.destination == rhs.destination && lhs.points.count == rhs.points.count && zip(lhs.points, rhs.points).allSatisfy(same)
    }
}

nonisolated public struct ArchitectureLayout: Equatable, Codable, Sendable {
    public let nodes: [ArchitectureNodeLayout]
    public let groups: [ArchitectureGroupLayout]
    public let edges: [ArchitectureEdgeLayout]
    public let bounds: CGRect

    public init(nodes: [ArchitectureNodeLayout], groups: [ArchitectureGroupLayout], edges: [ArchitectureEdgeLayout], bounds: CGRect) {
        self.nodes = nodes
        self.groups = groups
        self.edges = edges
        self.bounds = bounds
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.nodes == rhs.nodes && lhs.groups == rhs.groups && lhs.edges == rhs.edges && same(lhs.bounds, rhs.bounds) }

    public func node(_ id: String) -> ArchitectureNodeLayout? { nodes.first { $0.id == id } }
    public func group(_ id: String) -> ArchitectureGroupLayout? { groups.first { $0.id == id } }
}

/// Replaceable layout strategy.
nonisolated public protocol ArchitectureLayoutAlgorithm: Sendable {
    func layout(_ graph: ArchitectureGraph) -> ArchitectureLayout
}

/// Deterministic layered (Sugiyama-style) layout for directed architecture graphs.
///
/// Groups are laid out from the inside out and then treated as single boxes, so group
/// frames never overlap. Strongly connected components are collapsed while assigning
/// layers, so cycles cannot cause an endless traversal. Disconnected parts share the
/// first layer, ordered from left to right.
nonisolated public struct ArchitectureLayoutEngine: ArchitectureLayoutAlgorithm {
    public var horizontalSpacing: CGFloat
    public var verticalSpacing: CGFloat
    public var canvasPadding: CGFloat
    /// When set, a layer is split into multiple rows instead of growing
    /// indefinitely in width. `nil` preserves the traditional single-row
    /// layout for callers that need it.
    public var maximumNodesPerRow: Int?
    /// Also wraps a row once it would become wider than this.
    public var maximumRowWidth: CGFloat?
    /// Extra room at the top of every group for its title.
    public var groupHeaderHeight: CGFloat

    public init(
        horizontalSpacing: CGFloat = 80,
        verticalSpacing: CGFloat = 64,
        canvasPadding: CGFloat = 32,
        maximumNodesPerRow: Int? = nil,
        maximumRowWidth: CGFloat? = nil,
        groupHeaderHeight: CGFloat = 0
    ) {
        self.horizontalSpacing = max(0, horizontalSpacing)
        self.verticalSpacing = max(0, verticalSpacing)
        self.canvasPadding = max(0, canvasPadding)
        self.maximumNodesPerRow = maximumNodesPerRow.map { max(1, $0) }
        self.maximumRowWidth = maximumRowWidth
        self.groupHeaderHeight = max(0, groupHeaderHeight)
    }

    private struct Block {
        var size: CGSize
        var nodes: [String: CGRect] = [:]
        var groups: [String: CGRect] = [:]
        var layers: [String: Int] = [:]
    }

    public func layout(_ graph: ArchitectureGraph) -> ArchitectureLayout {
        let nodes = Dictionary(graph.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let groups = Dictionary(graph.groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Resolve membership so every node and group has at most one parent and no cycles.
        var parent: [String: String] = [:]
        func isAncestor(_ candidate: String, of id: String) -> Bool {
            var current: String? = id
            while let value = current {
                if value == candidate { return true }
                current = parent[value]
            }
            return false
        }
        for id in groups.keys.sorted() {
            for child in groups[id]!.groupIDs.sorted() where groups[child] != nil && parent[child] == nil && !isAncestor(child, of: id) {
                parent[child] = id
            }
            for child in groups[id]!.nodeIDs.sorted() where nodes[child] != nil && parent[child] == nil {
                parent[child] = id
            }
        }
        let children = Dictionary(grouping: (Array(nodes.keys) + groups.keys.filter { nodes[$0] == nil }).sorted()) {
            parent[$0] ?? ""
        }
        var edgeIDs = Set<String>()
        let edges = graph.edges
            .filter { edgeIDs.insert($0.id).inserted }
            .filter { (nodes[$0.source] != nil || groups[$0.source] != nil) && (nodes[$0.destination] != nil || groups[$0.destination] != nil) }
            .sorted { ($0.source, $0.destination, $0.id) < ($1.source, $1.destination, $1.id) }

        /// The direct child of `level` that contains `id`.
        func item(_ id: String, in level: String) -> String? {
            var current = id
            while true {
                let owner = parent[current] ?? ""
                if owner == level { return current }
                if owner.isEmpty { return nil }
                current = owner
            }
        }

        func build(_ level: String) -> Block {
            let ids = children[level] ?? []
            var blocks: [String: Block] = [:]
            var items: [ArchitectureNode] = []
            for id in ids {
                if let node = nodes[id] {
                    items.append(node)
                } else if children[id] != nil {
                    var inner = build(id)
                    let padding = groups[id]!.padding
                    let header = groupHeaderHeight
                    let shift = CGSize(width: padding, height: padding + header)
                    inner.nodes = inner.nodes.mapValues { $0.offsetBy(dx: shift.width, dy: shift.height) }
                    inner.groups = inner.groups.mapValues { $0.offsetBy(dx: shift.width, dy: shift.height) }
                    inner.size = CGSize(width: inner.size.width + padding * 2, height: inner.size.height + padding * 2 + header)
                    blocks[id] = inner
                    items.append(ArchitectureNode(id: id, size: inner.size))
                }
            }

            let present = Set(items.map(\.id))
            let lifted = edges.compactMap { edge -> ArchitectureEdge? in
                guard let source = item(edge.source, in: level), let destination = item(edge.destination, in: level),
                      source != destination, present.contains(source), present.contains(destination) else { return nil }
                return ArchitectureEdge(source: source, destination: destination)
            }
            let (frames, layers, size) = arrange(items, edges: lifted)

            var result = Block(size: size)
            for (id, frame) in frames {
                if let inner = blocks[id] {
                    result.groups[id] = frame
                    for (child, rect) in inner.nodes {
                        result.nodes[child] = rect.offsetBy(dx: frame.minX, dy: frame.minY)
                        result.layers[child] = inner.layers[child]
                    }
                    for (child, rect) in inner.groups { result.groups[child] = rect.offsetBy(dx: frame.minX, dy: frame.minY) }
                } else {
                    result.nodes[id] = frame
                    result.layers[id] = layers[id]
                }
            }
            return result
        }

        let root = build("")
        let nodeLayouts = root.nodes.keys.sorted().map {
            ArchitectureNodeLayout(id: $0, frame: root.nodes[$0]!.offsetBy(dx: canvasPadding, dy: canvasPadding), layer: root.layers[$0] ?? 0)
        }
        let groupLayouts = root.groups.keys.sorted().map {
            ArchitectureGroupLayout(id: $0, frame: root.groups[$0]!.offsetBy(dx: canvasPadding, dy: canvasPadding))
        }
        var frames = Dictionary(uniqueKeysWithValues: groupLayouts.map { ($0.id, $0.frame) })
        for node in nodeLayouts { frames[node.id] = node.frame }
        let edgeLayouts = edges.enumerated().compactMap { index, edge -> ArchitectureEdgeLayout? in
            guard let source = frames[edge.source], let destination = frames[edge.destination] else { return nil }
            return route(edge, from: source, to: destination, ordinal: index)
        }.sorted { $0.id < $1.id }

        var bounds = CGRect.null
        for frame in frames.values { bounds = bounds.union(frame) }
        for edge in edgeLayouts {
            for point in edge.points { bounds = bounds.union(CGRect(origin: point, size: .zero)) }
        }
        bounds = bounds.isNull ? .zero : bounds.insetBy(dx: -canvasPadding, dy: -canvasPadding)
        return ArchitectureLayout(nodes: nodeLayouts, groups: groupLayouts, edges: edgeLayouts, bounds: bounds)
    }

    /// Layered arrangement of one nesting level, with its origin at zero.
    private func arrange(_ items: [ArchitectureNode], edges: [ArchitectureEdge]) -> ([String: CGRect], [String: Int], CGSize) {
        guard !items.isEmpty else { return ([:], [:], .zero) }
        let nodes = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let componentByNode = stronglyConnectedComponents(nodes: nodes.keys.sorted(), edges: edges)
        let componentIDs = Array(Set(componentByNode.values)).sorted()
        var componentEdges = Set<Pair>()
        for edge in edges {
            let a = componentByNode[edge.source]!, b = componentByNode[edge.destination]!
            if a != b { componentEdges.insert(Pair(a, b)) }
        }
        let componentLayers = assignLayers(componentIDs: componentIDs, edges: componentEdges)
        let nodeLayers = Dictionary(uniqueKeysWithValues: nodes.keys.map {
            ($0, nodes[$0]!.layerHint ?? componentLayers[componentByNode[$0]!] ?? 0)
        })

        var layerGroups = Dictionary(grouping: nodes.keys.sorted()) { nodeLayers[$0] ?? 0 }
        let sortedLayers = layerGroups.keys.sorted()
        let incoming = Dictionary(grouping: edges, by: \.destination)
        let outgoing = Dictionary(grouping: edges, by: \.source)

        // Refine only the order within each layer (barycentre heuristic) to reduce
        // crossings; coordinates are assigned afterwards so frames cannot collide.
        for _ in 0..<3 {
            for layer in sortedLayers.dropFirst() {
                layerGroups[layer] = order(layerGroups[layer]!, ranks: nodeRanks(in: layerGroups)) { id in
                    (incoming[id] ?? []).map(\.source).filter { nodeLayers[$0]! < layer }
                }
            }
            for layer in sortedLayers.dropLast().reversed() {
                layerGroups[layer] = order(layerGroups[layer]!, ranks: nodeRanks(in: layerGroups)) { id in
                    (outgoing[id] ?? []).map(\.destination).filter { nodeLayers[$0]! > layer }
                }
            }
        }

        var rows: [[String]] = []
        for layer in sortedLayers {
            var row: [String] = []
            var width: CGFloat = 0
            for id in layerGroups[layer]! {
                let added = nodes[id]!.size.width + (row.isEmpty ? 0 : horizontalSpacing)
                let isFull = maximumNodesPerRow.map { row.count >= $0 } ?? false
                    || maximumRowWidth.map { width + added > $0 } ?? false
                if isFull, !row.isEmpty {
                    rows.append(row)
                    row = []
                    width = 0
                }
                width += nodes[id]!.size.width + (row.isEmpty ? 0 : horizontalSpacing)
                row.append(id)
            }
            if !row.isEmpty { rows.append(row) }
        }

        let widths = rows.map { row in
            row.reduce(CGFloat.zero) { $0 + nodes[$1]!.size.width } + CGFloat(row.count - 1) * horizontalSpacing
        }
        let contentWidth = widths.max() ?? 0
        var frames: [String: CGRect] = [:]
        var cursorY: CGFloat = 0
        for (row, rowWidth) in zip(rows, widths) {
            let height = row.map { nodes[$0]!.size.height }.max() ?? 0
            var cursorX = (contentWidth - rowWidth) / 2
            for id in row {
                let size = nodes[id]!.size
                frames[id] = CGRect(x: cursorX, y: cursorY + (height - size.height) / 2, width: size.width, height: size.height)
                cursorX += size.width + horizontalSpacing
            }
            cursorY += height + verticalSpacing
        }
        return (frames, nodeLayers, CGSize(width: contentWidth, height: max(0, cursorY - verticalSpacing)))
    }

    private struct Pair: Hashable { let a: Int; let b: Int; init(_ a: Int, _ b: Int) { self.a = a; self.b = b } }

    private func nodeRanks(in layers: [Int: [String]]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: layers.values.flatMap { ids in
            ids.enumerated().map { ($0.element, $0.offset) }
        })
    }

    private func order(_ ids: [String], ranks: [String: Int], neighbors: (String) -> [String]) -> [String] {
        let keyed = ids.enumerated().map { offset, id -> (id: String, key: Double, offset: Int) in
            let values = neighbors(id).compactMap { ranks[$0] }.map(Double.init)
            let key = values.isEmpty ? Double(offset) : values.reduce(0, +) / Double(values.count)
            return (id, key, offset)
        }
        return keyed.sorted { ($0.key, $0.offset) < ($1.key, $1.offset) }.map(\.id)
    }

    private func stronglyConnectedComponents(nodes: [String], edges: [ArchitectureEdge]) -> [String: Int] {
        var index = 0, stack: [String] = [], onStack = Set<String>(), indexes = [String: Int](), low = [String: Int](), result = [String: Int](), component = 0
        let outgoing = Dictionary(grouping: edges) { $0.source }
        func visit(_ v: String) {
            indexes[v] = index; low[v] = index; index += 1; stack.append(v); onStack.insert(v)
            for w in (outgoing[v] ?? []).map(\.destination).sorted() {
                if indexes[w] == nil { visit(w); low[v] = min(low[v]!, low[w]!) }
                else if onStack.contains(w) { low[v] = min(low[v]!, indexes[w]!) }
            }
            if low[v] == indexes[v] {
                repeat { let w = stack.removeLast(); onStack.remove(w); result[w] = component } while result[v] == nil
                component += 1
            }
        }
        for node in nodes where indexes[node] == nil { visit(node) }
        return result
    }

    private func assignLayers(componentIDs: [Int], edges: Set<Pair>) -> [Int: Int] {
        var incoming = Dictionary(uniqueKeysWithValues: componentIDs.map { ($0, 0) })
        var outgoing = [Int: [Int]]()
        for edge in edges { outgoing[edge.a, default: []].append(edge.b); incoming[edge.b, default: 0] += 1 }
        var queue = componentIDs.filter { incoming[$0] == 0 }.sorted()
        var layers = Dictionary(uniqueKeysWithValues: componentIDs.map { ($0, 0) })
        while let current = queue.first {
            queue.removeFirst()
            for next in (outgoing[current] ?? []).sorted() {
                layers[next] = max(layers[next] ?? 0, (layers[current] ?? 0) + 1)
                incoming[next]! -= 1
                if incoming[next] == 0 { queue.append(next); queue.sort() }
            }
        }
        return layers
    }

    /// Orthogonal route that leaves through the side facing the destination.
    private func route(_ edge: ArchitectureEdge, from source: CGRect, to destination: CGRect, ordinal: Int) -> ArchitectureEdgeLayout {
        let offset = CGFloat((ordinal % 5) - 2) * 7
        let points: [CGPoint]
        if destination.minY >= source.maxY {
            let start = CGPoint(x: source.midX, y: source.maxY), end = CGPoint(x: destination.midX, y: destination.minY)
            let middle = end.y - min(verticalSpacing, end.y - start.y) / 2 + offset
            points = [start, CGPoint(x: start.x, y: middle), CGPoint(x: end.x, y: middle), end]
        } else if destination.maxY <= source.minY {
            let start = CGPoint(x: source.midX + 24, y: source.minY), end = CGPoint(x: destination.midX + 24, y: destination.maxY)
            let middle = end.y + min(verticalSpacing, start.y - end.y) / 2 + offset
            points = [start, CGPoint(x: start.x, y: middle), CGPoint(x: end.x, y: middle), end]
        } else {
            let start = CGPoint(x: source.midX, y: source.maxY), end = CGPoint(x: destination.midX, y: destination.maxY)
            let below = max(start.y, end.y) + min(28, verticalSpacing / 2) + offset
            points = [start, CGPoint(x: start.x, y: below), CGPoint(x: end.x, y: below), end]
        }
        return ArchitectureEdgeLayout(id: edge.id, source: edge.source, destination: edge.destination, points: points)
    }
}
