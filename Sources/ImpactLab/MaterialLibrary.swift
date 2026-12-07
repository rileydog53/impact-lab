import Charts
import ImpactPhysics
import SwiftUI

struct MaterialLibraryStore {
    private let defaults: UserDefaults
    private let key = "custom-metal-profiles-v1"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func load() throws -> [MaterialProfile] {
        guard let data = defaults.data(forKey: key) else { return [] }
        let profiles = try JSONDecoder().decode([MaterialProfile].self, from: data)
        guard profiles.allSatisfy({ $0.isValid && $0.provenance.isCustom }),
              Set(profiles.map(\.id)).count == profiles.count else { throw StoreError.invalidProfiles }
        return profiles
    }

    func save(_ profile: MaterialProfile) throws {
        guard profile.isValid && profile.provenance.isCustom else { throw StoreError.invalidProfiles }
        var profiles = try load()
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) { profiles[index] = profile }
        else { profiles.append(profile) }
        defaults.set(try JSONEncoder().encode(profiles), forKey: key)
    }

    private enum StoreError: LocalizedError {
        case invalidProfiles
        var errorDescription: String? { "The custom profile data is invalid." }
    }
}

enum MaterialTarget: String, Identifiable {
    case body = "Body"
    case second = "Second layer"
    case third = "Third layer"

    var id: Self { self }

    func current(in part: AssemblyPart) -> ImpactPhysics.Material? {
        switch self {
        case .body: part.material
        case .second: part.bondedLayer?.material
        case .third: part.bondedLayer?.third?.material
        }
    }

    /// Each layer of a bonded block now has its own plasticity, so no target forces elastic,
    /// except a fixed support, which never deforms.
    func requiresElastic(in part: AssemblyPart) -> Bool { part.support == .fixed }

    func apply(_ profile: MaterialProfile, to part: inout AssemblyPart, elasticOnly: Bool) {
        var applied = AssemblyPart("profile")
        profile.apply(to: &applied, elasticOnly: elasticOnly || requiresElastic(in: part))
        let plasticity = applied.plasticity.response == .elastoplastic ? applied.plasticity : nil
        switch self {
        case .body:
            let hadFracture = part.fracture != nil
            part.name = MaterialNaming.renamed(part.name, from: part.material.provenance, to: profile.material.provenance)
            profile.apply(to: &part, elasticOnly: elasticOnly || requiresElastic(in: part))
            // Cracking stays on when it was on: the profile's sourced numbers if it has them, else a start the user edits.
            if hadFracture { part.fracture = AssemblyPart.startingFracture(for: profile) }
        case .second:
            part.bondedLayer?.material = profile.material
            part.bondedLayer?.plasticity = plasticity
        case .third:
            part.bondedLayer?.third?.material = profile.material
            part.bondedLayer?.third?.plasticity = plasticity
        }
        part.alignLayerFracture()
    }
}

struct MaterialLibrary: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var custom: [MaterialProfile] = []
    @State private var selectedID: String?
    @State private var draft: MaterialProfile?
    @State private var recovered: MaterialProfile?
    @State private var elasticOnly: Bool
    @State private var error: String?
    private let store: MaterialLibraryStore
    let target: MaterialTarget
    let part: AssemblyPart
    let canAssign: Bool
    let assign: (MaterialProfile, Bool) -> Void

    init(target: MaterialTarget, part: AssemblyPart, canAssign: Bool, store: MaterialLibraryStore = .init(),
         assign: @escaping (MaterialProfile, Bool) -> Void) {
        self.target = target
        self.part = part
        self.canAssign = canAssign
        self.store = store
        self.assign = assign
        let current = target.current(in: part)?.provenance
        _selectedID = State(initialValue: current?.id ?? MaterialProfile.structuralSteel.id)
        _elasticOnly = State(initialValue: target.requiresElastic(in: part)
            || (current != nil && part.plasticity.response == .elastic))
    }

    private var profiles: [MaterialProfile] {
        MaterialProfile.library + custom + (recovered.map { [$0] } ?? [])
    }

    private var filtered: [MaterialProfile] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        return profiles.filter { profile in
            let text = [profile.plainName, profile.name, profile.provenance.family, profile.provenance.condition].joined(separator: " ")
            return terms.allSatisfy { text.localizedStandardContains(String($0)) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Material Library").font(.title2.weight(.semibold))
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("\(part.name) · \(target.rawValue)").foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Search materials", text: $query)
                        .accessibilityIdentifier("material-search")
                    List(selection: $selectedID) {
                        ForEach(MaterialProfile.Group.allCases, id: \.self) { group in
                            let members = filtered.filter { !$0.provenance.isCustom && $0.group == group }
                                .sorted { $0.plainName < $1.plainName }
                            if !members.isEmpty {
                                Section(group.shortTitle) {
                                    ForEach(members) { Text($0.plainName).tag($0.id) }
                                }
                            }
                        }
                        let yours = filtered.filter(\.provenance.isCustom)
                        if !yours.isEmpty {
                            Section("Your versions") {
                                ForEach(yours) { Text($0.plainName).tag($0.id) }
                            }
                        }
                    }
                    if filtered.isEmpty { Text("No matching materials").font(.caption) }
                }.frame(width: 225)
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    ScrollView {
                        if let draft {
                            editProfile(draft)
                        } else if let profile = filtered.first(where: { $0.id == selectedID }) {
                            inspect(profile)
                        }
                    }
                    if draft == nil, let profile = filtered.first(where: { $0.id == selectedID }) {
                        Divider()
                        inspectButtons(profile)
                    }
                }
            }
            if let error { Text(error).foregroundStyle(assemblyAmber).font(.caption) }
        }
        .padding(20)
        .frame(width: 800, height: 610)
        .task {
            refresh()
            // The assembly is an independent snapshot of the applied values.
            if target == .body, let table = part.plasticity.table, part.material.provenance != nil {
                let snapshot = MaterialProfile(material: part.material, hardening: table)
                if !profiles.contains(snapshot) {
                    var copy = snapshot.duplicate()
                    copy.material.provenance?.name = String(snapshot.name.prefix(53)) + " (assigned)"
                    recovered = copy
                    selectedID = copy.id
                }
            }
        }
        .onChange(of: selectedID) { _, _ in draft = nil }
        // Keep the inspected profile among the visible results, so Assign never
        // applies a material the search has hidden.
        .onChange(of: query) { _, _ in
            if draft == nil, !filtered.contains(where: { $0.id == selectedID }) { selectedID = filtered.first?.id }
        }
    }

    private func refresh() {
        do { custom = try store.load() }
        catch { self.error = error.localizedDescription }
    }

    private func inspect(_ profile: MaterialProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(profile.plainName).font(.headline)
            Text(profile.provenance.condition).foregroundStyle(.secondary)
            MaterialNumbers(material: profile.material)
            if profile.springsBackOnly {
                Text("Springs back to its shape (elastic). Breaks at about \(profile.listedStrength / 1e6, specifier: "%.4g") MPa if cracking is on.")
            } else {
                Toggle("Springs back only (no permanent bending)", isOn: $elasticOnly)
                    .disabled(target.requiresElastic(in: part))
                if elasticOnly {
                    Text("Springs back to its shape (elastic).")
                    if target.requiresElastic(in: part) {
                        Text("A fixed support never bends, so it springs back only.").foregroundStyle(.secondary)
                    }
                } else {
                    Text("Metal: bends for good past a point (J2 plasticity).")
                    Text("Bends for good at \(profile.hardening.points[0].stress / 1e6, specifier: "%.4g") MPa")
                    HardeningPreview(table: profile.hardening)
                    Text("How much harder it gets to bend as it bends further. Past the last point it stays level.")
                        .foregroundStyle(.secondary)
                }
            }
            if profile.provenance.isCustom {
                Text("Your own copy. The source describes the original material, not your edits.")
                    .foregroundStyle(.secondary)
            }
            Text(profile.provenance.evidence)
            Link(profile.provenance.sourceName, destination: profile.provenance.source)
            MaterialHeatSummary(heat: profile.heat)
            Text("Same in every direction, at room temperature. Speed of loading and heat do not change it here.")
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.trailing, 8)
    }

    /// Kept below the scrolling details so they stay visible however long a material's notes are.
    private func inspectButtons(_ profile: MaterialProfile) -> some View {
        HStack {
            Button("Duplicate and Edit") { draft = profile.duplicate() }
            if custom.contains(where: { $0.id == profile.id }) {
                Button("Edit Saved Copy") { draft = profile }
            }
            Spacer()
            Button("Assign to \(target.rawValue)") {
                assign(profile, elasticOnly)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canAssign)
        }
        .font(.callout)
        .padding(.top, 4)
        .padding(.trailing, 8)
    }

    private func editProfile(_ profile: MaterialProfile) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Edit your copy").font(.headline)
            TextField("Profile name", text: Binding(get: { profile.name }, set: { draft?.material.provenance?.name = $0 }))
                .accessibilityIdentifier("material-profile-name")
            Grid(alignment: .leading) {
                GridRow {
                    Text("Stiffness · Young's modulus (GPa)").settingInfo("Stiffness (GPa)")
                    number("Stiffness (GPa)", profile.material.young / 1e9) { draft?.material.young = $0 * 1e9 }
                }
                GridRow {
                    Text("Weight per size · density (kg/m³)").settingInfo("Weight per size")
                    number("Weight per size (kg/m³)", profile.material.density) { draft?.material.density = $0 }
                }
                GridRow {
                    Text("Squish sideways · Poisson's ratio").settingInfo("Squish sideways")
                    number("Squish sideways", profile.material.poisson) { draft?.material.poisson = $0 }
                }
            }
            Text("How it bends for good (flow curve)").font(.headline)
            Grid(alignment: .leading) {
                GridRow {
                    Text("Bent for good by · plastic strain (%)").settingInfo("Bent for good by (%)")
                    Text("Takes · flow stress (MPa)").settingInfo("Takes (MPa)")
                    Color.clear.frame(width: 20, height: 1)
                }
                ForEach(profile.hardening.points.indices, id: \.self) { index in
                    let point = profile.hardening.points[index]
                    GridRow {
                        number("Point \(index + 1) plastic strain (%)", 100 * point.strain) { value in
                            guard draft?.hardening.points.indices.contains(index) == true else { return }
                            draft?.hardening.points[index].strain = value / 100
                        }.disabled(index == 0)
                        number("Point \(index + 1) flow stress (MPa)", point.stress / 1e6) { value in
                            guard draft?.hardening.points.indices.contains(index) == true else { return }
                            draft?.hardening.points[index].stress = value * 1e6
                        }
                        Button("Remove point", systemImage: "minus.circle") {
                            draft?.hardening.points.remove(at: index)
                        }.labelStyle(.iconOnly).disabled(index == 0 || profile.hardening.points.count <= 2)
                    }
                }
            }
            Button("Add Point", systemImage: "plus") {
                if let last = profile.hardening.points.last {
                    draft?.hardening.points.append(.init(strain: min(1, last.strain + 0.01), stress: last.stress))
                }
            }.disabled(profile.hardening.points.count >= 32 || (profile.hardening.points.last?.strain ?? 0) > 0.999999)
            Text("The first row is where it starts to bend for good (0%). Each row below: bent further, takes the same or more.")
                .foregroundStyle(.secondary)
            if !profile.isValid {
                Text(invalidReason(profile)).foregroundStyle(assemblyAmber)
            }
            HStack {
                Button("Cancel Edit") { draft = nil }
                Spacer()
                Button("Save Profile") {
                    do {
                        try store.save(profile)
                        refresh()
                        query = ""
                        selectedID = profile.id
                        draft = nil
                        error = nil
                    } catch { self.error = error.localizedDescription }
                }.buttonStyle(.borderedProminent).disabled(!profile.isValid)
            }
        }.font(.callout).padding(.trailing, 8)
    }

    /// Names the first rule a draft breaks so the user knows which value to fix.
    private func invalidReason(_ profile: MaterialProfile) -> String {
        let points = profile.hardening.points
        if profile.name.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter a profile name." }
        for i in points.indices.dropFirst() {
            if points[i].strain <= points[i - 1].strain {
                return "Row \(i + 1): the bend must be larger than the row above it."
            }
            if points[i].stress < points[i - 1].stress {
                return "Row \(i + 1): the stress must not be lower than the row above it."
            }
        }
        return "Check the numbers: stiffness 0.0005–1,200 GPa, weight per size 100–25,000 kg/m³, squish sideways −0.9–0.48, stress above 0 up to 20,000 MPa, bend up to 100%."
    }

    private func number(_ label: String, _ value: Double, set: @escaping (Double) -> Void) -> some View {
        TextField(label, value: Binding(get: { value }, set: { newValue in set(newValue) }), format: .number.precision(.significantDigits(1...9)))
            .labelsHidden().frame(width: 110)
    }
}

struct HardeningPreview: View {
    let table: HardeningTable

    var body: some View {
        Chart(Array(table.points.enumerated()), id: \.offset) { _, point in
            LineMark(x: .value("Plastic strain (%)", 100 * point.strain),
                     y: .value("Flow stress (MPa)", point.stress / 1e6))
            PointMark(x: .value("Plastic strain (%)", 100 * point.strain),
                      y: .value("Flow stress (MPa)", point.stress / 1e6))
                .accessibilityLabel("Plastic strain \(100 * point.strain, specifier: "%.3g") percent")
                .accessibilityValue("\(point.stress / 1e6, specifier: "%.4g") MPa")
        }
        .chartXAxisLabel("Bent for good by (%, plastic strain)")
        .chartYAxisLabel("Takes (MPa, flow stress)")
        .frame(height: 155)
        .accessibilityLabel("Solver hardening table")
    }
}

/// A material's three numbers in plain words, each with an everyday scale so the value means something.
struct MaterialNumbers: View {
    let material: ImpactPhysics.Material

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(MaterialGlance.summary(material))
                .fixedSize(horizontal: false, vertical: true)
            Text("Stiffness (Young's modulus) \(material.young / 1e9, specifier: "%.3g") GPa · Weight per size (density) \(material.density, specifier: "%.5g") kg/m³ · Squish sideways (Poisson's ratio) \(material.poisson, specifier: "%.2g")")
                .monospacedDigit()
            Text("For scale: stiffness rubber 0.003 · wood 12 · aluminium 69 · steel 200 GPa; weight water 1000 · aluminium 2700 · steel 7850 kg/m³.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Heat data for a Library metal (heating plan stage H1), listed for reference only.
struct MaterialHeatSummary: View {
    let heat: MaterialHeat?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Heat").font(.subheadline.weight(.semibold))
            if let heat {
                Text("Heats up by \(number(heat.specificHeat, "%.0f")) J/kg·K (specific heat) · \(heat.specificHeat.status)")
                    .settingInfo("Heats up by")
                Text("Starts to melt at \(heat.melting.number.map { String(format: "%.0f", $0 - 273.15) } ?? "?") °C · \(heat.melting.status)")
                    .settingInfo("Starts to melt at")
                Group {
                    if let m = heat.softeningExponent.number {
                        Text("Softens when hot: \(m, specifier: "%.2f") · \(heat.softeningExponent.status)")
                    } else {
                        Text("Softens when hot: not yet sourced")
                    }
                }
                .settingInfo("Softens when hot")
                Text("sourced: two sources agree · typical value: a family value, or one source · estimated: borrowed from a close relative")
                    .foregroundStyle(.secondary)
                Text(heat.note).foregroundStyle(.secondary)
                Link(heat.sourceName, destination: heat.source)
                Text("Specific heat feeds the illustrative Warming view in the replay. Heat does not soften the metal in this version.").foregroundStyle(.secondary)
            } else {
                Text("No heating: it springs back rather than bending for good, so bending would not warm it here.")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 4)
    }

    private func number(_ value: MaterialHeat.Value, _ format: String) -> String {
        value.number.map { String(format: format, $0) } ?? "not yet sourced"
    }
}
