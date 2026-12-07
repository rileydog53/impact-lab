import ImpactGeometry
import ImpactPhysics
import SwiftUI

/// Sheet for adding a block or round body with exact millimetre dimensions, centre, and material.
struct AddByNumbersSheet: View {
    enum ShapeChoice: String, CaseIterable, Identifiable {
        case block = "Block"
        case round = "Round body"

        var id: Self { self }
    }

    private static let minimumSizeMetres = 0.001
    private static let maximumSizeMetres = 2.0
    private static let sizeRange = minimumSizeMetres...maximumSizeMetres

    let experiment: AssemblyExperiment
    @Environment(\.dismiss) private var dismiss

    @State private var shape: ShapeChoice = .block
    @State private var width = 0.060
    @State private var height = 0.050
    @State private var centerX = 0.0
    @State private var centerY = 0.0
    @State private var materialID = MaterialProfile.structuralSteel.id

    init(experiment: AssemblyExperiment) {
        self.experiment = experiment
    }

    private var isSizeValid: Bool {
        width.isFinite && height.isFinite
            && Self.sizeRange.contains(width)
            && Self.sizeRange.contains(height)
    }

    private var hasRoom: Bool {
        experiment.scene.parts.count < AssemblyScene.maximumParts
    }

    private var canAdd: Bool {
        experiment.canEdit && hasRoom && isSizeValid && centerX.isFinite && centerY.isFinite
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add body by numbers")
                .font(.title3.weight(.semibold))
            shapePicker
            sizeFields
            centerFields
            materialPicker
            validationNotes
            footer
        }
        .padding(18)
        .frame(width: 360)
    }

    private var shapePicker: some View {
        Picker("Shape", selection: $shape) {
            ForEach(ShapeChoice.allCases) { choice in
                Text(choice.rawValue).tag(choice)
            }
        }
        .pickerStyle(.segmented)
        .disabled(!experiment.canEdit)
    }

    private var sizeFields: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                SizeMillimetreField(
                    label: shape == .round ? "Diameter X (mm)" : "Width (mm)",
                    value: $width,
                    enabled: experiment.canEdit
                )
                SizeMillimetreField(
                    label: shape == .round ? "Diameter Y (mm)" : "Height (mm)",
                    value: $height,
                    enabled: experiment.canEdit
                )
            }
        }
    }

    private var centerFields: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                AssemblyNumberField(
                    label: "Centre X (mm)",
                    value: centerX,
                    range: AssemblyPart.centerRange,
                    scale: 1000,
                    enabled: experiment.canEdit
                ) { centerX = $0 }
                AssemblyNumberField(
                    label: "Centre Y (mm)",
                    value: centerY,
                    range: AssemblyPart.centerRange,
                    scale: 1000,
                    enabled: experiment.canEdit
                ) { centerY = $0 }
            }
        }
    }

    private var materialPicker: some View {
        Picker("Material", selection: $materialID) {
            ForEach(MaterialProfile.Group.allCases, id: \.self) { group in
                Section(group.rawValue) {
                    ForEach(profiles(in: group)) { profile in
                        Text(profile.plainName).tag(profile.id)
                    }
                }
            }
        }
        .disabled(!experiment.canEdit)
    }

    @ViewBuilder
    private var validationNotes: some View {
        if !experiment.canEdit {
            warningNote("Reset the simulation before adding a body.")
        } else if !hasRoom {
            warningNote("This assembly already has the maximum number of bodies.")
        }
        if !isSizeValid {
            warningNote("Width and height must be between 1 mm and 2 m (2000 mm).")
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Add") { addBody() }
                .keyboardShortcut(.defaultAction)
                .disabled(!canAdd)
        }
        .padding(.top, 4)
    }

    private func profiles(in group: MaterialProfile.Group) -> [MaterialProfile] {
        MaterialProfile.library
            .filter { $0.group == group }
            .sorted { $0.plainName < $1.plainName }
    }

    private func warningNote(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(assemblyAmber)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func addBody() {
        guard canAdd else { return }
        let geometry: WorkshopGeometry = shape == .block ? .block : .round
        guard let id = experiment.insert(geometry) else { return }
        experiment.updatePart(id, action: "Set Size and Centre") { part in
            part.size = Point(width, height)
            part.center = Point(centerX, centerY)
        }
        if let profile = MaterialProfile.library.first(where: { $0.id == materialID }) {
            experiment.assignMaterial(profile, to: id, target: .body, elasticOnly: false)
        }
        dismiss()
    }
}

/// Millimetre size input without silent clamping so out-of-range sizes can be flagged and rejected.
private struct SizeMillimetreField: View {
    let label: String
    @Binding var value: Double
    let enabled: Bool

    private var millimetreBinding: Binding<Double> {
        Binding(
            get: { value * 1000 },
            set: { typed in
                guard typed.isFinite else { return }
                value = typed / 1000
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(label, value: millimetreBinding, format: .number.precision(.fractionLength(0...3)))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .disabled(!enabled)
                .hoverHelp("Enter a size between 1 and 2,000 mm. Press Return to apply.")
        }
    }
}
