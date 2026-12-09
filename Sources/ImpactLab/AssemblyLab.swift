import AppKit
import ImpactPhysics
import SwiftUI
import UniformTypeIdentifiers

struct AssemblyLab: View {
    @State private var experiment = AssemblyExperiment()
    @State private var field = AssemblyField.strain
    @State private var showMesh = false
    @State private var smoothFields = true
    @State private var exportMessage: String?
    @State private var showInitial = false
    @State private var showVelocity = false
    @State private var showPieceTints = true
    @State private var showTrails = true
    @State private var gasView = GasView.pressure
    @State private var showGasArrows = false
    @State private var range = AssemblyFieldRange.standard
    @State private var measurements = false
    @State private var definition = false
    @State private var showMeshReport = false
    @State private var showPieces = false
    @State private var compare = false
    @State private var chooseRuns = false
    @State private var sceneGuide = false
    @State private var study = false
    @State private var library = false
    @State private var savedExperiments = false
    @State private var studySmokeResult: Result<AssemblyStudy, Error>?
    @State private var signal = 0
    @State private var replacement: Replacement?
    @State private var confirmReplacement = false
    @State private var pasteSheet = false
    @State private var pasteText = ""
    @State private var pasteProblem: String?
    @State private var scenarioLibrary = false
    @State private var scenario: ScenarioSession?
    @State private var pendingScenario: (session: ScenarioSession, calculate: Bool)?
    @State private var scenarioToken: UUID?
    @State private var scenarioResults = false
    @State private var confirmScenario = false
    @State private var confirmLongRun: RunCostEstimate?
    @State private var showStart = true
    /// The example gallery opened on purpose from the New menu, even over an open assembly or replay.
    @State private var galleryOpen = false
    @State private var startChoice: StartExample?
    @State private var addByNumbers = false
    /// Height of the readouts under the canvas, set by dragging the bar between them (a big monitor can give the canvas more).
    @AppStorage("lowerPaneHeight") private var lowerPaneHeight = 300.0
    @State private var lowerPaneDragStart: Double?

    private struct Replacement {
        let scene: AssemblyScene
        let title: String
        var url: URL? = nil
        /// Opened from pasted text: keep the scene exactly as written, like a file (no workshop heat default).
        var fromText = false
        var field = AssemblyField.stress
        var signal = 0
    }
    private let timer = Timer.publish(every: 1.0 / 60, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        BuildPalette(experiment: experiment)
                        AssemblyCanvas(experiment: experiment, field: field, showMesh: showMesh, smooth: smoothFields,
                                       showInitial: showInitial, showVelocity: showVelocity, showPieceTints: showPieceTints, showTrails: showTrails,
                                       gasView: gasView, gasPeak: gasRunPeak, showGasArrows: showGasArrows, limit: fieldLimit)
                            .frame(minHeight: 250, maxHeight: .infinity)
                    }
                    paneDivider
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 10) {
                            if !experiment.solving { AssemblyComputationStatus(experiment: experiment) }
                            indicators
                            trace
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 40, maxHeight: lowerPaneHeight)
                    // The picture keeps its minimum height first; the readouts then take up to their dragged height.
                    .layoutPriority(1)
                    // Timeline, Play, Calculate and Compare stay on screen; only the readouts above them scroll.
                    if experiment.frames.count > 1 { timeline; stepStrip }
                    if experiment.clip != nil || experiment.slowing || experiment.slowNote != nil { slowMotionBanner }
                    if scenario != nil { scenarioBanner }
                    if experiment.solving { AssemblyComputationStatus(experiment: experiment) }
                    status
                }
                AssemblyEditor(experiment: experiment).frame(width: 315)
            }
        }
        .padding(20)
        .background(Color(red: 0.055, green: 0.085, blue: 0.116))
        .foregroundStyle(assemblyInk)
        .overlay {
            if galleryOpen || (showStart && experiment.frame == nil && experiment.canEdit) {
                ZStack {
                    Color.black.opacity(0.55)
                    StartScreen(chosen: startChoice, choose: chooseStart, fire: fireStart) { showStart = false; galleryOpen = false }
                }
            }
        }
        .onReceive(timer) { _ in experiment.tick() }
        .onDisappear { experiment.pause() }
        .task { await startup() }
        .sheet(isPresented: $compare) {
            if let reference = experiment.reference {
                comparisonView(reference, experiment.current)
            }
        }
        .sheet(isPresented: $chooseRuns) {
            ChooseRunsSheet(runs: experiment.history) { first, second in AnyView(comparisonView(first, second)) }
        }
        .sheet(isPresented: $showMeshReport) { meshReport }
        .sheet(isPresented: $sceneGuide) { SceneFormatGuide() }
        .sheet(isPresented: Binding(get: { experiment.showMergeBlocked }, set: { experiment.showMergeBlocked = $0 })) {
            MergeBlockedSheet(experiment: experiment)
        }
        .sheet(isPresented: $addByNumbers) { AddByNumbersSheet(experiment: experiment) }
        // The Build menu (AboutCredits.swift) reaches this window's experiment and the Add by numbers sheet through these.
        .focusedSceneValue(\.assemblyExperiment, experiment)
        .focusedSceneValue(\.showAddByNumbers, $addByNumbers)
        .sheet(isPresented: $savedExperiments) { SavedExperimentsSheet { open($0) } }
        .sheet(isPresented: $measurements) {
            ReplayMeasurements(scene: experiment.scene, frames: experiment.frames,
                               events: experiment.replay?.timeline ?? [], time: experiment.displayTime)
        }
        .sheet(isPresented: $study) {
            studyView
        }
        .sheet(isPresented: $scenarioLibrary, onDismiss: beginPendingScenario) {
            ScenarioLibraryView { chosen, settings, calculate in
                pendingScenario = (ScenarioSession(scenario: chosen, settings: settings), calculate)
                scenarioLibrary = false
            }
        }
        .sheet(isPresented: $scenarioResults) {
            if let scenario {
                ScenarioResultsView(session: scenario, first: experiment.reference, second: experiment.current) {
                    scenarioResults = false
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        compare = true
                    }
                }
            }
        }
        .confirmationDialog(longRunTitle, isPresented: Binding(get: { confirmLongRun != nil }, set: { if !$0 { confirmLongRun = nil } }),
                            titleVisibility: .visible, presenting: confirmLongRun) { _ in
            Button("Calculate Anyway") { confirmLongRun = nil; experiment.calculate() }
            Button("Cancel", role: .cancel) { confirmLongRun = nil }
        } message: { estimate in
            Text(longRunMessage(estimate))
        }
        .sheet(isPresented: $pasteSheet) { pasteSceneSheet }
        .confirmationDialog("Replace the unsaved assembly?", isPresented: $confirmScenario) {
            Button("Discard Changes and Continue", role: .destructive) { startScenario() }
            Button("Cancel", role: .cancel) { pendingScenario = nil }
        }
        .sheet(isPresented: $library, onDismiss: applyPendingReplacement) {
            ExperimentLibrary { scene, name in
                replacement = Replacement(scene: scene, title: name)
                library = false
            }
        }
        .alert("Assembly", isPresented: Binding(get: { experiment.error != nil }, set: { if !$0 { experiment.error = nil; experiment.clampOffer = nil } })) {
            if experiment.clampOffer != nil {
                Button("Move to Allowed Values") { experiment.applyClampOffer() }
            }
            Button(experiment.clampOffer != nil ? "Leave It" : "OK", role: .cancel) {}
        } message: {
            Text(experiment.error ?? "")
        }
        .confirmationDialog("Replace the unsaved assembly?", isPresented: $confirmReplacement) {
            Button("Save and Continue") {
                if save() { applyReplacement(refreshFile: true) }
                else { replacement = nil }
            }
            Button("Discard Changes", role: .destructive) { applyReplacement() }
            Button("Cancel", role: .cancel) { replacement = nil }
        }
    }

    // MARK: Run cost

    private func chooseStart(_ example: StartExample) {
        do {
            let picked = try example.scene()
            startChoice = example
            replacement = Replacement(scene: picked.scene, title: picked.title, field: picked.field)
            // From the gallery over a finished or edited assembly, ask before replacing unsaved work.
            if galleryOpen { applyPendingReplacement() } else { applyReplacement() }
        } catch { experiment.error = error.localizedDescription }
    }

    private func fireStart() {
        showStart = false
        galleryOpen = false
        requestCalculate()
    }

    private func requestCalculate() {
        let estimate = experiment.estimate
        if estimate.seconds > RuntimeWarnings.thresholds.confirm { confirmLongRun = estimate }
        else { experiment.calculate() }
    }

    private var longRunTitle: String {
        guard let estimate = confirmLongRun else { return "" }
        return estimate.seconds > RuntimeWarnings.thresholds.long
            ? "Long run: \(RunCostEstimate.duration(estimate.seconds)) estimated"
            : "This run is estimated at \(RunCostEstimate.duration(estimate.seconds))"
    }

    private func longRunMessage(_ estimate: RunCostEstimate) -> String {
        var text = "\(Int(estimate.steps).formatted()) steps for \(replayTime(experiment.scene.duration - experiment.simulation.time)) of simulated time. "
            + experiment.simulation.timestep.explanation + "\n\n" + estimate.laneNote + "\n\n" + estimate.uncertainty
        if estimate.seconds > RuntimeWarnings.thresholds.long {
            text += "\n\nThis is longer than your long-run threshold. To shorten it without weakening any safeguard: shorten the duration, use a coarser mesh, or turn off Material fracture on stiff bodies. You can cancel at any time and keep the partial result."
        }
        return text
    }

    @ViewBuilder
    private var estimateNote: some View {
        let estimate = experiment.estimate
        if estimate.seconds > RuntimeWarnings.thresholds.show {
            Text("Estimated run time: \(RunCostEstimate.range(estimate.seconds))")
                .foregroundStyle(estimate.seconds > RuntimeWarnings.thresholds.confirm ? assemblyAmber : .secondary)
                .hoverHelp(experiment.simulation.timestep.explanation + " " + estimate.laneNote + " " + estimate.uncertainty)
        }
    }

    private var studyView: some View {
        var view = AssemblyStudyView(scene: experiment.scene, selectedBody: experiment.selectedPart)
        if CommandLine.arguments.contains("--study-smoke") {
            view.smokeResult = { studySmokeResult = $0 }
        }
        return view
    }

    /// Side by side when both runs kept their pictures, otherwise the traces only.
    @ViewBuilder
    private func comparisonView(_ first: AssemblyComparison, _ second: AssemblyComparison) -> some View {
        if let firstReplay = first.replay, let secondReplay = second.replay {
            AssemblyFieldComparison(reference: first, current: second, first: firstReplay, second: secondReplay, field: field)
        } else {
            ComparisonView(reference: first, current: second)
        }
    }

    // MARK: Scenarios

    private var scenarioBanner: some View {
        let session = scenario!
        let state: String = switch session.stage {
        case .first: "Calculating case A (1 of 2)…"
        case .second: "Case A pinned. Calculating case B (2 of 2)…"
        case .finished: experiment.reference == nil ? "Case A is no longer pinned." : "Case A pinned. Showing case B. Edit and rerun B to compare variations."
        case .stopped(let reason): reason
        }
        return HStack(spacing: 8) {
            Label("Scenario · \(session.scenario.rawValue)", systemImage: session.scenario.icon)
                .font(.callout.weight(.semibold)).foregroundStyle(assemblyMint)
            Text(state).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Button("Results", systemImage: "tablecells") { experiment.pause(); scenarioResults = true }
                .disabled(experiment.solving || experiment.reference?.replay == nil || experiment.replay == nil)
            Button("End Scenario", systemImage: "xmark") {
                scenarioToken = nil
                scenario = nil
            }.labelStyle(.iconOnly).hoverHelp("Stop tracking this scenario. The current assembly stays loaded.")
        }
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(assemblyMint.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func beginPendingScenario() {
        guard pendingScenario != nil else { return }
        experiment.pause()
        if experiment.isDirty { confirmScenario = true } else { startScenario() }
    }

    private func startScenario() {
        guard let pending = pendingScenario else { return }
        pendingScenario = nil
        let token = UUID()
        scenarioToken = token
        Task { await runScenario(pending.session, calculate: pending.calculate, token: token) }
    }

    @discardableResult
    private func runScenario(_ chosen: ScenarioSession, calculate: Bool, token: UUID) async -> Bool {
        var session = chosen
        scenario = calculate ? session : nil
        field = switch session.scenario {
        case .elasticContrast, .bondedLayers: .pressure
        case .elasticVersusYielding, .strainHardening: .plastic
        case .interfaceFailure: .damage
        }
        func finish(_ index: Int) async -> Bool {
            experiment.calculate()
            while experiment.solving { try? await Task.sleep(for: .milliseconds(50)) }
            guard scenarioToken == token else { return false }
            guard experiment.finished else {
                session.stage = .stopped("Case \(index == 0 ? "A" : "B") stopped before the end. Resume it or start the scenario again.")
                scenario = session
                return false
            }
            return true
        }
        do {
            try experiment.load(session.scenario.scene(session.settings, case: 0), title: session.title(case: 0))
            guard calculate else { return true }
            guard await finish(0) else { return false }
            experiment.pin()
            session.stage = .second
            scenario = session
            try experiment.load(session.scenario.scene(session.settings, case: 1), title: session.title(case: 1))
            guard await finish(1) else { return false }
            session.stage = .finished
            scenario = session
            scenarioResults = true
            return true
        } catch {
            experiment.error = error.localizedDescription
            scenario = nil
            return false
        }
    }

    private func scenarioSmoke(report: URL) async {
        var checks: [String] = []
        try? await Task.sleep(for: .milliseconds(400))
        scenarioLibrary = true
        for _ in 0..<20 where !NSApplication.shared.windows.contains(where: { $0.attachedSheet?.isVisible == true }) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        checks.append("native scenario library=\(NSApplication.shared.windows.contains { $0.attachedSheet?.isVisible == true })")
        scenarioLibrary = false
        try? await Task.sleep(for: .milliseconds(400))
        for chosen in LabScenario.allCases {
            let token = UUID()
            scenarioToken = token
            let started = ProcessInfo.processInfo.systemUptime
            let ran = await runScenario(ScenarioSession(scenario: chosen, settings: chosen.defaultSettings), calculate: true, token: token)
            let report = experiment.reference.flatMap { a in
                a.replay.flatMap { ra in experiment.replay.flatMap { rb in
                    chosen.report(.init(scene: a.scene, replay: ra), .init(scene: experiment.scene, replay: rb))
                } }
            }
            checks.append(String(format: "%@ ran both cases and measured=%@ (%.1f s)", chosen.rawValue,
                                 String(ran && report != nil && scenario?.stage == .finished), ProcessInfo.processInfo.systemUptime - started))
            if let report { checks.append("  " + report.finding) }
            for _ in 0..<20 where !NSApplication.shared.windows.contains(where: { $0.attachedSheet?.isVisible == true }) {
                try? await Task.sleep(for: .milliseconds(100))
            }
            checks.append("  results sheet=\(scenarioResults && NSApplication.shared.windows.contains { $0.attachedSheet?.isVisible == true })")
            scenarioResults = false
            try? await Task.sleep(for: .milliseconds(400))
        }
        // Edit case B of the last scenario and rerun it against the pinned case A.
        let pinned = experiment.reference?.samples
        experiment.reset()
        let striker = experiment.scene.parts[1].id
        experiment.updatePart(striker) { $0.velocity.y = -1.9 }
        experiment.calculate()
        while experiment.solving { try? await Task.sleep(for: .milliseconds(50)) }
        let edited = experiment.reference.flatMap { a in
            a.replay.flatMap { ra in experiment.replay.flatMap { rb in
                LabScenario.interfaceFailure.report(.init(scene: a.scene, replay: ra), .init(scene: experiment.scene, replay: rb))
            } }
        }
        checks.append("edited case B rerun against pinned A=\(experiment.finished && experiment.reference?.samples == pinned && edited != nil && experiment.scene.parts[1].velocity.y == -1.9)")
        if let edited { checks.append("  " + edited.finding) }
        do {
            try (checks.joined(separator: "\n") + "\n").write(to: report, atomically: true, encoding: .utf8)
        } catch { exit(EXIT_FAILURE) }
        exit(checks.contains { $0.contains("=false") } ? EXIT_FAILURE : EXIT_SUCCESS)
    }

    private func applyPendingReplacement() {
        guard replacement != nil else { return }
        experiment.pause()
        if experiment.isDirty {
            confirmReplacement = true
        } else {
            applyReplacement()
        }
    }

    private func applyReplacement(refreshFile: Bool = false) {
        guard let next = replacement else { return }
        replacement = nil
        do {
            let builtIn = next.url == nil && !next.fromText && !refreshFile
            let opened = if refreshFile, let url = next.url { try AssemblyScene.open(url) } else { next.scene }
            // Examples built inside the app start with heat softening on; anything opened from a file keeps its own setting.
            let scene = builtIn ? opened.withHeatDefault() : opened
            try experiment.load(scene, title: next.title, url: next.url)
            let heats = scene.heatSofteningOn && scene.parts.contains { HeatSoftening.law(for: $0.material) != nil }
            field = heats && (next.field == .stress || next.field == .warming) ? .temperature : next.field
            signal = next.signal
        } catch { experiment.error = error.localizedDescription }
    }

    private func loadPreset(_ scene: AssemblyScene, title: String) {
        replacement = Replacement(scene: scene, title: title)
        applyPendingReplacement()
    }

    /// A grab bar: drag up to give the readouts more room, down to give the picture more.
    private var paneDivider: some View {
        Capsule().fill(assemblyInk.opacity(0.28)).frame(width: 56, height: 5)
            .frame(maxWidth: .infinity, minHeight: 12)
            .contentShape(Rectangle())
            .hoverHelp("Drag up or down to resize the readouts below the picture. Double-click to reset.")
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { drag in
                    let start = lowerPaneDragStart ?? lowerPaneHeight
                    lowerPaneDragStart = start
                    lowerPaneHeight = min(700, max(70, start - drag.translation.height))
                }
                .onEnded { _ in lowerPaneDragStart = nil })
            .onTapGesture(count: 2) { lowerPaneHeight = 300 }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(experiment.title).font(.system(size: 24, weight: .semibold)).lineLimit(1)
                    .hoverHelp(experiment.fileURL?.path ?? experiment.title)
                HStack(spacing: 8) {
                    Text(experiment.canEdit ? "Edit assembly" : "Inspect run")
                        .foregroundStyle(assemblyMint)
                    if experiment.isDirty {
                        Label("Unsaved changes", systemImage: "circle.fill").foregroundStyle(assemblyAmber)
                    }
                }.font(.caption)
            }
            Spacer(minLength: 8)
            Button("Study", systemImage: "chart.line.uptrend.xyaxis") {
                experiment.pause()
                experiment.placingGauge = false
                experiment.linkPlacement = nil
                study = true
            }
            .disabled(experiment.scene.parts.isEmpty || experiment.simulation.initialIssue != nil)
            Button("Browse Examples", systemImage: "books.vertical") {
                experiment.pause()
                experiment.placingGauge = false
                experiment.linkPlacement = nil
                library = true
            }
            // The Scenarios button is hidden (2026-11-26): its solver tests use the simplified soft material, which
            // Joseph asked not to see. They still run in the automatic checks and the app's scenario smoke test.
            .disabled(experiment.solving)
            .hoverHelp("Read about each ready-made example, see its picture and settings, then load it.")
            Menu("New", systemImage: "doc.badge.plus") {
                Button("Blank Assembly") { loadPreset(AssemblyScene(), title: "Untitled assembly") }
                Button("Example Gallery…", systemImage: "square.grid.2x2") {
                    experiment.pause()
                    startChoice = nil
                    galleryOpen = true
                }
                .disabled(experiment.solving)
                .hoverHelp("The picture gallery of ready-made jobs from the start screen. Pick one and press Launch.")
                Divider()
                Menu("Showcases") {
                    ForEach(ShowcasePreset.allCases) { preset in
                        Button(preset.rawValue) {
                            do {
                                replacement = Replacement(scene: try preset.scene(), title: preset.rawValue)
                                applyPendingReplacement()
                            } catch { experiment.error = error.localizedDescription }
                        }
                        .help(preset.description)
                    }
                    Divider()
                    Button("Metal Impact Example") {
                        replacement = Replacement(scene: .metalImpactExample(), title: "Metal impact example",
                                                  field: .plastic, signal: 7)
                        applyPendingReplacement()
                    }
                }
                Menu("Layered materials") {
                    ForEach(LayeredExample.allCases, id: \.self) { example in
                        Button(example.rawValue) {
                            do {
                                replacement = Replacement(scene: try example.scene(), title: example.rawValue, field: .damage)
                                applyPendingReplacement()
                            } catch { experiment.error = error.localizedDescription }
                        }
                        .help(example.description)
                    }
                }
                Menu("Everyday rubber examples") {
                    ForEach(RealLabExample.allCases, id: \.self) { example in
                        Button(example.rawValue) {
                            do {
                                replacement = Replacement(scene: try example.scene(), title: example.rawValue)
                                applyPendingReplacement()
                            } catch { experiment.error = error.localizedDescription }
                        }
                        .help(example.description)
                    }
                }
            }.fixedSize()
            Menu("Open", systemImage: "folder") {
                Button("Choose a File…") { open() }
                    .keyboardShortcut("o", modifiers: .command)
                Button("Paste a Scene from Text…") { pasteText = ""; pasteProblem = nil; pasteSheet = true }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
                Button("Open from Clipboard") { openClipboard() }
                Button("All Saved Experiments…") { savedExperiments = true }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                let recent = SavedExperiments.recent().prefix(5)
                if !recent.isEmpty {
                    Divider()
                    Section("Recent") {
                        ForEach(Array(recent), id: \.self) { url in
                            Button(SavedExperiments.title(url)) { open(url) }
                        }
                    }
                }
            } primaryAction: { open() }
            .fixedSize()
            .hoverHelp("Open a saved experiment. Click for the file chooser, or use the arrow for recent and all saved experiments.")
            Button("Save", systemImage: "square.and.arrow.down") { save() }
                .keyboardShortcut("s", modifiers: .command)
            Menu {
                Button("Save As…") { save(asNewFile: true) }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Divider()
                Button("Export a Copy…") { exportCopy() }
                Button("Reload from Disk") { reloadFromDisk() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(experiment.fileURL == nil)
                Button("Scene JSON Format…") { sceneGuide = true }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .accessibilityLabel("More file actions")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private var metalScale: Bool {
        experiment.scene.parts.contains {
            $0.material.provenance != nil || $0.bondedLayer?.material.provenance != nil
                || $0.bondedLayer?.third?.material.provenance != nil
        }
    }

    /// Largest value of the chosen gas picture in the whole run, so colours stay put while the replay plays.
    private var gasRunPeak: Double {
        experiment.frames.reduce(0) { best, frame in frame.gas.reduce(best) { max($0, gasView.peak($1)) } }
    }

    private var fieldLimit: Double {
        if field == .temperature, range == .standard, experiment.frames.count > 1 { return experiment.runHeatPeak }
        return field.limit(for: range, frame: experiment.frame, metal: metalScale)
    }

    /// Slow-motion controls: play speed chips down to 1/50 and frame stepping, one frame or ten at a time.
    private var stepStrip: some View {
        HStack(spacing: 6) {
            Text("Speed").font(.caption).foregroundStyle(.secondary)
            ForEach([0.02, 0.1, 0.25, 0.5, 1.0], id: \.self) { speed in
                Button(speed == 1 ? "1×" : "1/\(Int((1 / speed).rounded()))×") { experiment.playbackSpeed = speed }
                    .buttonStyle(.bordered)
                    .tint(experiment.playbackSpeed == speed ? assemblyMint : nil)
            }
            Divider().frame(height: 14)
            Button("−10", systemImage: "backward.fill") { experiment.stepFrame(by: -10) }
                .hoverHelp("Back ten calculated frames")
            Button("−1", systemImage: "backward.frame.fill") { experiment.stepFrame(by: -1) }
                .hoverHelp("Back one calculated frame")
            Button(experiment.running ? "Pause" : "Play", systemImage: experiment.running ? "pause.fill" : "play.fill") { experiment.toggle() }
                .labelStyle(.iconOnly)
            Button("+1", systemImage: "forward.frame.fill") { experiment.stepFrame(by: 1) }
                .hoverHelp("Forward one calculated frame")
            Button("+10", systemImage: "forward.fill") { experiment.stepFrame(by: 10) }
                .hoverHelp("Forward ten calculated frames")
            Text("frame \(experiment.frameIndex + 1) of \(experiment.playbackFrames.count)")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            Spacer()
        }
        .controlSize(.small)
        .disabled(experiment.solving)
    }

    private var timeline: some View {
        HStack(spacing: 7) {
            Button("Restart Replay", systemImage: "backward.end.fill") { experiment.seek(to: experiment.playbackStart) }
                .labelStyle(.iconOnly)
            Button("Previous Frame", systemImage: "backward.frame.fill") { experiment.stepFrame(by: -1) }
                .labelStyle(.iconOnly).disabled(experiment.frameIndex == 0)
            Slider(value: Binding(get: { experiment.displayTime }, set: { experiment.seek(to: $0) }),
                   in: experiment.playbackStart...max(experiment.playbackStart + 1e-12, experiment.playbackDuration)) { Text("Replay time") }
                .accessibilityValue(replayTime(experiment.displayTime))
                .hoverHelp(experiment.showingBlend ? AssemblyExperiment.blendNote : "Drag to move through the recorded run.")
            Button("Next Frame", systemImage: "forward.frame.fill") { experiment.stepFrame(by: 1) }
                .labelStyle(.iconOnly).disabled(experiment.frameIndex == experiment.playbackFrames.count - 1)
            Text(replayTime(experiment.displayTime)).font(.caption.monospacedDigit()).fixedSize()
            Menu("Events") {
                ForEach(experiment.replay?.timeline ?? []) { event in
                    Button("\(event.label) · \(replayTime(event.time))") { experiment.seek(to: event.time) }
                }
            }.fixedSize().disabled(experiment.replay?.timeline.isEmpty != false)
            if experiment.clip != nil {
                Button("Whole Run", systemImage: "arrow.uturn.backward") { experiment.exitClip() }
                    .hoverHelp("Return to the whole recorded run at this moment")
            } else {
                Menu("Slow Down Here") {
                    ForEach(slowSpans, id: \.self) { span in
                        Button("Recalculate \(replayTime(span)) around this moment") { experiment.slowDown(span: span) }
                    }
                }
                .fixedSize().disabled(!experiment.canSlowDown)
                .hoverHelp("Recalculate a short stretch around the shown moment from a saved checkpoint, keeping far more solver steps, and play it slowly. Every frame is calculated; nothing is interpolated.")
            }
            Button("Copy Summary", systemImage: "doc.on.clipboard") {
                guard let replay = experiment.replay else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(replay.textSummary(scene: experiment.scene, frameIndex: experiment.frameIndex), forType: .string)
            }
            .labelStyle(.iconOnly)
            .hoverHelp("Copy a text summary of this run at the frame shown, to paste into chat")
            .disabled(experiment.replay == nil || experiment.clip != nil)
        }
        .controlSize(.small)
        .disabled(experiment.solving)
    }

    /// Stretches offered by Slow Down Here, as fractions of the run's length.
    private var slowSpans: [Double] {
        let duration = experiment.scene.duration
        return [duration / 100, duration / 40, duration / 15]
    }

    private var slowMotionBanner: some View {
        HStack(spacing: 8) {
            if experiment.slowing {
                ProgressView().controlSize(.small)
                Text("Recalculating this stretch from a saved checkpoint…").foregroundStyle(.secondary)
                Button("Cancel") { experiment.cancelSlowDown() }
            } else if let clip = experiment.clip {
                Text("Calculated").bold().foregroundStyle(assemblyMint)
                Text("Slowed down: \(replayTime(clip.end - clip.start)) recalculated, "
                     + (clip.stride == 1 ? "every solver step" : "every \(clip.stride) solver steps")
                     + " · \(clip.frames.count) frames")
                if clip.isExact {
                    Text("Matches the original run at all \(clip.shared) shared frames").foregroundStyle(assemblyMint)
                        .hoverHelp("Frames this clip shares with the whole run were compared bit for bit.")
                } else if clip.shared == 0 {
                    Text("No shared frames to compare with the original run").foregroundStyle(.secondary)
                } else {
                    Text("Differs from the original run at \(clip.shared - clip.reproduced) of \(clip.shared) shared frames")
                        .foregroundStyle(assemblyAmber)
                        .hoverHelp("The recalculation did not reproduce the original run exactly. Treat this clip with caution and report it.")
                }
            } else if let note = experiment.slowNote {
                Text(note).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .font(.caption)
    }

    private var status: some View {
        HStack(spacing: 8) {
            if experiment.solving {
                if experiment.computation == nil { ProgressView("Starting calculation…").controlSize(.small) }
            } else if experiment.frames.count > 1 {
                Button(experiment.running ? "Pause" : "Play", systemImage: experiment.running ? "pause.fill" : "play.fill") {
                    experiment.toggle()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.space, modifiers: [])
                Picker("Replay speed", selection: Binding(get: { experiment.playbackSpeed }, set: { experiment.playbackSpeed = $0 })) {
                    ForEach([0.02, 0.05, 0.1, 0.25, 0.5, 1, 2, 4], id: \.self) { Text("\($0.formatted())×").tag($0) }
                }.labelsHidden().fixedSize()
                .hoverHelp("At 1×, replay takes five seconds to show the recorded interval.")
                if experiment.canRun { Button("Resume Calculation", action: requestCalculate) }
                Menu("Run Again", systemImage: "arrow.triangle.2.circlepath") {
                    ForEach([(0.5, "Half speed"), (2.0, "Double speed"), (0.8, "20% slower"), (1.25, "25% faster")], id: \.0) { factor, label in
                        Button(label) { if experiment.prepareRerun(speedFactor: factor) { requestCalculate() } }
                    }
                }
                .fixedSize()
                .disabled(experiment.samples.count < 2 || experiment.solving)
                .hoverHelp("Keep this run, change every moving body's speed, and calculate again. Then press Compare Runs… to see the two side by side. Speeds stop at 1000 m/s.")
                Button("Edit a Copy", systemImage: "square.and.pencil", action: experiment.editCopy)
                    .disabled(experiment.samples.count < 2)
                    .hoverHelp("Keep this result and return to editing a copy of its setup. Calculate again, then press Compare Runs… Nothing is lost.")
            } else {
                Button("Calculate", systemImage: "play.fill", action: requestCalculate)
                    .buttonStyle(.borderedProminent)
                    .disabled(!experiment.canRun)
                    .keyboardShortcut(.space, modifiers: [])
                if experiment.canRun { estimateNote }
            }
            Button("Reset Run", systemImage: "arrow.counterclockwise", action: experiment.reset)
                .labelStyle(.iconOnly)
                .disabled(experiment.canEdit || experiment.solving)
                .hoverHelp("Return to the authored assembly and clear this run. Completed runs stay in the run history.")
            Spacer()
            Button("Measurements", systemImage: "chart.xyaxis.line") { experiment.pause(); measurements = true }
                .disabled(experiment.frames.count < 2 || experiment.solving)
            Button("Compare Runs…", systemImage: "rectangle.split.2x1") { experiment.pause(); chooseRuns = true }
                .disabled(experiment.history.count < 2 || experiment.solving)
                .hoverHelp(experiment.history.count >= 2
                    ? "Pick any two runs you have calculated here and see them next to each other, with what you changed between them."
                    : "Needs two finished runs. Calculate once, change something (or use Run Again, which changes the speed for you), then calculate again.")
            Button("Refine", systemImage: "square.grid.3x3", action: experiment.refine)
                .labelStyle(.iconOnly)
                .hoverHelp("Pin this run and refine bodies that use the assembly mesh")
                .disabled(!experiment.canRefine || experiment.solving)
        }
        .font(.callout).controlSize(.small)
    }

    private var indicators: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if experiment.canEdit {
                    Picker("Snap", selection: Binding(get: { experiment.gridStep }, set: { experiment.gridStep = $0 })) {
                        Text("Off").tag(0.0)
                        Text("1 mm").tag(0.001)
                        Text("5 mm").tag(0.005)
                        Text("10 mm").tag(0.010)
                    }
                    .fixedSize()
                    .hoverHelp("Snap dragged body centers to a world-coordinate grid")
                } else if experiment.frame != nil {
                    Picker("Result field", selection: $field) {
                        ForEach(AssemblyField.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().fixedSize()
                    Picker("Color range", selection: $range) {
                        ForEach(AssemblyFieldRange.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().fixedSize().disabled(field == .damage)
                    Menu("Overlays") {
                        Toggle("Initial geometry", isOn: $showInitial)
                        Toggle("Piece colours", isOn: $showPieceTints)
                            .hoverHelp("Each separate piece gets its own tint. They are hidden automatically while a heat view is on.")
                        Toggle("Flying-piece trails", isOn: $showTrails)
                            .hoverHelp("White streaks behind small pieces that have broken off. Length and glow are an illustration of the piece's calculated speed and temperature.")
                        Toggle("Body velocity", isOn: $showVelocity)
                            .hoverHelp("Arrows indicate center-of-mass velocity direction. Length uses a compressed display scale.")
                        if experiment.frames.contains(where: { !$0.gas.isEmpty }) {
                            Picker("Gas picture", selection: $gasView) {
                                ForEach(GasView.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                            Toggle("Gas flow arrows", isOn: $showGasArrows)
                                .hoverHelp("Short arrows show which way the gas is moving. Length is on a compressed scale.")
                        }
                    }.fixedSize()
                }
                Toggle("Smooth", isOn: $smoothFields).toggleStyle(.checkbox)
                    .hoverHelp("On: interpolated display of the calculated field (superconvergent patch recovery of per-element values). Off: raw per-element colors. The calculation is identical either way.")
                Toggle("Show mesh", isOn: $showMesh).toggleStyle(.checkbox)
                    .hoverHelp("Draw the actual simulation mesh. Amber outlines indicate thin reference triangles.")
                Menu("Export", systemImage: "square.and.arrow.up") {
                    Button("Results for ParaView (.pvd + .vtu)…") {
                        exportMessage = ResultsExportActions.exportParaView(frames: experiment.frames, suggestedName: experiment.title)
                    }
                    Button("Current frame as PNG…") {
                        exportMessage = ResultsExportActions.savePNG(frame: experiment.calculatedFrame, field: field, limit: fieldLimit, title: experiment.title)
                    }
                }.fixedSize().disabled(experiment.frames.isEmpty)
                .hoverHelp("Write the calculated results to files. Values are exactly what the solver recorded.")
                .alert("Export", isPresented: Binding(get: { exportMessage != nil }, set: { if !$0 { exportMessage = nil } })) {
                    Button("OK") { exportMessage = nil }
                } message: { Text(exportMessage ?? "") }
                if experiment.canEdit {
                    Button("Mesh Report", systemImage: "square.grid.3x3") {
                        showMesh = true
                        showMeshReport = true
                    }
                    .disabled(experiment.scene.parts.isEmpty)
                    .hoverHelp("Check triangle counts and shape quality for the starting assembly")
                    if experiment.linkPlacement != nil {
                        Button("Cancel Link", role: .cancel) { experiment.linkPlacement = nil }
                            .keyboardShortcut(.cancelAction)
                    } else {
                        Button(experiment.placingGauge ? "Cancel gauge" : "Place gauge", systemImage: "scope") {
                            experiment.placingGauge.toggle()
                        }
                        .disabled(!experiment.canEdit || experiment.scene.parts.isEmpty || experiment.gauges.count >= AssemblyGauge.limit)
                    }
                }
                Spacer(minLength: 0)
            }
            .controlSize(.small)
            if let placement = experiment.linkPlacement {
                let source = placement.first.flatMap { anchor in experiment.scene.parts.first { $0.id == anchor.body }?.name }
                let instruction = if let source {
                    placement.needsOtherBody
                        ? "Choose a different body for the second anchor. First anchor is on \(source)."
                        : "Click material on a second body. First anchor is on \(source)."
                } else {
                    "Click material on the first body to place an anchor."
                }
                Label(instruction, systemImage: "scope").font(.caption).foregroundStyle(assemblyMint)
            } else if experiment.placingGauge {
                Text("Click inside a body to place a material gauge.").font(.caption).foregroundStyle(assemblyMint)
            }
            if let reason = experiment.simulation.initialIssue ?? experiment.simulation.failure {
                Label(reason, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(assemblyAmber)
                if let report = experiment.simulation.stopReport {
                    DisclosureGroup("Stop details") {
                        Text(report).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }.font(.caption)
                    .hoverHelp("What the solver measured at the step that stopped the run: which bodies, how deep they overlapped, the most squashed triangle, what set the time step, and where the energy was. Measurements, not a diagnosis.")
                }
            } else if let note = experiment.initialMotionNote {
                Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(assemblyAmber)
            }
            if experiment.simulation.failure == nil, let squeeze = experiment.simulation.squeezeWarning {
                Label(squeeze, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(assemblyAmber)
                    .fixedSize(horizontal: false, vertical: true)
            } else if experiment.simulation.time == 0, let thin = experiment.simulation.thinLayerWarning {
                Label(thin, systemImage: "info.circle").font(.caption).foregroundStyle(assemblyAmber)
                    .fixedSize(horizontal: false, vertical: true)
                    .hoverHelp("Measured on the actual mesh: the line straight across each thin body's thinnest part, and how many rows of triangles it crosses. Never blocks a run.")
            }
            if let frame = experiment.frame {
                playbackIndicator(frame)
            }
            if !experiment.scene.parts.isEmpty { readout }
            if let index = experiment.selectedIndex,
               let reading = experiment.calculatedFrame?.bodies[index].fracture ?? experiment.simulation.fractureReading(index) {
                fractureReadout(index, reading)
            }
        }
    }

    @ViewBuilder private func playbackIndicator(_ frame: AssemblyReplayFrame) -> some View {
        HStack(spacing: 9) {
            if smoothFields { SmoothFieldLegend(field: field, limit: fieldLimit) }
            else { AssemblyFieldLegend(field: field, limit: fieldLimit) }
            Text(AssemblyField.layerLabel(smooth: smoothFields)).bold()
                .foregroundStyle(smoothFields ? assemblyAmber : assemblyMint)
                .hoverHelp(smoothFields ? "Element values from the solver, interpolated for a continuous look. The smoothing adds no solver resolution."
                                   : "Element values exactly as the solver recorded them.")
            Text(field.provenance).foregroundStyle(.secondary)
            if gasView != .off, let gas = frame.gas.first {
                Divider().frame(height: 12)
                GasLegend(view: gasView, gas: gas, runPeak: max(gasRunPeak, gasView.peak(gas)))
                Text("Solver output, averaged in blocks").foregroundStyle(.secondary).hoverHelp(GasView.provenance)
            }
            if field != .separation, frame.bodies.contains(where: { field.values($0).isEmpty }) {
                Text(field == .warming ? "Bodies that stayed elastic, or whose material has no specific heat in the Library, keep their own color."
                     : field == .plastic || field == .plasticWork ? "Elastic bodies have no plastic history, so they keep their own color."
                                       : "Bodies with no \(field.rawValue.lowercased()) data keep their own color.")
                    .foregroundStyle(.secondary)
                    .hoverHelp("A body that stays elastic records zero plastic strain, so the plastic-strain scale does not apply to it.")
            }
            Button("Field definition", systemImage: "info.circle") { definition = true }
                .labelStyle(.iconOnly).hoverHelp(field.definition)
                .popover(isPresented: $definition) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(field.rawValue).font(.headline)
                        Text(field.definition)
                        Text("Geometry and local values are from the selected recorded frame. Element colors are constant within each triangle. The legend clips values beyond its end colors.").foregroundStyle(.secondary)
                    }.font(.callout).padding(14).frame(width: 310)
                }
        }.font(.caption)
        if let index = experiment.selectedIndex {
            let state = frame.bodies[index]
            let values = field == .separation ? state.cracks.map(\.separation) : field.values(state)
            let reading = if let element = experiment.probeElement, experiment.probeBody == index, values.indices.contains(element), field != .separation {
                "Element \(element + 1) · \(field.display(values[element], limit: fieldLimit))"
            } else if let high = values.max() {
                field.signed ? "\(field.display(values.min() ?? 0, limit: fieldLimit)) to \(field.display(high, limit: fieldLimit))"
                    : "Peak \(field.display(high, limit: fieldLimit))"
            } else {
                field == .separation ? "No inserted faces" : "Field unavailable on this body"
            }
            let melt = field == .warming ? IllustrativeHeating.melting(state.body).map {
                String(format: " · hottest %.0f °C, starts to melt at %.0f °C", (values.max() ?? 0) + IllustrativeHeating.roomTemperature - 273.15, $0 - 273.15)
            } ?? "" : ""
            Text("\(experiment.scene.parts[index].name) · \(reading)\(melt)")
                .font(.caption.monospacedDigit()).lineLimit(1)
                .hoverHelp("Click a triangle in the viewer to follow its recorded element value.")
        }
        let active = frame.contacts.filter { $0.force > 0 }
        let contactLabel = active.max(by: { $0.force < $1.force }).map {
            let title = replayPairName($0.pair, scene: experiment.scene)
            return "Active contact · \(title) · \($0.force.formatted(.number.precision(.significantDigits(1...4)))) N/m"
        } ?? "No active contact in this frame"
        Text(contactLabel).font(.caption.monospacedDigit()).lineLimit(1)
            .hoverHelp("White outlines show bodies in active contact. A dot marks the largest recorded boundary-contact contribution when available.")
        if experiment.scene.parts.contains(where: { $0.bondedLayer != nil || $0.fracture != nil }) {
            Text("Dashed gray · permanent bond or crack face still holding    Solid red · crack that has opened")
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var meshReport: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Assembly mesh").font(.title2.weight(.semibold))
            Text("\(experiment.elementCount) triangles · \(TimestepDiagnosis.format(experiment.simulation.dt)) time step")
                .font(.callout).monospacedDigit()
            if let issue = experiment.simulation.initialIssue {
                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(assemblyAmber)
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    Text("Body")
                    Text("Triangles")
                    Text("Lowest quality")
                    Text("Thin triangles")
                }.fontWeight(.semibold)
                ForEach(experiment.displayIndices, id: \.self) { index in
                    let quality = experiment.meshQuality[index]
                    GridRow {
                        Text(experiment.scene.parts[index].name)
                        Text(quality.triangleCount.formatted())
                        Text(quality.minimum, format: .number.precision(.fractionLength(2)))
                        Text(quality.thinTriangles.count.formatted())
                            .foregroundStyle(quality.thinTriangles.isEmpty ? assemblyInk : assemblyAmber)
                    }
                }
            }.font(.callout).monospacedDigit()
            Text("An equilateral triangle scores 1. Thin triangles below 0.20 are marked amber. Geometry changes regenerate the mesh. Use the body’s Mesh settings to change its refinement.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Done") { showMeshReport = false }.keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(minWidth: 530)
    }

    private func fractureReadout(_ index: Int, _ reading: MaterialFractureReading) -> some View {
        let first = (experiment.calculatedFrame?.fragments ?? []).first {
            $0.onExposedFace && ($0.parts.x == index || $0.parts.y == index)
        }
        return DisclosureGroup(isExpanded: $showPieces) {
            let events = (experiment.calculatedFrame?.fragments ?? []).filter { $0.parts.x == index || $0.parts.y == index }
            let pieces = experiment.calculatedFrame?.bodies[index].pieces ?? experiment.simulation.materialPieces(index)
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                    GridRow {
                        Text("Piece")
                        Text("Mass (kg/m)")
                        Text("Center X / Y (mm)")
                        Text("VX / VY (m/s)")
                    }.foregroundStyle(.secondary)
                    ForEach(pieces) { piece in
                        GridRow {
                            Text("#\(piece.id + 1)")
                            Text(piece.mass, format: .number.precision(.fractionLength(3)))
                            Text(String(format: "%+.1f / %+.1f", 1000 * piece.center.x, 1000 * piece.center.y))
                            Text(String(format: "%+.3f / %+.3f", piece.velocity.x, piece.velocity.y))
                        }
                    }
                    ForEach(events.indices, id: \.self) { i in
                        let event = events[i]
                        let names = experiment.scene.parts
                        let a = names[event.parts.x].name, b = names[event.parts.y].name
                        let label = event.onExposedFace ? "New face" : "Contact"
                        Text("\(label) · \(a) #\(event.pieces.x + 1) / \(b) #\(event.pieces.y + 1) · \(event.time * 1000, specifier: "%.2f") ms · \(event.normalImpulse, specifier: "%.3f") N·s/m")
                            .gridCellColumns(4)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).font(.caption2.monospacedDigit())
            }.frame(height: min(88, 16 * Double(1 + pieces.count + events.count))).padding(.top, 6)
        } label: {
            HStack(spacing: 10) {
                metric("Pieces", String(reading.pieces))
                metric("Broken / inserted edges", "\(reading.failedEdges) / \(reading.insertedEdges)")
                metric("Crack length", reading.crackLength * 1000, "mm")
                metric("Face separation", reading.separation * 1000, "mm")
                metric("Material fracture", reading.dissipation, "J/m")
                if let first = first?.firstExposedTime { metric("New-face contact", first * 1000, "ms") }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(assemblyPanel, in: RoundedRectangle(cornerRadius: 8))
    }

    private var readout: some View {
        let s = experiment.simulation
        let frame = experiment.calculatedFrame
        let e = frame?.energies ?? s.energies
        let motion = experiment.relativeMotion
        let error = s.initialEnergy > 0 ? 100 * (e.total / s.initialEnergy - 1) : 0
        let maxForce = experiment.displayedLinks.map { abs($0.force) }.max() ?? 0
        let broken = experiment.displayedLinks.filter { $0.damage >= 1 }.count
        let openedCracks = (frame?.bodies ?? []).reduce(0) { $0 + $1.cracks.filter(\.failed).count }
        let overlapWarning = AssemblyScene.overlapAdvisory(peakRelative: frame?.peakRelativePenetration ?? s.peakRelativePenetration)
        return VStack(alignment: .leading, spacing: 6) {
        if let overlapWarning {
            Label(overlapWarning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(assemblyAmber)
                .fixedSize(horizontal: false, vertical: true)
        }
        DisclosureGroup {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                GridRow {
                    metric("Elastic", e.elastic, "J/m")
                    metric("Contact", e.contact, "J/m")
                    metric("Stored hardening", e.hardening, "J/m")
                    metric("Energy spent bending for good", e.plastic, "J/m")
                }
                GridRow {
                    metric("Fracture", e.fracture, "J/m")
                    metric("Stored cohesive", e.cohesive, "J/m")
                    metric("Max link load", maxForce, "N/m")
                    metric("Peak overlap", overlapText(relative: frame?.peakRelativePenetration ?? 0,
                                                       depth: frame?.peakPenetrationDepth ?? 0))
                }
                GridRow {
                    metric("Momentum X", (frame?.momentum ?? s.momentum).x, "N·s/m")
                    metric("Momentum Y", (frame?.momentum ?? s.momentum).y, "N·s/m")
                    metric("Angular momentum", frame?.angularMomentum ?? s.angularMomentum, "N·m·s/m")
                    metric("Energy error", error, "%")
                }
                if experiment.scene.heatSofteningOn {
                    let hottest = (frame?.bodies.flatMap(\.temperature).max()) ?? s.peakTemperature
                    let patch = frame?.hottestPatch(diameter: AssemblySimulation.hotPatchDiameter)
                        ?? s.hottestPatch(diameter: AssemblySimulation.hotPatchDiameter)
                    GridRow {
                        metric("Hottest spot", hottest.map { String(format: "%.0f °C", $0 - 273.15) } ?? "no metal that bends and heats")
                            .help("The single hottest triangle. It climbs as the mesh gets finer, because the heat lands in a thinner band. No heat flows away during the run.")
                        metric(String(format: "Hottest %.0f mm patch", 1000 * AssemblySimulation.hotPatchDiameter),
                               patch.map { String(format: "%.0f °C", $0 - 273.15) } ?? "–")
                            .help(String(format: "Temperature averaged over a %.0f mm wide disk around the hottest place. Steadier than the single hottest triangle when the mesh changes. No heat flows away during the run.", 1000 * AssemblySimulation.hotPatchDiameter))
                        metric("Heat softening", HeatSofteningNote.status(scene: experiment.scene, pastMelting: s.anyPastMelting))
                    }
                }
                if e.contactLoss > 0 {
                    GridRow {
                        metric("Lost to friction", e.contactLoss, "J/m")
                            .help("Work turned into heat where bodies slide on each other (Coulomb friction, typical dry values for each pair of materials; at very fast sliding real friction is usually lower). It warms the touching faces of metals that track heat.")
                    }
                }
                if experiment.scene.parts.contains(where: { $0.gasPocket?.enabled == true }) {
                    GridRow {
                        metric("Gas pocket (gas + outside air)", e.pocketGas, "J/m")
                        metric("Released into cavity", e.pocketReleased, "J/m")
                        metric("Unmodelled heat share (ledger only)", e.pocketHeat, "J/m")
                            .help("The part of the released energy that does not go into the gas, booked for the energy balance. It does not heat, soften or melt the solid wall.")
                        if let pocket = s.gasPocketReadings.first {
                            metric("Cavity pressure at end", pocket.pressure / 1e6, "MPa")
                        }
                    }
                    if let pocket = s.gasPocketReadings.first {
                        GridRow {
                            metric("Gas temperature at end", pocket.temperature - 273.15, "°C")
                                .help("The gas warms when squeezed or when energy is released into it, and cools as it expands (ideal gas, no heat flow to the walls).")
                            if pocket.isNonUniform {
                                metric("Note", String(format: "Sound needs %.1f× the time the pocket took to change to cross it, so real pressure would not be even. The pocket pressure shown is an average.", pocket.peakNonUniformity))
                            }
                            if pocket.isFlowModel {
                                metric("Pressure spread inside", 100 * pocket.pressureSpread, "%")
                                    .help("Highest minus lowest pressure in the pocket, as a share of the average. The flowing-gas model lets pressure differ from place to place (waves, jets).")
                            }
                            if let release = experiment.scene.parts[pocket.part].gasPocket?.release {
                                metric("Cavity fill", release.fillDescription)
                                    .help("Energy per kilogram and density come from the materials sheet when a fill is named. The gas it makes and the share of energy that goes into the gas are typical values, not from the sheet.")
                                metric("Set off", release.triggerDescription + ", " + ReactionTiming.outcome(started: pocket.releaseStart, runLength: experiment.scene.duration))
                                    .help("What set the release off and when. Heat and hard-hit thresholds are typical values for the fill, not measured; real initiation depends on more than these two numbers.")
                            }
                        }
                    }
                    if let pocket = s.gasPocketReadings.first, pocket.isFlowModel {
                        let channelsOn = experiment.scene.parts[pocket.part].gasPocket?.flow?.crackChannels == true
                        GridRow {
                            metric("Gas model", "Flowing gas (experimental)")
                                .help(GasFlow.limitations)
                            metric("Note", ([GasFlow.limitations] + (channelsOn ? [GasFlow.crackChannelLimitations] : []) + pocket.flowNotes).joined(separator: " "))
                        }
                    }
                    if let pocket = s.gasPocketReadings.first(where: { $0.breachTime != nil }), let breach = pocket.breachTime {
                        GridRow {
                            metric("Wall broke open at", breach * 1e6, "µs")
                            metric("Pressure when it opened", (pocket.breachPressure ?? 0) / 1e6, "MPa")
                            metric("Gas energy vented", e.pocketVented, "J/m")
                                .help(pocket.isFlowModel
                                      ? "Energy carried off the gas grid: escaping gas, outside air the moving body pushes away, and the small amounts the grid drops when a moving wall closes over a cell."
                                      : "Once a crack runs right through the wall, the pocket pressure falls to the outside level over a guessed time (20 µs unless set). The energy carried out by the escaping gas is counted here. No gas flow is calculated.")
                            if let width = pocket.ventWidth {
                                metric("Escape gap now", width * 1000, "mm")
                                    .help(pocket.isFlowModel
                                          ? "Widest crack gap still too narrow for the gas grid; gas goes through it by the published thin-slit flow rule."
                                          : "Narrowest opening on the widest crack path from the pocket to the outside. Discharge coefficient 0.6 (typical for a sharp-edged hole, not measured for cracks).")
                            }
                        }
                    }
                }
                if experiment.scene.bulkViscosity != nil {
                    GridRow {
                        metric("Bulk viscosity (numerical)", e.viscous, "J/m")
                        metric("Peak viscous damping", 100 * s.peakViscousDamping, "% critical")
                    }
                }
            }.padding(.top, 8)
            MeasurementHonesty.energyFootnote.padding(.top, 4)
            if experiment.scene.parts.contains(where: { $0.gasPocket?.enabled == true }) {
                Text("Cavity fill: ideal-gas steady release (preset values unchecked; the non-gas heat share is not coupled to the solid's temperature).")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            let contacts = s.firstContactTimes.filter { $0.value <= experiment.displayTime }.sorted { $0.value < $1.value }
            if !contacts.isEmpty {
                let names = experiment.scene.parts
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("First contact by pair").foregroundStyle(.secondary)
                        ForEach(contacts, id: \.key) { pair, time in
                            let label = pair.x == pair.y ? "\(names[pair.x].name) fragments" : "\(names[pair.x].name) / \(names[pair.y].name)"
                            Text("\(label) · \(time * 1000, specifier: "%.2f") ms")
                                .monospacedDigit()
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: min(77, 18 * Double(contacts.count + 1))).font(.caption)
            }
        } label: {
            HStack(spacing: 12) {
                metric("Relative X / Y", String(format: "%+.2f / %+.2f mm", 1000 * motion.x, 1000 * motion.y))
                metric("Kinetic", e.kinetic, "J/m")
                metric("Connections", e.connection, "J/m")
                metric("Broken connections", String(broken))
                    .hoverHelp("Springs and glue links you added between bodies that have snapped. Cracks inside a material are counted under Opened crack faces.")
                metric("Opened crack faces", String(openedCracks))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(assemblyPanel, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    /// Overlap as a share of the local edge and as an absolute depth.
    private func overlapText(relative: Double, depth: Double) -> String {
        let absolute = depth < 1e-3 ? String(format: "%.3g µm", depth * 1e6) : String(format: "%.3g mm", depth * 1e3)
        return String(format: "%.3f%% · ", relative * 100) + absolute
    }

    private func metric(_ name: String, _ value: Double, _ unit: String) -> some View {
        metric(name, String(format: "%.3f", value) + (unit == "%" ? "" : " ") + unit)
    }

    private func metric(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.monospacedDigit()).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .help(name == MeasurementHonesty.plasticDissipationLabel ? MeasurementHonesty.modelledPlasticDissipation : "")
    }

    private var trace: some View {
        let samples = experiment.samples
        let duration = max(experiment.scene.duration, experiment.playbackDuration)
        let traceSignals: [(String, String, KeyPath<TraceSample, Double>)] = [
            ("Relative X", "mm", \.values.x), ("Body kinetic", "J/m", \.values.y),
            ("Link energy", "J/m", \.connectionEnergy), ("Material fracture", "J/m", \.materialFracture),
            ("Crack length", "mm", \.crackLength), ("Face separation", "mm", \.crackSeparation),
            ("Sampled peak stress", "kPa", \.peakStress), ("Energy spent bending for good", "J/m", \.plasticDissipation)
        ]
        let (_, unit, field) = traceSignals[signal]
        let color = signal == 0 ? assemblyMint : assemblyAmber
        return VStack(spacing: 5) {
            HStack {
                Picker("Trace", selection: $signal) {
                    ForEach(traceSignals.indices, id: \.self) { Text(traceSignals[$0].0).tag($0) }
                }.labelsHidden().frame(width: 166)
                Spacer()
                Text(signal == 2 ? "All connections" : (signal == 7 ? "All bodies" : (signal == 0 ? "\(experiment.monitoredName) · \(experiment.relativeName)" : experiment.monitoredName)))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Canvas { context, size in
                let values = samples.map { $0[keyPath: field] }
                let low = min(0, values.min() ?? 0)
                let high = max(signal == 0 ? 1 : 0.1, values.max() ?? 0)
                let inset = 8.0
                let left = 92.0, right = size.width - 15
                let height = size.height - 25
                func y(_ value: Double) -> Double { inset + (high - value) / (high - low) * height }
                for value in [low, high] {
                    let row = y(value)
                    context.stroke(Path { p in
                        p.move(to: CGPoint(x: left, y: row))
                        p.addLine(to: CGPoint(x: right, y: row))
                    }, with: .color(assemblyInk.opacity(0.16)))
                    context.draw(Text(String(format: "%.5g %@", value, unit)).font(.caption2.monospaced()),
                                 at: CGPoint(x: left - 6, y: row), anchor: .trailing)
                }
                let path = Path { p in
                    for (index, sample) in samples.enumerated() {
                        let point = CGPoint(x: left + sample.time / duration * (right - left), y: y(sample[keyPath: field]))
                        if index == 0 { p.move(to: point) } else { p.addLine(to: point) }
                    }
                }
                context.stroke(path, with: .color(color), lineWidth: 1.6)
                for event in experiment.replay?.timeline ?? [] {
                    let x = left + event.time / duration * (right - left)
                    context.stroke(Path { p in
                        p.move(to: CGPoint(x: x, y: inset)); p.addLine(to: CGPoint(x: x, y: inset + 6))
                    }, with: .color(assemblyMint))
                }
                if experiment.frame != nil {
                    let x = left + experiment.displayTime / duration * (right - left)
                    context.stroke(Path { p in
                        p.move(to: CGPoint(x: x, y: inset)); p.addLine(to: CGPoint(x: x, y: inset + height))
                    }, with: .color(assemblyInk.opacity(0.65)))
                }
                context.draw(Text(replayTime(duration)).font(.caption2.monospaced()),
                             at: CGPoint(x: right, y: size.height - 5), anchor: .bottomTrailing)
            }.frame(height: 78)
                .accessibilityLabel("Sampled assembly measurements over time")
        }
        .padding(8)
        .background(assemblyPanel, in: RoundedRectangle(cornerRadius: 8))
    }

    private func open() {
        experiment.pause()
        let dialog = NSOpenPanel()
        dialog.allowedContentTypes = [.json]
        guard let url = ExperimentDirectory.run(dialog, fallback: experiment.fileURL) else { return }
        open(url)
    }

    /// Opens a scene written as text, with the same strict reader as a file. A problem is shown in plain words and nothing changes.
    @discardableResult private func openText(_ text: String) -> Bool {
        experiment.pause()
        do {
            replacement = Replacement(scene: try AssemblyScene.pasted(text), title: "Pasted scene", fromText: true)
            applyPendingReplacement()
            return true
        } catch {
            pasteProblem = error.localizedDescription
            return false
        }
    }

    private func openClipboard() {
        if openText(NSPasteboard.general.string(forType: .string) ?? "") { return }
        // Nothing usable on the clipboard: show the box with the reason, so the text can be fixed or replaced.
        pasteText = NSPasteboard.general.string(forType: .string) ?? ""
        pasteSheet = true
    }

    private var pasteSceneSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Paste a scene from text").font(.headline)
            Text("Paste the whole scene (it starts with { and ends with }), for example from an AI. It is read exactly like a scene file. Use Save afterwards to keep it as a file.")
                .font(.callout).foregroundStyle(.secondary)
            TextEditor(text: $pasteText)
                .font(.system(.caption, design: .monospaced))
                .frame(minWidth: 520, minHeight: 260)
                .border(Color.secondary.opacity(0.4))
            if let problem = pasteProblem {
                ScrollView { Text(problem).font(.callout).foregroundStyle(.red).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 120)
            }
            HStack {
                Button("Paste from Clipboard") { pasteText = NSPasteboard.general.string(forType: .string) ?? ""; pasteProblem = nil }
                Spacer()
                Button("Cancel", role: .cancel) { pasteSheet = false }
                Button("Open") {
                    pasteProblem = nil
                    if openText(pasteText) { pasteSheet = false }
                }
                .buttonStyle(.borderedProminent)
                .disabled(pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
    }

    /// Opens one saved experiment, from the Open dialog or the Saved Experiments list, and remembers it.
    private func open(_ url: URL) {
        experiment.pause()
        do {
            replacement = Replacement(scene: try AssemblyScene.open(url), title: AssemblyExperiment.fileTitle(url), url: url)
            SavedExperiments.remember(url)
            applyPendingReplacement()
        } catch { experiment.error = error.localizedDescription }
    }

    /// Writes the current scene for external tools without changing which file is open.
    private func exportCopy() {
        experiment.pause()
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [.json]
        dialog.nameFieldStringValue = "\(experiment.title) export.json"
        guard let url = ExperimentDirectory.run(dialog, fallback: experiment.fileURL) else { return }
        do { try experiment.scene.save(to: url) } catch { experiment.error = error.localizedDescription }
    }

    /// Re-reads the open file, for example after an external script rewrote it.
    private func reloadFromDisk() {
        guard let url = experiment.fileURL else { return }
        experiment.pause()
        do {
            replacement = Replacement(scene: try AssemblyScene.open(url), title: AssemblyExperiment.fileTitle(url), url: url)
            applyPendingReplacement()
        } catch { experiment.error = error.localizedDescription }
    }

    @discardableResult private func save(asNewFile: Bool = false) -> Bool {
        experiment.pause()
        let url: URL
        if let existing = experiment.fileURL, !asNewFile {
            url = existing
        } else {
            let dialog = NSSavePanel()
            dialog.allowedContentTypes = [.json]
            dialog.nameFieldStringValue = "\(experiment.title).impact-assembly.json"
            let start = experiment.fileURL ?? (ExperimentDirectory.start() == nil
                ? SavedExperiments.prepareDefaultFolder().appendingPathComponent("new") : nil)
            guard let destination = ExperimentDirectory.run(dialog, fallback: start) else { return false }
            url = destination
        }
        do {
            try experiment.save(to: url)
            SavedExperiments.remember(url)
            return true
        } catch {
            experiment.error = error.localizedDescription
            return false
        }
    }

    private func startup() async {
        let args = CommandLine.arguments
        if args.dropFirst().contains(where: { $0.hasPrefix("--") }) { showStart = false }
        let named = args.firstIndex(of: "--start-example").flatMap { args.indices.contains($0 + 1) ? StartExample(rawValue: args[$0 + 1]) : nil }
        let scenePath = args.firstIndex(of: "--run-scene").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        if named != nil || scenePath != nil {
            // Verification hook: open a start-screen example, or a scene file (read only, never saved), calculate it, and
            // park the replay at a fraction of the run. Waits up to 20 minutes for the calculation.
            if let example = named { chooseStart(example) }
            else if let path = scenePath {
                do {
                    let url = URL(fileURLWithPath: path)
                    try experiment.load(try AssemblyScene.open(url), title: AssemblyExperiment.fileTitle(url), url: nil)
                } catch { experiment.error = error.localizedDescription; return }
            }
            experiment.calculate()
            for _ in 0..<12000 where experiment.solving || experiment.frames.count < 2 { try? await Task.sleep(for: .milliseconds(100)) }
            if let flag = args.firstIndex(of: "--field"), args.indices.contains(flag + 1),
               let requested = AssemblyField.allCases.first(where: { "\($0)" == args[flag + 1] }) { field = requested }
            // `--at 0.3,0.6` parks the replay there; with `--shots DIR` each position is also saved as a window-only PNG.
            let fractions = args.firstIndex(of: "--at").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
                .map { $0.split(separator: ",").compactMap { Double($0) } } ?? []
            let shotsDirectory = args.firstIndex(of: "--shots").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
            NSApplication.shared.activate(ignoringOtherApps: true)
            if shotsDirectory != nil,
               let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.title.hasPrefix("Impact Lab") }) {
                window.setFrame(CGRect(x: 20, y: 30, width: 1500, height: 1000), display: true)
            }
            for (n, fraction) in fractions.enumerated() {
                experiment.seek(to: experiment.playbackStart + fraction * (experiment.playbackDuration - experiment.playbackStart))
                guard let directory = shotsDirectory else { continue }
                try? await Task.sleep(for: .milliseconds(1500))
                if let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.title.hasPrefix("Impact Lab") }) {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    process.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", "\(directory)/shot-\(n + 1)-at-\(Int(fraction * 100)).png"]
                    try? process.run()
                    process.waitUntilExit()
                }
            }
            if shotsDirectory != nil { exit(EXIT_SUCCESS) }
            NSApplication.shared.activate(ignoringOtherApps: true)
            return
        }
        if let index = args.firstIndex(of: "--assembly-inspect"), args.indices.contains(index + 2) {
            do {
                let scene = try AssemblyScene.open(URL(fileURLWithPath: args[index + 1]))
                let url = URL(fileURLWithPath: args[index + 1])
                try experiment.load(scene, title: AssemblyExperiment.fileTitle(url), url: url)
                if scene.parts.contains(where: { $0.fracture != nil }) {
                    field = .damage
                    signal = 3
                }
                if args.indices.contains(index + 3), let requested = AssemblyField.allCases.first(where: { $0.rawValue == args[index + 3] || "\($0)" == args[index + 3] }) { field = requested }
                if let milliseconds = Double(args[index + 2]), milliseconds.isFinite, milliseconds >= 0 {
                    experiment.advance(to: milliseconds / 1000)
                }
                NSApplication.shared.activate(ignoringOtherApps: true)
            } catch { experiment.error = error.localizedDescription }
        } else if let index = args.firstIndex(of: "--assembly-smoke"), args.indices.contains(index + 1) {
            await smoke(report: URL(fileURLWithPath: args[index + 1]))
        } else if let index = args.firstIndex(of: "--fracture-smoke"), args.indices.contains(index + 1) {
            await fractureSmoke(report: URL(fileURLWithPath: args[index + 1]))
        } else if let index = args.firstIndex(of: "--study-smoke"), args.indices.contains(index + 1) {
            await studySmoke(report: URL(fileURLWithPath: args[index + 1]))
        } else if let index = args.firstIndex(of: "--scenario-smoke"), args.indices.contains(index + 1) {
            await scenarioSmoke(report: URL(fileURLWithPath: args[index + 1]))
        } else if let index = args.firstIndex(of: "--library-smoke"), args.indices.contains(index + 1) {
            await librarySmoke(report: URL(fileURLWithPath: args[index + 1]))
        } else if let index = args.firstIndex(of: "--workbench-smoke"), args.indices.contains(index + 1) {
            await workbenchSmoke(report: URL(fileURLWithPath: args[index + 1]))
        } else if let index = args.firstIndex(of: "--geometry-smoke"), args.indices.contains(index + 1) {
            let checks = GeometrySmoke.run(experiment)
            try? (checks.joined(separator: "\n") + "\n").write(to: URL(fileURLWithPath: args[index + 1]), atomically: true, encoding: .utf8)
            exit(checks.contains { $0.hasSuffix("=false") } ? EXIT_FAILURE : EXIT_SUCCESS)
        } else if let index = args.firstIndex(of: "--geometry-pose"), args.indices.contains(index + 1) {
            GeometrySmoke.pose(args[index + 1], experiment)
            showMesh = args.contains("--show-mesh")
            NSApplication.shared.activate(ignoringOtherApps: true)
            if let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.title.hasPrefix("Impact Lab") }),
               let screen = window.screen?.visibleFrame {
                window.setFrame(screen.insetBy(dx: 8, dy: 8), display: true)
            }
            if args.contains("--calculate") {
                experiment.calculate()
                for _ in 0..<600 where experiment.solving { try? await Task.sleep(for: .milliseconds(100)) }
                field = .stress
            }
        } else if experiment.selectedPart == nil, let id = experiment.scene.monitor {
            experiment.select(id)
        }
    }

    /// Exercises the integration-branch workflow through the real app model: lab example,
    /// supports and gravity, run-cost warnings, edit a copy, run history and preload.
    private func workbenchSmoke(report: URL) async {
        var checks: [String] = []
        func waitForRun() async {
            for _ in 0..<1200 where experiment.solving { try? await Task.sleep(for: .milliseconds(100)) }
        }
        do {
            let visible = NSApplication.shared.windows.contains { $0.isVisible && $0.title.hasPrefix("Impact Lab") }
            checks.append("native window=\(visible)")
            loadPreset(try LabExample.hanging_springs.scene(), title: LabExample.hanging_springs.rawValue)
            checks.append("lab example loads=\(experiment.canRun && experiment.scene.gravity != nil && experiment.scene.parts[0].support == .fixed)")
            checks.append("timestep explained=\(experiment.simulation.timestep.explanation.hasPrefix("Timestep"))")
            let defaults = UserDefaults.standard
            let saved = RuntimeWarnings.thresholds
            defaults.set(0.0, forKey: RuntimeWarnings.confirmKey)
            requestCalculate()
            checks.append("confirmation asked above threshold=\(confirmLongRun != nil && !experiment.solving)")
            confirmLongRun = nil
            defaults.set(saved.confirm, forKey: RuntimeWarnings.confirmKey)
            requestCalculate()
            await waitForRun()
            let first = experiment.samples
            checks.append("first run completed=\(experiment.finished && experiment.simulation.failure == nil && experiment.history.count == 1)")
            let reaction = experiment.simulation.supportReaction(0)
            checks.append("ceiling reaction finite and upward=\(reaction.y > 0 && reaction.y.isFinite)")
            experiment.editCopy()
            checks.append("edit a copy keeps the result=\(experiment.canEdit && experiment.reference?.samples == first && experiment.reference?.label == "Run 1")")
            let unloaded = experiment.scene.connections[0].id
            experiment.updateConnection(unloaded, action: "Set Preload") { $0.preload = 0.0078453 }
            experiment.updateConnection(unloaded, action: "Move Link Anchor") { $0.secondAnchor = Point(0.25, 1) }
            checks.append("preload and anchor edit=\(experiment.scene.connections[0].preload == 0.0078453 && experiment.scene.connections[0].secondAnchor.x == 0.25 && experiment.canRun)")
            requestCalculate()
            await waitForRun()
            checks.append("second run completed=\(experiment.finished && experiment.history.count == 2 && experiment.reference?.samples == first)")
            experiment.useAsReference(1)
            checks.append("history selects reference=\(experiment.reference?.label == "Run 2")")
            checks.append("rate calibrated=\(RuntimeWarnings.measuredRate != nil)")
            experiment.reset()
            experiment.undo()
            checks.append("undo after reset=\(experiment.scene.connections[0].secondAnchor.x != 0.25 || experiment.scene.connections[0].preload == 0.0078453)")
        } catch { checks.append("error=false \(error.localizedDescription)") }
        try? (checks.joined(separator: "\n") + "\n").write(to: report, atomically: true, encoding: .utf8)
        exit(checks.contains { $0.contains("=false") } ? EXIT_FAILURE : EXIT_SUCCESS)
    }

    private func librarySmoke(report: URL) async {
        library = true
        for _ in 0..<20 where !NSApplication.shared.windows.contains(where: { $0.attachedSheet?.isVisible == true }) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        var checks = ["native library=\(NSApplication.shared.windows.contains { $0.attachedSheet?.isVisible == true })"]
        let scene = AssemblyExperimentPreset.bondedComposite.scene(boundary: .supports, resolution: .fine)
        library = false
        loadPreset(scene, title: AssemblyExperimentPreset.bondedComposite.rawValue)
        checks.append("loaded preset=\(experiment.canRun && experiment.selectedPart == scene.monitor && experiment.scene == scene)")
        checks.append("supports and gauges visible in model=\(experiment.scene.parts.count == 4 && experiment.gauges.count == 3)")
        let specimen = scene.parts[1].id
        experiment.updatePart(specimen) { part in
            part.size.x = 0.052
            part.bondedLayer?.third?.material = AssemblyMaterialProfile.stiff.material
        }
        let mesh = experiment.simulation.body(1).mesh
        let edited = experiment.canRun && experiment.scene.parts[1].size.x == 0.052
            && experiment.scene.parts[1].bondedLayer?.third?.material == AssemblyMaterialProfile.stiff.material
            && mesh.interfaceLines.count == 2
        checks.append("edited thickness and material=\(edited)")
        experiment.advance(to: 0.026)
        let measured = experiment.simulation.failure == nil && !experiment.simulation.firstContactTimes.isEmpty
            && experiment.simulation.gaugeReading(0).pressure.isFinite
        checks.append("forces and material gauges=\(measured)")
        do {
            try (checks.joined(separator: "\n") + "\n").write(to: report, atomically: true, encoding: .utf8)
        } catch {
            exit(EXIT_FAILURE)
        }
        exit(checks.contains { $0.contains("=false") } ? EXIT_FAILURE : EXIT_SUCCESS)
    }

    private func studySmoke(report: URL) async {
        var checks: [String] = []
        do {
            try experiment.configure(AssemblyScene())
            let part = experiment.add(.block)!
            experiment.updatePart(part) {
                $0.notch = AssemblyPart.Notch()
                $0.refinement = .x5
            }
            checks.append("notch and mesh override=\(experiment.scene.parts[0].notch != nil && experiment.elementCount > 1_000)")
            let gauge = experiment.addGauge(body: part, at: Point(0.002, 0.003))
            checks.append("authored gauge=\(gauge != nil && experiment.gauges.count == 1)")
            let setting = AssemblyScene.bondedWaveExample()
            let sceneURL = report.deletingPathExtension().appendingPathExtension("json")
            try experiment.configure(setting)
            try experiment.scene.save(to: sceneURL)
            try experiment.configure(AssemblyScene.open(sceneURL))
            experiment.select(setting.parts[1].id)
            field = .pressure
            checks.append("saved and reopened bonded setup=\(experiment.scene == setting && experiment.gauges.count == 2)")
            study = true
            for _ in 0..<300 where studySmokeResult == nil {
                try await Task.sleep(for: .milliseconds(100))
            }
            checks.append("native window=\(NSApplication.shared.windows.contains { $0.isVisible && $0.title.hasPrefix("Impact Lab") })")
            checks.append("native study sheet=\(NSApplication.shared.windows.contains { $0.attachedSheet?.isVisible == true })")
            if let outcome = studySmokeResult {
                let outcome = try outcome.get()
                checks.append("rendered study=\(outcome.cases.count == 3 && outcome.cases.allSatisfy { $0.failure == nil })")
                let url = report.deletingPathExtension().appendingPathExtension("csv")
                try outcome.exportCSV(to: url)
                checks.append("exported CSV=\(FileManager.default.fileExists(atPath: url.path))")
            } else {
                checks.append("rendered study=false")
            }
        } catch {
            checks.append("smoke=false \(error.localizedDescription)")
        }
        do {
            try (checks.joined(separator: "\n") + "\n").write(to: report, atomically: true, encoding: .utf8)
        } catch {
            exit(EXIT_FAILURE)
        }
        exit(checks.contains { $0.contains("=false") } ? EXIT_FAILURE : EXIT_SUCCESS)
    }

    private func fractureSmoke(report: URL) async {
        var result: [String] = []
        // Watchdog: the smoke used to wait forever when a step hung. It now always ends, with a failure after 10 minutes.
        Task.detached {
            try? await Task.sleep(for: .seconds(600))
            try? "timed out after 600 s=false\n".write(to: report, atomically: true, encoding: .utf8)
            exit(EXIT_FAILURE)
        }
        do {
            let example = AssemblyScene.bendingFractureExample()
            try experiment.configure(AssemblyScene())
            for part in example.parts {
                guard let id = experiment.add(part.shape) else { throw CocoaError(.validationMissingMandatoryProperty) }
                experiment.updatePart(id) {
                    $0 = part
                    $0.id = id
                }
            }
            let specimen = experiment.scene.parts[0].id
            let striker = experiment.scene.parts[1].id
            experiment.edit {
                $0.duration = example.duration
                $0.monitor = specimen
            }
            experiment.select(specimen)
            field = .damage
            signal = 3
            showMesh = true
            result.append("built from blank=\(experiment.canRun && experiment.scene.parts.count == 5 && experiment.scene.connections.isEmpty)")
            let sceneURL = report.deletingPathExtension().appendingPathExtension("impact-assembly.json")
            try experiment.scene.save(to: sceneURL)
            experiment.advance(to: experiment.scene.duration)
            let base = experiment.samples
            result.append("finished with dynamically inserted faces=\(experiment.finished && (experiment.simulation.fractureReading(0)?.insertedEdges ?? 0) > 0)")
            result.append("detached pieces=\(experiment.simulation.materialPieces(0).count)")
            // Since the 0.8 contact repair the standard-mesh crack path misses the receiver (docs/PHASE_0_8.md, the
            // "two pieces, miss" outcome); the new-face hit is checked on the extra-fine mesh at the end of this smoke.
            result.append("standard run misses the receiver, as recorded=\(!experiment.simulation.fragmentContacts.contains { $0.parts == SIMD2(0, 4) })")
            experiment.pin()
            try experiment.configure(AssemblyScene.open(sceneURL))
            experiment.advance(to: experiment.scene.duration)
            result.append("saved scene replay=\(base == experiment.samples)")
            experiment.updatePart(striker) { $0.center.x = 0.023 }
            let shiftedURL = report.deletingPathExtension().appendingPathExtension("shifted.impact-assembly.json")
            try experiment.scene.save(to: shiftedURL)
            experiment.advance(to: experiment.scene.duration)
            result.append("moved striker changes fracture trace=\(experiment.finished && base.map(\.materialFracture) != experiment.samples.map(\.materialFracture))")

            try experiment.configure(AssemblyScene.open(sceneURL))
            experiment.advance(to: experiment.scene.duration)
            experiment.refine()
            result.append("refine pinned and remeshed=\(experiment.reference?.samples == base && experiment.scene.resolution == .fine && experiment.solving)")
            while experiment.solving { try await Task.sleep(for: .milliseconds(25)) }
            let matched = SceneTrace.matching(base, experiment.samples)
            result.append("refinement aligned fracture output=\(experiment.finished && matched.count == base.count && matched.contains { $0.referenceSample.crackLength != $0.currentSample.crackLength })")
            NSApplication.shared.activate(ignoringOtherApps: true)
            compare = true
            for _ in 0..<20 where !NSApplication.shared.windows.contains(where: { $0.attachedSheet?.isVisible == true }) {
                try? await Task.sleep(for: .milliseconds(100))
            }
            result.append("native window=\(NSApplication.shared.windows.contains { $0.isVisible && $0.title.hasPrefix("Impact Lab") })")
            result.append("comparison sheet=\(NSApplication.shared.windows.contains { $0.attachedSheet?.isVisible == true })")
            compare = false
            var contactScene = try AssemblyScene.open(sceneURL)
            // Pause-on-contact uses a resolution whose production fracture
            // trajectory reaches the receiver on a new face (about 63 ms).
            contactScene.meshResolution = .extraFine
            contactScene.parts[0].fracture?.meshPattern = .aligned
            try experiment.configure(contactScene)
            experiment.select(specimen)
            showPieces = true
            experiment.advance(to: 0.070)
            result.append("paused after observed receiver contact=\(!experiment.running && experiment.simulation.fragmentContacts.contains { $0.parts == SIMD2(0, 4) && $0.onExposedFace && $0.normalImpulse > 0 })")
        } catch {
            result.append("error=\(error.localizedDescription)")
        }
        try? (result.joined(separator: "\n") + "\n").write(to: report, atomically: true, encoding: .utf8)
        exit(result.contains { $0.hasSuffix("=false") || $0.hasPrefix("error=") } ? EXIT_FAILURE : EXIT_SUCCESS)
    }

    private func smoke(report: URL) async {
        try? await Task.sleep(for: .milliseconds(400))
        var result: [String] = []
        do {
            let visible = NSApplication.shared.windows.contains { $0.isVisible && $0.title.hasPrefix("Impact Lab") }
            result.append("native window=\(visible)")
            let scene = AssemblyScene.enclosureExample()
            try experiment.configure(AssemblyScene())
            var ids: [UUID: UUID] = [:]
            for part in scene.parts {
                if let id = experiment.add(part.shape) {
                    ids[part.id] = id
                    experiment.updatePart(id) {
                        $0 = part
                        $0.id = id
                    }
                }
            }
            for link in scene.connections {
                let a = ids[link.first]!, b = ids[link.second]!
                if let generated = experiment.addConnection(first: a, second: b) {
                    experiment.updateConnection(generated) {
                        $0 = link
                        $0.id = generated
                        $0.first = a
                        $0.second = b
                    }
                }
            }
            experiment.edit {
                $0.monitor = ids[scene.monitor!]
                $0.relativeTo = ids[scene.relativeTo!]
                $0.duration = scene.duration
            }
            result.append("built from blank=\(experiment.canRun && experiment.scene.parts.count == 4 && experiment.scene.connections.count == 2)")
            let url = report.deletingPathExtension().appendingPathExtension("impact-assembly.json")
            try experiment.scene.save(to: url)

            experiment.advance(to: experiment.scene.duration)
            let finishedTime = experiment.simulation.time
            experiment.seek(to: 0.023)
            experiment.toggle()
            try? await Task.sleep(for: .milliseconds(100))
            experiment.pause()
            let paused = experiment.displayTime
            try? await Task.sleep(for: .milliseconds(100))
            result.append("timer advanced replay without solving=\(paused >= 0.023 && experiment.simulation.time == finishedTime)")
            result.append("paused=\(paused == experiment.displayTime)")
            experiment.stepFrame(by: 1)
            result.append("recorded frame step=\(experiment.displayTime > paused)")
            let trace = experiment.samples
            let success = experiment.finished && experiment.simulation.energies.fracture > 0
                && experiment.simulation.firstContactTimes[SIMD2(0, 1)] != nil
            result.append("enclosure impact and cavity contact=\(success)")
            experiment.pin()

            try experiment.configure(AssemblyScene.open(url))
            experiment.advance(to: experiment.scene.duration)
            result.append("saved trace replay=\(trace == experiment.samples)")
            let mount = experiment.scene.connections.first!.id
            experiment.updateConnection(mount) { $0.stiffness *= 1.6 }
            experiment.advance(to: experiment.scene.duration)
            let matches = SceneTrace.matching(trace, experiment.samples)
            result.append("edited stiffness changes response=\(matches.contains { abs($0.current.x - $0.reference.x) > 1 })")
            compare = true
            try? await Task.sleep(for: .milliseconds(400))
            result.append("comparison sheet=\(NSApplication.shared.windows.contains { $0.attachedSheet?.isVisible == true })")
            compare = false
            try? await Task.sleep(for: .milliseconds(300))

            try experiment.configure(AssemblyScene())
            let a = experiment.add(.block)!, b = experiment.add(.block)!, c = experiment.add(.block)!
            experiment.updatePart(a) { $0.center = Point(-0.09, 0.022); $0.angle = -8; $0.velocity = Point(1, -0.05) }
            experiment.updatePart(b) { $0.center = .zero }
            experiment.updatePart(c) { $0.center = Point(0.115, -0.016); $0.material.density = 1300 }
            experiment.addConnection(first: b, second: c)
            experiment.edit { $0.monitor = c; $0.relativeTo = b }
            experiment.advance(to: experiment.scene.duration)
            result.append("different three-body build=\(experiment.finished && experiment.simulation.firstContactTimes[SIMD2(0, 1)] != nil && experiment.simulation.kineticEnergy(2) > 0.005)")
        } catch {
            result.append("smoke=false \(error.localizedDescription)")
        }
        try? result.joined(separator: "\n").appending("\n").write(to: report, atomically: true, encoding: .utf8)
        exit(result.contains { $0.contains("=false") } ? EXIT_FAILURE : EXIT_SUCCESS)
    }
}
