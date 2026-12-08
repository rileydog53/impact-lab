import Foundation

public enum RepeatDirection: String, CaseIterable, Sendable {
    case right = "Right", left = "Left", up = "Up", down = "Down"
}

public enum RepeatSpacing: Sendable {
    case gap(Double), centreToCentre(Double)
}

public enum RepeatError: Error, Equatable, LocalizedError {
    case missingBody, missingAlternate, invalidCount, tooManyBodies, invalidSpacing, outsideRange

    public var errorDescription: String? {
        switch self {
        case .missingBody: return "Select one body to repeat."
        case .missingAlternate: return "Choose a body that is still in the scene."
        case .invalidCount: return "Choose at least 2 bodies."
        case .tooManyBodies: return "The scene can have at most 64 bodies."
        case .invalidSpacing: return "Enter a spacing of 0 mm or more."
        case .outsideRange: return "The repeated bodies would be too far from the centre of the scene."
        }
    }
}

public extension AssemblyScene {
    func repeating(_ id: UUID, count: Int, direction: RepeatDirection, spacing: RepeatSpacing,
                   alternateWith: UUID? = nil) -> Result<(scene: AssemblyScene, newIDs: [UUID]), RepeatError> {
        guard let original = parts.first(where: { $0.id == id }) else { return .failure(.missingBody) }
        guard count >= 2 else { return .failure(.invalidCount) }
        guard count - 1 <= Self.maximumParts - parts.count else { return .failure(.tooManyBodies) }
        let alternate = alternateWith.flatMap { id in parts.first { $0.id == id } }
        guard alternateWith == nil || alternate != nil else { return .failure(.missingAlternate) }
        let amount: Double
        switch spacing {
        case .gap(let value), .centreToCentre(let value): amount = value
        }
        guard amount.isFinite && amount >= 0 else { return .failure(.invalidSpacing) }
        let horizontal = direction == .right || direction == .left
        let step: Double
        switch spacing {
        case .gap: step = repeatExtent(original, horizontal: horizontal) + amount
        case .centreToCentre: step = amount
        }
        let sign = direction == .left || direction == .down ? -1.0 : 1.0
        var copies: [AssemblyPart] = []
        for index in 1..<count {
            var copy = original
            copy.id = UUID()
            copy.name = String(original.name.prefix(43)) + " \(index + 1)"
            let offset = sign * step * Double(index)
            if horizontal { copy.center.x += offset } else { copy.center.y += offset }
            guard AssemblyPart.centerRange.contains(copy.center.x), AssemblyPart.centerRange.contains(copy.center.y) else {
                return .failure(.outsideRange)
            }
            if index % 2 == 1, let alternate {
                copy.material = alternate.material
                copy.plasticity = alternate.plasticity
                copy.fracture = alternate.fracture
                copy.friction = alternate.friction
            }
            copies.append(copy)
        }
        var result = self
        result.parts += copies
        return .success((result, copies.map(\.id)))
    }
}

private func repeatExtent(_ part: AssemblyPart, horizontal: Bool) -> Double {
    let points: [Point]
    if part.shape == .outline, let outline = part.outline {
        points = outline.fitted(to: part.size).outer
    } else {
        let x = part.size.x / 2
        let y = part.size.y / 2
        points = [Point(-x, -y), Point(x, -y), Point(x, y), Point(-x, y)]
    }
    let radians = part.angle * .pi / 180
    let cosine = cos(radians)
    let sine = sin(radians)
    let coordinates = points.map { point in
        horizontal ? cosine * point.x - sine * point.y : sine * point.x + cosine * point.y
    }
    // This is an axis-aligned bounding extent, so rotated bodies may show a little extra space.
    return (coordinates.max() ?? 0) - (coordinates.min() ?? 0)
}
