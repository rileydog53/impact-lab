import AppKit
import ImpactGeometry
import ImpactPhysics
import simd
import SwiftUI

struct AssemblyEditor: View {
    let experiment: AssemblyExperiment
    @State private var showRepeatBodies = false
    @State private var bodySettings = false
    @State private var materialTarget: MaterialTarget?
    @State private var materialSettings = false
    @State private var connectionList = false
    @State private var meshSettings = CommandLine.arguments.contains("--open-mesh")
    @State private var simulationSettings = false
    @State private var multiSelect = false
    @State private var layoutGap = 0.010
    @State private var showWorkshopLimits = false
    @State private var outlinePoints = false
    @State private var crackSettings = false
    @State private var layerSettings = false
    @State private var chargeBodySettings = false
    @AppStorage(RuntimeWarnings.showKey) private var showEstimateAbove = RuntimeWarnings.defaultShow
    @AppStorage(RuntimeWarnings.confirmKey) private var confirmAbove = RuntimeWarnings.defaultConfirm
    @AppStorage(RuntimeWarnings.longKey) private var warnAbove = RuntimeWarnings.defaultLong

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Inspector").font(.headline)
                    Text("build \(BuildInfo.label)").font(.caption2.monospaced()).foregroundStyle(.secondary)
                        .hoverHelp("The build of Impact Lab you are using. Quote it when reporting a problem. Also under Help > Credits and Licences.")
                    Spacer()
                    Button("Undo", systemImage: "arrow.uturn.backward") { experiment.undo() }
                        .labelStyle(.iconOnly)
                        .keyboardShortcut("z", modifiers: .command)
                        .disabled(!experiment.canEdit || experiment.undoAction == nil)
                        .hoverHelp(experiment.undoAction.map { "Undo \($0)" } ?? "Undo the last assembly edit")
                    Button("Redo", systemImage: "arrow.uturn.forward") { experiment.redo() }
                        .labelStyle(.iconOnly)
                        .keyboardShortcut("z", modifiers: [.command, .shift])
                        .disabled(!experiment.canEdit || experiment.redoAction == nil)
                        .hoverHelp(experiment.redoAction.map { "Redo \($0)" } ?? "Redo the last undone assembly edit")
                }
                .controlSize(.small)
                if !experiment.canEdit {
                    Text("Showing a result. Use Edit a Copy to change the setup while keeping this result as the reference, or Reset Run to discard it.")
                        .font(.caption).foregroundStyle(assemblyAmber)
                    AssemblyRunSummary(experiment: experiment)
                }
                components
                if experiment.scene.parts.isEmpty {
                    Text("Add geometry to begin. Drag bodies or enter exact positions in the inspector.")
                        .font(.callout).foregroundStyle(.secondary)
                }

                HStack(alignment: .top) {
                    DisclosureGroup("Connections (\(experiment.scene.connections.count))", isExpanded: $connectionList) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(experiment.scene.connections) { link in
                                row("\(name(link.first)) → \(name(link.second))",
                                    icon: link.kind == .spring ? "waveform.path" : "link",
                                    color: link.kind == .spring ? assemblyInk : assemblyMint,
                                    selected: experiment.selectedConnection == link.id) {
                                    experiment.selectConnection(link.id)
                                }
                            }
                            if experiment.scene.connections.isEmpty {
                                Text("No links between bodies.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Menu("Add link", systemImage: "link.badge.plus") {
                        Button("Place Spring on Canvas") { experiment.startLinkPlacement(.spring) }
                        Button("Place Breakable Link on Canvas") { experiment.startLinkPlacement(.cohesive) }
                        Divider()
                        if let first = experiment.scene.parts.first(where: { $0.id == experiment.selectedPart })
                            ?? experiment.scene.parts.first {
                            Section("From \(first.name)") {
                                ForEach(experiment.scene.parts.filter { $0.id != first.id }) { next in
                                    Button("To \(next.name)") {
                                        experiment.addConnection(first: first.id, second: next.id)
                                        connectionList = true
                                    }
                                }
                            }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(!experiment.canEdit || experiment.scene.parts.count < 2
                              || experiment.scene.connections.count >= AssemblyScene.maximumConnections)
                    .hoverHelp("Connect two bodies with a spring or a breakable link")
                }
                Divider()
                if experiment.selectedParts.count > 1 {
                    selectionInspector
                } else if let index = experiment.selectedIndex {
                    let part = experiment.previewPart ?? experiment.scene.parts[index]
                    bodyInspector(part).id(part.id)
                } else if let link = experiment.scene.connections.first(where: { $0.id == experiment.selectedConnection }) {
                    connectionInspector(link)
                } else if !experiment.scene.parts.isEmpty {
                    Text("Select a body or connection to edit it.").font(.callout).foregroundStyle(.secondary)
                }
                Divider()
                runSettings
                if experiment.canEdit && !experiment.scene.parts.isEmpty { AssemblyRunSummary(experiment: experiment) }
            }
            .padding(.horizontal, 17)
            .padding(.vertical, 15)
        }
        .background(assemblyPanel, in: RoundedRectangle(cornerRadius: 12))
        .sheet(isPresented: $showRepeatBodies) { RepeatBodiesSheet(experiment: experiment) }
        .sheet(item: $materialTarget) { target in
            if let index = experiment.selectedIndex {
                let part = experiment.scene.parts[index]
                MaterialLibrary(target: target, part: part, canAssign: experiment.canEdit) { profile, elasticOnly in
                    experiment.assignMaterial(profile, to: part.id, target: target, elasticOnly: elasticOnly)
                }
            }
        }
    }

    private var components: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Components").font(.headline)
                Spacer()
                Menu("Add Body", systemImage: "plus") {
                    Button("Draw Outline…", systemImage: "pencil.and.outline") { experiment.beginOutlineDrawing() }
                    Section("Outline shapes (editable points, general mesh)") {
                        ForEach(OutlinePrimitive.allCases, id: \.self) { primitive in
                            Button(primitive.rawValue, systemImage: primitive.icon) { experiment.insertOutline(primitive) }
                        }
                    }
                    Section("Ready-made (real material and size)") {
                        ForEach(QuickPart.all) { quick in
                            Button(quick.name, systemImage: quick.icon) { experiment.insertQuickPart(quick) }
                                .help(quick.detail)
                        }
                    }
                    Section("Structured shapes") {
                        ForEach(WorkshopGeometry.allCases, id: \.self) { geometry in
                            Button(geometry.rawValue, systemImage: geometry.icon) { experiment.insert(geometry) }
                        }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
                .disabled(!experiment.canEdit || experiment.scene.parts.count >= AssemblyScene.maximumParts)
                .hoverHelp("Draw any outline, insert an editable outline shape, or insert one of the structured shapes. More than \(AssemblyScene.advisoryParts) bodies is allowed; the run-cost estimate shows what it costs.")
            }
            if experiment.shapeMode { ShapeModeBar(experiment: experiment) }
            ForEach(experiment.displayIndices, id: \.self) { index in
                let part = experiment.scene.parts[index]
                let icon = switch part.shape {
                case .enclosure: "square.dashed"
                case .round: "circle.fill"
                case .block: part.bondedLayer == nil ? "square.fill" : "square.3.layers.3d"
                case .outline: "pentagon"
                }
                row(part.name + (part.support == nil ? "" : part.support == .fixed ? " · fixed" : " · clamped")
                    + (part.refinement == nil ? "" : " · own mesh"), tag: experiment.scene.fractureStatus(of: part), icon: icon, color: assemblyColor(index),
                    selected: experiment.selectedParts.contains(part.id)) {
                    experiment.select(part.id, adding: multiSelect || experiment.shapeMode || (NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false))
                }
                .hoverHelp((part.refinement == nil ? part.name : "\(part.name) uses its own mesh (\(part.refinement!.label)) instead of the assembly mesh.")
                      + "\n" + { if case let .unavailable(reason) = part.fractureStatus { return "Fracture not available: " + reason }
                                  if experiment.scene.fractureStatus(of: part) == .tearing { return "Cracking is off, but Metal can tear is on, so this metal can tear." }
                                  return part.fracture == nil ? "Material fracture is off. Turn it on under Material." : "Material fracture is on." }())
            }
            ForEach(Array((experiment.scene.groups ?? []).enumerated()), id: \.element.id) { number, group in
                row("Group \(number + 1) · \(group.members.count) bodies", icon: "square.on.square",
                    color: assemblyInk, selected: Set(group.members) == experiment.selectedParts) {
                    experiment.selectGroup(group)
                }
                .hoverHelp(group.members.map(name).joined(separator: ", "))
            }
            ForEach(experiment.scene.sceneAdvisories, id: \.self) { advisory in
                Label(advisory, systemImage: "info.circle").font(.caption).foregroundStyle(assemblyAmber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Shape mode gets its own line: in the Multi-select / Arrange row it made the panel too wide (Mac check, 2026-12-07).
            if !experiment.scene.parts.isEmpty { ShapeModeToggle(experiment: experiment) }
            HStack {
                if !experiment.scene.parts.isEmpty {
                    Toggle("Multi-select", isOn: $multiSelect).toggleStyle(.checkbox)
                        .hoverHelp("Add or remove bodies from the selection. You can also Shift-click bodies on the canvas.")
                    Spacer()
                    Menu("Arrange", systemImage: "square.3.layers.3d") {
                        Button("Duplicate Selection") { experiment.duplicateSelection() }
                            .keyboardShortcut("d", modifiers: .command)
                            .disabled(experiment.selectedParts.count + experiment.scene.parts.count > AssemblyScene.maximumParts)
                        Button("Repeat Body…") { showRepeatBodies = true }
                            .disabled(!experiment.canEdit || experiment.selectedParts.count != 1)
                        Button("Delete Selection", role: .destructive) { experiment.removeSelection() }
                        Divider()
                        if let pair = experiment.booleanPair {
                            Button("Cut \(pair.tool.name) out of \(pair.target.name)") {
                                experiment.cut(target: pair.target.id, tool: pair.tool.id)
                            }
                            Button("Merge \(pair.tool.name) into \(pair.target.name)") {
                                experiment.mergeSelection()
                            }
                            Menu("Fill \(pair.tool.name) cavity") {
                                ForEach(PocketFill.categories, id: \.record.id) { fill in
                                    Button(fill.displayName) { experiment.fillWithCharge(target: pair.target.id, tool: pair.tool.id, fill: fill.record.id) }
                                }
                            }
                        } else {
                            Button("Cut or Merge (select two bodies)") {}.disabled(true)
                        }
                        Divider()
                        Button("Group Selection") { experiment.groupSelection() }
                            .disabled(experiment.selectedParts.count < 2)
                        Button("Ungroup Selection") { experiment.ungroupSelection() }
                            .disabled(!(experiment.scene.groups ?? []).contains { group in
                                group.members.contains(where: experiment.selectedParts.contains)
                            })
                        Divider()
                        Button("Bring to Front") { experiment.reorderSelection(toFront: true) }
                        Button("Send to Back") { experiment.reorderSelection(toFront: false) }
                    }
                    .fixedSize()
                    .disabled(!experiment.canEdit || experiment.selectedParts.isEmpty)
                    .hoverHelp("Duplicate, group, delete, or reorder selected bodies. Copies carry internal links. With two bodies selected, Cut removes the second body's material from the first (highlighted) one, and Join merges them; both results are outline bodies.")
                    libraryMenu("Swap Material") { profile in
                        for id in experiment.selectedParts {
                            experiment.assignMaterial(profile, to: id, target: .body, elasticOnly: false)
                        }
                    }
                    .fixedSize()
                    .disabled(!experiment.canEdit || experiment.selectedParts.isEmpty)
                    .hoverHelp("Give every selected body the same material in one step. Changes each body's material only, not its size or speed. Undo brings the old ones back.")
                }
                Button("Limits", systemImage: "ruler") { showWorkshopLimits.toggle() }
                    .hoverHelp("Which numbers the app will not accept (hard limits), and which notes are only advice")
                    .popover(isPresented: $showWorkshopLimits, arrowEdge: .leading) { workshopLimits }
            }.controlSize(.small)
        }
    }

    private var workshopLimits: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                Text("Limits and advice").font(.headline)
                Text("Hard limits: numbers the app will not accept").font(.subheadline.weight(.semibold))
                Text("If you type past one, the box says so and shows the number it used.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(AssemblyLimitsGuide.hard, id: \.0) { name, value in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).fontWeight(.medium)
                        Text(value).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Divider()
                Text("Advice: never blocks a run").font(.subheadline.weight(.semibold))
                ForEach(AssemblyLimitsGuide.advice, id: \.0) { name, value in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).fontWeight(.medium)
                        Text(value).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Divider()
                Text("What the app can do").font(.subheadline.weight(.semibold))
                Text("Bodies move and turn. A body can be a fixed support (a rigid bench or floor) or have one edge clamped. Gravity is in Simulation settings. Contact has no friction. Everything is flat (2-D): forces and energies are per metre of depth.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Credits for the methods and libraries the app uses are under Help > Credits and Licences.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 330, alignment: .leading)
            .padding(15)
        }
        .frame(maxHeight: 560)
    }

    private var selectionInspector: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(experiment.selectedParts.count) bodies selected").font(.headline)
            Text("Drag any selected body to move the selection. Select one body to rotate or resize it.")
                .font(.caption).foregroundStyle(.secondary)
            if let body = experiment.selectedBodyList.first(where: { $0.id == experiment.selectedPart }) {
                Text("Alignment reference · \(body.name)").font(.caption)
            }
            numeric("Spacing gap (mm)", value: layoutGap, range: 0.0005...0.25, scale: 1000) { layoutGap = $0 }
                .hoverHelp("Clearance between body extents when spacing horizontally or vertically")
            Menu("Align or Space Bodies") {
                ForEach(WorkshopAlignment.allCases, id: \.self) { alignment in
                    Button(alignment.rawValue) { experiment.alignSelection(alignment, gap: layoutGap) }
                }
            }
            .disabled(!experiment.canEdit)
        }
    }

    private func name(_ id: UUID) -> String {
        experiment.scene.parts.first { $0.id == id }?.name ?? "Body"
    }

    private func row(_ title: String, tag: AssemblyPart.FractureStatus? = nil, icon: String, color: Color, selected: Bool,
                     select: @escaping () -> Void) -> some View {
        Button(action: select) {
            Label {
                HStack(spacing: 6) {
                    Text(title).lineLimit(1).foregroundStyle(assemblyInk)
                    Spacer(minLength: 4)
                    if let tag {
                        Text(tag.tag).font(.caption2.weight(.semibold)).lineLimit(1).fixedSize()
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .foregroundStyle(tag == .on ? assemblyAmber : Color.secondary)
                            .background((tag == .on ? assemblyAmber : Color.secondary).opacity(0.16), in: Capsule())
                    }
                }
            } icon: {
                Image(systemName: icon).foregroundStyle(color)
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9).padding(.vertical, 3)
            .contentShape(Rectangle())
            .background(selected ? color.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
    }

    private func sizeHelp(_ part: AssemblyPart, mesh: AssemblyScene.Resolution) -> String {
        let resolved = String(format: "%.3g", AssemblyPart.minimumSize(resolution: mesh) * 1000)
        var text = "Hard limit: 0.5 mm to 10 m."
        if part.shape == .outline {
            text += " Width and height stretch the outline to fit. The mesh follows the outline's target edge length (Mesh below)."
        } else {
            text += " Advice only: below \(resolved) mm the triangles shrink to fit, so the run takes longer."
        }
        if part.shape == .enclosure { text += " Walls are at least 5 mm and at most 40% of the smaller side." }
        return text
    }

    private func bodyInspector(_ part: AssemblyPart) -> some View {
        let mesh = part.refinement ?? experiment.scene.resolution
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(part.name).font(.headline).lineLimit(1)
                Spacer()
                Button("Remove body", systemImage: "trash") {
                    experiment.edit("Remove Body") { $0.removePart(part.id) }
                }
                .labelStyle(.iconOnly)
                .disabled(!experiment.canEdit)
                .hoverHelp("Remove this body and its connections")
            }
            Text("\(part.shape.rawValue) · \(materialDescription(part)) · \(experiment.scene.fractureStatus(of: part).tag)")
                .font(.caption).foregroundStyle(.secondary)
            AssemblyBodyName(part: part, experiment: experiment)
            DisclosureGroup("Geometry", isExpanded: $bodySettings) {
                Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 7) {
                    GridRow {
                        bodyNumber("Center X (mm)", part, \.center.x, AssemblyPart.centerRange, scale: 1000)
                        bodyNumber("Center Y (mm)", part, \.center.y, AssemblyPart.centerRange, scale: 1000)
                    }
                    GridRow {
                        bodyNumber(part.shape == .round ? "Local X diameter (mm)" : "Local width (mm)", part, \.size.x, part.widthRange(resolution: mesh), scale: 1000)
                        bodyNumber(part.shape == .round ? "Local Y diameter (mm)" : "Local height (mm)", part, \.size.y, part.sizeRange(resolution: mesh), scale: 1000)
                    }
                    GridRow {
                        bodyNumber("Rotation (°)", part, \.angle, -360...360)
                            .hoverHelp("Counterclockwise angle from the assembly X axis")
                        if part.shape == .enclosure {
                            bodyNumber("Wall thickness (mm)", part, \.wall, 0.005...max(0.005, 0.4 * min(part.size.x, part.size.y)), scale: 1000)
                        }
                    }
                }.padding(.top, 5)
                Text(sizeHelp(part, mesh: mesh))
                       .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if part.shape == .block && part.bondedLayer == nil {
                    notchEditor(part).disabled(!experiment.canEdit)
                } else if part.shape == .block {
                    Text("V-notch is unavailable on a bonded-layer block.").font(.caption).foregroundStyle(.secondary)
                }
                outlineEditor(part)
            }
            Text("Initial motion").font(.subheadline.weight(.semibold)).padding(.top, 4)
            HStack(spacing: 6) {
                bodyNumber("Sideways speed (m/s, − = left)", part, \.velocity.x, AssemblyPart.velocityRange)
                bodyNumber("Up/down speed (m/s, − = down)", part, \.velocity.y, AssemblyPart.velocityRange)
            }
            if experiment.canEdit, let index = experiment.selectedIndex {
                let speed = simd_length(part.velocity)
                let mass = experiment.simulation.body(index).totalMass
                let direction = atan2(part.velocity.y, part.velocity.x) * 180 / .pi
                Text(speed > 0 ? "\(speed, specifier: "%.3g") m/s at \(direction, specifier: "%.0f")° · energy \(0.5 * mass * speed * speed, specifier: "%.3g") J per m of depth" : "Starts at rest")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .hoverHelp("Mass \(String(format: "%.3g", mass)) kg per metre of depth. Momentum (\(String(format: "%.3g", mass * part.velocity.x)), \(String(format: "%.3g", mass * part.velocity.y))) N·s/m. The angle is measured counter-clockwise from rightward. Speeds are limited to 1000 m/s, with notes above 150 because the app has no heating; see the ⓘ.")
            }
            supportEditor(part)
            DisclosureGroup("Mesh (this body only)", isExpanded: $meshSettings) {
                Picker("Body mesh", selection: Binding(get: { part.refinement }, set: { level in
                    experiment.updatePart(part.id) { $0.refinement = level }
                })) {
                    Text("Use assembly mesh").tag(nil as AssemblyScene.Resolution?)
                    ForEach(AssemblyScene.Resolution.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                }
                    .disabled(!experiment.canEdit)
                    .hoverHelp("Override the triangle size for this body")
                    .settingInfo("Body mesh")
                Text(part.refinement == nil
                     ? "Follows the assembly mesh (\(experiment.scene.resolution.label)) set in Simulation settings."
                     : "Overrides the assembly mesh. This body keeps \(part.refinement!.label) even when the assembly mesh changes. Reset all overrides in Simulation settings.")
                    .font(.caption).foregroundStyle(part.refinement == nil ? Color.secondary : assemblyAmber)
                    .fixedSize(horizontal: false, vertical: true)
                if part.shape == .outline { outlineMeshControls(part) }
                let advisories = experiment.scene.advisories(for: part)
                if !advisories.isEmpty {
                    DisclosureGroup("Mesh advice (\(advisories.count)), never blocks a run") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(advisories, id: \.self) { advisory in
                                Text(advisory).font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }.font(.caption)
                }
                if let index = experiment.selectedIndex {
                    let quality = experiment.meshQuality[index]
                    Text("\(quality.triangleCount) triangles · Minimum shape quality \(quality.minimum, specifier: "%.2f")")
                        .font(.caption).foregroundStyle(.secondary)
                    if !quality.thinTriangles.isEmpty {
                        Text("\(quality.thinTriangles.count) thin triangles marked amber in mesh preview.")
                            .font(.caption).foregroundStyle(assemblyAmber)
                    }
                }
            }
            DisclosureGroup("Material", isExpanded: $materialSettings) {
                VStack(alignment: .leading, spacing: 7) {
                    materialKind(part)
                    libraryMenu("Choose a material") { profile in
                        experiment.updatePart(part.id, action: "Apply Material") { MaterialTarget.body.apply(profile, to: &$0, elasticOnly: false) }
                    }.disabled(!experiment.canEdit)
                    Button("Material Library…", systemImage: "square.stack.3d.up") { materialTarget = .body }
                    if let provenance = part.material.provenance, !provenance.isCustom {
                        Text(MaterialProfile.libraryProfile(for: provenance)?.plainName ?? provenance.name)
                            .font(.subheadline.weight(.semibold))
                        assignedMaterial(part.material)
                        if part.plasticity.response == .elastoplastic, let table = part.plasticity.table {
                            Text("Metal: bends for good at \(table.points[0].stress / 1e6, specifier: "%.4g") MPa")
                                .font(.caption)
                            HardeningPreview(table: table)
                        } else {
                            Text("Springs back to its shape (elastic)").font(.caption)
                        }
                        Button("Change these numbers") {
                            experiment.updatePart(part.id, action: "Change Material Numbers") {
                                $0.material.provenance = $0.material.provenance?.editableCopy()
                            }
                        }
                        .disabled(!experiment.canEdit)
                        .hoverHelp("Keeps every number shown here and lets you change any of them. The app then calls it your version of this material, with the original source still shown.")
                    } else {
                        if part.support == .fixed {
                            Text("A fixed support never bends, so it springs back only.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Picker("How it behaves", selection: Binding(get: { part.plasticity.response },
                                                                         set: { response in experiment.updatePart(part.id) {
                                $0.plasticity = Self.typedPlasticity(response, from: $0.plasticity, young: $0.material.young)
                            } })) {
                                Text("Springs back (elastic)").tag(CouponResponse.elastic)
                                Text("Metal: bends for good (J2 plasticity)").tag(CouponResponse.elastoplastic)
                            }
                            .disabled(!experiment.canEdit)
                            .settingInfo("How it behaves")
                        }
                        if let provenance = part.material.provenance, provenance.isCustom,
                           let original = MaterialProfile.libraryProfile(for: provenance) {
                            Text("Started from \(original.plainName). Numbers you have not changed are still the Library's.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            DisclosureGroup("Original source") {
                                Link(original.provenance.sourceName, destination: original.provenance.source)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.caption)
                        }
                        if part.bondedLayer != nil {
                            Text("These are the first layer's numbers. Each bonded layer below has its own.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        typedMaterialFields(part.material) { material in
                            experiment.updatePart(part.id) { $0.material = material; $0.alignLayerFracture() }
                        }
                        if part.plasticity.response == .elastoplastic {
                            typedPlasticityFields(part.plasticity, young: part.material.young) { plasticity in
                                experiment.updatePart(part.id) { $0.plasticity = plasticity }
                            }
                        }
                    }
                }.padding(.top, 7)
            }
            DisclosureGroup(isExpanded: $crackSettings) {
                crackSection(part).padding(.top, 7)
            } label: {
                Text("Cracking · " + (part.fracture == nil ? (part.fractureUnavailableReason == nil ? "off" : "not available") : "on"))
            }
            DisclosureGroup(isExpanded: $chargeBodySettings) {
                chargeBodyControls(part).padding(.top, 7)
            } label: {
                Text("Burns away as a charge · " + (part.charge.flatMap { PocketFill(id: $0.fill)?.displayName } ?? "off"))
            }
            if part.shape == .block {
                DisclosureGroup(isExpanded: $layerSettings) {
                    bondedLayerEditor(part).padding(.top, 7)
                } label: {
                    Text("Glued-on layers · " + (part.bondedLayer == nil ? "none" : part.bondedLayer?.third == nil ? "2 materials" : "3 materials"))
                }
            }
            gaugeEditor(part)
        }
    }



    // MARK: Plain-words material helpers (Joseph, 2026-11-25: layman's term first, technical term in brackets)

    /// A menu of every Library material by its everyday name.
    private func libraryMenu(_ title: String, choose: @escaping (MaterialProfile) -> Void) -> some View {
        Menu(title) {
            ForEach(MaterialProfile.Group.allCases, id: \.self) { group in
                Section(group.rawValue) {
                    ForEach(MaterialProfile.library.filter { $0.group == group }.sorted { $0.plainName < $1.plainName }) { profile in
                        Button(profile.plainName) { choose(profile) }
                    }
                }
            }
        }
    }

    /// Stiffness, weight and sideways squish for a material whose numbers the user types, with real ranges.
    private func typedMaterialFields(_ material: ImpactPhysics.Material,
                                     set: @escaping (ImpactPhysics.Material) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 7) {
                GridRow {
                    numeric("Stiffness · Young's modulus (GPa)", value: material.young, range: ImpactPhysics.Material.assemblyYoungRange, scale: 1e-9) { value in
                        var next = material; next.young = value; set(next)
                    }
                    numeric("Weight per size · density (kg/m³)", value: material.density, range: ImpactPhysics.Material.assemblyDensityRange, scale: 1) { value in
                        var next = material; next.density = value; set(next)
                    }
                }
                GridRow {
                    numeric("Squish sideways · Poisson's ratio", value: material.poisson, range: ImpactPhysics.Material.assemblyPoissonRange, scale: 1) { value in
                        var next = material; next.poisson = value; set(next)
                    }
                }
            }
            Text("For scale. Stiffness: rubber 0.003 · wood 12 · aluminium 69 · steel 200 · diamond about 1,050 GPa. Weight: water 1000 · aluminium 2700 · steel 7850 kg/m³. Squish sideways: cork 0 · metals 0.3 · rubber 0.48.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "Bends for good at" and "Takes after a big bend" for a typed metal, stored as a two-point flow table.
    private func typedPlasticityFields(_ plasticity: ImpactPlasticity, young: Double,
                                       set: @escaping (ImpactPlasticity) -> Void) -> some View {
        let points = Self.typedFlow(plasticity, young: young)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                numeric("Bends for good at · yield strength (MPa)", value: points.yield, range: 0.001e6...20_000e6, scale: 1e-6) { value in
                    set(Self.flowPlasticity(yield: value, later: max(value, points.later)))
                }
                numeric("Takes after a big bend · flow stress (MPa)", value: points.later, range: 0.001e6...20_000e6, scale: 1e-6) { value in
                    set(Self.flowPlasticity(yield: points.yield, later: max(points.yield, value)))
                }
            }
            Text("For scale, bends for good at: copper 69 · aluminium 276 · steel 250 · titanium 890 MPa.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Yield and the stress at 12% plastic strain, read from a flow table or from the old fraction-of-stiffness settings.
    static func typedFlow(_ plasticity: ImpactPlasticity, young: Double) -> (yield: Double, later: Double) {
        if let table = plasticity.table {
            return (table.points[0].stress, table.flowStress(at: 0.12))
        }
        let yield = young * plasticity.yieldFraction
        return (yield, yield + 0.12 * young * plasticity.hardeningFraction)
    }

    static func flowPlasticity(yield: Double, later: Double) -> ImpactPlasticity {
        var plasticity = ImpactPlasticity(response: .elastoplastic)
        plasticity.table = HardeningTable(points: [HardeningPoint(strain: 0, stress: yield),
                                                  HardeningPoint(strain: 0.12, stress: later)])
        return plasticity
    }

    /// Switching a typed material between springing back and bending for good. A new metal starts at 0.4% of its
    /// stiffness (about where structural metals start to bend for good), rising 30% by a 12% bend; the user changes both.
    static func typedPlasticity(_ response: CouponResponse, from plasticity: ImpactPlasticity, young: Double) -> ImpactPlasticity {
        guard response == .elastoplastic else { var next = plasticity; next.response = .elastic; return next }
        if plasticity.table != nil { var next = plasticity; next.response = .elastoplastic; return next }
        let yield = min(20_000e6, max(0.001e6, 0.004 * young))
        return flowPlasticity(yield: yield, later: 1.3 * yield)
    }

    /// Whether and how this body can crack, in plain words.
    @ViewBuilder
    private func crackSection(_ part: AssemblyPart) -> some View {
        if let reason = part.fractureUnavailableReason {
            Text("Cannot crack: \(reason)")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 7) {
                Toggle("Can crack (the material itself)", isOn: Binding(get: { part.fracture != nil }, set: { enabled in
                    experiment.updatePart(part.id) {
                        if enabled {
                            if let profile = MaterialProfile.libraryProfile(for: $0.material.provenance) {
                                $0.fracture = AssemblyPart.startingFracture(for: profile)
                            } else {
                                $0.fracture = AssemblyPart.customStartingFracture(young: $0.material.young)
                            }
                        } else {
                            $0.fracture = nil
                        }
                        $0.alignLayerFracture(fillMissing: enabled)
                    }
                })).toggleStyle(.checkbox).disabled(!experiment.canEdit).settingInfo("Can crack")
                if part.fracture == nil {
                    Text("Off: this body never cracks.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let fracture = part.fracture { fractureControls(part, fracture) }
            }
        }
    }


    /// Above the run length: whether and when bodies will touch, and how long the run goes on after that.
    @ViewBuilder
    private func contactTimingNote() -> some View {
        if experiment.canEdit, experiment.scene.parts.count > 1 {
            let duration = experiment.scene.duration
            let parts = experiment.scene.parts
            VStack(alignment: .leading, spacing: 4) {
                if let first = experiment.contactForecasts.first {
                    let names = "\(parts[first.first].name) and \(parts[first.second].name)"
                    let suggested = min(AssemblyScene.durationRange.upperBound,
                                        max(AssemblyScene.durationRange.lowerBound, first.time + first.suggestedAfter))
                    if first.time < duration {
                        Label("\(names) first touch at about \(Self.milliseconds(first.time)). The run goes on \(Self.milliseconds(duration - first.time)) after that.",
                              systemImage: "clock")
                            .font(.caption).fixedSize(horizontal: false, vertical: true)
                        if duration - first.time < 0.5 * first.suggestedAfter {
                            Text("That may be too short to see much happen after they touch.")
                                .font(.caption).foregroundStyle(assemblyAmber)
                            Button("Run \(Self.milliseconds(suggested - first.time)) past the touch") { experiment.edit("Set Run Length") { $0.duration = suggested } }
                                .disabled(!experiment.canEdit)
                        }
                    } else {
                        Label("The run ends before anything touches. \(names) would first touch at about \(Self.milliseconds(first.time)).",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(assemblyAmber).fixedSize(horizontal: false, vertical: true)
                        Button("Make the run long enough (\(Self.milliseconds(suggested)))") { experiment.edit("Set Run Length") { $0.duration = suggested } }
                            .disabled(!experiment.canEdit)
                    }
                } else if (experiment.scene.gravity ?? 0) > 0 {
                    Label("Nothing is moving toward anything else at the start. With gravity on, bodies may still fall onto each other.", systemImage: "clock")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                } else {
                    Label("Nothing is moving toward anything else, so no bodies will touch.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(assemblyAmber).fixedSize(horizontal: false, vertical: true)
                }
                Text("Worked out from the starting speeds in straight lines. Gravity, springs and bending are not counted.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    static func milliseconds(_ seconds: Double) -> String {
        String(format: "%.3g ms", seconds * 1000)
    }

    @ViewBuilder
    private func fractureControls(_ part: AssemblyPart, _ fracture: MaterialFractureSettings) -> some View {
        let young = part.material.young
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                // Strength is shown and entered in real units (MPa = 10⁶ Pa). Legacy scenes
                // show their fraction-of-E strength converted; the saved value only changes
                // when the user types a new strength.
                numeric("Crack starts at · tensile strength (MPa)", value: fracture.resolvedStrength(young: young),
                        range: MaterialFractureSettings.absoluteStrengthRange, scale: 1e-6) { value in
                    experiment.updatePart(part.id) { $0.fracture?.strength = value }
                }
                numeric("Crack resistance · fracture energy (J/m²)", value: fracture.energy,
                        range: MaterialFractureSettings.absoluteEnergyRange, scale: 1) { value in
                    experiment.updatePart(part.id) {
                        // Writing the strength in pascals lifts the old 50 J/m² cap; the same strength replays identically.
                        guard var next = $0.fracture else { return }
                        next.strength = next.resolvedStrength(young: young)
                        next.energy = value
                        next.energySource = nil
                        $0.fracture = next
                    }
                }
            }
            CrackScale()
            if fracture.energySource == nil, MaterialProfile.libraryProfile(for: part.material.provenance)?.defaultFracture == nil,
               part.material.provenance != nil {
                Text("No measured crack numbers were found for this material, so the app filled in a starting guess: Crack starts at is the metal's highest strengthening value, and Crack resistance is a 1,000 J/m² placeholder. Neither is measured. Change them to try what you want.")
                    .font(.caption).foregroundStyle(assemblyAmber).fixedSize(horizontal: false, vertical: true)
            }
            if let source = fracture.energySource {
                Label("From a handbook, not tested in this app. \(source.caution)", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(assemblyAmber).fixedSize(horizontal: false, vertical: true)
                DisclosureGroup("Source") {
                    Text(source.citation).font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.font(.caption)
            }
            if part.shape == .block {
                Picker("Triangle pattern inside", selection: Binding(get: { fracture.pattern }, set: { pattern in
                    experiment.updatePart(part.id) { $0.fracture?.meshPattern = pattern }
                })) {
                    ForEach(MaterialFractureSettings.MeshPattern.allCases, id: \.self) {
                        Text($0 == .aligned ? "Aligned (normal)" : "Staggered").tag($0)
                    }
                }
                .disabled(!experiment.canEdit)
                .hoverHelp("Which way the triangles inside the block lean. Cracks can only run along triangle edges.")
                .settingInfo("Triangle pattern inside")
            }
            let resolution = part.refinement ?? experiment.scene.resolution
            Text(resolution.rawValue <= 3
                 ? "Coarse mesh: crack paths and flying pieces are only a rough picture."
                 : "Cracking is experimental. Before trusting the numbers, check that a finer mesh gives about the same result.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func materialDescription(_ part: AssemblyPart) -> String {
        if let layer = part.bondedLayer {
            return layer.third == nil ? "Two bonded layers" : "Three bonded layers"
        }
        if let provenance = part.material.provenance {
            return MaterialProfile.libraryProfile(for: provenance).map { provenance.isCustom ? provenance.name : $0.plainName } ?? provenance.name
        }
        if AssemblyMaterialProfile.allCases.contains(where: {
            $0.response == part.plasticity.response && $0.material == part.material
        }) {
            return "Old soft demo material"
        }
        return part.plasticity.response == .elastoplastic ? "Your own metal" : "Your own springy material"
    }

    // MARK: Outline geometry

    @ViewBuilder private func outlineEditor(_ part: AssemblyPart) -> some View {
        if part.shape == .outline, let outline = part.outline {
            VStack(alignment: .leading, spacing: 7) {
                Text("Outline · \(outline.outer.count) points\(outline.holes.isEmpty ? "" : " · \(outline.holes.count) hole\(outline.holes.count == 1 ? "" : "s")")")
                    .font(.subheadline.weight(.semibold))
                HStack {
                    if experiment.editingOutline == part.id {
                        Button("Done Editing Points", systemImage: "checkmark") { experiment.endPointEditing() }
                    } else {
                        Button("Edit Points on Canvas", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                            experiment.beginPointEditing(part.id)
                        }
                    }
                }
                .controlSize(.small)
                Text("Drag points on the canvas, add a point from an edge's small circle, Option-click to delete. Cut and Join (Arrange menu, two bodies selected) make notches, holes and combined shapes. Coordinates are in mm in the body's own frame, measured from its centre.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HollowBodyControls(experiment: experiment, part: part)
                if !outline.holes.isEmpty {
                    Toggle("Sealed cavity fill", isOn: Binding(get: { part.gasPocket?.enabled == true }, set: { on in
                        experiment.updatePart(part.id, action: on ? "Add Cavity Fill" : "Remove Cavity Fill") { $0.gasPocket = on ? GasPocket() : nil }
                    }))
                    .toggleStyle(.checkbox).disabled(!experiment.canEdit)
                    .hoverHelp("Fills the first hole with sealed air at room pressure. Squeezing or heating the body changes the pressure, and the pressure pushes back on the wall. Needs a free (not fixed) body. Choose a fill below for a reactive cavity, or leave it as air only.")
                    if part.gasPocket?.enabled == true {
                        if part.gasPocket?.release == nil, part.gasPocket?.pressure == GasPocket.ambientPressure {
                            Text("Air only (inert): sealed at 1 atmosphere. Gas options are under Simulation settings, Experimental.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        chargeControls(part)
                    }
                } else {
                    chargeButton(part)
                    Text("Or cut a hole in this body yourself (Cut in the Arrange menu), then tick the sealed cavity fill box here.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                DisclosureGroup("Points (mm)", isExpanded: $outlinePoints) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(outline.region.rings.enumerated()), id: \.offset) { r, ring in
                            Text(r == 0 ? "Outer boundary" : "Hole \(r)").font(.caption.weight(.semibold)).padding(.top, 3)
                            ForEach(ring.indices, id: \.self) { i in
                                HStack(spacing: 4) {
                                    Text("\(i + 1)").font(.caption.monospacedDigit()).frame(width: 22, alignment: .trailing)
                                    pointField("x", ring[i].x) { value in movePoint(part, ring: r, index: i, x: value) }
                                    pointField("y", ring[i].y) { value in movePoint(part, ring: r, index: i, y: value) }
                                    Button("Delete point", systemImage: "minus.circle") { deletePoint(part, ring: r, index: i) }
                                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                                        .disabled(!experiment.canEdit || ring.count <= 3)
                                }
                            }
                            if r > 0 {
                                Button("Remove Hole \(r)", systemImage: "trash") {
                                    var region = outline.region
                                    region.holes.remove(at: r - 1)
                                    experiment.reshape(part.id, to: region, action: "Remove Hole")
                                }.controlSize(.small).disabled(!experiment.canEdit)
                            }
                        }
                    }
                }.font(.caption)
            }
            .disabled(!experiment.canEdit)
            .padding(.top, 4)
        } else if part.shape != .outline {
            VStack(alignment: .leading, spacing: 4) {
                chargeButton(part)
                Button("Convert to Outline", systemImage: "pentagon") { experiment.convertToOutline(part.id) }
                    .controlSize(.small)
                    .disabled(!experiment.canEdit || part.bondedLayer != nil)
                Text(part.bondedLayer != nil
                     ? "A glued-layer block cannot become ONE outline yet, because one outline holds one material. Use \u{201C}Turn each layer into its own outline body\u{201D} under Glued-on layers: each layer keeps its material."
                     : "Turns this body into an editable outline with the same shape. The mesh is regenerated, so results will differ slightly from the structured mesh; pin a result first to compare.\(part.fracture?.meshPattern != nil ? " Material fracture stays on; the staggered interior mesh setting is dropped, because the outline has its own mesh." : "")")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder private func outlineMeshControls(_ part: AssemblyPart) -> some View {
        let mesh = part.refinement ?? experiment.scene.resolution
        if let outline = part.outline {
            Toggle("Set this body's mesh size", isOn: Binding(get: { outline.meshSize != nil }, set: { custom in
                experiment.setMeshSize(part.id, custom ? outline.edgeLength(resolution: mesh) : nil)
            })).toggleStyle(.checkbox).disabled(!experiment.canEdit).settingInfo("Set this body's mesh size")
            if let size = outline.meshSize {
                numeric("Target triangle edge (mm)", value: size, range: BodyOutline.meshSizeRange, scale: 1000) { value in
                    experiment.setMeshSize(part.id, value)
                }
            } else {
                Text(String(format: "Target edge %.3g mm, from the body mesh (12 mm ÷ n on the ×n mesh, about the same cost as a structured body).", outline.edgeLength(resolution: mesh) * 1000))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let (quality, notes) = part.outlineQuality(resolution: mesh) {
                Text(String(format: "Generated mesh: %d triangles · smallest angle %.1f° · smallest altitude %.3g mm (sets the time step)",
                            quality.triangles, quality.minimumAngle, quality.smallestAltitude * 1000))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(notes, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }

    /// One click: a small round hole in the middle of the body, a sealed gas pocket in it, and an energetic fill that is set
    /// off by a hard hit. The body becomes an outline first if it is a block or a round body.
    @ViewBuilder private func chargeButton(_ part: AssemblyPart) -> some View {
        Button("Add Cavity Fill", systemImage: "bolt.circle") { addCharge(part.id) }
            .controlSize(.small)
            .disabled(!experiment.canEdit || part.bondedLayer != nil || part.support?.isFixture == true || part.gasPocket != nil)
            .hoverHelp("Makes a small cavity in the middle of this body and puts a reactive fill in it (a sustained gas push, 5% of the cavity) that sets off when hit hard. Change the fill, what sets it off and the cavity afterwards. Needs a free (not fixed) body.")
    }

    private func addCharge(_ id: UUID) {
        if experiment.scene.parts.first(where: { $0.id == id })?.shape != .outline { experiment.convertToOutline(id) }
        guard let part = experiment.scene.parts.first(where: { $0.id == id }), part.shape == .outline,
              var region = part.outline?.region else { return }
        if region.holes.isEmpty {
            let xs = region.outer.map(\.x), ys = region.outer.map(\.y)
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return }
            let radius = 0.2 * min(x1 - x0, y1 - y0)
            let middle = GeoPoint((x0 + x1) / 2, (y0 + y1) / 2)
            region.holes = [(0..<24).map { k -> GeoPoint in
                let a = 2 * Double.pi * Double(k) / 24
                return middle + GeoPoint(radius * cos(a), radius * sin(a))
            }]
            experiment.reshape(id, to: region, action: "Add Cavity")
        }
        guard experiment.scene.parts.first(where: { $0.id == id })?.outline?.holes.isEmpty == false else { return }
        experiment.updatePart(id, action: "Add Cavity Fill") { p in
            var pocket = GasPocket()
            pocket.release = GasPocket.Release(fill: "slow-propellant", trigger: .shock)
            p.gasPocket = pocket
        }
    }

    /// "Preset values" when every number is still the fill's own preset (for the chosen trigger and share), else "Edited values".
    private static func presetNote(_ release: GasPocket.Release) -> String {
        guard let fill = release.fill, let preset = GasPocket.Release(fill: fill, trigger: release.trigger, fillFraction: release.fillFraction) else {
            return "Custom values."
        }
        return preset == release ? "Preset values for this fill." : "Edited values: switching fill resets them to that fill's preset."
    }

    /// A temperature box in degrees Celsius that stores kelvin.
    private func celsiusField(_ label: String, kelvin: Double, set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, value: Binding(get: { kelvin - 273.15 }, set: { c in
                if c.isFinite { set(min(9_700, max(-272, c)) + 273.15) }
            }), format: .number.precision(.fractionLength(0...1)))
            .labelsHidden().textFieldStyle(.roundedBorder).monospacedDigit().frame(width: 90)
            .disabled(!experiment.canEdit)
            .hoverHelp("Temperature in °C at which the gas in the cavity, or the heat-tracking metal wall around it, sets the fill off. Press Return to apply.")
        }
    }

    /// An energetic fill for the gas pocket and what sets it off. Energy and density come from the materials sheet; the gas
    /// numbers and the heat and hard-hit thresholds are labelled typical values (no scene file needed).
    @ViewBuilder private func chargeControls(_ part: AssemblyPart) -> some View {
        let release = part.gasPocket?.release
        VStack(alignment: .leading, spacing: 6) {
            Picker("Fill", selection: Binding(get: { release?.fill ?? "" }, set: { id in
                experiment.updatePart(part.id, action: id.isEmpty ? "Remove Fill" : "Set Fill") { p in
                    guard var pocket = p.gasPocket else { return }
                    if id.isEmpty {
                        pocket.release = nil
                    } else {
                        pocket.release = GasPocket.Release(fill: id, trigger: pocket.release?.trigger ?? .time,
                                                           fillFraction: pocket.release?.fillFraction ?? 0.05)
                    }
                    p.gasPocket = pocket
                }
            })) {
                Text("Air only (inert)").tag("")
                ForEach(PocketFill.categories, id: \.record.id) { Text($0.displayName).tag($0.record.id) }
                // A scene saved with one of the older named rows keeps showing it until a category is picked.
                if let old = release?.fill, PocketFill(id: old)?.isCategory == false, let fill = PocketFill(id: old) {
                    Text(fill.displayName).tag(old)
                }
            }
            .disabled(!experiment.canEdit)
            .hoverHelp("What sits in the cavity besides air. A reactive fill stores energy and gives it up once it is set off, as hot gas. Engineering jobs only: a block split from inside, a pressure vessel, a battery pack running hot. Picking another fill resets its numbers to that fill's preset.")
            .settingInfo("Fill")
            if let release {
                Picker("Set off", selection: Binding(get: { release.trigger }, set: { trigger in
                    experiment.updatePart(part.id, action: "Change Trigger") { $0.gasPocket?.release?.setTrigger(trigger) }
                })) {
                    Text("At a set time").tag(GasPocket.Trigger.time)
                    Text("When it gets hot").tag(GasPocket.Trigger.temperature)
                    Text("When hit hard").tag(GasPocket.Trigger.shock)
                    Text("When the wall is stressed").tag(GasPocket.Trigger.wallStress)
                    Text("When a nearby cavity goes off").tag(GasPocket.Trigger.neighbor)
                }
                .disabled(!experiment.canEdit)
                .settingInfo("Set off")
                .hoverHelp("At a set time: starts after the delay you type (0 starts it at once). When it gets hot: starts once the gas in the hole, or the wall around it for a metal that tracks heat, reaches the temperature. Squeezing the gas hard heats it. When hit hard: starts once the pressure in the wall around the hole reaches the number. When the wall is stressed: starts once the wall's equivalent stress reaches the number. When a nearby cavity goes off: starts once another cavity fill within the distance has gone off and the signal (about 3 km/s, a typical value) has crossed the gap.")
                Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 7) {
                    GridRow {
                        switch release.trigger {
                        case .time:
                            numeric("Delay (µs)", value: release.triggerValue, range: 0...1000, scale: 1e6) { v in
                                experiment.updatePart(part.id, action: "Change Trigger Value") { $0.gasPocket?.release?.triggerValue = v }
                            }
                        case .temperature:
                            celsiusField("Sets off at (°C)", kelvin: release.triggerValue) { v in
                                experiment.updatePart(part.id, action: "Change Trigger Value") { $0.gasPocket?.release?.triggerValue = v }
                            }
                        case .shock:
                            numeric("Sets off at pressure (GPa)", value: release.triggerValue, range: 1e6...1e11, scale: 1e-9) { v in
                                experiment.updatePart(part.id, action: "Change Trigger Value") { $0.gasPocket?.release?.triggerValue = v }
                            }
                        case .neighbor:
                            numeric("Reaches cavities within (cm)", value: release.triggerValue, range: 0.001...1, scale: 100) { v in
                                experiment.updatePart(part.id, action: "Change Trigger Value") { $0.gasPocket?.release?.triggerValue = v }
                            }
                        case .wallStress:
                            numeric("Sets off at stress (MPa)", value: release.triggerValue, range: 1e5...1e10, scale: 1e-6) { v in
                                experiment.updatePart(part.id, action: "Change Trigger Value") { $0.gasPocket?.release?.triggerValue = v }
                            }
                        }
                        numeric("Burns over (µs)", value: release.duration, range: 1e-7...1, scale: 1e6) { v in
                            experiment.updatePart(part.id, action: "Change Burn Time") { $0.gasPocket?.release?.duration = v }
                        }.settingInfo("Burns over")
                    }
                    GridRow {
                        numeric("Energy stored (MJ per kg)", value: release.energyPerKilogram, range: 0...1e9, scale: 1e-6) { v in
                            experiment.updatePart(part.id, action: "Change Stored Energy") { $0.gasPocket?.release?.energyPerKilogram = v }
                        }.settingInfo("Energy stored")
                        numeric("Gas made (mol per kg)", value: release.gasPerKilogram, range: 0...1000, scale: 1) { v in
                            experiment.updatePart(part.id, action: "Change Gas Made") { $0.gasPocket?.release?.gasPerKilogram = v }
                        }.settingInfo("Gas made")
                    }
                    GridRow {
                        numeric("Energy into gas (%)", value: release.gasShare, range: 0...1, scale: 100) { v in
                            experiment.updatePart(part.id, action: "Change Gas Share") { $0.gasPocket?.release?.gasShare = v }
                        }.settingInfo("Energy into gas")
                        numeric("Share of cavity filled (%)", value: release.fillFraction, range: 0.001...1, scale: 100) { v in
                            experiment.updatePart(part.id, action: "Change Fill Share") { $0.gasPocket?.release?.fillFraction = v }
                        }.settingInfo("Share of cavity filled")
                    }
                    GridRow {
                        numeric("Fill density (kg/m³)", value: release.fillDensity, range: 0...30000, scale: 1) { v in
                            experiment.updatePart(part.id, action: "Change Fill Density") { $0.gasPocket?.release?.fillDensity = v }
                        }.settingInfo("Fill density")
                    }
                }
                let timing = ReactionTiming.plan(release, runLength: experiment.scene.duration)
                Label(timing.text, systemImage: timing.warning ? "exclamationmark.triangle" : "clock")
                    .font(.caption).foregroundStyle(timing.warning ? assemblyAmber : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(Self.presetNote(release))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("\(release.fillDescription). Set off \(release.triggerDescription).")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if release.trigger == .temperature && !experiment.scene.heatSofteningOn {
                    Text("Only the gas in the hole counts for this trigger. The wall's own temperature is tracked for metals once Heat softening is on in Simulation settings.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Text("All fills use the same simple model: an even-pressure ideal gas released at a steady rate (γ = 1.4). The stored energy is booked in full, but the part that does not go into the gas is kept in the energy balance only: it does not heat, soften or melt the wall. Preset numbers and set-off thresholds are typical values, not checked against a source. Setting off is a simple threshold, not a reaction model.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A body made of an energetic fill: once set off it burns away into flowing gas that pushes every body.
    @ViewBuilder private func chargeBodyControls(_ part: AssemblyPart) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("This body is a charge", isOn: Binding(get: { part.charge != nil }, set: { on in
                experiment.updatePart(part.id, action: on ? "Make Charge" : "Remove Charge") { p in
                    if on {
                        let charge = ChargeBody(fill: "slow-propellant", trigger: .time, triggerValue: 0)
                        p.charge = charge
                        p.fracture = nil
                        p.gasPocket = nil
                        Self.setChargeMaterial(&p, fill: charge.fill)
                    } else {
                        p.charge = nil
                    }
                }
            }))
            .toggleStyle(.checkbox)
            .disabled(!experiment.canEdit || part.support?.isFixture == true || part.bondedLayer != nil)
            .hoverHelp("The whole body is made of a reactive fill. Once set off it burns away like candle wax (slow kinds eat in from every surface, the fast kind sweeps straight across) and turns into hot gas that flows around and pushes every other body, which can crack and bend as usual. For engineering jobs: splitting rock or ice, pushing a plate. Its stiffness is a typical guess.")
            if let charge = part.charge {
                Picker("Kind", selection: Binding(get: { charge.fill }, set: { id in
                    experiment.updatePart(part.id, action: "Change Charge Kind") { p in
                        guard var c = p.charge else { return }
                        c.fill = id
                        c.frontSpeed = nil
                        if c.trigger != .time, let v = GasPocket.Release.typicalTriggerValue(c.trigger, fill: id) { c.triggerValue = v }
                        p.charge = c
                        Self.setChargeMaterial(&p, fill: id)
                    }
                })) {
                    ForEach(PocketFill.categories, id: \.record.id) { Text($0.displayName).tag($0.record.id) }
                }
                .disabled(!experiment.canEdit)
                .hoverHelp("What the charge is made of. Each kind sets the energy it stores, the gas it makes, its density and how fast it burns. Picking a kind resets the burn speed and density to that kind's typical values.")
                Picker("Set off", selection: Binding(get: { charge.trigger }, set: { trigger in
                    experiment.updatePart(part.id, action: "Change Trigger") { p in
                        guard var c = p.charge else { return }
                        c.trigger = trigger
                        c.triggerValue = GasPocket.Release.typicalTriggerValue(trigger, fill: c.fill) ?? 0
                        p.charge = c
                    }
                })) {
                    Text("At a set time").tag(GasPocket.Trigger.time)
                    Text("When hot gas reaches it").tag(GasPocket.Trigger.temperature)
                    Text("When hit hard").tag(GasPocket.Trigger.shock)
                    Text("When a nearby charge goes off").tag(GasPocket.Trigger.neighbor)
                }
                .disabled(!experiment.canEdit)
                .hoverHelp("At a set time: starts after the delay (0 starts it at once). When hot gas reaches it: starts once gas touching it reaches the temperature (heat from rubbing or from a hot body is not passed in yet). When hit hard: starts once the pressure inside it reaches the number. When a nearby charge goes off: starts once another charge or cavity fill within the distance has gone off and the signal (about 3 km/s, typical) has crossed the gap.")
                Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 7) {
                    GridRow {
                        switch charge.trigger {
                        case .time, .wallStress:
                            numeric("Delay (µs)", value: charge.triggerValue, range: 0...1000, scale: 1e6) { v in
                                experiment.updatePart(part.id, action: "Change Trigger Value") { $0.charge?.triggerValue = v }
                            }
                        case .temperature:
                            celsiusField("Sets off at (°C)", kelvin: charge.triggerValue) { v in
                                experiment.updatePart(part.id, action: "Change Trigger Value") { $0.charge?.triggerValue = v }
                            }
                        case .shock:
                            numeric("Sets off at pressure (GPa)", value: charge.triggerValue, range: 1e6...1e11, scale: 1e-9) { v in
                                experiment.updatePart(part.id, action: "Change Trigger Value") { $0.charge?.triggerValue = v }
                            }
                        case .neighbor:
                            numeric("Reaches charges within (cm)", value: charge.triggerValue, range: 0.001...1, scale: 100) { v in
                                experiment.updatePart(part.id, action: "Change Trigger Value") { $0.charge?.triggerValue = v }
                            }
                        }
                        numeric("Burn speed (m/s)", value: charge.speed ?? 10, range: 0.01...10_000, scale: 1) { v in
                            experiment.updatePart(part.id, action: "Change Burn Speed") { $0.charge?.frontSpeed = v }
                        }
                        .hoverHelp("How fast the burning edge moves into the charge. The fast kind's 4,000 m/s is a large charge's typical speed; the slower kinds are sped up on purpose so a centimetre-sized charge burns within a run (real ones take seconds). Slow kinds also burn faster under gas pressure, up to 10 times (a typical rule, unchecked).")
                    }
                }
                if let fill = PocketFill(id: charge.fill) {
                    Text(String(format: "%@: %.1f MJ per kg stored, %.0f%% of it into the gas, %.0f kg/m³. Typical values for the kind, not checked against a source.",
                                fill.displayName, (fill.energyPerKilogram ?? 0) / 1e6, 100 * fill.gasShare, fill.density ?? part.material.density))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Text("How it is worked out: the burning edge follows the burn speed; what it passes leaves the solid as hot gas (its mass, motion and energy go into the gas), and the gas flows and pushes every body. Simplified: a flat slice, so gas cannot escape out of the page and stays at pressure longer than in a real block; an ideal gas, which is softer than real burnt gas at the charge's own density. Once set off the charge no longer touches other bodies.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A charge body's material: the kind's density and a typical stiffness for a firm polymer-bound solid (5 GPa, a guess).
    private static func setChargeMaterial(_ p: inout AssemblyPart, fill: String) {
        var m = ImpactPhysics.Material(young: 5e9, density: PocketFill(id: fill)?.density ?? 1600, poisson: 0.3)
        m.provenance = nil
        p.material = m
    }

    private func pointField(_ label: String, _ value: Double, set: @escaping (Double) -> Void) -> some View {
        TextField(label, value: Binding(get: { value * 1000 }, set: { newValue in
            if newValue.isFinite { set(newValue / 1000) }
        }), format: .number.precision(.fractionLength(0...3)))
        .labelsHidden().textFieldStyle(.roundedBorder).monospacedDigit().frame(width: 78)
        .hoverHelp("\(label) in mm, body frame. Press Return to apply.")
    }

    private func movePoint(_ part: AssemblyPart, ring: Int, index: Int, x: Double? = nil, y: Double? = nil) {
        guard var region = part.outline?.region else { return }
        var points = region.rings[ring]
        if let x { points[index].x = x }
        if let y { points[index].y = y }
        if ring == 0 { region.outer = points } else { region.holes[ring - 1] = points }
        experiment.reshape(part.id, to: region, action: "Move Outline Point")
    }

    private func deletePoint(_ part: AssemblyPart, ring: Int, index: Int) {
        guard var region = part.outline?.region else { return }
        var points = region.rings[ring]
        guard points.count > 3 else { return }
        points.remove(at: index)
        if ring == 0 { region.outer = points } else { region.holes[ring - 1] = points }
        experiment.reshape(part.id, to: region, action: "Delete Outline Point")
    }

    private func notchEditor(_ part: AssemblyPart) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Toggle("V-notch on local bottom edge", isOn: Binding(get: { part.notch != nil }, set: { enabled in
                experiment.updatePart(part.id) { $0.notch = enabled ? AssemblyPart.Notch() : nil }
            })).toggleStyle(.checkbox)
            Text("A triangular cut into the body's local bottom edge. It concentrates stress so yielding, or a crack when Material fracture is on, starts there. It is geometry only: not a crack and not a fracture model.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let notch = part.notch {
                Text("Offset and width are % of the body width (offset from the centre); depth is % of the body height.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    numeric("Offset (% width)", value: notch.centerFraction, range: -0.30...0.30, scale: 100) { value in
                        experiment.updatePart(part.id) { $0.notch?.centerFraction = value }
                    }
                    numeric("Width (%)", value: notch.widthFraction, range: 0.12...0.36, scale: 100) { value in
                        experiment.updatePart(part.id) { $0.notch?.widthFraction = value }
                    }
                    numeric("Depth (% height)", value: notch.depthFraction, range: 0.02...0.45, scale: 100) { value in
                        experiment.updatePart(part.id) { $0.notch?.depthFraction = value }
                    }
                }
            }
        }
    }

    private func bondedLayerEditor(_ part: AssemblyPart) -> some View {
        let minimum = AssemblyPart.BondedLayer.minimumFraction
        return VStack(alignment: .leading, spacing: 7) {
            LayerListControls(experiment: experiment, part: part)
            Toggle("Glued-on second material", isOn: Binding(get: { part.bondedLayer != nil }, set: { enabled in
                experiment.updatePart(part.id) {
                    $0.bondedLayer = enabled ? AssemblyPart.BondedLayer.realDefault() : nil
                    $0.alignLayerFracture(fillMissing: true)
                }
            }))
            .toggleStyle(.checkbox)
            .disabled(!experiment.canEdit || part.notch != nil)
            .settingInfo("Glued-on second material")
            Text("Splits this block into two or three materials side by side, glued together. With cracking off the glue never fails. With cracking on, each layer and each glue line has its own crack numbers, so the layers can crack or peel apart (delaminate).")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if part.bondedLayer == nil, part.notch != nil {
                Text("Unavailable here: remove the V-notch first.").font(.caption).foregroundStyle(assemblyAmber)
            }
            if let layer = part.bondedLayer {
                Text("Where each glue line sits, as a percent of the block's width from its left side. To change the block's size, use Local width and Local height under Geometry.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                let firstUpperBound = layer.third.map { $0.interfaceFraction - minimum } ?? 1 - minimum
                numeric("First glue line (% of width from left)", value: layer.interfaceFraction,
                        range: minimum...max(minimum, firstUpperBound), scale: 100) { value in
                    experiment.updatePart(part.id) { $0.bondedLayer?.interfaceFraction = value }
                }
                layerMaterial(.second, part, layer.material) { material in
                    experiment.updatePart(part.id) { $0.bondedLayer?.material = material; $0.alignLayerFracture() }
                }
                layerResponse(part, layer.plasticity, material: layer.material) { plasticity in
                    experiment.updatePart(part.id) { $0.bondedLayer?.plasticity = plasticity }
                }
                if part.fracture == nil {
                    Text("The glue and the layers can only break when “Can crack” is on under Cracking.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if part.fracture != nil {
                    layerCracks("Glue between first and second layer can let go", layer.bond, young: min(part.material.young, layer.material.young),
                                allowFraction: true, fallback: part.suggestedBond(0)) { settings in
                        experiment.updatePart(part.id) { $0.bondedLayer?.bond = settings }
                    }
                    layerCracks("Second layer itself can crack", layer.fracture, young: layer.material.young,
                                allowFraction: layer.material.provenance == nil,
                                fallback: AssemblyPart.defaultLayerFracture(for: layer.material)) { settings in
                        experiment.updatePart(part.id) { $0.bondedLayer?.fracture = settings }
                    }
                }
                Toggle("Glued-on third material", isOn: Binding(get: { layer.third != nil }, set: { enabled in
                    experiment.updatePart(part.id) {
                        let fraction = min(1 - minimum, max(0.75, layer.interfaceFraction + minimum))
                        $0.bondedLayer?.third = enabled ? .realDefault(interfaceFraction: fraction) : nil
                        $0.alignLayerFracture(fillMissing: true)
                    }
                })).toggleStyle(.checkbox)
                    .disabled(!experiment.canEdit || (layer.third == nil && layer.interfaceFraction > 1 - 2 * minimum))
                if let third = layer.third {
                    numeric("Second glue line (% of width from left)", value: third.interfaceFraction,
                            range: min(1 - minimum, layer.interfaceFraction + minimum)...(1 - minimum), scale: 100) { value in
                        experiment.updatePart(part.id) { $0.bondedLayer?.third?.interfaceFraction = value }
                    }
                    layerMaterial(.third, part, third.material) { material in
                        experiment.updatePart(part.id) { $0.bondedLayer?.third?.material = material; $0.alignLayerFracture() }
                    }
                    layerResponse(part, third.plasticity, material: third.material) { plasticity in
                        experiment.updatePart(part.id) { $0.bondedLayer?.third?.plasticity = plasticity }
                    }
                    if part.fracture != nil {
                        layerCracks("Glue between second and third layer can let go", third.bond, young: min(layer.material.young, third.material.young),
                                    allowFraction: true, fallback: part.suggestedBond(1)) { settings in
                            experiment.updatePart(part.id) { $0.bondedLayer?.third?.bond = settings }
                        }
                        layerCracks("Third layer itself can crack", third.fracture, young: third.material.young,
                                    allowFraction: third.material.provenance == nil,
                                    fallback: AssemblyPart.defaultLayerFracture(for: third.material)) { settings in
                            experiment.updatePart(part.id) { $0.bondedLayer?.third?.fracture = settings }
                        }
                    }
                }
            }
        }.padding(.vertical, 4)
    }

    /// Springs back or bends for good, for one bonded layer. A Library metal brings its own flow table.
    private func layerResponse(_ part: AssemblyPart, _ plasticity: ImpactPlasticity?, material: ImpactPhysics.Material,
                               set: @escaping (ImpactPlasticity?) -> Void) -> some View {
        let plastic = plasticity?.response == .elastoplastic
        let profile = MaterialProfile.libraryProfile(for: material.provenance)
        return VStack(alignment: .leading, spacing: 6) {
            if profile?.springsBackOnly == true {
                Text("Springs back to its shape (elastic)").font(.caption)
            } else {
                Picker("How the layer behaves", selection: Binding(get: { plastic ? CouponResponse.elastoplastic : .elastic }, set: { response in
                    guard response == .elastoplastic else { set(nil); return }
                    if let profile, material.provenance?.isCustom == false {
                        var applied = AssemblyPart("layer")
                        profile.apply(to: &applied)
                        set(applied.plasticity)
                    } else {
                        set(Self.typedPlasticity(.elastoplastic, from: plasticity ?? ImpactPlasticity(response: .elastic), young: material.young))
                    }
                })) {
                    Text("Springs back (elastic)").tag(CouponResponse.elastic)
                    Text("Metal: bends for good (J2 plasticity)").tag(CouponResponse.elastoplastic)
                }
                .disabled(!experiment.canEdit || part.support == .fixed)
            }
            if let plasticity, plastic {
                if material.provenance?.isCustom == false, let table = plasticity.table {
                    Text("Bends for good at \(table.points[0].stress / 1e6, specifier: "%.4g") MPa").font(.caption)
                } else {
                    typedPlasticityFields(plasticity, young: material.young) { set($0) }
                }
            }
        }
    }

    /// Crack strength and toughness for one layer or one bond, shown in pascals and J/m².
    private func layerCracks(_ title: String, _ settings: MaterialFractureSettings?, young: Double, allowFraction: Bool,
                             fallback: MaterialFractureSettings? = MaterialFractureSettings(),
                             set: @escaping (MaterialFractureSettings?) -> Void) -> some View {
        let isGlue = title.hasPrefix("Glue")
        return VStack(alignment: .leading, spacing: 6) {
            Toggle(title + (settings == nil ? (isGlue ? " (holds forever)" : " (never cracks)") : ""), isOn: Binding(get: { settings != nil }, set: { enabled in
                set(enabled ? fallback : nil)
            }))
            .toggleStyle(.checkbox)
            .disabled(!experiment.canEdit || (settings == nil && fallback == nil))
            .settingInfo(title)
            if settings == nil && fallback == nil {
                Text("This layer's material has no crack numbers, so it never cracks.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let settings {
                HStack {
                    numeric(isGlue ? "Glue lets go at · bond strength (MPa)" : "Crack starts at · tensile strength (MPa)", value: settings.resolvedStrength(young: young),
                            range: MaterialFractureSettings.absoluteStrengthRange, scale: 1e-6) { value in
                        var next = settings
                        next.strength = value
                        next.energySource = nil
                        set(next)
                    }
                    numeric(isGlue ? "Glue peel resistance · bond fracture energy (J/m²)" : "Crack resistance · fracture energy (J/m²)", value: settings.energy,
                            range: MaterialFractureSettings.absoluteEnergyRange, scale: 1) { value in
                        var next = settings
                        next.strength = settings.resolvedStrength(young: young)
                        next.energy = value
                        next.energySource = nil
                        set(next)
                    }
                }
                if !isGlue { CrackScale() }
                if let source = settings.energySource {
                    Label("From a handbook, not tested in this app. \(source.caution)", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(assemblyAmber).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func assignedMaterial(_ material: ImpactPhysics.Material) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            MaterialNumbers(material: material).font(.caption)
            if let provenance = material.provenance {
                // Provenance stays one click away (IL-12, 2026-12-09): the full condition, evidence and link sit in a
                // collapsed section so routine screens are not crowded with citations.
                DisclosureGroup("Where these numbers come from") {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(provenance.condition)
                        if provenance.isCustom { Text("Your version of a Library material. The source describes the original.") }
                        Text(provenance.evidence)
                        Link(provenance.sourceName, destination: provenance.source)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.font(.caption).foregroundStyle(.secondary)
    }

    private func layerMaterial(_ target: MaterialTarget, _ part: AssemblyPart, _ material: ImpactPhysics.Material,
                               set: @escaping (ImpactPhysics.Material) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                libraryMenu("\(target.rawValue): choose a material") { profile in
                    experiment.updatePart(part.id) { target.apply(profile, to: &$0, elasticOnly: false) }
                }
                Button("Library…") { materialTarget = target }
            }
            .disabled(!experiment.canEdit)
            if let provenance = material.provenance, !provenance.isCustom {
                Text(MaterialProfile.libraryProfile(for: provenance)?.plainName ?? provenance.name).font(.caption.weight(.semibold))
                assignedMaterial(material)
            } else {
                typedMaterialFields(material, set: set)
            }
        }
    }


    private func gaugeEditor(_ part: AssemblyPart) -> some View {
        ForEach(experiment.gauges.filter { $0.body == part.id }) { gauge in
            if let index = experiment.gauges.firstIndex(where: { $0.id == gauge.id }) {
                let value = experiment.displayedGauge(index)
                let fractions = gauge.usesBodyFractions == true
                let unit = fractions ? "% half-size" : "mm"
                let scale = fractions ? 100.0 : 1000.0
                DisclosureGroup {
                    HStack {
                        numeric("Local X (\(unit))", value: gauge.location.x,
                                range: fractions ? -1...1 : -part.size.x/2...part.size.x/2, scale: scale) { x in
                            experiment.updateGauge(gauge.id) { $0.location.x = x }
                        }
                        numeric("Local Y (\(unit))", value: gauge.location.y,
                                range: fractions ? -1...1 : -part.size.y/2...part.size.y/2, scale: scale) { y in
                            experiment.updateGauge(gauge.id) { $0.location.y = y }
                        }
                        Button("Remove gauge", systemImage: "trash") {
                            experiment.edit("Remove Gauge") { $0.gauges?.removeAll { $0.id == gauge.id } }
                        }.labelStyle(.iconOnly).disabled(!experiment.canEdit)
                    }
                    Text("Pressure \(value.pressure / 1000, specifier: "%+.3f") kPa · Strain \(100 * value.strain, specifier: "%+.3f")%")
                        .font(.caption.monospacedDigit())
                } label: {
                    Label(gauge.name, systemImage: "scope")
                }
            }
        }
    }

    /// Starting length, rest length, preload and stiffness in plain words, with a to-scale picture.
    private func springSummary(_ link: AssemblyConnection, start: Double, rest: Double) -> some View {
        let preload = link.preload ?? 0
        let state = preload > 0 ? "starts stretched, pulling the bodies together"
            : preload < 0 ? "starts squeezed, pushing the bodies apart" : "starts relaxed, so it carries no force until the bodies move"
        return VStack(alignment: .leading, spacing: 5) {
            SpringLengthHint(start: start, rest: rest)
            Text("Starting length \(start * 1000, specifier: "%.3g") mm: the distance between the two anchors at time zero, set by where the bodies and anchors are.")
            Text("Rest length \(rest * 1000, specifier: "%.3g") mm: the length at which the spring pulls or pushes with zero force. Rest length = starting length − preload.")
            Text("Preload \(preload * 1000, specifier: "%.3g") mm: the spring \(state). Starting force \(abs(link.stiffness * preload), specifier: "%.3g") N/m, stored energy \(0.5 * link.stiffness * preload * preload, specifier: "%.3g") J/m.")
            Text("Stiffness k \(link.stiffness / 1000, specifier: "%.3g") kN/m²: force = k × (current length − rest length).")
        }
        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func connectionInspector(_ link: AssemblyConnection) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Connection properties").font(.headline)
                Spacer()
                Button("Remove connection", systemImage: "trash") {
                    experiment.edit("Remove Connection") { $0.connections.removeAll { $0.id == link.id } }
                }.labelStyle(.iconOnly).disabled(!experiment.canEdit)
            }
            Picker("Type", selection: Binding(get: { link.kind }, set: { kind in
                experiment.updateConnection(link.id) { $0.kind = kind }
            })) {
                ForEach(AssemblyConnection.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.disabled(!experiment.canEdit)
            Text(link.kind == .spring
                 ? ((link.preload ?? 0) == 0
                    ? "Unloaded spring: its rest length is the starting distance between the anchors, so it carries no force until the bodies move. It transfers tension and compression and never breaks."
                    : "Preloaded spring: it starts stretched or compressed by the preload, so it pushes or pulls from the first instant. It transfers tension and compression and never breaks.")
                 : "Breakable link: starts unloaded, carries tension that softens and drops to zero as the extension reaches the failure extension; the lost energy is counted as fracture. It cannot be preloaded.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 7) {
                GridRow {
                    linkNumber(link.kind == .spring ? "Stiffness k (kN/m²)" : "Stiffness (kN/m²)", link, \.stiffness, 500...250_000, scale: 0.001)
                        .hoverHelp("Force per unit of stretch, per metre of depth (2-D plane strain). Doubling it doubles the force at the same stretch.")
                    if link.kind == .cohesive {
                        linkNumber("Failure extension (mm)", link, \.criticalExtension, 0.0005...0.04, scale: 1000)
                    }
                }
                GridRow {
                    linkNumber("First local X (%)", link, \.firstAnchor.x, -1...1, scale: 100)
                    linkNumber("First local Y (%)", link, \.firstAnchor.y, -1...1, scale: 100)
                }
                GridRow {
                    linkNumber("Second local X (%)", link, \.secondAnchor.x, -1...1, scale: 100)
                    linkNumber("Second local Y (%)", link, \.secondAnchor.y, -1...1, scale: 100)
                }
                GridRow {
                    linkNumber("Link band height (%)", link, \.span, 0...1.9, scale: 50)
                    if link.kind == .spring {
                        numeric("Preload (mm, + stretched)", value: link.preload ?? 0, range: AssemblyConnection.preloadRange, scale: 1000) { value in
                            experiment.updateConnection(link.id, action: "Set Preload") { $0.preload = value == 0 ? nil : value }
                        }
                        .hoverHelp("Positive: the spring starts stretched and pulls the bodies together. Negative: it starts compressed and pushes them apart. 0: unloaded.")
                    }
                }
            }
            if link.kind == .spring, let index = experiment.scene.connections.firstIndex(where: { $0.id == link.id }),
               let lengths = experiment.simulation.linkLengths(index) {
                springSummary(link, start: lengths.start, rest: lengths.rest)
            }
            if let index = experiment.scene.connections.firstIndex(where: { $0.id == link.id }) {
                let readings = experiment.displayedLinks.filter { $0.connection == index }
                let maxLoad = readings.map { abs($0.force) }.max() ?? 0
                let stored = readings.reduce(0) { $0 + $1.storedEnergy }
                let lost = readings.reduce(0) { $0 + $1.fractureDissipation }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Max link load \(maxLoad, specifier: "%.2f") N/m")
                    Text("Stored \(stored, specifier: "%.3f") J/m  ·  Fracture \(lost, specifier: "%.3f") J/m")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(assemblyMint)
            }
            Text("Drag the white end circles on the canvas to move the anchors; the fields above give exact positions as % of the body half-size. Anchors follow the body’s local axes. An anchor in a cavity snaps to the nearest wall. A nonzero band height spreads stiffness across five links.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var runSettings: some View {
        DisclosureGroup("Simulation settings", isExpanded: $simulationSettings) {
            VStack(alignment: .leading, spacing: 9) {
                Picker("Assembly mesh", selection: Binding(get: { experiment.scene.resolution }, set: { resolution in
                    experiment.edit { $0.meshResolution = resolution }
                })) {
                    ForEach(AssemblyScene.Resolution.allCases, id: \.self) { Text($0.label).tag($0) }
                }.disabled(!experiment.canEdit).settingInfo("Assembly mesh")
                Text("This is the mesh for every body that does not set its own. Pick a body to give it its own mesh.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if experiment.scene.parts.contains(where: { $0.refinement != nil }) {
                    Button("Reset All Body Mesh Overrides") {
                        experiment.edit("Reset Mesh Overrides") { scene in
                            for i in scene.parts.indices { scene.parts[i].refinement = nil }
                        }
                    }.disabled(!experiment.canEdit)
                    Text("\(experiment.scene.parts.filter { $0.refinement != nil }.count) bodies use their own mesh and ignore the assembly mesh.")
                        .font(.caption).foregroundStyle(assemblyAmber)
                }
                Text("\(experiment.elementCount) triangles · each calculation step covers \(TimestepDiagnosis.format(experiment.simulation.dt)) (time step)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text(experiment.simulation.timestep.explanation)
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                contactTimingNote()
                numeric("Run length (ms)", value: experiment.scene.duration, range: AssemblyScene.durationRange, scale: 1000) { value in
                    experiment.edit { $0.duration = value }
                }
                Toggle("Smooth out shock waves", isOn: Binding(get: { experiment.scene.bulkViscosity != nil }, set: { on in
                    experiment.edit(on ? "Turn On Bulk Viscosity" : "Turn Off Bulk Viscosity") { $0.bulkViscosity = on ? .standard : nil }
                })).toggleStyle(.checkbox).disabled(!experiment.canEdit).settingInfo("Smooth out shock waves")
                if let warning = experiment.scene.smoothingAdvisory {
                    Label(warning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(assemblyAmber)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let viscosity = experiment.scene.bulkViscosity {
                    numeric("Gentle smoothing (usual 0.06)", value: viscosity.linear, range: BulkViscosity.linearRange, scale: 1) { value in
                        experiment.edit { $0.bulkViscosity?.linear = value }
                    }
                    numeric("Strong smoothing for hard hits (usual 1.2)", value: viscosity.quadratic, range: BulkViscosity.quadraticRange, scale: 1) { value in
                        experiment.edit { $0.bulkViscosity?.quadratic = value }
                    }
                    Text("Adds a small push-back only while a triangle is being squashed, so a hit's shock wave stays smooth instead of ringing like a bell. Commercial impact programs do the same, with the same usual values (credits under Help). The energy it soaks up is shown on its own line. It is a calculation aid, not part of the material.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Toggle("Heat softening", isOn: Binding(get: { experiment.scene.heatSofteningOn }, set: { on in
                    experiment.edit(on ? "Turn On Heat Softening" : "Turn Off Heat Softening") { $0.heatSoftening = on ? true : nil }
                })).toggleStyle(.checkbox).disabled(!experiment.canEdit).settingInfo("Heat softening")
                if experiment.scene.heatSofteningOn {
                    Text(HeatSofteningNote.editorNote(scene: experiment.scene))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if experiment.scene.heatSofteningOn {
                    Toggle("Metal can tear", isOn: Binding(get: { experiment.scene.ductileTearingOn }, set: { on in
                        experiment.edit(on ? "Turn On Metal Tearing" : "Turn Off Metal Tearing") { $0.ductileTearing = on ? true : nil }
                    })).toggleStyle(.checkbox).disabled(!experiment.canEdit).settingInfo("Metal can tear")
                    if experiment.scene.ductileTearingOn {
                        Text("Metal that bends too far tears, and torn pieces fly off carrying their heat. Each tear costs the same energy on any mesh, but where and when it starts still depends on the mesh size and finer meshes shed more tiny slivers, so treat it as a trend, not a prediction. Copper, mild steel and 6061 aluminium use published limits; other metals use a typical guess. Runs take longer. Strong shock smoothing can stop a run when a torn sliver is crushed.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Toggle("Gravity", isOn: Binding(get: { (experiment.scene.gravity ?? 0) > 0 }, set: { on in
                    experiment.edit(on ? "Turn On Gravity" : "Turn Off Gravity") { $0.gravity = on ? AssemblyScene.standardGravity : nil }
                })).toggleStyle(.checkbox).disabled(!experiment.canEdit).settingInfo("Gravity")
                if let g = experiment.scene.gravity, g > 0 {
                    numeric("Gravity (m/s², downward)", value: g, range: AssemblyScene.gravityRange, scale: 1) { value in
                        experiment.edit { $0.gravity = value > 0 ? value : nil }
                    }
                    Text("Pulls every free body toward −Y. Bodies start at rest under a suddenly applied load, so with no damping they oscillate about their resting position; time averages give the static values.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Off: no weight acts. Turn it on for anything that rests, sags or falls.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                DisclosureGroup("Run-time warnings") {
                    VStack(alignment: .leading, spacing: 6) {
                        numeric("Show estimate above (s)", value: showEstimateAbove, range: 0...3600, scale: 1) { showEstimateAbove = $0 }
                        numeric("Ask to confirm above (s)", value: confirmAbove, range: 0...36_000, scale: 1) { confirmAbove = $0 }
                        numeric("Long-run warning above (s)", value: warnAbove, range: 0...360_000, scale: 1) { warnAbove = $0 }
                        Button("Restore Defaults (30 s, 2 min, 10 min)") {
                            showEstimateAbove = RuntimeWarnings.defaultShow
                            confirmAbove = RuntimeWarnings.defaultConfirm
                            warnAbove = RuntimeWarnings.defaultLong
                        }
                        Text("These only change when the app warns you. They never change the calculation or its safeguards.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(.top, 4)
                }.font(.callout)
                DisclosureGroup("Experimental") {
                    VStack(alignment: .leading, spacing: 6) {
                        let gasIndices = experiment.scene.parts.indices.filter { experiment.scene.parts[$0].gasPocket != nil }
                        let ventBindings = gasIndices.map { idx in
                            Binding(
                                get: { experiment.scene.parts[idx].gasPocket?.ventModel == .opening },
                                set: { on in
                                    experiment.edit(on ? "Turn On Gas Escape Through Crack Width" : "Turn Off Gas Escape Through Crack Width") { scene in
                                        scene.parts[idx].gasPocket?.ventModel = on ? .opening : .timed
                                    }
                                }
                            )
                        }
                        let flowOn = gasIndices.contains { experiment.scene.parts[$0].gasPocket?.flow != nil }
                        Toggle("Gas escape through real crack width", sources: ventBindings, isOn: \.self)
                            .toggleStyle(.checkbox).disabled(!experiment.canEdit || gasIndices.isEmpty || flowOn).settingInfo("Gas escape through real crack width")
                        Text("Lets trapped gas vent through the actual crack opening instead of a fixed timer; results may be unreliable.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                        let crackLoadingBindings = gasIndices.map { idx in
                            Binding(
                                get: { experiment.scene.parts[idx].gasPocket?.crackLoading == true },
                                set: { on in
                                    experiment.edit(on ? "Turn On Gas Pushing on Cracks" : "Turn Off Gas Pushing on Cracks") { scene in
                                        scene.parts[idx].gasPocket?.crackLoading = on
                                    }
                                }
                            )
                        }
                        let flowBindings = gasIndices.map { idx in
                            Binding(
                                get: { experiment.scene.parts[idx].gasPocket?.flow != nil },
                                set: { on in
                                    experiment.edit(on ? "Turn On Flowing Gas" : "Turn Off Flowing Gas") { scene in
                                        scene.parts[idx].gasPocket?.flow = on ? GasFlow() : nil
                                    }
                                }
                            )
                        }
                        Toggle("Gas moves like real gas", sources: flowBindings, isOn: \.self)
                            .toggleStyle(.checkbox).disabled(!experiment.canEdit || gasIndices.isEmpty).settingInfo("Gas moves like real gas")
                        Text("Works out how the gas moves: pressure waves, a different push on each part of the wall, and jets out through tears. Slower; checked on only a few examples so far.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                        let flowIndices = gasIndices.filter { experiment.scene.parts[$0].gasPocket?.flow != nil }
                        let channelBindings = flowIndices.map { idx in
                            Binding(
                                get: { experiment.scene.parts[idx].gasPocket?.flow?.crackChannels == true },
                                set: { on in
                                    experiment.edit(on ? "Turn On Gas in Thin Cracks" : "Turn Off Gas in Thin Cracks") { scene in
                                        scene.parts[idx].gasPocket?.flow?.crackChannels = on ? true : nil
                                    }
                                }
                            )
                        }
                        Toggle("Gas seeps into thin cracks", sources: channelBindings, isOn: \.self)
                            .toggleStyle(.checkbox).disabled(!experiment.canEdit || flowIndices.isEmpty).settingInfo("Gas seeps into thin cracks")
                        Text("Experimental, off. Needs “Gas moves like real gas”. Lets gas creep into cracks too thin for the gas grid, slowed by the gas’s stickiness, and push them open. Checked against a hand sum on a straight slot only.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                        let allBodiesBindings = flowIndices.map { idx in
                            Binding(
                                get: { experiment.scene.parts[idx].gasPocket?.flow?.allBodies == true },
                                set: { on in
                                    experiment.edit(on ? "Turn On Gas Around Every Body" : "Turn Off Gas Around Every Body") { scene in
                                        scene.parts[idx].gasPocket?.flow?.allBodies = on ? true : nil
                                    }
                                }
                            )
                        }
                        Toggle("Gas reaches every body", sources: allBodiesBindings, isOn: \.self)
                            .toggleStyle(.checkbox).disabled(!experiment.canEdit || flowIndices.isEmpty).settingInfo("Gas reaches every body")
                        Text("Experimental, off. Needs “Gas moves like real gas”. Lets the gas flow around, and push on, every other body in the scene, not only the one holding the gas. Checked for its energy books only.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                        Toggle("Gas pushing on cracks", sources: crackLoadingBindings, isOn: \.self)
                            .toggleStyle(.checkbox).disabled(!experiment.canEdit || gasIndices.isEmpty || flowOn).settingInfo("Gas pushing on cracks")
                        if flowOn {
                            Text("Overridden by “Gas moves like real gas”, which handles gas in cracks itself.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Text("Applies gas pocket pressure onto newly opened crack faces; results may be unreliable.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                        Toggle("Torn metal losing strength", isOn: Binding(
                            get: { experiment.scene.damageSofteningOn },
                            set: { on in
                                experiment.edit(on ? "Turn On Torn Metal Losing Strength" : "Turn Off Torn Metal Losing Strength") { $0.damageSoftening = on ? nil : false }
                            }
                        )).toggleStyle(.checkbox).disabled(!experiment.canEdit).settingInfo("Torn metal losing strength")
                        Text("On by default. Tearing metal weakens before it splits. Checked on the copper plate at four mesh sizes; the number of small pieces still changes with mesh size.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                        Toggle("Metal tears when sheared", isOn: Binding(
                            get: { experiment.scene.shearTearingOn },
                            set: { on in
                                experiment.edit(on ? "Turn On Metal Tearing When Sheared" : "Turn Off Metal Tearing When Sheared") { $0.shearTearing = on ? true : nil }
                            }
                        )).toggleStyle(.checkbox).disabled(!experiment.canEdit).settingInfo("Metal tears when sheared")
                        Text("Experimental, off. Lets torn metal also split where it is sheared or squeezed, not only where it is pulled. On the copper plate and the titanium punch it changes results by a few percent, because both already tear through without it.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                        Toggle("Cracks spaced by grain size", isOn: Binding(
                            get: { experiment.scene.averagedCrackingOn },
                            set: { on in
                                experiment.edit(on ? "Turn On Cracks Spaced by Grain Size" : "Turn Off Cracks Spaced by Grain Size") { $0.averagedCracking = on ? true : nil }
                            }
                        )).toggleStyle(.checkbox).disabled(!experiment.canEdit).settingInfo("Cracks spaced by grain size")
                        Text("Experimental. Brittle cracks decide from the pull averaged over a few millimetres: fewer crumbs on fine meshes, but results still depend on mesh size. 3 to 5 times slower.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(.top, 4)
                }.font(.callout)
                if !experiment.scene.parts.isEmpty {
                    Picker("Track body", selection: Binding(get: { experiment.scene.monitor ?? experiment.scene.parts.first?.id }, set: { id in
                        experiment.edit {
                            $0.monitor = id
                            if $0.relativeTo == id { $0.relativeTo = nil }
                        }
                    })) {
                        ForEach(experiment.scene.parts) { Text($0.name).tag(Optional($0.id)) }
                    }.disabled(!experiment.canEdit)
                    Picker("Relative to", selection: Binding(get: { experiment.scene.relativeTo }, set: { id in
                        experiment.edit { $0.relativeTo = id }
                    })) {
                        Text("Lab frame").tag(nil as UUID?)
                        ForEach(experiment.scene.parts.filter {
                            $0.id != (experiment.scene.monitor ?? experiment.scene.parts.first?.id)
                        }) { Text($0.name).tag(Optional($0.id)) }
                    }.disabled(!experiment.canEdit)
                }
            }.padding(.top, 5)
        }
    }

    private static func edgeWord(_ edge: AssemblyPart.Support) -> String {
        switch edge {
        case .clampLeft: "Left"
        case .clampRight: "Right"
        case .clampBottom: "Bottom"
        case .clampTop: "Top"
        case .fixed: "All"
        }
    }

    @ViewBuilder
    private func supportEditor(_ part: AssemblyPart) -> some View {
        let links = experiment.scene.connections.filter { $0.first == part.id || $0.second == part.id }
        VStack(alignment: .leading, spacing: 6) {
            Picker("Support", selection: Binding(get: { part.support }, set: { support in
                experiment.updatePart(part.id, action: "Set Support") { body in
                    body.support = support
                    if support == nil || support?.isFixture == true { body.extraClamps = nil }
                    else if let kept = body.extraClamps?.filter({ $0 != support }) { body.extraClamps = kept.isEmpty ? nil : kept }
                    if support != nil { body.velocity = .zero }
                    if support == .fixed {
                        body.plasticity.response = .elastic
                        body.fracture = nil
                    }
                }
            })) {
                Text("Free body").tag(nil as AssemblyPart.Support?)
                ForEach(AssemblyPart.Support.allCases.filter { (part.shape != .round || $0 == .fixed) && (part.fracture == nil || !$0.isFixture) }, id: \.self) {
                    Text($0.rawValue).tag(Optional($0))
                }
            }
            .disabled(!experiment.canEdit)
            if let first = part.support, !first.isFixture {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Also hold these edges").font(.caption).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(AssemblyPart.Support.allCases.filter { !$0.isFixture && $0 != first }, id: \.self) { edge in
                            Toggle(Self.edgeWord(edge), isOn: Binding(
                                get: { (part.extraClamps ?? []).contains(edge) },
                                set: { held in
                                    experiment.updatePart(part.id, action: held ? "Hold Another Edge" : "Release an Edge") { body in
                                        var edges = body.extraClamps ?? []
                                        edges.removeAll { $0 == edge }
                                        if held { edges.append(edge) }
                                        body.extraClamps = edges.isEmpty ? nil : edges
                                    }
                                }))
                            .toggleStyle(.checkbox)
                        }
                    }
                    .disabled(!experiment.canEdit)
                }
                .hoverHelp("Hold more than one side of the body still, for example a plate fixed along three sides. Pick the first held side above.")
            }
            Group {
                switch part.support {
                case nil:
                    Text("Free: moves and deforms under contact, links\(experiment.scene.gravity != nil ? " and gravity" : ""). " + (links.isEmpty ? "No links." : "\(links.count) body-to-body \(links.count == 1 ? "link" : "links")."))
                case .fixed?:
                    Text("Fixed support: a rigid bench, floor or fixture. It never moves or deforms and ignores gravity; its material sets only the contact stiffness. The force it exerts is reported as the support reaction.")
                case .some:
                    Text("Clamped edge\(part.clampEdges.count > 1 ? "s" : ""): the nodes on \(part.clampEdges.count > 1 ? "those local edges" : "that local edge") are held in place (no movement, no rotation of the edge). The rest of the body deforms freely. The holding force is reported as the support reaction.")
                }
            }
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if part.fracture != nil {
                Text("With Material fracture on, only a clamped edge is available: a fixed support is rigid and cannot crack. A crack that reaches the clamped edge stays held on both sides.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let conflict = part.supportConflict {
                Text(conflict).font(.caption).foregroundStyle(assemblyAmber)
            }
            if part.support != nil, let index = experiment.selectedIndex, experiment.simulation.time > 0 {
                let reaction = experiment.simulation.supportReaction(index)
                Text("Support reaction at the end of the run (\(replayTime(experiment.simulation.time))): \(reaction.x, specifier: "%+.4g"), \(reaction.y, specifier: "%+.4g") N/m. This is one instant; bodies released under gravity oscillate, so compare averages in Measurements.")
                    .font(.caption.monospacedDigit()).foregroundStyle(assemblyMint).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func materialKind(_ part: AssemblyPart) -> some View {
        let (title, detail): (String, String) = if let provenance = part.material.provenance {
            provenance.isCustom
                ? ("Your version of \(MaterialProfile.libraryProfile(for: provenance)?.plainName ?? provenance.name)", "Started from the Library and open for you to change. The source describes the original material, not your changes.")
                : ("From the Material Library", "Stiffness, weight and where it starts to bend for good come from the cited source. How it hardens after that is a sketch, and crack numbers are handbook estimates.")
        } else if AssemblyMaterialProfile.allCases.contains(where: { $0.response == part.plasticity.response && $0.material == part.material }) {
            ("Old soft demo material", "This body uses one of the old rubber-soft demo materials. Choose a real material to make it behave like one.")
        } else {
            ("Numbers set in this experiment", "Typed here or saved with this experiment, not linked to a Library material. The app only checks they are possible.")
        }
        VStack(alignment: .leading, spacing: 2) {
            Text("Material · \(title)").font(.caption.weight(.semibold))
            Text(detail + " The app's materials are not yet checked against real tests.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }


    private func bodyNumber(_ label: String, _ part: AssemblyPart, _ key: WritableKeyPath<AssemblyPart, Double>,
                            _ range: ClosedRange<Double>, scale: Double = 1) -> some View {
        numeric(label, value: part[keyPath: key], range: range, scale: scale) { value in
            experiment.updatePart(part.id) { $0[keyPath: key] = value }
        }
    }

    private func linkNumber(_ label: String, _ link: AssemblyConnection, _ key: WritableKeyPath<AssemblyConnection, Double>,
                            _ range: ClosedRange<Double>, scale: Double) -> some View {
        numeric(label, value: link[keyPath: key], range: range, scale: scale) { value in
            experiment.updateConnection(link.id) { $0[keyPath: key] = value }
        }
    }

    private func numeric(_ label: String, value: Double, range: ClosedRange<Double>, scale: Double,
                         set: @escaping (Double) -> Void) -> some View {
        AssemblyNumberField(label: label, value: value, range: range, scale: scale, enabled: experiment.canEdit, set: set)
    }
}

/// A number box that says so when it changes what was typed (Joseph, 2026-11-26: typing 500 GPa silently became
/// 400). The note stays until the value changes again.
struct AssemblyNumberField: View {
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    let scale: Double
    let enabled: Bool
    let set: (Double) -> Void
    /// Explicit so other files can build one (the memberwise initialiser is private because of the private State below).
    init(label: String, value: Double, range: ClosedRange<Double>, scale: Double, enabled: Bool, set: @escaping (Double) -> Void) {
        self.label = label; self.value = value; self.range = range; self.scale = scale; self.enabled = enabled; self.set = set
    }
    @State private var note: String?
    /// The value the note was written about; any other change of the value clears the note.
    @State private var noteValue: Double?

    private static func show(_ number: Double) -> String { number.formatted(.number.precision(.significantDigits(1...6))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).settingInfo(label)
            TextField(label, value: Binding(get: { value * scale }, set: { typed in
                guard typed.isFinite else { return }
                let used = min(range.upperBound, max(range.lowerBound, typed / scale))
                if used != typed / scale {
                    let side = typed / scale > range.upperBound ? "largest" : "smallest"
                    note = "You typed \(Self.show(typed)). The \(side) value this box accepts is \(Self.show(used * scale)), so \(Self.show(used * scale)) is used."
                    noteValue = used
                } else if used != value {
                    note = nil
                }
                set(used)
            }), format: .number.precision(.fractionLength(0...3)))
            .labelsHidden().textFieldStyle(.roundedBorder).monospacedDigit()
            .disabled(!enabled)
            .hoverHelp("Accepts \(Self.show(range.lowerBound * scale)) to \(Self.show(range.upperBound * scale)). Press Return to apply.")
            if let note, noteValue == value {
                Label(note, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(assemblyAmber).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct AssemblyBodyName: View {
    let part: AssemblyPart
    let experiment: AssemblyExperiment
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Body name", text: $draft)
            .textFieldStyle(.roundedBorder)
            .focused($focused)
            .disabled(!experiment.canEdit)
            .hoverHelp("Press Return to rename the body")
            .onAppear { draft = part.name }
            .onChange(of: part.name) { draft = part.name }
            .onChange(of: focused) { if !focused { commit() } }
            .onSubmit { commit() }
    }

    private func commit() {
        guard experiment.canEdit else { return }
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? part.name : String(trimmed.prefix(48))
        draft = name
        experiment.updatePart(part.id, action: "Rename Body") { $0.name = name }
    }
}


/// Two to-scale bars: the starting length against the force-free rest length. The amber part is the preload.
private struct SpringLengthHint: View {
    let start, rest: Double

    var body: some View {
        Canvas { context, size in
            let longest = max(start, rest, 1e-9)
            let scale = (size.width - 2) / longest
            func bar(_ y: CGFloat, _ length: Double, _ color: Color) {
                let end = 1 + length * scale
                var line = Path()
                line.move(to: CGPoint(x: 1, y: y)); line.addLine(to: CGPoint(x: end, y: y))
                context.stroke(line, with: .color(color), lineWidth: 3)
                for x in [1, end] {
                    var tick = Path()
                    tick.move(to: CGPoint(x: x, y: y - 5)); tick.addLine(to: CGPoint(x: x, y: y + 5))
                    context.stroke(tick, with: .color(color), lineWidth: 2)
                }
            }
            bar(8, start, assemblyMint)
            bar(24, rest, assemblyInk.opacity(0.8))
            if abs(start - rest) > 1e-9 {
                var gap = Path()
                gap.move(to: CGPoint(x: 1 + min(start, rest) * scale, y: 16))
                gap.addLine(to: CGPoint(x: 1 + max(start, rest) * scale, y: 16))
                context.stroke(gap, with: .color(assemblyAmber), style: StrokeStyle(lineWidth: 3, dash: [3, 2]))
            }
        }
        .frame(height: 32)
        .overlay(alignment: .topTrailing) {
            Text("top: starting · bottom: rest · amber: preload").font(.caption2).foregroundStyle(.secondary).offset(y: 30)
        }
        .padding(.bottom, 14)
        .accessibilityLabel("Starting length \(start * 1000) millimetres, rest length \(rest * 1000) millimetres")
    }
}

/// Everyday reference points for the two crack numbers.
struct CrackScale: View {
    var body: some View {
        Text("For scale. Crack starts at: glass 41 · epoxy 64 · aluminium 310 · steel 475 MPa. Crack resistance: glass 7 · epoxy 150 · aluminium 11,000 · steel 89,000 J/m². Lower means it cracks more easily.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
