import ImpactPhysics
import SwiftUI

/// The "pick an example, press Launch" start screen. Each card is named by the job it does; the ready-made scene behind
/// it is one of the existing examples, with its own limits notes in the workshop.
enum StartExample: String, CaseIterable, Identifiable {
    case copperTear, copperFlatten, castIronChip, ironShatter, gasPocket, tankBurst, canBurst, blockSplit, platePunch, airBumper, gasActuator, spacedPlates, wearLiner, iceBreakup, leadPad, aiPlates, aiCopperOffCentre, aiIceSheet, aiConcreteDrop, aiTankFill, chargeIceSplit, chargePlatePush, bracketLoad, glassFirstCrack, glassArch, beamBreak, barStretch, rubberBall

    var id: String { rawValue }

    var job: String {
        switch self {
        case .copperTear: "Steel ball tears a copper plate"
        case .copperFlatten: "Watch copper flatten and heat up"
        case .castIronChip: "Chip the edge off a cast-iron block"
        case .ironShatter: "Shatter a cast-iron block with a steel slab"
        case .gasPocket: "Let a gas pocket swell inside a block"
        case .tankBurst: "Pressure tank bursts"
        case .canBurst: "Aluminium can over-pressurised"
        case .blockSplit: "Splitting a block with a buried charge"
        case .platePunch: "Punching a hole through a plate"
        case .airBumper: "Air bumper catches a dropped weight"
        case .gasActuator: "Gas actuator pushes a ram"
        case .spacedPlates: JobExample.spacedPlates.rawValue
        case .wearLiner: JobExample.wearLiner.rawValue
        case .iceBreakup: JobExample.iceBreakup.rawValue
        case .leadPad: JobExample.leadPad.rawValue
        case .aiPlates: AIShowcase.plates.rawValue
        case .aiCopperOffCentre: AIShowcase.copperOffCentre.rawValue
        case .aiIceSheet: AIShowcase.iceSheet.rawValue
        case .aiConcreteDrop: AIShowcase.concreteDrop.rawValue
        case .aiTankFill: AIShowcase.tankFill.rawValue
        case .chargeIceSplit: ChargeExample.iceSplit.rawValue
        case .chargePlatePush: ChargeExample.platePush.rawValue
        case .bracketLoad: "Load a bracket until it bends"
        case .glassFirstCrack: "Find where a window cracks first"
        case .glassArch: "Find the weak spot of a glass arch"
        case .beamBreak: "Bend a notched beam until it breaks"
        case .barStretch: "Stretch a test bar until it fails"
        case .rubberBall: "Drop a rubber ball on a steel bench"
        }
    }

    var detail: String {
        switch self {
        case .copperTear: "Steel ball at 500 m/s through an 8 mm copper plate. The metal tears and hot fragments fly off; open the Heat view. About a minute to calculate."
        case .copperFlatten: "Steel striker at 150 m/s into a copper block. Heat colours show where the metal warms."
        case .castIronChip: "Chips break away and fly off, drawn as streaks from their calculated speed."
        case .ironShatter: "Wear-plate slab at 150 m/s, about 80 pieces. Slow to calculate (a few minutes) and the contact is rough."
        case .gasPocket: "Aluminium block, ball lands on top, stored energy adds pressure. The pocket nearly triples; no cracking."
        case .tankBurst: "Steel pipe filled to high pressure tears open and vents. Gas flows on a grid. Slow to calculate (several minutes)."
        case .canBurst: "Thin aluminium wall bulges, tears and vents as gas is added."
        case .blockSplit: "Granite block, a small propellant cartridge burns in a sealed pocket; cracks reach the surface and it splits."
        case .platePunch: "Hard steel punch at 300 m/s shears a plug out of a titanium plate."
        case .airBumper: "Squeezed air warms, then pushes the weight back up: a gas spring."
        case .gasActuator: "A small propellant charge bulges a steel wall and drives a ram, like a pin pusher."
        case .spacedPlates: "A tungsten-alloy fragment hits a thin aluminium bumper; the spray spreads over a gap before the steel back wall."
        case .wearLiner: "A concrete lump falls on a wear-plate chute liner over an aluminium wall."
        case .iceBreakup: "A small propellant cartridge breaks up an ice sheet from inside, like freeing an ice jam."
        case .leadPad: "A steel weight dropped on a soft lead pad: the pad flows for good to soak up the energy. It warms only about 1 °C."
        case .aiPlates: AIShowcase.plates.detail
        case .aiCopperOffCentre: AIShowcase.copperOffCentre.detail
        case .aiIceSheet: AIShowcase.iceSheet.detail
        case .aiConcreteDrop: AIShowcase.concreteDrop.detail
        case .aiTankFill: AIShowcase.tankFill.detail
        case .chargeIceSplit: ChargeExample.iceSplit.detail
        case .chargePlatePush: ChargeExample.platePush.detail
        case .bracketLoad: "Aluminium L-bracket, stress and heat while it yields."
        case .glassFirstCrack: "Slow motion of the very first crack."
        case .glassArch: "Pieces fly apart once it lets go."
        case .beamBreak: "Notched acrylic beam, crack and flying fragments."
        case .barStretch: "Dogbone tension test, neck and fracture."
        case .rubberBall: "A soft, bouncy case with no damage."
        }
    }

    var icon: String {
        switch self {
        case .copperTear: "bolt"
        case .copperFlatten: "flame"
        case .castIronChip: "scissors"
        case .ironShatter: "burst"
        case .gasPocket: "bubble.left"
        case .tankBurst: "cylinder"
        case .canBurst: "cylinder.split.1x2"
        case .blockSplit: "square.split.diagonal"
        case .platePunch: "smallcircle.filled.circle"
        case .airBumper: "arrow.down.to.line"
        case .gasActuator: "arrow.up.square"
        case .spacedPlates: "square.stack.3d.down.right"
        case .wearLiner: "shield"
        case .iceBreakup: "snowflake"
        case .leadPad: "arrow.down.to.line.compact"
        case .aiPlates: "square.stack"
        case .aiCopperOffCentre: "scope"
        case .aiIceSheet: "snowflake.circle"
        case .aiConcreteDrop: "cube"
        case .aiTankFill: "barometer"
        case .chargeIceSplit: "snowflake"
        case .chargePlatePush: "wind"
        case .bracketLoad: "l.square"
        case .glassFirstCrack: "tortoise"
        case .glassArch: "archivebox"
        case .beamBreak: "line.diagonal"
        case .barStretch: "arrow.left.and.right"
        case .rubberBall: "circle"
        }
    }

    /// Limits note shown under the cards when this example is picked (nil when its notes live in the workshop).
    var limits: String? {
        switch self {
        case .tankBurst: VesselExample.tankBurst.limitations
        case .canBurst: VesselExample.canBurst.limitations
        case .blockSplit: VesselExample.blockSplit.limitations
        case .platePunch: VesselExample.platePunch.limitations
        case .airBumper: VesselExample.airBumper.limitations
        case .gasActuator: VesselExample.gasActuator.limitations
        case .spacedPlates: JobExample.spacedPlates.limitations
        case .wearLiner: JobExample.wearLiner.limitations
        case .iceBreakup: JobExample.iceBreakup.limitations
        case .leadPad: JobExample.leadPad.limitations
        case .aiPlates: AIShowcase.plates.limitations
        case .aiCopperOffCentre: AIShowcase.copperOffCentre.limitations
        case .aiIceSheet: AIShowcase.iceSheet.limitations
        case .aiConcreteDrop: AIShowcase.concreteDrop.limitations
        case .aiTankFill: AIShowcase.tankFill.limitations
        case .chargeIceSplit: ChargeExample.iceSplit.limitations
        case .chargePlatePush: ChargeExample.platePush.limitations
        default: nil
        }
    }

    /// The scene, and the result view to open it in.
    func scene() throws -> (scene: AssemblyScene, title: String, field: AssemblyField) {
        switch self {
        case .copperTear: return (AssemblyScene.copperTearExample(), "Steel ball tears a copper plate", .temperature)
        case .copperFlatten:
            // The library example is a gentle 24 m/s tap that barely warms the copper; this one is a hard hit.
            var scene = AssemblyScene.metalImpactExample()
            scene.parts[1].velocity.x = 150
            scene.duration = 0.00012
            return (scene, "Steel striker into copper, 150 m/s", .stress)
        case .castIronChip: return (try ShowcasePreset.edgeChip.scene(), ShowcasePreset.edgeChip.rawValue, .stress)
        case .ironShatter: return (try ShowcasePreset.ironSlabShatter(), "Shatter a cast-iron block with a steel slab", .stress)
        case .gasPocket: return (try ShowcasePreset.gasPocket.scene(), ShowcasePreset.gasPocket.rawValue, .stress)
        case .tankBurst: return (try VesselExample.tankBurst.scene(), VesselExample.tankBurst.rawValue, .stress)
        case .canBurst: return (try VesselExample.canBurst.scene(), VesselExample.canBurst.rawValue, .stress)
        case .blockSplit: return (try VesselExample.blockSplit.scene(), VesselExample.blockSplit.rawValue, .stress)
        case .platePunch: return (try VesselExample.platePunch.scene(), VesselExample.platePunch.rawValue, .temperature)
        case .airBumper: return (try VesselExample.airBumper.scene(), VesselExample.airBumper.rawValue, .stress)
        case .gasActuator: return (try VesselExample.gasActuator.scene(), VesselExample.gasActuator.rawValue, .stress)
        case .spacedPlates: return (try JobExample.spacedPlates.scene(), JobExample.spacedPlates.rawValue, .temperature)
        case .wearLiner: return (try JobExample.wearLiner.scene(), JobExample.wearLiner.rawValue, .stress)
        case .iceBreakup: return (try JobExample.iceBreakup.scene(), JobExample.iceBreakup.rawValue, .stress)
        case .leadPad: return (try JobExample.leadPad.scene(), JobExample.leadPad.rawValue, .plasticWork)
        case .aiPlates: return (try AIShowcase.plates.scene(), AIShowcase.plates.rawValue, .stress)
        case .aiCopperOffCentre: return (try AIShowcase.copperOffCentre.scene(), AIShowcase.copperOffCentre.rawValue, .temperature)
        case .aiIceSheet: return (try AIShowcase.iceSheet.scene(), AIShowcase.iceSheet.rawValue, .stress)
        case .aiConcreteDrop: return (try AIShowcase.concreteDrop.scene(), AIShowcase.concreteDrop.rawValue, .stress)
        case .aiTankFill: return (try AIShowcase.tankFill.scene(), AIShowcase.tankFill.rawValue, .stress)
        case .chargeIceSplit: return (try ChargeExample.iceSplit.scene(), ChargeExample.iceSplit.rawValue, .stress)
        case .chargePlatePush: return (try ChargeExample.platePush.scene(), ChargeExample.platePush.rawValue, .stress)
        case .bracketLoad: return (try ShowcasePreset.aluminumBracket.scene(), ShowcasePreset.aluminumBracket.rawValue, .stress)
        case .glassFirstCrack: return (try ShowcasePreset.glassWindow.scene(), ShowcasePreset.glassWindow.rawValue, .stress)
        case .glassArch: return (try ShowcasePreset.glassArch.scene(), ShowcasePreset.glassArch.rawValue, .stress)
        case .beamBreak: return (try ShowcasePreset.notchedAcrylicBeam.scene(), ShowcasePreset.notchedAcrylicBeam.rawValue, .stress)
        case .barStretch: return (try ShowcasePreset.dogbone.scene(), ShowcasePreset.dogbone.rawValue, .stress)
        case .rubberBall: return (try RealLabExample.rubber_ball_drop.scene(), RealLabExample.rubber_ball_drop.rawValue, .stress)
        }
    }
}

struct StartScreen: View {
    let chosen: StartExample?
    let choose: (StartExample) -> Void
    let fire: () -> Void
    let skip: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text("Pick an example, then press Launch").font(.title2.weight(.semibold))
            // The cards scroll, so the title and the Launch button stay on screen however many examples there are.
            ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 10)], spacing: 10) {
                ForEach(StartExample.allCases) { example in
                    Button { choose(example) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Image(systemName: example.icon).font(.title3).foregroundStyle(assemblyAmber)
                            Text(example.job).font(.callout.weight(.semibold)).multilineTextAlignment(.leading)
                            Text(example.detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
                        .padding(10)
                        .background(assemblyPanel, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(chosen == example ? assemblyMint : assemblyInk.opacity(0.15),
                                                                           lineWidth: chosen == example ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(example.job)
                    .accessibilityHint(example.detail)
                }
            }
            .padding(2)
            }
            if let limits = chosen?.limits {
                ScrollView {
                    Text("Limits: " + limits).font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: 720, alignment: .leading)
                }
                .frame(maxHeight: 64)
            }
            HStack(spacing: 14) {
                Button(action: fire) {
                    Label("Launch", systemImage: "play.fill").font(.title3.weight(.bold)).padding(.horizontal, 22).padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent).tint(assemblyAmber).disabled(chosen == nil)
                Button("Open the workshop instead", action: skip).buttonStyle(.link)
            }
        }
        .padding(22)
        .frame(maxWidth: 760)
        .background(Color(red: 0.055, green: 0.085, blue: 0.116).opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
        .shadow(radius: 20)
        .padding(.vertical, 12)
    }
}
