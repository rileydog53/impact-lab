import Foundation
import simd

/// One setting that is outside what the app accepts: which body and setting, what it is now, what is allowed, and
/// the nearest allowed value (the "clamp" the app can offer).
public struct SettingIssue: Equatable, Sendable {
    public let owner: String
    public let setting: String
    public let value: String
    public let allowed: String

    public var text: String { "\(owner): \(setting) is \(value); allowed \(allowed)." }
}

extension AssemblyScene {
    private static func number(_ v: Double, _ unit: String = "", scale: Double = 1) -> String {
        String(format: "%.4g", v * scale) + (unit.isEmpty ? "" : " " + unit)
    }

    private static func range(_ r: ClosedRange<Double>, _ unit: String = "", scale: Double = 1) -> String {
        "\(number(r.lowerBound, scale: scale)) to \(number(r.upperBound, unit, scale: scale))"
    }

    /// Every setting the validator would reject, in plain words. Empty means the settings are within range (a scene can
    /// still be refused for other reasons, such as overlapping bodies, which carry their own messages).
    public func settingIssues() -> [SettingIssue] {
        var found: [SettingIssue] = []
        func check(_ owner: String, _ setting: String, _ value: Double, _ r: ClosedRange<Double>, unit: String = "", scale: Double = 1) {
            if !r.contains(value) || !value.isFinite {
                found.append(SettingIssue(owner: owner, setting: setting, value: Self.number(value, unit, scale: scale),
                                          allowed: Self.range(r, unit, scale: scale)))
            }
        }
        check("Assembly", "run length", duration, Self.durationRange, unit: "ms", scale: 1000)
        if let gravity { check("Assembly", "gravity", gravity, Self.gravityRange, unit: "m/s²") }
        if parts.count > Self.maximumParts {
            found.append(SettingIssue(owner: "Assembly", setting: "number of bodies", value: "\(parts.count)", allowed: "up to \(Self.maximumParts)"))
        }
        if connections.count > Self.maximumConnections {
            found.append(SettingIssue(owner: "Assembly", setting: "number of connections", value: "\(connections.count)", allowed: "up to \(Self.maximumConnections)"))
        }
        for part in parts {
            let name = part.name.isEmpty ? "A body" : part.name
            let res = part.refinement ?? resolution
            check(name, "width", part.size.x, part.widthRange(resolution: res), unit: "mm", scale: 1000)
            check(name, "height", part.size.y, part.sizeRange(resolution: res), unit: "mm", scale: 1000)
            check(name, "position across", part.center.x, AssemblyPart.centerRange, unit: "mm", scale: 1000)
            check(name, "position up", part.center.y, AssemblyPart.centerRange, unit: "mm", scale: 1000)
            check(name, "angle", part.angle, -360...360, unit: "°")
            check(name, "sideways speed", part.velocity.x, AssemblyPart.velocityRange, unit: "m/s")
            check(name, "up/down speed", part.velocity.y, AssemblyPart.velocityRange, unit: "m/s")
            if part.shape == .enclosure {
                check(name, "wall thickness", part.wall, 0.005...max(0.005, 0.4 * min(part.size.x, part.size.y)), unit: "mm", scale: 1000)
            }
            check(name, "stiffness (Young's modulus)", part.material.young, Material.assemblyYoungRange, unit: "GPa", scale: 1e-9)
            check(name, "weight per size (density)", part.material.density, Material.assemblyDensityRange, unit: "kg/m³")
            check(name, "squish sideways (Poisson's ratio)", part.material.poisson, Material.assemblyPoissonRange)
            if let fracture = part.fracture {
                if let strength = fracture.strength {
                    check(name, "crack strength", strength, MaterialFractureSettings.absoluteStrengthRange, unit: "MPa", scale: 1e-6)
                } else {
                    check(name, "crack strength (fraction of stiffness)", fracture.strengthFraction, MaterialFractureSettings.strengthRange)
                }
                check(name, "crack toughness (fracture energy)", fracture.energy, fracture.activeEnergyRange, unit: "J/m²")
            }
            if let pocket = part.gasPocket, pocket.enabled {
                check(name, "gas pocket starting pressure", pocket.pressure, 1...1e10, unit: "kPa", scale: 1e-3)
                check(name, "gas pocket starting temperature", pocket.temperature, 1...10_000, unit: "K")
                check(name, "gas pocket heat ratio", pocket.gamma, 1.01...1.7)
                check(name, "pressure outside the pocket", pocket.outsidePressure, 0...1e8, unit: "kPa", scale: 1e-3)
                if let release = pocket.release {
                    check(name, "released energy", release.energyPerKilogram, 0...1e9, unit: "J/kg")
                    check(name, "fill density", release.fillDensity, 0...30000, unit: "kg/m³")
                    check(name, "gas made per kilogram", release.gasPerKilogram, 0...1000, unit: "mol/kg")
                    check(name, "share into the gas", release.gasShare, 0...1)
                    check(name, "release time", release.duration, 1e-7...1, unit: "µs", scale: 1e6)
                }
            }
            if name.count > 48 {
                found.append(SettingIssue(owner: name, setting: "name length", value: "\(name.count) characters", allowed: "up to 48"))
            }
            for conflict in [part.supportConflict, part.gripConflict, part.gasPocketConflict].compactMap({ $0 }) {
                found.append(SettingIssue(owner: name, setting: "combination of settings", value: "not allowed", allowed: conflict))
            }
        }
        if found.isEmpty { found += otherIssues() }
        return found
    }

    /// The reasons a scene can fail validation that no single number range explains. Used only when the range checks
    /// above found nothing, so the message can still name where to look instead of saying "outside the supported ranges".
    private func otherIssues() -> [SettingIssue] {
        var found: [SettingIssue] = []
        let ids = Set(parts.map(\.id))
        func add(_ owner: String, _ setting: String, _ value: String, _ allowed: String) {
            found.append(SettingIssue(owner: owner, setting: setting, value: value, allowed: allowed))
        }
        if assemblyVersion != 1 { add("Assembly", "file version", "\(assemblyVersion)", "1") }
        if ids.count != parts.count { add("Assembly", "body identities", "two bodies share one", "every body needs its own (duplicate the file's bodies again)") }
        if !parts.isEmpty, !parts.contains(where: { $0.support?.isFixture != true }) {
            add("Assembly", "free bodies", "every body is a fixed support", "at least one body that can move")
        }
        if let monitor, !ids.contains(monitor) { add("Assembly", "measured body", "a body that was deleted", "an existing body") }
        if let relativeTo, !ids.contains(relativeTo) || relativeTo == (monitor ?? parts.first?.id) {
            add("Assembly", "measure relative to", "a deleted body or the measured body itself", "a different, existing body")
        }
        if let gauges {
            if gauges.count > AssemblyGauge.limit { add("Assembly", "number of gauges", "\(gauges.count)", "up to \(AssemblyGauge.limit)") }
            if Set(gauges.map(\.id)).count != gauges.count || !gauges.allSatisfy({ $0.isValid && ids.contains($0.body) }) {
                add("Assembly", "gauges", "one sits outside its body or is incomplete", "inside an existing body")
            }
        }
        if bulkViscosity?.isValid == false { add("Assembly", "shock smoothing", "outside its range", "the values in Simulation settings") }
        for (index, connection) in connections.enumerated()
        where !connection.isValid || !ids.contains(connection.first) || !ids.contains(connection.second) {
            add("Connection \(index + 1)", "ends and strength", "one end or value is not usable", "both ends on existing bodies, strength within range")
        }
        for part in parts where !part.isValid(resolution: part.refinement ?? resolution) {
            add(part.name.isEmpty ? "A body" : part.name, "one of its settings", "outside its allowed range", "open the body and check its mesh, gas, support and fracture settings")
        }
        return found
    }

    /// The scene with every out-of-range number moved to the nearest allowed value, and a list of what moved.
    /// Combination problems (overlaps, support conflicts) are not touched. Never changes a scene that is already in range.
    public func clampedToSupportedRanges() -> (scene: AssemblyScene, changes: [SettingIssue]) {
        var scene = self
        func clamp(_ v: Double, _ r: ClosedRange<Double>) -> Double { min(r.upperBound, max(r.lowerBound, v.isFinite ? v : r.lowerBound)) }
        scene.duration = clamp(duration, Self.durationRange)
        if let g = gravity { scene.gravity = clamp(g, Self.gravityRange) }
        for i in scene.parts.indices {
            let res = scene.parts[i].refinement ?? resolution
            scene.parts[i].size.x = clamp(scene.parts[i].size.x, scene.parts[i].widthRange(resolution: res))
            scene.parts[i].size.y = clamp(scene.parts[i].size.y, scene.parts[i].sizeRange(resolution: res))
            scene.parts[i].center.x = clamp(scene.parts[i].center.x, AssemblyPart.centerRange)
            scene.parts[i].center.y = clamp(scene.parts[i].center.y, AssemblyPart.centerRange)
            scene.parts[i].angle = clamp(scene.parts[i].angle, -360...360)
            scene.parts[i].velocity.x = clamp(scene.parts[i].velocity.x, AssemblyPart.velocityRange)
            scene.parts[i].velocity.y = clamp(scene.parts[i].velocity.y, AssemblyPart.velocityRange)
            if scene.parts[i].shape == .enclosure {
                let size = scene.parts[i].size
                scene.parts[i].wall = clamp(scene.parts[i].wall, 0.005...max(0.005, 0.4 * min(size.x, size.y)))
            }
            scene.parts[i].material.young = clamp(scene.parts[i].material.young, Material.assemblyYoungRange)
            scene.parts[i].material.density = clamp(scene.parts[i].material.density, Material.assemblyDensityRange)
            scene.parts[i].material.poisson = clamp(scene.parts[i].material.poisson, Material.assemblyPoissonRange)
            if var fracture = scene.parts[i].fracture {
                if let strength = fracture.strength { fracture.strength = clamp(strength, MaterialFractureSettings.absoluteStrengthRange) }
                else { fracture.strengthFraction = clamp(fracture.strengthFraction, MaterialFractureSettings.strengthRange) }
                fracture.energy = clamp(fracture.energy, fracture.activeEnergyRange)
                scene.parts[i].fracture = fracture
            }
            if var pocket = scene.parts[i].gasPocket {
                pocket.pressure = clamp(pocket.pressure, 1...1e10)
                pocket.temperature = clamp(pocket.temperature, 1...10_000)
                pocket.gamma = clamp(pocket.gamma, 1.01...1.7)
                pocket.outsidePressure = clamp(pocket.outsidePressure, 0...1e8)
                if var release = pocket.release {
                    release.energyPerKilogram = clamp(release.energyPerKilogram, 0...1e9)
                    release.fillDensity = clamp(release.fillDensity, 0...30000)
                    release.gasPerKilogram = clamp(release.gasPerKilogram, 0...1000)
                    release.gasShare = clamp(release.gasShare, 0...1)
                    release.duration = clamp(release.duration, 1e-7...1)
                    pocket.release = release
                }
                scene.parts[i].gasPocket = pocket
            }
        }
        return (scene, settingIssues())  // what was out of range in this scene (the returned scene is in range)
    }
}
