import ImpactPhysics
import SwiftUI
import UniformTypeIdentifiers

enum PaletteDragItem: Codable, Hashable, Sendable, Transferable {
    case outline(String)
    case workshop(String)
    case material(String)
    case quickPart(String)

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}

struct BuildPalette: View {
    let experiment: AssemblyExperiment
    @State private var shapesExpanded = false
    @State private var materialsExpanded = false
    @State private var quickExpanded = true

    private var canAddShapes: Bool {
        experiment.canEdit && experiment.scene.parts.count < AssemblyScene.maximumParts
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                quickPartsSection
                Divider().overlay(Color.white.opacity(0.08))
                materialsSection
                Divider().overlay(Color.white.opacity(0.08))
                shapesSection
            }
            .padding(6)
        }
        .frame(width: 74)
        .frame(maxHeight: .infinity)
        .background(assemblyPanel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .disabled(!experiment.canEdit)
        .opacity(experiment.canEdit ? 1 : 0.55)
    }

    private var shapesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader("Shapes", expanded: $shapesExpanded)
                .hoverHelp("Drag a shape onto the canvas to add a new body.")
            if shapesExpanded {
                VStack(spacing: 4) {
                    ForEach(OutlinePrimitive.allCases, id: \.self) { primitive in
                        shapeTile(icon: primitive.icon, label: shortLabel(for: primitive), fullName: primitive.rawValue)
                            .draggable(PaletteDragItem.outline(primitive.rawValue))
                    }
                    ForEach(WorkshopGeometry.allCases, id: \.self) { geometry in
                        shapeTile(icon: geometry.icon, label: shortLabel(for: geometry), fullName: geometry.rawValue)
                            .draggable(PaletteDragItem.workshop(geometry.rawValue))
                    }
                }
                .disabled(!canAddShapes)
                .opacity(canAddShapes ? 1 : 0.5)
            }
        }
    }

    private var materialsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader("Materials", expanded: $materialsExpanded)
                .hoverHelp("Drag a material onto a body on the canvas to apply it.")
            if materialsExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(MaterialProfile.Group.allCases, id: \.self) { group in
                        materialGroup(group)
                    }
                }
            }
        }
    }

    private var quickPartsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader("Ready-made", expanded: $quickExpanded)
                .hoverHelp("Ready-made bodies with a real material and size. Drag one onto the canvas, or click to add it.")
            if quickExpanded {
                VStack(spacing: 4) {
                    ForEach(QuickPart.all) { quick in
                        shapeTile(icon: quick.icon, label: quick.name, fullName: "\(quick.name) (\(quick.detail))")
                            .onTapGesture { experiment.insertQuickPart(quick) }
                            .draggable(PaletteDragItem.quickPart(quick.id))
                    }
                }
                .disabled(!canAddShapes)
                .opacity(canAddShapes ? 1 : 0.5)
            }
        }
    }

    private func materialGroup(_ group: MaterialProfile.Group) -> some View {
        let profiles = MaterialProfile.library
            .filter { $0.group == group }
            .sorted { $0.plainName < $1.plainName }
        return VStack(alignment: .leading, spacing: 4) {
            Text(group.shortTitle)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(2)
            ForEach(profiles) { profile in
                materialTile(profile)
                    .draggable(PaletteDragItem.material(profile.id))
            }
        }
    }

    private func sectionHeader(_ title: String, expanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                expanded.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(assemblyInk)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func shapeTile(icon: String, label: String, fullName: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(assemblyMint)
                .frame(height: 18)
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(assemblyInk)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .padding(.horizontal, 3)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .hoverHelp(canAddShapes ? "Drag \(fullName) onto the canvas" : !experiment.canEdit ? "Go back to the start of the run (Reset) to add bodies." : "This assembly already has the most bodies the editor accepts (\(AssemblyScene.maximumParts)).")
    }

    private func materialTile(_ profile: MaterialProfile) -> some View {
        VStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 4)
                .fill(swatchColor(for: profile))
                .frame(width: 24, height: 14)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.white.opacity(0.25), lineWidth: 0.75)
                )
            Text(profile.plainName)
                .font(.system(size: 9))
                .foregroundStyle(assemblyInk)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .padding(.horizontal, 3)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .hoverHelp("Drag \(profile.plainName) onto a body")
    }

    private func shortLabel(for primitive: OutlinePrimitive) -> String {
        switch primitive {
        case .plate: "Plate"
        case .disc: "Disc"
        case .bracket: "Bracket"
        case .holedPlate: "Holed"
        case .wedge: "Wedge"
        case .hexagon: "Hexagon"
        }
    }

    private func shortLabel(for geometry: WorkshopGeometry) -> String {
        switch geometry {
        case .block: "Block"
        case .plate: "Rect Plate"
        case .round: "Round"
        case .enclosure: "Hollow"
        case .layered: "Layered"
        case .support: "Support"
        case .bench: "Bench"
        case .roller: "Roller"
        }
    }

    private func swatchColor(for profile: MaterialProfile) -> Color {
        let key = profile.id.lowercased()
        if key.contains("copper") { return Color(red: 0.78, green: 0.45, blue: 0.28) }
        if key.contains("brass") { return Color(red: 0.80, green: 0.67, blue: 0.29) }
        if key.contains("aluminum") || key.contains("aluminium") { return Color(red: 0.75, green: 0.79, blue: 0.83) }
        if key.contains("titanium") { return Color(red: 0.56, green: 0.60, blue: 0.66) }
        if key.contains("stainless") { return Color(red: 0.68, green: 0.74, blue: 0.80) }
        if key.contains("steel") || key.contains("iron") { return Color(red: 0.46, green: 0.52, blue: 0.58) }
        if key.contains("glass") { return Color(red: 0.54, green: 0.82, blue: 0.90) }
        if key.contains("rubber") || key.contains("carbon") { return Color(red: 0.22, green: 0.25, blue: 0.28) }
        if key.contains("oak") || key.contains("wood") { return Color(red: 0.64, green: 0.47, blue: 0.31) }
        if key.contains("epoxy") || key.contains("polycarbonate") || key.contains("pvb") {
            return Color(red: 0.84, green: 0.66, blue: 0.38)
        }
        switch profile.group {
        case .metals: return Color(red: 0.55, green: 0.62, blue: 0.69)
        case .brittle: return Color(red: 0.74, green: 0.82, blue: 0.86)
        case .soft: return Color(red: 0.66, green: 0.58, blue: 0.46)
        }
    }
}
