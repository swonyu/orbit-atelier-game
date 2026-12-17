import SwiftUI
import UIKit

extension Color {
    static let atelierInk = Color(red: 0.025, green: 0.065, blue: 0.105)
    static let atelierPanel = Color(red: 0.055, green: 0.115, blue: 0.16)
    static let atelierMint = Color(red: 0.61, green: 0.89, blue: 0.80)
    static let atelierCream = Color(red: 0.94, green: 0.91, blue: 0.81)
    static let atelierCoral = Color(red: 0.94, green: 0.56, blue: 0.46)
}

struct AtelierBoard: View {
    let model: AtelierModel
    var decorative = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.scenePhase) private var scenePhase
    private var calm: Bool { systemReduceMotion || model.settings.reduceMotion }
    private var controlHint: String {
        switch model.phase {
        case .ready:
            return "Use the angle, power, route guide and launch controls below to play without dragging."
        case .flying:
            return "Use Pause to save this flight and continue when you are ready."
        case .paused:
            return "Choose Continue flight to resume, or Return to launch to aim again."
        case .won:
            return model.stageIndex == Stage.all.count - 1
                ? "View your constellation, or choose Sketch another route to replay."
                : "Choose Next stage to continue, or Sketch another route to replay."
        case .lost:
            return "Choose Try again to return to the launch point."
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / 360, geometry.size.height / 520)
            let origin = CGPoint(x: (geometry.size.width - 360 * scale) / 2, y: (geometry.size.height - 520 * scale) / 2)
            Canvas { context, _ in
                context.translateBy(x: origin.x, y: origin.y)
                context.scaleBy(x: scale, y: scale)
                draw(in: &context)
            }
            .contentShape(Rectangle())
            .overlay {
                if !decorative {
                    AtelierAimGesture(model: model, scale: scale, origin: origin,
                                      enabled: scenePhase == .active)
                        .accessibilityHidden(true)
                }
            }
            .onDisappear { model.cancelAim() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Orbital flight field. \(model.stage.wells.count) gravity wells. \(model.collected) of \(model.stage.sparks.count) sparks collected. \(model.canAim ? model.previewSummary : "")")
            .accessibilityHint(controlHint)
            .accessibilityIdentifier("flightField")
        }
    }

    private func point(_ v: Vec) -> CGPoint { CGPoint(x: v.x, y: v.y) }
    private func circle(_ p: Vec, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: p.x-r, y: p.y-r, width: r*2, height: r*2)) }
    private func line(_ points: [Vec]) -> Path {
        Path { p in
            guard let first = points.first else { return }
            p.move(to: point(first))
            for v in points.dropFirst() { p.addLine(to: point(v)) }
        }
    }

    private func draw(in context: inout GraphicsContext) {
        let board = CGRect(x: 0, y: 0, width: 360, height: 520)
        context.clip(to: Path(roundedRect: board, cornerRadius: 26))
        context.fill(Path(roundedRect: board, cornerRadius: 26), with: .linearGradient(
            Gradient(colors: [.atelierPanel.opacity(0.65), .atelierInk, .atelierPanel.opacity(0.45)]),
            startPoint: .zero, endPoint: CGPoint(x: 360, y: 520)))
        context.stroke(Path(roundedRect: board.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 26), with: .color(.atelierMint.opacity(0.12)), lineWidth: 1)
        for i in 0..<94 {
            let x = Double((i * 127 + 29) % 338 + 11)
            let y = Double((i * 211 + 37) % 498 + 11)
            context.fill(circle(Vec(x,y), i % 11 == 0 ? 1.2 : 0.6), with: .color(.atelierCream.opacity(i % 5 == 0 ? 0.45 : 0.15)))
        }
        let time = model.engine?.elapsed ?? 0
        let trailColor: Color = model.rewardedCosmetics.useRoseTrail ? .atelierCoral : .atelierMint
        for (index, well) in model.stage.wells.enumerated() {
            let center = well.position(at: time)
            let ink: Color = index % 2 == 0 ? .atelierCoral : .atelierMint
            if !calm {
                context.fill(circle(center, 85), with: .radialGradient(Gradient(colors: [ink.opacity(0.13), .clear]), center: point(center), startRadius: well.radius, endRadius: 85))
            }
            for ring in 1...4 {
                context.stroke(circle(center, well.radius + Double(ring) * 16), with: .color(ink.opacity(model.settings.highContrast ? 0.28 : 0.10)), style: StrokeStyle(lineWidth: 0.7, dash: ring % 2 == 0 ? [2, 7] : []))
            }
            context.fill(circle(center, well.radius), with: .linearGradient(Gradient(colors: [ink.opacity(0.75), .atelierInk]), startPoint: CGPoint(x: center.x-20,y: center.y-20), endPoint: CGPoint(x:center.x+20,y:center.y+20)))
            context.stroke(circle(center, well.radius), with: .color(ink.opacity(0.9)), lineWidth: 1.2)
            context.stroke(Path { p in
                p.addEllipse(in: CGRect(x:center.x-well.radius*1.65, y:center.y-well.radius*0.4, width:well.radius*3.3, height:well.radius*0.8))
            }, with: .color(ink.opacity(0.65)), lineWidth: 1)
        }
        if model.phase == .ready {
            context.stroke(line(model.preview), with: .color(.atelierMint.opacity(model.settings.highContrast ? 0.9 : 0.5)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [1, 7]))
            if model.dragActive {
                let pull = model.stage.start - model.velocity * (1/2.2)
                context.stroke(line([model.stage.start, pull]), with: .color(.atelierCoral.opacity(0.8)), style: StrokeStyle(lineWidth: 1.5, dash: [4,4]))
                context.stroke(circle(pull, 8), with: .color(.atelierCoral), lineWidth: 1)
            }
        }
        if !calm && model.trail.count > 1 {
            context.stroke(line(model.trail), with: .color(trailColor.opacity(0.28)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        for (index, spark) in model.stage.sparks.enumerated() {
            let hasSpark = model.engine?.collected.contains(index) ?? false
            if !hasSpark {
                if !calm { context.fill(circle(spark, 18), with: .radialGradient(Gradient(colors: [.atelierCream.opacity(0.15), .clear]), center: point(spark), startRadius: 1, endRadius: 18)) }
                let r = 5.0
                let diamond = Path { p in
                    p.move(to: CGPoint(x:spark.x,y:spark.y-r*1.5)); p.addLine(to: CGPoint(x:spark.x+r,y:spark.y)); p.addLine(to: CGPoint(x:spark.x,y:spark.y+r*1.5)); p.addLine(to: CGPoint(x:spark.x-r,y:spark.y)); p.closeSubpath()
                }
                context.fill(diamond, with: .color(.atelierCream))
            } else {
                context.stroke(circle(spark, 4), with: .color(.atelierMint.opacity(0.3)), lineWidth: 1)
            }
        }
        let dock = model.stage.dock
        context.stroke(circle(dock, model.stage.dockRadius + 7), with: .color(.atelierMint.opacity(0.2)), lineWidth: 0.7)
        context.stroke(circle(dock, model.stage.dockRadius), with: .color(.atelierMint), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [20,6]))
        context.draw(Text("DOCK").font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundColor(.atelierMint), at: CGPoint(x:dock.x, y:dock.y-model.stage.dockRadius-19))
        let start = model.stage.start
        context.stroke(circle(start, 22), with: .color(.atelierCream.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [2,5]))
        context.draw(Text("DEPART").font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundColor(.atelierCream.opacity(0.5)), at: CGPoint(x:start.x,y:start.y+37))
        let position = model.engine?.position ?? start
        let velocity = model.engine?.velocity ?? model.velocity
        context.drawLayer { ship in
            ship.translateBy(x: position.x, y: position.y)
            ship.rotate(by: .radians(atan2(velocity.y, velocity.x)))
            let craft = Path { p in
                p.move(to: CGPoint(x:11,y:0)); p.addQuadCurve(to:CGPoint(x:-8,y:-6),control:CGPoint(x:0,y:-7)); p.addLine(to:CGPoint(x:-5,y:0)); p.addLine(to:CGPoint(x:-8,y:6)); p.addQuadCurve(to:CGPoint(x:11,y:0),control:CGPoint(x:0,y:7))
            }
            ship.fill(craft, with: .color(.atelierCream))
            ship.fill(Path(ellipseIn:CGRect(x:1,y:-2,width:4,height:4)), with:.color(.atelierInk))
            if model.phase == .flying && !calm {
                ship.fill(Path { p in p.move(to:CGPoint(x:-7,y:-2));p.addLine(to:CGPoint(x:-17,y:0));p.addLine(to:CGPoint(x:-7,y:2));p.closeSubpath() }, with:.color(trailColor.opacity(0.7)))
            }
        }
        context.draw(Text(String(format: "%02d",model.stageIndex+1)).font(.system(size: 70, weight: .ultraLight, design: .serif)).foregroundColor(.atelierCream.opacity(0.045)), at: CGPoint(x:300,y:465))
    }
}

// A native pan exposes cancellation explicitly; a cancelled gesture cannot
// recreate its model session through a later changed or ended callback.
@MainActor private struct AtelierAimGesture: UIViewRepresentable {
    let model: AtelierModel
    let scale: CGFloat
    let origin: CGPoint
    let enabled: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model, scale: scale, origin: origin, enabled: enabled)
    }

    func makeUIView(context: Context) -> AtelierAimSurface {
        let view = AtelierAimSurface()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        view.isMultipleTouchEnabled = true
        view.acceptsTouch = { [weak coordinator = context.coordinator] point in
            coordinator?.acceptsStart(at: point) ?? false
        }
        let pan = UIPanGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handlePan(_:)))
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        view.isUserInteractionEnabled = enabled && model.canAim
        return view
    }

    func updateUIView(_ view: AtelierAimSurface, context: Context) {
        context.coordinator.configure(model: model, scale: scale, origin: origin, enabled: enabled)
        view.isUserInteractionEnabled = enabled && model.canAim
    }

    static func dismantleUIView(_ view: AtelierAimSurface, coordinator: Coordinator) {
        coordinator.cancelCurrentGesture(deferModelUpdate: true)
        view.acceptsTouch = nil
        view.isUserInteractionEnabled = false
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private var model: AtelierModel
        private var scale: CGFloat
        private var origin: CGPoint
        private var enabled: Bool
        private var stageIndex: Int
        private var gestureID: UUID?

        init(model: AtelierModel, scale: CGFloat, origin: CGPoint, enabled: Bool) {
            self.model = model
            self.scale = scale
            self.origin = origin
            self.enabled = enabled
            self.stageIndex = model.stageIndex
            super.init()
        }

        func configure(model: AtelierModel, scale: CGFloat, origin: CGPoint, enabled: Bool) {
            if self.model !== model || self.scale != scale || self.origin != origin ||
                stageIndex != model.stageIndex || !enabled || !model.canAim {
                cancelCurrentGesture(deferModelUpdate: true)
            }
            self.model = model
            self.scale = scale
            self.origin = origin
            self.enabled = enabled
            stageIndex = model.stageIndex
        }

        private func worldPoint(_ point: CGPoint) -> Vec {
            Vec(Double((point.x - origin.x) / scale), Double((point.y - origin.y) / scale))
        }

        func acceptsStart(at point: CGPoint) -> Bool {
            guard enabled, model.canAim, scale.isFinite, scale > 0 else { return false }
            let start = worldPoint(point)
            return start.isFinite && start.distance(to: model.stage.start) < 65
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view, pan.numberOfTouches == 1 else { return false }
            let location = pan.location(in: view)
            let translation = pan.translation(in: view)
            return acceptsStart(at: CGPoint(x: location.x - translation.x,
                                            y: location.y - translation.y))
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let scrollView = otherGestureRecognizer.view as? UIScrollView,
                  otherGestureRecognizer === scrollView.panGestureRecognizer,
                  let view = gestureRecognizer.view else { return false }
            // Accepted craft pulls take priority; touches elsewhere never hit
            // this surface and remain available to the surrounding ScrollView.
            return view.isDescendant(of: scrollView)
        }

        @objc func handlePan(_ pan: UIPanGestureRecognizer) {
            guard let view = pan.view, enabled, model.canAim,
                  scale.isFinite, scale > 0 else { cancelCurrentGesture(); return }
            let location = pan.location(in: view)
            switch pan.state {
            case .began:
                cancelCurrentGesture()
                guard pan.numberOfTouches == 1 else { return }
                let translation = pan.translation(in: view)
                let start = worldPoint(CGPoint(x: location.x - translation.x,
                                               y: location.y - translation.y))
                let id = UUID()
                guard model.beginAim(id: id, from: start) else { return }
                gestureID = id
                model.updateAim(id: id, at: worldPoint(location))
            case .changed:
                guard pan.numberOfTouches == 1 else { cancelCurrentGesture(); return }
                if let id = gestureID { model.updateAim(id: id, at: worldPoint(location)) }
            case .ended:
                if let id = gestureID { model.endAim(id: id, at: worldPoint(location)) }
                gestureID = nil
            case .cancelled, .failed:
                cancelCurrentGesture()
            case .possible:
                break
            @unknown default:
                cancelCurrentGesture()
            }
        }

        func cancelCurrentGesture(deferModelUpdate: Bool = false) {
            let cancelledID = gestureID
            gestureID = nil
            guard let id = cancelledID else { return }
            if deferModelUpdate {
                // UIViewRepresentable updates must not mutate observed state
                // synchronously. The ID guard protects any newer gesture.
                let currentModel = model
                Task { @MainActor in currentModel.cancelAim(id: id) }
            } else {
                model.cancelAim(id: id)
            }
        }
    }
}

@MainActor private final class AtelierAimSurface: UIView {
    var acceptsTouch: (@MainActor (CGPoint) -> Bool)?

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) && (acceptsTouch?(point) ?? false)
    }
}
