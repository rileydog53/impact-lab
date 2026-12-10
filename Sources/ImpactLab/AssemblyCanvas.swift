import AppKit
import ImpactGeometry
import ImpactPhysics
import simd
import SwiftUI

let assemblyInk = Color(red: 0.85, green: 0.91, blue: 0.95)
let assemblyMint = Color(red: 0.43, green: 0.89, blue: 0.77)
let assemblyAmber = Color(red: 1, green: 0.67, blue: 0.39)
let assemblyPanel = Color(red: 0.085, green: 0.125, blue: 0.17)
private let crackColor = Color(red: 1, green: 0.39, blue: 0.33)

enum AssemblyField: String, CaseIterable {
    case temperature = "Heat (temperature, °C above room)"
    case strain = "Stretch or squash (axial strain)"
    case stress = "Overall stress (von Mises)"
    case maximum = "Pulling stress (max principal)"
    case minimum = "Squeezing stress (min principal)"
    case pressure = "Pressure (mean stress)"
    case plastic = "Bent for good (plastic strain)"
    case plasticWork = "Energy spent bending for good (plastic work)"
        case damage = "Glue or crack damage (interface damage)"
    case separation = "Crack opening (crack separation)"
    case speed = "Speed of the material"
    /// Last in the menu on purpose: a rough after-the-run estimate on a different scale from the solver's Heat view.
    case warming = "Rough estimate only, not the solver's Heat (°C above room)"

    /// Fields drawn with the heat palette (dark slate, red, orange, yellow, white) rather than the blue/amber pair.
    var usesHeatColours: Bool { self == .temperature || self == .warming }
    var signed: Bool { self == .strain || self == .pressure || self == .maximum || self == .minimum }
    var isStress: Bool { self == .stress || self == .pressure || self == .maximum || self == .minimum }

    var definition: String {
        switch self {
        case .temperature: "How hot each triangle is, as degrees above room temperature, drawn from dark slate (cold) through red and orange to white (hot). With Heat softening on this is the temperature the solver tracks (bending and impact energy turned to heat, and hot metal gets weaker). With it off it is the illustrative warming estimate instead. " + IllustrativeHeating.assumption
        case .strain: "How much each triangle is stretched (positive) or squashed (negative) along the body (Green–Lagrange axial strain)."
        case .stress: "How hard the material is being loaded overall, whatever the direction (von Mises equivalent stress, plane strain)."
        case .maximum: "The strongest pull in each triangle. Positive means it is being pulled apart (largest principal stress)."
        case .minimum: "The strongest squeeze in each triangle. Negative means it is being squashed (smallest principal stress)."
        case .pressure: "How hard the material is squeezed from all sides. Positive is squeezed (minus one third of the stress trace)."
        case .plastic: "How much the material has bent or stretched for good, so it won't spring back (equivalent plastic strain). Bodies that only spring back show nothing."
        case .plasticWork: "The energy used up bending the material for good, per volume (J/m³, plastic work density). Its yield part is what the Warming view counts as heat."
        case .warming: "How much warmer each triangle would be if the energy spent bending it for good became heat and stayed put (adiabatic heating, ΔT = dissipation ÷ (density × specific heat)). " + IllustrativeHeating.assumption + " Specific heat comes from the Material Library; a body whose material has none there shows no value."
        case .damage: "How close each glue line or crack face is to failing: 0 whole, 1 broken (cohesive damage). Permanent bonds never fail."
        case .separation: "How far apart the two sides of each crack are, including sliding. Broken faces can close again."
        case .speed: "How fast the material in each triangle is moving. Arrows show each body's average speed."
        }
    }

    var provenance: String {
        switch self {
        case .temperature: "Solver output with Heat softening on; illustrative estimate otherwise"
        case .strain, .plastic, .damage, .separation: "Solver output"
        case .plasticWork: "Derived from the solver's plastic history; integrates to the plastic + hardening ledger"
        case .warming: "Illustrative: derived after the run, not fed back into the physics"
        default: "Derived from the recorded solver state"
        }
    }

    /// The one honesty label every field view carries. Element values straight from the recorded
    /// solver state are "Calculated"; the interpolated, continuous-looking rendering of them is an
    /// illustration of that calculated field, not extra solver resolution.
    static func layerLabel(smooth: Bool) -> String {
        smooth ? "Illustration of calculated field" : "Calculated"
    }

    func values(_ result: AssemblyReplayBody) -> [Double] {
        switch self {
        case .temperature:
            if !result.temperature.isEmpty { return result.temperature.map { $0 - IllustrativeHeating.roomTemperature } }
            return IllustrativeHeating.temperatureRise(result)
        case .strain: return result.strain
        case .stress: return result.stress.map(\.equivalent)
        case .maximum: return result.stress.map(\.maximumPrincipal)
        case .minimum: return result.stress.map(\.minimumPrincipal)
        case .pressure: return result.stress.map(\.pressure)
        case .plastic: return result.plasticStrain
        case .plasticWork: return result.plasticWork
        case .warming: return IllustrativeHeating.temperatureRise(result)
        case .damage: return result.damage
        case .separation: return []
        case .speed:
            let v = result.body.velocity
            return result.body.mesh.elements.map { simd_length((v[$0.a] + v[$0.b] + v[$0.c]) / 3) }
        }
    }

    func defaultLimit(metal: Bool) -> Double {
        switch self {
        case .strain: metal ? 0.01 : 0.08
        case .stress, .maximum, .minimum, .pressure: metal ? 300e6 : 60e3
        case .plastic: metal ? 0.025 : 0.08
        case .plasticWork: metal ? 10e6 : 5e3
        case .warming: 50
        case .temperature: 400
        case .damage: 1
        case .separation: 0.010
        case .speed: metal ? 30 : 1.5
        }
    }

    func display(_ value: Double, limit: Double) -> String {
        switch self {
        case .stress, .maximum, .minimum, .pressure:
            let mpa = limit >= 1e6
            return String(format: "%.3g %@", value / (mpa ? 1e6 : 1000), mpa ? "MPa" : "kPa")
        case .strain, .plastic: return String(format: "%.3g%%", value * 100)
        case .separation: return String(format: "%.3g mm", value * 1000)
        case .plasticWork:
            let mega = limit >= 1e6
            return String(format: "%.3g %@", value / (mega ? 1e6 : 1e3), mega ? "MJ/m³" : "kJ/m³")
        case .speed: return String(format: "%.3g m/s", value)
        case .warming, .temperature: return String(format: "+%.3g °C", value)
        case .damage: return String(format: "%.3g", value)
        }
    }

    func shade(_ bin: Int) -> Color {
        if usesHeatColours {
            let c = FieldColormap.heat.color(Double(abs(bin)) / 6)
            return Color(red: c.x, green: c.y, blue: c.z)
        }
        let strength = Double(abs(bin)) / 6
        let base = (r: 0.16, g: 0.21, b: 0.26)
        let end = bin < 0 ? (r: 0.34, g: 0.67, b: 0.98)
            : (self == .damage || self == .separation || self == .warming ? (r: 1.0, g: 0.33, b: 0.29) : (r: 1.0, g: 0.71, b: 0.28))
        return Color(red: base.r + strength * (end.r - base.r), green: base.g + strength * (end.g - base.g),
                     blue: base.b + strength * (end.b - base.b))
    }

    func bin(_ value: Double, limit: Double) -> Int {
        Int((6 * min(1, max(-1, value / limit))).rounded())
    }

    func limit(for range: AssemblyFieldRange, frame: AssemblyReplayFrame?, metal: Bool) -> Double {
        let standard = defaultLimit(metal: metal)
        if self == .damage { return 1 }
        switch range {
        case .detail: return standard / 10
        case .standard: return standard
        case .wide: return standard * 4
        case .automatic:
            let peak = frame?.bodies.reduce(0.0) { prior, body in
                let values = self == .separation ? body.cracks.map(\.separation) : self.values(body)
                return max(prior, values.lazy.map(abs).max() ?? 0)
            } ?? 0
            return peak > 0 ? peak : standard
        }
    }
}

enum AssemblyFieldRange: String, CaseIterable {
    case standard = "Standard"
    case detail = "Detail (10× narrower)"
    case wide = "Wide (4× wider)"
    case automatic = "Fit current frame"
}

struct AssemblyFieldLegend: View {
    let field: AssemblyField
    let limit: Double

    var body: some View {
        let low = field.signed ? -limit : 0
        HStack(spacing: 6) {
            Text(field.display(low, limit: limit)).fixedSize()
            HStack(spacing: 0) {
                ForEach((field.signed ? -6 : 0)...6, id: \.self) { bin in field.shade(bin) }
            }.frame(width: 108, height: 8).clipShape(.capsule)
            Text(field.display(limit, limit: limit)).fixedSize()
            if field.signed { Text("· center 0").foregroundStyle(.secondary) }
        }
        .font(.caption.monospacedDigit())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Color scale \(field.display(low, limit: limit)) to \(field.display(limit, limit: limit))")
        .help(field == .separation
              ? "Only the crack lines are coloured: each is a pair of crack faces from the calculation, coloured by how far apart they are (opening and sliding). Solid: fully broken. Dashed: weakening, not yet broken. The faint fill of each body is only its identifying colour, not a calculated value. Values outside the scale use the end colours."
              : "Values outside the scale use the end colors. Local readings retain their full values.")
    }
}

func assemblyColor(_ index: Int) -> Color {
    let palette = [assemblyMint, assemblyAmber, Color(red: 0.55, green: 0.75, blue: 1),
                   Color(red: 0.83, green: 0.67, blue: 0.98),
                   .pink, .green, .cyan, .yellow]
    return palette[index % palette.count]
}

private struct AssemblyCamera {
    var center: Point
    var scale: Double

    init(center: Point = .zero, scale: Double = 1_250) {
        self.center = center
        self.scale = scale
    }

    @MainActor init(fitting indices: [Int], in size: CGSize, experiment: AssemblyExperiment) {
        var lower = Point(repeating: .infinity)
        var upper = Point(repeating: -.infinity)
        for index in indices {
            for point in experiment.displayedBody(index).position where point.x.isFinite && point.y.isFinite {
                lower = Point(min(lower.x, point.x), min(lower.y, point.y))
                upper = Point(max(upper.x, point.x), max(upper.y, point.y))
            }
        }
        guard lower.x.isFinite else {
            self.init()
            return
        }
        self.init()
        center = (upper + lower) / 2
        let span = upper - lower
        scale = Self.boundedScale(min(max(1, size.width - 80) / max(0.001, span.x),
                                     max(1, size.height - 130) / max(0.001, span.y)))
        center.y += 10 / scale
    }

    mutating func zoom(by factor: Double, at location: CGPoint, in viewport: CGSize) {
        let before = projection(in: viewport).world(location)
        scale = Self.boundedScale(scale * factor)
        center += before - projection(in: viewport).world(location)
    }

    func projection(in viewport: CGSize) -> AssemblyProjection {
        AssemblyProjection(center: center, viewport: viewport, scale: scale)
    }

    private static func boundedScale(_ scale: Double) -> Double {
        min(160_000, max(24, scale))
    }
}

private struct AssemblyProjection {
    let center: Point
    let viewport: CGSize
    let scale: Double

    func screen(_ p: Point) -> CGPoint {
        CGPoint(x: viewport.width / 2 + (p.x - center.x) * scale,
                y: viewport.height / 2 - (p.y - center.y) * scale)
    }

    func world(_ p: CGPoint) -> Point {
        center + worldDelta(CGSize(width: p.x - viewport.width / 2, height: p.y - viewport.height / 2))
    }

    func worldDelta(_ translation: CGSize) -> Point {
        Point(translation.width / scale, -translation.height / scale)
    }
}

struct AssemblyCanvas: View {
    private enum Handle: CaseIterable {
        case rotate, resize, aim
    }

    private enum Drag {
        case pan(AssemblyCamera)
        case body(AssemblyPart, Handle)
        case move([AssemblyPart], anchor: AssemblyPart)
        case placement
        /// Dragging one end of the selected connection across its body.
        case linkAnchor(AssemblyConnection, second: Bool)
        /// Clicking a point of an outline being drawn.
        case draft
        /// Dragging one point of an outline (ring 0 is the outer boundary, 1… the holes), in the body frame.
        case vertex(AssemblyPart, ring: Int, index: Int, original: PolygonRegion)
    }

    let experiment: AssemblyExperiment
    let field: AssemblyField
    var showMesh: Bool
    var smooth = false
    var showInitial = false
    var showVelocity = false
    var showPieceTints = true
    var showTrails = true
    var gasView = GasView.off
    var gasPeak = 0.0
    var showGasArrows = false
    var limit = 1.0
    @State private var camera = AssemblyCamera()
    @State private var drag: Drag?
    @State private var dragStart = CGPoint.zero
    /// The connection as it would be after the anchor drag in progress.
    @State private var anchorPreview: AssemblyConnection?
    /// The outline as it would be after the point drag in progress (body frame).
    @State private var vertexPreview: PolygonRegion?
    /// Pointer position over the canvas while drawing an outline, for the rubber-band line.
    @State private var hover: CGPoint?
    @State private var isDropTargeted = false

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            canvas(in: size)
                .dropDestination(for: PaletteDragItem.self) { items, location in
                    handleDrop(items, at: location, in: size)
                } isTargeted: { isDropTargeted = $0 }
                .overlay(alignment: .topTrailing) { cameraControls(in: size).padding(8) }
                .overlay(alignment: .topLeading) { outlineBanner.padding(8) }
                .onAppear { fitAssembly(in: size) }
                .onChange(of: experiment.cameraRevision) {
                    cancelDrag()
                    fitAssembly(in: size)
                }
                .onChange(of: experiment.scene.parts.count) { old, new in
                    if new > old { fitAssembly(in: size) }
                }
                .onChange(of: experiment.canEdit) {
                    if !experiment.canEdit { cancelDrag() }
                }
        }
        .background(assemblyPanel, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            if isDropTargeted && experiment.canEdit {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(assemblyMint.opacity(0.65), lineWidth: 2)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func canvas(in viewport: CGSize) -> some View {
        let projection = camera.projection(in: viewport)
        let preview = experiment.previewParts
        let selected = selectedPart
        let drawOrder = experiment.displayIndices.reversed()
        return Canvas { context, size in
            drawGrid(context, size: size, projection: projection)
            if gasView != .off, let frame = experiment.frame { drawGas(frame.gas, context: context, projection: projection) }
            let labels = LabelPlacer()
            for i in drawOrder {
                let part = experiment.scene.parts[i]
                drawBody(i, context: context, projection: projection, preview: preview[part.id], labels: labels)
            }
            if showInitial, let first = experiment.frames.first {
                for body in first.bodies {
                    let points = body.body.position.map(projection.screen)
                    context.stroke(edgePath(body.body.mesh.boundary, nodes: points),
                                   with: .color(assemblyInk.opacity(0.65)),
                                   style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                }
            }
            drawConnections(context, projection: projection, preview: preview)
            if experiment.canEdit, let link = anchorPreview ?? selectedConnection {
                drawAnchorHandles(link, in: context, projection: projection)
            }
            drawGauges(context, projection: projection, preview: preview)
            if experiment.canEdit {
                for part in experiment.scene.parts where part.velocity != .zero {
                    let shown = preview[part.id] ?? part
                    drawVelocity(shown.velocity, at: shown.center, context: context, projection: projection)
                }
            }
            if let frame = experiment.frame {
                if showVelocity {
                    for state in frame.bodies {
                        drawVelocity(state.body.centerVelocity, at: state.body.centerOfMass, context: context, projection: projection)
                    }
                }
                for contact in frame.contacts {
                    guard let p = contact.position, contact.force > 0 else { continue }
                    let at = projection.screen(p)
                    let dot = Path(ellipseIn: CGRect(x: at.x - 4, y: at.y - 4, width: 8, height: 8))
                    context.fill(dot, with: .color(.white))
                    context.stroke(dot, with: .color(.black), lineWidth: 1)
                }
                if let i = experiment.probeBody, let e = experiment.probeElement {
                    let body = frame.bodies[i].body
                    let triangle = body.mesh.elements[e]
                    let point = (body.position[triangle.a] + body.position[triangle.b] + body.position[triangle.c]) / 3
                    let at = projection.screen(point)
                    let dot = Path(ellipseIn: CGRect(x: at.x - 5, y: at.y - 5, width: 10, height: 10))
                    context.stroke(dot, with: .color(.white), lineWidth: 1.5)
                }
            }
            if let anchor = experiment.linkPlacement?.first { drawAnchor(anchor, in: context, projection: projection) }
            if let draft = experiment.outlineDraft { drawDraft(draft, in: context, projection: projection) }
            if experiment.canEdit, let part = editedOutlinePart { drawPointHandles(part, in: context, projection: projection) }
            if experiment.canEdit, !experiment.placingGauge, experiment.linkPlacement == nil,
               experiment.outlineDraft == nil, experiment.editingOutline == nil,
               experiment.selectedParts.count == 1, let part = selected,
               handlesAreVisible(for: part, projection: projection) {
                drawHandles(for: part, in: context, projection: projection)
            }
            let y = size.height - 22
            let x = 22.0
            let millimetres = scaleBarMillimetres(at: projection.scale)
            let end = x + projection.scale * millimetres / 1_000
            context.stroke(Path { p in
                p.move(to: CGPoint(x: x, y: y - 4))
                p.addLine(to: CGPoint(x: x, y: y))
                p.addLine(to: CGPoint(x: end, y: y))
                p.addLine(to: CGPoint(x: end, y: y - 4))
            }, with: .color(assemblyInk.opacity(0.6)))
            let caption = millimetres >= 1_000 ? "\((millimetres / 1_000).formatted()) m" : "\(millimetres.formatted()) mm"
            context.draw(Text(caption).font(.caption2.monospaced()), at: CGPoint(x: x, y: y - 7), anchor: .bottomLeading)
            if experiment.frame != nil {
                context.draw(Text("True scale · 1×").font(.caption2.monospaced()),
                             at: CGPoint(x: size.width - 19, y: y), anchor: .trailing)
            }
        }
        .accessibilityLabel("Assembly workspace")
        .accessibilityHint(experiment.frame == nil
            ? "Scroll or pinch to zoom. Drag the background to pan. Drag a body to move it. Shift-click adds to the selection. Select a connection, then drag its white end circles to move its anchors."
            : "Scroll or pinch to zoom. Drag to pan. Click a triangle to inspect its recorded field value.")
        .overlay {
            AssemblyCanvasInput { event, location in
                handle(event, at: location, viewport: viewport)
            }
        }
    }

    @ViewBuilder private var outlineBanner: some View {
        if let draft = experiment.outlineDraft {
            VStack(alignment: .leading, spacing: 5) {
                Text("Drawing an outline · \(draft.count) point\(draft.count == 1 ? "" : "s")").font(.callout.weight(.semibold))
                Text(draft.count < 3 ? "Click on the canvas to place points\(experiment.gridStep > 0 ? " (snapped to the grid)" : "")."
                     : experiment.draftIssues.first.map { "Not closable yet: " + $0 } ?? "Click the first point, or press Return, to finish.")
                    .font(.caption).foregroundStyle(experiment.draftIssues.isEmpty || draft.count < 3 ? Color.secondary : assemblyAmber)
                HStack {
                    Button("Finish") { experiment.finishOutlineDrawing() }.disabled(!experiment.draftIssues.isEmpty)
                    Button("Undo Point") { experiment.removeLastDraftPoint() }.disabled(draft.isEmpty)
                    Button("Cancel") { experiment.cancelOutlineDrawing() }
                }.controlSize(.small)
            }
            .padding(9).frame(maxWidth: 330, alignment: .leading)
            .background(assemblyPanel.opacity(0.94), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(assemblyMint.opacity(0.5)))
        } else if let part = editedOutlinePart {
            VStack(alignment: .leading, spacing: 5) {
                Text("Editing points · \(part.name)").font(.callout.weight(.semibold))
                Text("Drag a square to move a point. Drag a small circle to add a point on that edge. Option-click a square to delete it.\(experiment.gridStep > 0 ? " Points snap to the grid." : "")")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Done") { experiment.endPointEditing() }.controlSize(.small)
            }
            .padding(9).frame(maxWidth: 330, alignment: .leading)
            .background(assemblyPanel.opacity(0.94), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(assemblyMint.opacity(0.5)))
        }
    }

    private func cameraControls(in size: CGSize) -> some View {
        HStack(spacing: 5) {
            Button("Fit Assembly", systemImage: "arrow.up.left.and.arrow.down.right") { fitAssembly(in: size) }
                .help("Fit all bodies in view")
            Button("Zoom to Selection", systemImage: "scope") {
                let indices = experiment.displayIndices.filter { experiment.selectedParts.contains(experiment.scene.parts[$0].id) }
                camera = AssemblyCamera(fitting: indices, in: size, experiment: experiment)
            }
            .disabled(experiment.selectedParts.isEmpty)
            .help("Fit the selected body in view")
            Button("Reset View", systemImage: "arrow.counterclockwise") { camera = AssemblyCamera() }
                .help("Center the view on the assembly origin at the default scale")
        }
        .controlSize(.small)
    }

    private func fitAssembly(in size: CGSize) {
        camera = AssemblyCamera(fitting: Array(0..<experiment.simulation.bodyCount), in: size, experiment: experiment)
    }

    private var selectedPart: AssemblyPart? {
        experiment.previewPart ?? experiment.selectedIndex.map { experiment.scene.parts[$0] }
    }

    private func handle(_ event: NSEvent, at location: CGPoint, viewport: CGSize) {
        let projection = camera.projection(in: viewport)
        switch event.type {
        case .leftMouseDown:
            beginDrag(at: location, projection: projection, additive: event.modifierFlags.contains(.shift),
                      option: event.modifierFlags.contains(.option))
        case .mouseMoved where experiment.outlineDraft != nil:
            hover = location
        case .keyDown:
            switch event.keyCode {
            case 36, 76: if experiment.outlineDraft != nil { experiment.finishOutlineDrawing() }
            case 53:
                if experiment.outlineDraft != nil { experiment.cancelOutlineDrawing() } else { experiment.endPointEditing() }
            case 51: experiment.removeLastDraftPoint()
            default: break
            }
        case .leftMouseDragged:
            updateDrag(at: location, projection: projection)
        case .leftMouseUp:
            endDrag(at: location, projection: projection)
        case .magnify where drag == nil:
            camera.zoom(by: exp(Double(event.magnification)), at: location, in: viewport)
        case .scrollWheel where drag == nil:
            let x = event.scrollingDeltaX, y = event.scrollingDeltaY
            if event.modifierFlags.contains(.option) || abs(x) > abs(y) {
                let scale = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
                camera.center -= projection.worldDelta(CGSize(width: scale * x, height: -scale * y))
            } else if event.momentumPhase.isEmpty {
                let sensitivity = event.hasPreciseScrollingDeltas ? 0.012 : 0.095
                let exponent = min(0.5, max(-0.5, Double(y) * sensitivity))
                camera.zoom(by: exp(exponent), at: location, in: viewport)
            }
        default:
            break
        }
    }

    private func beginDrag(at location: CGPoint, projection: AssemblyProjection, additive: Bool, option: Bool = false) {
        cancelDrag()
        dragStart = location
        let world = projection.world(location)
        if experiment.outlineDraft != nil {
            drag = .draft
        } else if experiment.canEdit, let part = editedOutlinePart, let hit = pointHandle(at: location, part: part, projection: projection) {
            var region = part.outline!.region
            if hit.midpoint {
                // Insert a point on the edge and drag it straight away.
                var ring = region.rings[hit.ring]
                let a = ring[hit.index], b = ring[(hit.index + 1) % ring.count]
                ring.insert(0.5 * (a + b), at: hit.index + 1)
                region = replacing(region, ring: hit.ring, with: ring)
                drag = .vertex(part, ring: hit.ring, index: hit.index + 1, original: region)
                vertexPreview = region
            } else if option {
                var ring = region.rings[hit.ring]
                guard ring.count > 3 else {
                    experiment.error = "An outline ring needs at least three points."
                    return
                }
                ring.remove(at: hit.index)
                experiment.reshape(part.id, to: replacing(region, ring: hit.ring, with: ring), action: "Delete Outline Point")
            } else {
                drag = .vertex(part, ring: hit.ring, index: hit.index, original: region)
                vertexPreview = region
            }
        } else if experiment.placingGauge || experiment.linkPlacement != nil {
            drag = .placement
        } else if experiment.canEdit, let link = selectedConnection,
                  let end = [false, true].first(where: { second in
                      guard let point = anchorPoint(link, second: second) else { return false }
                      let screen = projection.screen(point)
                      return hypot(screen.x - location.x, screen.y - location.y) <= 10
                  }) {
            drag = .linkAnchor(link, second: end)
            anchorPreview = link
        } else if additive || picksForMerge(at: world), let id = part(at: world) {
            experiment.select(id, adding: true)
        } else if experiment.canEdit, experiment.selectedParts.count == 1,
                  let part = selectedPart, handlesAreVisible(for: part, projection: projection),
                  let handle = ([Handle.aim, .rotate, .resize]).first(where: {
                      let position = handlePosition($0, part: part, projection: projection)
                      return hypot(position.x - location.x, position.y - location.y) <= 11
                  }) {
            drag = .body(part, handle)
        } else if let id = part(at: world), let anchor = experiment.scene.parts.first(where: { $0.id == id }) {
            if !experiment.selectedParts.contains(id) || !experiment.canEdit { experiment.select(id) }
            drag = experiment.canEdit ? .move(experiment.selectedBodyList, anchor: anchor) : .pan(camera)
        } else {
            drag = .pan(camera)
        }
    }

    private func updateDrag(at location: CGPoint, projection: AssemblyProjection) {
        let translation = CGSize(width: location.x - dragStart.x, height: location.y - dragStart.y)
        switch drag {
        case .pan(let start):
            camera.center = start.center - projection.worldDelta(translation)
        case .move(let originals, let anchor) where experiment.canEdit:
            experiment.previewMove(originals, anchor: anchor, delta: projection.worldDelta(translation))
        case .linkAnchor(let original, let second) where experiment.canEdit:
            anchorPreview = moved(original, second: second, to: projection.world(location))
        case .vertex(let part, let ring, let index, let original) where experiment.canEdit:
            let target = experiment.local(experiment.snapped(projection.world(location)), in: part)
            var points = original.rings[ring]
            points[index] = target
            vertexPreview = replacing(original, ring: ring, with: points)
        case .draft:
            hover = location
        case .body(let original, let handle) where experiment.canEdit:
            var part = original
            switch handle {
            case .aim:
                let centre = projection.screen(part.center)
                let dx = location.x - centre.x, dy = -(location.y - centre.y)
                var angle: Double = atan2(dy, dx)
                let snap = Double.pi / 4
                let nearest = (angle / snap).rounded() * snap
                if abs(angle - nearest) < 3 * Double.pi / 180 { angle = nearest }
                let speed = Self.aimSpeed(forRadius: hypot(dx, dy))
                part.velocity = speed == 0 ? .zero : Point(Foundation.cos(angle), Foundation.sin(angle)) * speed
            case .rotate:
                let initial = projection.world(dragStart) - part.center
                let current = projection.world(location) - part.center
                guard hypot(current.x, current.y) * projection.scale >= 5 else { return }
                let radians = atan2(current.y, current.x) - atan2(initial.y, initial.x)
                part.angle = (original.angle + radians * 180 / .pi).remainder(dividingBy: 360)
            case .resize:
                let delta = rotated(projection.worldDelta(translation), by: -part.angle)
                let size = part.size + 2 * delta
                let mesh = part.refinement ?? experiment.scene.resolution
                let widths = part.widthRange(resolution: mesh), heights = part.sizeRange(resolution: mesh)
                part.size = Point(min(widths.upperBound, max(widths.lowerBound, size.x)),
                                  min(heights.upperBound, max(heights.lowerBound, size.y)))
                experiment.fitWall(of: &part)
            }
            experiment.previewParts = [part.id: part]
        default:
            break
        }
    }

    private func endDrag(at location: CGPoint, projection: AssemblyProjection) {
        defer { cancelDrag() }
        let distance = hypot(location.x - dragStart.x, location.y - dragStart.y)
        switch drag {
        case .draft where distance < 4:
            if let first = experiment.outlineDraft?.first, (experiment.outlineDraft?.count ?? 0) >= 3,
               hypot(projection.screen(first).x - location.x, projection.screen(first).y - location.y) <= 9 {
                experiment.finishOutlineDrawing()
            } else {
                experiment.addDraftPoint(projection.world(location))
            }
        case .vertex(let part, _, _, let original) where experiment.canEdit:
            updateDrag(at: location, projection: projection)
            if let preview = vertexPreview, preview != part.outline?.region || original != part.outline?.region {
                experiment.reshape(part.id, to: preview, action: "Move Outline Point")
            }
        case .placement where distance < 4:
            let point = projection.world(location)
            if let id = part(at: point) {
                if experiment.placingGauge { experiment.addGauge(body: id, at: point) }
                else { experiment.pickLinkAnchor(on: id, at: point) }
            }
        case .move(let parts, let anchor) where experiment.canEdit:
            if distance >= 2 {
                updateDrag(at: location, projection: projection)
                experiment.commitPreview(parts.count == 1 ? "Move Body" : "Move Bodies")
            } else if experiment.shapeMode {
                // In Shape mode a plain click on a picked body keeps the picks and makes it the one whose name
                // and settings the merge keeps (Shift-click still drops it).
                experiment.selectParts(experiment.selectedParts, primary: anchor.id)
            } else {
                experiment.select(anchor.id)
            }
        case .linkAnchor(let original, let second) where distance >= 2 && experiment.canEdit:
            let next = moved(original, second: second, to: projection.world(location))
            experiment.updateConnection(original.id, action: "Move Link Anchor") {
                $0.firstAnchor = next.firstAnchor
                $0.secondAnchor = next.secondAnchor
            }
        case .body(_, let handle) where distance >= 2 && experiment.canEdit:
            updateDrag(at: location, projection: projection)
            experiment.commitPreview(handle == .aim ? "Aim Body" : handle == .rotate ? "Rotate Body" : "Resize Body")
        case .pan where distance < 4 && experiment.frame != nil:
            let hit = element(at: projection.world(location))
            experiment.probeBody = hit?.body
            experiment.probeElement = hit?.element
        default:
            break
        }
    }

    /// In Shape mode a plain click on a body that is not picked yet adds it; a picked body drags the whole set.
    private func picksForMerge(at world: Point) -> Bool {
        guard experiment.shapeMode, experiment.canEdit, let id = part(at: world) else { return false }
        return !experiment.selectedParts.contains(id)
    }

    private func cancelDrag() {
        drag = nil
        anchorPreview = nil
        vertexPreview = nil
        experiment.previewParts.removeAll()
    }

    private var selectedConnection: AssemblyConnection? {
        experiment.scene.connections.first { $0.id == experiment.selectedConnection }
    }

    /// World position of a connection end, from its local fractions of the body half-size.
    private func anchorPoint(_ link: AssemblyConnection, second: Bool) -> Point? {
        guard let part = experiment.scene.parts.first(where: { $0.id == (second ? link.second : link.first) }) else { return nil }
        let fractions = second ? link.secondAnchor : link.firstAnchor
        return part.center + rotated(fractions * part.size / 2, by: part.angle)
    }

    /// The connection with one end moved to a world point, kept on its own body's local frame
    /// and within the same limits the numeric fields enforce (±100% of the half-size, band inside the body).
    private func moved(_ link: AssemblyConnection, second: Bool, to world: Point) -> AssemblyConnection {
        guard let part = experiment.scene.parts.first(where: { $0.id == (second ? link.second : link.first) }) else { return link }
        let local = rotated(world - part.center, by: -part.angle) / (part.size / 2)
        var gridded = local
        if experiment.gridStep > 0 {
            // Snap in millimetres along the body's own axes.
            let step = Point(repeating: experiment.gridStep) / (part.size / 2)
            gridded = (local / step).rounded(.toNearestOrAwayFromZero) * step
        }
        let yLimit = max(0, 1 - link.span / 2)
        let fractions = Point(min(1, max(-1, gridded.x)), min(yLimit, max(-yLimit, gridded.y)))
        var next = link
        if second { next.secondAnchor = fractions } else { next.firstAnchor = fractions }
        return next
    }

    private func drawAnchorHandles(_ link: AssemblyConnection, in context: GraphicsContext, projection: AssemblyProjection) {
        guard let a = anchorPoint(link, second: false), let b = anchorPoint(link, second: true) else { return }
        let start = projection.screen(a), end = projection.screen(b)
        if anchorPreview != nil {
            context.stroke(Path { p in p.move(to: start); p.addLine(to: end) }, with: .color(.white),
                           style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
        }
        for point in [start, end] {
            let ring = Path(ellipseIn: CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14))
            context.fill(ring, with: .color(assemblyPanel))
            context.stroke(ring, with: .color(.white), lineWidth: 2)
        }
    }

    private func drawAnchor(_ anchor: WorkshopLinkPlacement.Anchor, in context: GraphicsContext, projection: AssemblyProjection) {
        guard let part = experiment.scene.parts.first(where: { $0.id == anchor.body }) else { return }
        let point = projection.screen(part.center + rotated(anchor.fractions * part.size / 2, by: part.angle))
        let ring = Path(ellipseIn: CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12))
        context.fill(ring, with: .color(assemblyPanel))
        context.stroke(ring, with: .color(assemblyMint), lineWidth: 2)
    }

    private func rotated(_ point: Point, by degrees: Double) -> Point {
        let radians = degrees * .pi / 180
        let c = cos(radians), s = sin(radians)
        return Point(c * point.x - s * point.y, s * point.x + c * point.y)
    }

    private func handlePosition(_ handle: Handle, part: AssemblyPart, projection: AssemblyProjection) -> CGPoint {
        if handle == .aim { return aimPosition(part, projection: projection) }
        let half = part.size / 2
        let local = handle == .resize ? half : Point(0, half.y + 24 / projection.scale)
        return projection.screen(part.center + rotated(local, by: part.angle))
    }

    /// Screen distance of the aim handle from the body centre for a speed: 1 m/s sits near the body, 1000 m/s far out.
    private static func aimRadius(forSpeed speed: Double) -> Double { 24 + 52 * log10(1 + speed) }

    private static func aimSpeed(forRadius radius: Double) -> Double {
        guard radius >= 14 else { return 0 }
        let raw = min(AssemblyPart.velocityRange.upperBound, max(0, pow(10, (radius - 24) / 52) - 1))
        return Double(String(format: "%.2g", raw)) ?? raw
    }

    private func aimPosition(_ part: AssemblyPart, projection: AssemblyProjection) -> CGPoint {
        let centre = projection.screen(part.center)
        let speed = simd_length(part.velocity)
        // With no speed yet, the handle waits to the right of the body, like a ball ready to be thrown.
        let direction = speed > 1e-10 ? Point(part.velocity.x, -part.velocity.y) / speed : Point(1, 0)
        let radius = Self.aimRadius(forSpeed: speed)
        return CGPoint(x: centre.x + direction.x * radius, y: centre.y + direction.y * radius)
    }

    private func handlesAreVisible(for part: AssemblyPart, projection: AssemblyProjection) -> Bool {
        if case .body = drag { return true }
        return min(part.size.x, part.size.y) * projection.scale >= 22
    }

    private func drawHandles(for part: AssemblyPart, in context: GraphicsContext, projection: AssemblyProjection) {
        let rotation = handlePosition(.rotate, part: part, projection: projection)
        let resize = handlePosition(.resize, part: part, projection: projection)
        let edge = projection.screen(part.center + rotated(Point(0, part.size.y / 2), by: part.angle))
        context.stroke(Path { path in
            path.move(to: edge)
            path.addLine(to: rotation)
        }, with: .color(.white), lineWidth: 1)
        let rotationDisc = Path(ellipseIn: CGRect(x: rotation.x - 9, y: rotation.y - 9, width: 18, height: 18))
        let aim = handlePosition(.aim, part: part, projection: projection)
        let centre = projection.screen(part.center)
        context.stroke(Path { path in
            path.move(to: centre)
            path.addLine(to: aim)
        }, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        let aimDisc = Path(ellipseIn: CGRect(x: aim.x - 7, y: aim.y - 7, width: 14, height: 14))
        context.fill(aimDisc, with: .color(assemblyAmber))
        context.stroke(aimDisc, with: .color(.white), lineWidth: 1.5)
        let speed = simd_length(part.velocity)
        context.draw(Text(speed > 1e-10 ? String(format: "%.3g m/s", speed) : "drag to aim")
            .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white), at: CGPoint(x: aim.x, y: aim.y - 14))
        let resizeSquare = Path(roundedRect: CGRect(x: resize.x - 6, y: resize.y - 6, width: 12, height: 12), cornerRadius: 2)
        for shape in [rotationDisc, resizeSquare] {
            context.fill(shape, with: .color(assemblyPanel))
            context.stroke(shape, with: .color(.white), lineWidth: 1.5)
        }
        context.draw(Text(Image(systemName: "arrow.clockwise")).font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white), at: rotation)
    }

    // MARK: Outline drawing and point editing

    private var editedOutlinePart: AssemblyPart? {
        guard let id = experiment.editingOutline, experiment.outlineDraft == nil else { return nil }
        return experiment.scene.parts.first { $0.id == id && $0.shape == .outline && $0.outline != nil }
    }

    private func replacing(_ region: PolygonRegion, ring: Int, with points: [Point]) -> PolygonRegion {
        var copy = region
        if ring == 0 { copy.outer = points } else { copy.holes[ring - 1] = points }
        return copy
    }

    /// The point or edge-midpoint handle under the pointer, if any (points win over midpoints).
    private func pointHandle(at location: CGPoint, part: AssemblyPart, projection: AssemblyProjection)
        -> (ring: Int, index: Int, midpoint: Bool)? {
        let rings = part.outline!.region.rings
        var best: (ring: Int, index: Int, midpoint: Bool, distance: Double)?
        for (r, ring) in rings.enumerated() {
            for i in ring.indices {
                for midpoint in [false, true] {
                    let local = midpoint ? 0.5 * (ring[i] + ring[(i + 1) % ring.count]) : ring[i]
                    let screen = projection.screen(experiment.world(local, in: part))
                    let d = hypot(screen.x - location.x, screen.y - location.y)
                    let reach = midpoint ? 6.0 : 8.0
                    if d <= reach, d + (midpoint ? 3 : 0) < (best?.distance ?? .infinity) { best = (r, i, midpoint, d + (midpoint ? 3 : 0)) }
                }
            }
        }
        return best.map { ($0.ring, $0.index, $0.midpoint) }
    }

    private func drawPointHandles(_ part: AssemblyPart, in context: GraphicsContext, projection: AssemblyProjection) {
        let region = vertexPreview ?? part.outline!.region
        let issues = vertexPreview.map { $0.validationIssues() } ?? []
        let ink: Color = issues.isEmpty ? .white : Color(red: 1, green: 0.39, blue: 0.33)
        for ring in region.rings {
            let screen = ring.map { projection.screen(experiment.world($0, in: part)) }
            var path = Path()
            path.addLines(screen)
            path.closeSubpath()
            context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: 1.4, dash: vertexPreview == nil ? [] : [4, 3]))
            for i in screen.indices {
                let a = screen[i], b = screen[(i + 1) % screen.count]
                let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                if hypot(b.x - a.x, b.y - a.y) > 26 {
                    let plus = Path(ellipseIn: CGRect(x: mid.x - 4, y: mid.y - 4, width: 8, height: 8))
                    context.fill(plus, with: .color(assemblyPanel))
                    context.stroke(plus, with: .color(assemblyMint.opacity(0.9)), lineWidth: 1.2)
                }
                let square = Path(CGRect(x: a.x - 4.5, y: a.y - 4.5, width: 9, height: 9))
                context.fill(square, with: .color(assemblyPanel))
                context.stroke(square, with: .color(ink), lineWidth: 1.5)
            }
        }
        if let issue = issues.first, let at = region.outer.first {
            context.draw(Text(issue).font(.caption2.weight(.semibold)).foregroundStyle(ink),
                         at: projection.screen(experiment.world(at, in: part)), anchor: .bottomLeading)
        }
    }

    private func drawDraft(_ draft: [Point], in context: GraphicsContext, projection: AssemblyProjection) {
        let screen = draft.map(projection.screen)
        var path = Path()
        path.addLines(screen)
        if let hover, !screen.isEmpty { path.addLine(to: hover) }
        context.stroke(path, with: .color(assemblyMint), style: StrokeStyle(lineWidth: 1.6, dash: [5, 3]))
        for (i, point) in screen.enumerated() {
            let size = i == 0 && screen.count >= 3 ? 12.0 : 8.0
            let dot = Path(ellipseIn: CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size))
            context.fill(dot, with: .color(i == 0 ? assemblyMint : assemblyPanel))
            context.stroke(dot, with: .color(assemblyMint), lineWidth: 1.5)
        }
    }

    private func scaleBarMillimetres(at scale: Double) -> Double {
        let desiredMillimetres = 70_000 / scale
        let magnitude = pow(10, floor(log10(desiredMillimetres)))
        let fraction = desiredMillimetres / magnitude
        return (fraction >= 5 ? 5 : fraction >= 2 ? 2 : 1) * magnitude
    }

    private func drawGrid(_ context: GraphicsContext, size: CGSize, projection: AssemblyProjection) {
        let low = projection.world(CGPoint(x: 12, y: size.height - 39))
        let high = projection.world(CGPoint(x: size.width - 12, y: 18))
        let spacing = scaleBarMillimetres(at: projection.scale) / 1_000
        let snap = experiment.canEdit ? experiment.gridStep : 0
        let step = snap > 0 ? max(1, (spacing / snap).rounded()) * snap : spacing
        func lines(_ minValue: Double, _ maxValue: Double) -> Range<Int> {
            let start = Int(ceil(minValue / step)), end = Int(floor(maxValue / step)) + 1
            return start..<max(start, end)
        }
        let grid = Path { p in
            for i in lines(low.x, high.x) {
                let x = projection.screen(Point(Double(i) * step, 0)).x
                p.move(to: CGPoint(x: x, y: 18))
                p.addLine(to: CGPoint(x: x, y: size.height - 38))
            }
            for j in lines(low.y, high.y) {
                let y = projection.screen(Point(0, Double(j) * step)).y
                p.move(to: CGPoint(x: 12, y: y))
                p.addLine(to: CGPoint(x: size.width - 12, y: y))
            }
        }
        context.stroke(grid, with: .color(assemblyInk.opacity(0.08)))
    }

    private func previewPosition(_ point: Point, relativeTo part: AssemblyPart, preview: AssemblyPart?) -> Point {
        guard let preview, preview.id == part.id else { return point }
        if preview.angle == part.angle && preview.size == part.size {
            return point + (preview.center - part.center)
        }
        var local = rotated(point - part.center, by: -part.angle)
        if part.shape == .enclosure {
            // Keep both the outer dimensions and the actual wall thickness in the preview.
            func resized(_ component: Double, from old: Double, to new: Double) -> Double {
                let inner = old / 2 - part.wall
                let nextInner = new / 2 - preview.wall
                let magnitude = abs(component)
                let mapped = magnitude <= inner ? magnitude * nextInner / inner
                    : nextInner + (magnitude - inner) * preview.wall / part.wall
                return component.sign == .minus ? -mapped : mapped
            }
            local = Point(resized(local.x, from: part.size.x, to: preview.size.x),
                          resized(local.y, from: part.size.y, to: preview.size.y))
        } else {
            local *= preview.size / part.size
        }
        return preview.center + rotated(local, by: preview.angle)
    }

    /// The flowing gas (display only): a colour per coarse cell against the outside air, and optional flow arrows.
    private func drawGas(_ snapshots: [GasFieldSnapshot], context: GraphicsContext, projection: AssemblyProjection) {
        for g in snapshots {
            let a = gasView.ambient(g), peak = max(gasPeak, gasView.peak(g))
            var arrows = Path()
            let stride = max(1, g.nx / 28)
            let fastest = max(g.peakSpeed, 1)
            for j in 0..<g.ny { for i in 0..<g.nx {
                let k = i + g.nx * j
                let v = gasView.value(g, k)
                guard !g.pressure[k].isNaN, v.isFinite else { continue }
                let lo = projection.screen(Point(g.origin.x + Double(i) * g.cell, g.origin.y + Double(j) * g.cell))
                let hi = projection.screen(Point(g.origin.x + Double(i + 1) * g.cell, g.origin.y + Double(j + 1) * g.cell))
                let rect = CGRect(x: min(lo.x, hi.x) - 0.4, y: min(lo.y, hi.y) - 0.4,
                                  width: abs(hi.x - lo.x) + 0.8, height: abs(hi.y - lo.y) + 0.8)
                context.fill(Path(rect), with: .color(GasView.colour(tone: GasView.tone(v, ambient: a, peak: peak))))
                if showGasArrows, i % stride == 0, j % stride == 0 {
                    let ux = Double(g.velocityX[k]), uy = Double(g.velocityY[k])
                    let speed = (ux * ux + uy * uy).squareRoot()
                    guard speed > 0.02 * fastest, speed > 1 else { continue }
                    let dir = CGPoint(x: ux / speed, y: -uy / speed)
                    let length = 4 + 20 * log1p(speed) / log1p(fastest)
                    let from = CGPoint(x: rect.midX, y: rect.midY)
                    let to = CGPoint(x: from.x + dir.x * length, y: from.y + dir.y * length)
                    arrows.move(to: from); arrows.addLine(to: to)
                    arrows.move(to: CGPoint(x: to.x - 4 * dir.x - 2.5 * dir.y, y: to.y - 4 * dir.y + 2.5 * dir.x))
                    arrows.addLine(to: to)
                    arrows.addLine(to: CGPoint(x: to.x - 4 * dir.x + 2.5 * dir.y, y: to.y - 4 * dir.y - 2.5 * dir.x))
                }
            } }
            if showGasArrows {
                context.stroke(arrows, with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private func drawVelocity(_ velocity: Point, at position: Point, context: GraphicsContext, projection: AssemblyProjection) {
        let speed = simd_length(velocity)
        guard speed > 1e-10 else { return }
        let direction = Point(velocity.x, -velocity.y) / speed
        let normal = Point(-direction.y, direction.x)
        let center = projection.screen(position)
        let start = Point(center.x, center.y)
        let end = start + direction * min(57, 26 + 10 * log1p(speed))
        let base = end - 7 * direction
        context.stroke(Path { path in
            path.move(to: CGPoint(x: start.x, y: start.y))
            path.addLine(to: CGPoint(x: end.x, y: end.y))
            path.move(to: CGPoint(x: base.x + 4 * normal.x, y: base.y + 4 * normal.y))
            path.addLine(to: CGPoint(x: end.x, y: end.y))
            path.addLine(to: CGPoint(x: base.x - 4 * normal.x, y: base.y - 4 * normal.y))
        }, with: .color(assemblyInk), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }

    /// A charge that has started burning: each triangle drawn shrunk about its middle to its remaining share (area), so
    /// the solid visibly wastes away; burnt triangles (hidden ash) are not drawn. Display only: the solver tracks the
    /// share per triangle, not a sharp burning edge inside it.
    private func drawBurningCharge(body: ImpactPhysics.Body, remaining: [Double], nodes: [CGPoint], color: Color, context: GraphicsContext) {
        var solid = Path()
        for (e, t) in body.mesh.elements.enumerated() where remaining[e] > 0.0011 {
            let a = nodes[t.a], b = nodes[t.b], c = nodes[t.c]
            let mid = CGPoint(x: (a.x + b.x + c.x) / 3, y: (a.y + b.y + c.y) / 3)
            let k = CGFloat(remaining[e].squareRoot())
            func shrink(_ p: CGPoint) -> CGPoint { CGPoint(x: mid.x + k * (p.x - mid.x), y: mid.y + k * (p.y - mid.y)) }
            solid.move(to: shrink(a)); solid.addLine(to: shrink(b)); solid.addLine(to: shrink(c)); solid.closeSubpath()
        }
        context.fill(solid, with: .color(color.opacity(0.55)))
        context.stroke(edgePath(body.mesh.boundary, nodes: nodes), with: .color(color.opacity(0.25)),
                       style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
    }

    private func drawBody(_ i: Int, context: GraphicsContext, projection: AssemblyProjection, preview: AssemblyPart?, labels: LabelPlacer) {
        let part = experiment.scene.parts[i]
        let body = experiment.displayedBody(i)
        let positions = body.position.map { previewPosition($0, relativeTo: part, preview: preview) }
        let nodes = positions.map(projection.screen)
        let values = experiment.frame.map { field.values($0.bodies[i]) } ?? []
        let color = assemblyColor(i)
        let displayScale = context.environment.displayScale
        if let remaining = experiment.frame?.bodies[i].chargeRemaining, remaining.count == body.mesh.elements.count,
           remaining.contains(where: { $0 < 1 }) {
            drawBurningCharge(body: body, remaining: remaining, nodes: nodes, color: color, context: context)
            return
        }
        if smooth, !values.isEmpty,
           let raster = FieldRaster.render(screen: nodes,
                                           triangles: body.mesh.elements.map { SIMD3($0.a, $0.b, $0.c) },
                                           corners: body.scalarField(elementValues: values, at: positions).recoveredCorners(),
                                           limit: limit, signed: field.signed, scale: displayScale,
                                           map: field.usesHeatColours ? .heat : nil) {
            context.draw(Image(decorative: raster.image, scale: displayScale), in: raster.rect)
            if showMesh {
                var mesh = Path()
                for triangle in body.mesh.elements {
                    mesh.move(to: nodes[triangle.a]); mesh.addLine(to: nodes[triangle.b])
                    mesh.addLine(to: nodes[triangle.c]); mesh.closeSubpath()
                }
                context.stroke(mesh, with: .color(assemblyInk.opacity(0.25)), lineWidth: 0.45)
            }
        } else {
        var buckets = Array(repeating: Path(), count: 13)
        for (index, triangle) in body.mesh.elements.enumerated() {
            let value = values.isEmpty ? 0 : values[index]
            let slot = 6 + field.bin(value, limit: limit)
            buckets[slot].move(to: nodes[triangle.a])
            buckets[slot].addLine(to: nodes[triangle.b])
            buckets[slot].addLine(to: nodes[triangle.c])
            buckets[slot].closeSubpath()
        }
        for (i, path) in buckets.enumerated() where !path.isEmpty {
            context.fill(path, with: .color(values.isEmpty ? color.opacity(0.20) : field.shade(i - 6)))
            if showMesh { context.stroke(path, with: .color(assemblyInk.opacity(0.17)), lineWidth: 0.45) }
        }
        }
        if showMesh, experiment.canEdit, preview == nil {
            let thin = experiment.meshQuality[i].thinTriangles
            let warning = Path { path in
                for triangle in thin {
                    path.move(to: nodes[triangle.a])
                    path.addLine(to: nodes[triangle.b])
                    path.addLine(to: nodes[triangle.c])
                    path.closeSubpath()
                }
            }
            context.stroke(warning, with: .color(assemblyAmber.opacity(0.85)), lineWidth: 1)
        }
        let outline = edgePath(body.mesh.boundary, nodes: nodes)
        let active = experiment.frame?.contacts.contains { $0.force > 0 && ($0.pair.x == i || $0.pair.y == i) } ?? false
        let selected = experiment.selectedParts.contains(part.id)
        context.stroke(outline, with: .color(active ? .white : color), lineWidth: selected ? 2.3 : 1.3)
        if let support = part.support {
            drawSupport(support, part: preview ?? part, context: context, projection: projection)
            for extra in part.clampEdges.dropFirst() { drawSupport(extra, part: preview ?? part, context: context, projection: projection) }
        }
        for line in body.mesh.interfaceLines {
            guard let first = line.first else { continue }
            let bond = Path { path in
                path.move(to: nodes[first])
                for node in line.dropFirst() { path.addLine(to: nodes[node]) }
            }
            context.stroke(bond, with: .color(assemblyInk.opacity(0.85)),
                           style: StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
        }
        drawFragments(i, body: body, nodes: nodes, context: context, projection: projection)
        let cracks = experiment.frame?.bodies[i].cracks ?? []
        for crack in cracks {
            if crack.failed {
                // A broken face reads as a dark gap with a lit edge, so breakup is visible even when the opening is small.
                context.stroke(edgePath([crack.first, crack.second], nodes: nodes), with: .color(.black.opacity(0.55)),
                               style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
            }
            // Red means a crack that has opened. Faces still holding are a quiet gray, however damaged.
            let shade = crack.failed ? (field == .separation ? field.shade(field.bin(crack.separation, limit: limit)) : crackColor)
                                     : assemblyInk
            let faces = edgePath([crack.first, crack.second], nodes: nodes)
            context.stroke(faces, with: .color(shade.opacity(crack.failed ? 1 : 0.2 + 0.3 * crack.damage)),
                           style: StrokeStyle(lineWidth: crack.failed ? 2 : 1, dash: crack.failed ? [] : [3, 2]))
        }
        let center = previewPosition(body.centerOfMass, relativeTo: part, preview: preview)
        let bottom = positions.map(\.y).min()!
        let top = positions.map(\.y).max()!
        let interior = experiment.scene.parts.enumerated().contains { j, other in
            other.shape == .enclosure && j != i
                && abs(experiment.displayedBody(j).centerOfMass.x - center.x) < other.size.x * 0.38
                && abs(experiment.displayedBody(j).centerOfMass.y - center.y) < other.size.y * 0.38
        }
        let topLabel = i.isMultiple(of: 2) && !(selected && experiment.canEdit)
        var labelPosition = projection.screen(Point(center.x, interior ? center.y : topLabel ? top : bottom))
        if !interior { labelPosition.y += topLabel ? -14 : 14 }
        // Neighbouring bodies (a stack of plates, a bench under a block) used to print their names on top of each
        // other. Slide this label away from names already drawn this frame (IL-01, 2026-12-09).
        labelPosition = labels.place(near: labelPosition, width: Double(part.name.count) * 6.6 + 8,
                                     height: selected ? 28 : 14, preferUp: topLabel)
        let label = Text(part.name).font(.caption.weight(.semibold)).foregroundStyle(color)
        context.draw(label, at: labelPosition)
        if selected {
            // The selected body also says whether material fracture is on, in the same place as its name.
            let status = experiment.scene.fractureStatus(of: part)
            let tag = Text(status.tag).font(.caption2.weight(.semibold))
                .foregroundStyle(status == .on ? assemblyAmber : assemblyInk.opacity(0.75))
            context.draw(tag, at: CGPoint(x: labelPosition.x, y: labelPosition.y + (topLabel ? -12 : 12)))
        }
    }

    /// Pieces that have come apart get a faint tint each (drawn from the solver's piece labels), and the small ones
    /// that are flying off get a streak along their own velocity, brighter when the piece is hotter.
    /// The streak length and glow are an illustration of the piece's calculated speed and temperature.
    private func drawFragments(_ i: Int, body: ImpactPhysics.Body, nodes: [CGPoint], context: GraphicsContext, projection: AssemblyProjection) {
        guard let state = experiment.frame?.bodies[i] else { return }
        // Piece tints are hidden while a heat view is on: they mark separate pieces, not temperature, and hid the heat colours.
        if showPieceTints, !field.usesHeatColours, !state.elementPieces.isEmpty {
            var sizes: [Int: Int] = [:]
            for id in state.elementPieces { sizes[id, default: 0] += 1 }
            let largest = sizes.max { $0.value < $1.value }?.key
            var paths: [Int: Path] = [:]
            for (e, id) in state.elementPieces.enumerated() where id != largest {
                let t = body.mesh.elements[e]
                var path = paths[id] ?? Path()
                path.move(to: nodes[t.a]); path.addLine(to: nodes[t.b]); path.addLine(to: nodes[t.c]); path.closeSubpath()
                paths[id] = path
            }
            for (id, path) in paths {
                let hue = Double((id &* 2654435761) & 0xffff) / 65535
                context.fill(path, with: .color(Color(hue: hue, saturation: 0.7, brightness: 1).opacity(0.5)))
            }
        }
        for spark in (showTrails ? FragmentSparks.sparks(in: state, melting: IllustrativeHeating.melting(body)) : []) {
            let head = projection.screen(spark.position)
            let direction = spark.velocity / spark.speed
            let length = min(80.0, 10 + 0.9 * spark.speed)
            let tail = CGPoint(x: head.x - direction.x * length, y: head.y + direction.y * length)
            // A piece with no calculated temperature (no heat data, or Heat softening off) is plain debris: pale, not glowing.
            let c = FieldColormap.heat.color(0.35 + 0.65 * spark.glow)
            let colour = spark.temperature == nil ? assemblyInk.opacity(0.8) : Color(red: c.x, green: c.y, blue: c.z)
            for step in 0..<4 {
                let a = CGFloat(step) / 4, b = CGFloat(step + 1) / 4
                let from = CGPoint(x: tail.x + (head.x - tail.x) * a, y: tail.y + (head.y - tail.y) * a)
                let to = CGPoint(x: tail.x + (head.x - tail.x) * b, y: tail.y + (head.y - tail.y) * b)
                context.stroke(Path { $0.move(to: from); $0.addLine(to: to) },
                               with: .color(colour.opacity(0.2 + 0.2 * Double(step + 1))),
                               style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            }
            context.fill(Path(ellipseIn: CGRect(x: head.x - 3, y: head.y - 3, width: 6, height: 6)), with: .color(colour))
        }
    }

    /// Hatching marks a held edge, or the whole outline of a fixed support, in the usual engineering style.
    private func drawSupport(_ support: AssemblyPart.Support, part: AssemblyPart, context: GraphicsContext, projection: AssemblyProjection) {
        let h = part.size / 2
        let edges: [(Point, Point)] = switch support {
        case .fixed where part.shape == .round: []
        case .fixed: [(Point(-h.x, -h.y), Point(h.x, -h.y))]
        case .clampLeft: [(Point(-h.x, -h.y), Point(-h.x, h.y))]
        case .clampRight: [(Point(h.x, h.y), Point(h.x, -h.y))]
        case .clampBottom: [(Point(h.x, -h.y), Point(-h.x, -h.y))]
        case .clampTop: [(Point(-h.x, h.y), Point(h.x, h.y))]
        }
        for (a, b) in edges {
            let start = projection.screen(part.center + rotated(a, by: part.angle))
            let end = projection.screen(part.center + rotated(b, by: part.angle))
            let length = hypot(end.x - start.x, end.y - start.y)
            guard length > 1 else { continue }
            // Outward normal on the screen (screen y points down).
            let ux = (end.x - start.x) / length, uy = (end.y - start.y) / length
            let nx = -uy, ny = ux
            let ticks = Path { path in
                path.move(to: start)
                path.addLine(to: end)
                var d = 0.0
                while d <= length {
                    let base = CGPoint(x: start.x + ux * d, y: start.y + uy * d)
                    path.move(to: base)
                    path.addLine(to: CGPoint(x: base.x + 7 * nx - 5 * ux, y: base.y + 7 * ny - 5 * uy))
                    d += 9
                }
            }
            context.stroke(ticks, with: .color(assemblyInk.opacity(0.8)), lineWidth: 1.2)
        }
        if support == .fixed {
            let label = Text("fixed").font(.caption2).foregroundStyle(assemblyInk.opacity(0.7))
            context.draw(label, at: projection.screen(part.center))
        }
    }

    private func drawConnections(_ context: GraphicsContext, projection: AssemblyProjection, preview: [UUID: AssemblyPart]) {
        let scene = experiment.scene
        for link in experiment.displayedLinks {
            let connection = scene.connections[link.connection]
            let selected = experiment.selectedConnection == connection.id
            let first = scene.parts.first { $0.id == connection.first }
            let second = scene.parts.first { $0.id == connection.second }
            let a = projection.screen(first.map { previewPosition(link.start, relativeTo: $0, preview: preview[$0.id]) } ?? link.start)
            let b = projection.screen(second.map { previewPosition(link.end, relativeTo: $0, preview: preview[$0.id]) } ?? link.end)
            if link.damage == 1 {
                for point in [a, b] {
                    context.fill(Path(ellipseIn: CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4)),
                                 with: .color(assemblyAmber))
                }
                continue
            }
            let color = connection.kind == .spring ? assemblyInk : (link.damage > 0 ? assemblyAmber : assemblyMint)
            let path = Path { p in
                p.move(to: a)
                p.addLine(to: b)
            }
            context.stroke(path, with: .color(color),
                           style: StrokeStyle(lineWidth: selected ? 2.8 : 1.7, dash: connection.kind == .spring ? [4, 2] : []))
        }
    }

    private func handleDrop(_ items: [PaletteDragItem], at location: CGPoint, in viewport: CGSize) -> Bool {
        guard experiment.canEdit, let item = items.first else { return false }
        let worldPoint = camera.projection(in: viewport).world(location)
        switch item {
        case .outline(let rawValue):
            guard experiment.scene.parts.count < AssemblyScene.maximumParts,
                  let primitive = OutlinePrimitive(rawValue: rawValue) else { return false }
            return experiment.insertOutline(primitive, at: worldPoint) != nil
        case .workshop(let rawValue):
            guard experiment.scene.parts.count < AssemblyScene.maximumParts,
                  let geometry = WorkshopGeometry(rawValue: rawValue) else { return false }
            return experiment.insert(geometry, at: worldPoint) != nil
        case .quickPart(let quickID):
            guard let quick = QuickPart.all.first(where: { $0.id == quickID }) else { return false }
            return experiment.insertQuickPart(quick, at: worldPoint) != nil
        case .material(let profileID):
            guard let profile = MaterialProfile.library.first(where: { $0.id == profileID }),
                  let bodyID = part(at: worldPoint),
                  let targetPart = experiment.scene.parts.first(where: { $0.id == bodyID }) else { return false }
            experiment.assignMaterial(profile, to: bodyID, target: .body, elasticOnly: MaterialTarget.body.requiresElastic(in: targetPart))
            return true
        }
    }

    private func part(at point: Point) -> UUID? {
        element(at: point).map { experiment.scene.parts[$0.body].id }
    }

    private func element(at point: Point) -> (body: Int, element: Int)? {
        for i in experiment.displayIndices {
            let body = experiment.displayedBody(i)
            for (index, triangle) in body.mesh.elements.enumerated() {
                let a = body.position[triangle.a], b = body.position[triangle.b], c = body.position[triangle.c]
                func side(_ start: Point, _ end: Point) -> Double {
                    let edge = end - start, offset = point - start
                    return edge.x * offset.y - edge.y * offset.x
                }
                if min(side(a, b), side(b, c), side(c, a)) >= -1e-12 { return (i, index) }
            }
        }
        return nil
    }

    private func drawGauges(_ context: GraphicsContext, projection: AssemblyProjection, preview: [UUID: AssemblyPart]) {
        for (index, gauge) in experiment.gauges.enumerated() {
            let position = experiment.displayedGauge(index).position
            let part = experiment.scene.parts.first { $0.id == gauge.body }
            let at = projection.screen(part.map { previewPosition(position, relativeTo: $0, preview: preview[$0.id]) } ?? position)
            let dot = Path(ellipseIn: CGRect(x: at.x - 4, y: at.y - 4, width: 8, height: 8))
            context.fill(dot, with: .color(.black))
            context.stroke(dot, with: .color(.white), lineWidth: 1.5)
            context.draw(Text(gauge.name).font(.caption2.monospaced()).foregroundStyle(.white),
                         at: CGPoint(x: at.x + 7, y: at.y - 7), anchor: .bottomLeading)
        }
    }
}

func edgePath(_ edges: [ImpactPhysics.Edge], nodes: [CGPoint]) -> Path {
    Path { path in
        for edge in edges {
            path.move(to: nodes[edge.a])
            path.addLine(to: nodes[edge.b])
        }
    }
}

private struct AssemblyCanvasInput: NSViewRepresentable {
    let handle: (NSEvent, CGPoint) -> Void

    func makeNSView(context: Context) -> InputView {
        let view = InputView()
        view.toolTip = "Scroll or pinch to zoom. Drag the background to pan. Drag a body to move it. The circle rotates and the square resizes. Shift-click adds to the selection."
        return view
    }

    func updateNSView(_ view: InputView, context: Context) {
        view.handle = handle
    }

    final class InputView: NSView {
        var handle: ((NSEvent, CGPoint) -> Void)?

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            route(event)
        }

        override func mouseDragged(with event: NSEvent) { route(event) }
        override func mouseUp(with event: NSEvent) { route(event) }
        override func mouseMoved(with event: NSEvent) { route(event) }
        override func keyDown(with event: NSEvent) {
            // Return, Escape and Delete drive outline drawing; anything else goes up the responder chain.
            if [36, 53, 51, 76].contains(event.keyCode) { route(event) } else { super.keyDown(with: event) }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        override func scrollWheel(with event: NSEvent) { route(event) }
        override func magnify(with event: NSEvent) { route(event) }

        private func route(_ event: NSEvent) {
            handle?(event, convert(event.locationInWindow, from: nil))
        }
    }
}


/// Keeps body names from printing on top of each other in one drawn frame. Names are placed in drawing order; a name
/// that would overlap one already placed is moved up or down in 14-point steps until it fits (or gives up after a few
/// steps and stays where it started). Purely a drawing aid: it does not touch the scene.
final class LabelPlacer {
    private var placed: [CGRect] = []

    func place(near point: CGPoint, width: Double, height: Double, preferUp: Bool) -> CGPoint {
        let step = 14.0
        let order: [Double] = preferUp ? [0, -1, 1, -2, 2, -3, 3] : [0, 1, -1, 2, -2, 3, -3]
        for k in order {
            let candidate = CGPoint(x: point.x, y: point.y + k * step)
            let rect = CGRect(x: candidate.x - width / 2, y: candidate.y - height / 2, width: width, height: height)
            if !placed.contains(where: { $0.intersects(rect) }) {
                placed.append(rect)
                return candidate
            }
        }
        placed.append(CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height))
        return point
    }
}
