import Foundation
import ImpactPhysics
import SwiftUI

@MainActor extension AssemblyExperiment {
    func repeatSelection(count: Int, direction: RepeatDirection, spacing: RepeatSpacing, alternateWith: UUID?) {
        guard canEdit else { error = "Reset the simulation before adding bodies."; return }
        guard selectedParts.count == 1, let id = selectedParts.first else {
            error = "Select one body to repeat."
            return
        }
        var newIDs: [UUID] = []
        edit("Repeat Body") { scene in
            switch scene.repeating(id, count: count, direction: direction, spacing: spacing, alternateWith: alternateWith) {
            case .success(let result):
                scene = result.scene
                newIDs = result.newIDs
            case .failure(let reason):
                error = reason.localizedDescription
            }
        }
        if !newIDs.isEmpty && newIDs.allSatisfy({ id in scene.parts.contains { $0.id == id } }) {
            selectParts(Set(newIDs), primary: newIDs.first)
        }
    }
}

struct RepeatBodiesSheet: View {
    let experiment: AssemblyExperiment
    @Environment(\.dismiss) private var dismiss
    @State private var count = 2
    @State private var direction: RepeatDirection = .right
    @State private var useGap = true
    @State private var millimetres = 0.0
    @State private var alternate: UUID?

    private var spacing: RepeatSpacing {
        useGap ? .gap(millimetres / 1000) : .centreToCentre(millimetres / 1000)
    }

    private var reason: String? {
        guard experiment.canEdit else { return "Reset the simulation before adding bodies." }
        guard experiment.selectedParts.count == 1, let id = experiment.selectedParts.first else {
            return "Select one body to repeat."
        }
        switch experiment.scene.repeating(id, count: count, direction: direction, spacing: spacing, alternateWith: alternate) {
        case .success: return nil
        case .failure(let error): return error.localizedDescription
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Repeat body").font(.title3.weight(.semibold))
            Stepper("How many: \(count)", value: $count, in: 2...64)
                .hoverHelp("The total includes the body you selected.")
            Picker("Direction", selection: $direction) {
                ForEach(RepeatDirection.allCases, id: \.self) { direction in
                    Text(direction.rawValue).tag(direction)
                }
            }
            .hoverHelp("Choose which way the row or column grows.")
            Picker("Spacing", selection: $useGap) {
                Text("Gap").tag(true)
                Text("Centre to centre").tag(false)
            }
            .pickerStyle(.segmented)
            .hoverHelp("Gap measures between the bodies' outer bounds. Centre to centre measures between their centres.")
            HStack {
                Text(useGap ? "Gap (mm)" : "Centre to centre (mm)")
                TextField("Spacing (mm)", value: $millimetres, format: .number.precision(.fractionLength(0...3)))
                    .textFieldStyle(.roundedBorder)
                    .monospacedDigit()
                    .hoverHelp("Enter a distance in millimetres. A gap of zero makes the bounds touch.")
            }
            Picker("Alternate material with", selection: $alternate) {
                Text("None").tag(Optional<UUID>.none)
                ForEach(experiment.scene.parts.filter { !experiment.selectedParts.contains($0.id) }) { part in
                    Text(part.name).tag(Optional(part.id))
                }
            }
            .hoverHelp("Every other body uses the chosen body's material, plasticity, fracture and friction settings.")
            Text("Adds \(count - 1) bodies (scene will have \(experiment.scene.parts.count + count - 1) of \(AssemblyScene.maximumParts))")
                .font(.caption).foregroundStyle(.secondary)
            if let reason {
                Label(reason, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(assemblyAmber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    experiment.repeatSelection(count: count, direction: direction, spacing: spacing, alternateWith: alternate)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(reason != nil)
            }.padding(.top, 4)
        }
        .padding(18)
        .frame(width: 360)
    }
}
