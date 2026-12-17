import SwiftUI
import Combine
import AVFoundation

struct AtelierView: View {
    @Bindable var model: AtelierModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    private let timer = Timer.publish(every: 1/60, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.atelierInk.ignoresSafeArea()
                if typeSize.isAccessibilitySize {
                    ScrollView {
                        content(boardHeight: max(360, geometry.size.height * 0.48))
                            .padding(.horizontal, 20).padding(.vertical, 10)
                    }
                } else {
                    content(boardHeight: nil)
                        .padding(.horizontal, geometry.size.width > 390 ? 24 : 18)
                        .padding(.top, 8).padding(.bottom, 8)
                }
            }
        }
        .foregroundStyle(Color.atelierCream)
        .onReceive(timer) { _ in if scenePhase == .active { model.tick() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            model.pause()
        }
        .onChange(of: scenePhase, initial: true) { _, phase in model.sceneActivityChanged(phase == .active) }
        .sheet(isPresented: $model.showStages) { StageGallery(model: model) }
        .sheet(isPresented: $model.showSettings) { AtelierSettingsView(model: model) }
        .fullScreenCover(isPresented: $model.showOnboarding) { AtelierOnboarding(model: model) }
        .alert(saveAlertTitle, isPresented: $model.saveIssue) {
            Button(model.saveRecoveryState == .pending || model.saveRecoveryState == .newerVersion
                   ? "Play temporarily" : "Continue", role: .cancel) {}
        } message: { Text(saveAlertMessage) }
    }

    private var saveAlertTitle: String {
        if model.sessionWriteFailed { return "Progress could not be saved" }
        switch model.saveRecoveryState {
        case .none: return "Progress could not be saved"
        case .preserved: return "Your original save was kept"
        case .pending: return "Your previous save is protected"
        case .newerVersion: return "This save needs a newer version"
        }
    }

    private var saveAlertMessage: String {
        if model.sessionWriteFailed {
            return "Your latest local save could not be verified. Your flight is still available in this session. Try saving again before closing the app."
        }
        switch model.saveRecoveryState {
        case .none:
            return "Your latest local save could not be verified. Your flight is still available in this session. Try saving again before closing the app."
        case .preserved:
            return "Your previous save could not be fully read. Its original data has been kept on this device. You can continue playing and saving."
        case .pending:
            return "A recovery copy could not be verified, so your existing save has not been replaced. You can play temporarily, but new progress will not be saved."
        case .newerVersion:
            return "Your original progress has been kept unchanged. You can play temporarily, but this version will not save new progress or resets. Open a newer version to use that save."
        }
    }

    @ViewBuilder private func content(boardHeight: CGFloat?) -> some View {
        VStack(spacing: 10) {
            header
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(String(format: "%02d", model.stageIndex + 1))  /  \(model.stage.chapter.uppercased())")
                        .font(.system(.caption2, design: .monospaced).weight(.medium)).tracking(2).foregroundStyle(Color.atelierMint)
                    Text(model.stage.title).font(.system(.title2, design: .serif)).accessibilityIdentifier("stageTitle")
                }
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    ForEach(0..<model.stage.sparks.count, id: \.self) { index in
                        Image(systemName: "sparkle").font(.caption).foregroundStyle(index < model.collected ? Color.atelierMint : Color.atelierCream.opacity(0.25))
                    }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel("\(model.collected) of \(model.stage.sparks.count) sparks")
            }
            AtelierBoard(model: model)
                .frame(height: boardHeight)
                .frame(maxHeight: .infinity)
                .overlay {
                    if model.phase == .paused || model.phase == .won || model.phase == .lost {
                        GeometryReader { overlay in
                            ScrollView {
                                Group {
                                    if model.phase == .paused { pauseCard }
                                    else { resultCard }
                                }.frame(maxWidth: .infinity, minHeight: overlay.size.height)
                            }.scrollIndicators(.hidden)
                                .accessibilityIdentifier("flightOutcomeScroll")
                        }
                    }
                }
            footer.frame(minHeight: typeSize.isAccessibilitySize ? nil : 170, alignment: .top)
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            Button { model.pause(); model.showStages = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "circle.hexagongrid").font(.title3)
                    Text("Orbit Atelier").font(.system(.headline, design: .serif))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Open stage atlas").accessibilityIdentifier("openStages")
            Spacer()
            Button { model.pause(); model.showSettings = true } label: {
                Image(systemName: "slider.horizontal.3").font(.body).frame(width: 44, height: 44)
                    .background(Color.atelierCream.opacity(0.06), in: Circle())
            }.accessibilityLabel("Settings").accessibilityIdentifier("openSettings")
        }.buttonStyle(.plain)
    }

    private var footer: some View {
        VStack(spacing: 9) {
            Text(model.saveStatusMessage ?? model.statusText).font(.footnote).foregroundStyle(Color.atelierCream.opacity(0.74))
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("flightStatus")
            if model.canAim {
                Text("Preview · \(model.previewDocks ? "safe dock" : "misses dock") · \(model.previewSparkCount)/\(model.stage.sparks.count) sparks")
                    .font(.caption2).foregroundStyle(model.previewDocks ? Color.atelierMint : Color.atelierCoral)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(model.previewSummary).accessibilityIdentifier("previewSummary")
                let aimingLayout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 8))
                    : AnyLayout(HStackLayout(spacing: 16))
                aimingLayout {
                    aimSlider(label: "Angle", value: Binding(get: { model.angle }, set: { model.setAngle($0) }), range: -180...180, unit: "°", id: "angleSlider")
                    aimSlider(label: "Power", value: Binding(get: { model.power }, set: { model.setPower($0) }), range: 70...260, unit: "", id: "powerSlider")
                }
                let launchLayout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 10))
                    : AnyLayout(HStackLayout(spacing: 10))
                launchLayout {
                    Button { model.alignGuide() } label: {
                        Label(model.guided ? "Guide aligned" : "Route guide", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                            .font(.footnote.weight(.medium)).frame(maxWidth: .infinity, minHeight: 48)
                            .background(Color.atelierCream.opacity(0.07), in: RoundedRectangle(cornerRadius: 15))
                    }.accessibilityHint("Aligns a safe route. You can still adjust it.").accessibilityIdentifier("routeGuide")
                    Button { model.launch() } label: {
                        Label("Launch", systemImage: "arrow.up.right").frame(maxWidth: .infinity, minHeight: 48)
                    }.buttonStyle(AtelierPrimaryButton()).accessibilityIdentifier("launch")
                }.buttonStyle(.plain)
            } else if model.phase == .flying {
                HStack {
                    Text(String(format: "%.1f s", model.engine?.elapsed ?? 0)).font(.system(.body, design: .monospaced)).foregroundStyle(Color.atelierMint)
                    Spacer()
                    Button { model.pause() } label: { Label("Pause", systemImage: "pause.fill").frame(minWidth: 110, minHeight: 48) }
                        .background(Color.atelierCream.opacity(0.08), in: RoundedRectangle(cornerRadius: 15)).accessibilityIdentifier("pause")
                }.buttonStyle(.plain)
                Text("No rush. Every flight can be paused.").font(.caption2).foregroundStyle(Color.atelierCream.opacity(0.65)).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack {
                    Text(model.stage.note).font(.caption).foregroundStyle(Color.atelierCream.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }.frame(minHeight: 52)
            }
        }
    }

    private func aimSlider(label: String, value: Binding<Double>, range: ClosedRange<Double>, unit: String, id: String) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(label.uppercased()).font(.system(.caption2, design: .monospaced)).tracking(1)
                Spacer()
                Text("\(Int(value.wrappedValue))\(unit)").font(.system(.caption, design: .monospaced)).foregroundStyle(Color.atelierMint)
            }
            Slider(value: value, in: range, step: 1).tint(.atelierMint).frame(minHeight: 44)
                .accessibilityLabel(label).accessibilityValue("\(Int(value.wrappedValue))\(unit)").accessibilityHint(model.previewSummary).accessibilityIdentifier(id)
        }.foregroundStyle(Color.atelierCream.opacity(0.65))
    }

    private var pauseCard: some View {
        VStack(spacing: 16) {
            Image(systemName: "pause.circle").font(.largeTitle).foregroundStyle(Color.atelierMint)
            Text("A moment of stillness").font(.system(.title2, design: .serif))
            Text(model.pauseSaveMessage).font(.subheadline).foregroundStyle(Color.atelierCream.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
            Button("Continue flight") { model.resume() }.buttonStyle(AtelierPrimaryButton()).accessibilityIdentifier("resume")
            Button { model.retry() } label: {
                Text("Return to launch").font(.footnote)
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("retry")
        }
        .padding(24).frame(maxWidth: 310)
        .background(Color.atelierInk.opacity(0.97), in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.atelierMint.opacity(0.25), lineWidth: 1))
        .padding(14)
    }

    private var resultCard: some View {
        VStack(spacing: 12) {
            Text(model.phase == .won ? "Light, delivered." : "Another possible orbit.")
                .font(.system(.title2, design: .serif)).multilineTextAlignment(.center)
            if model.phase == .won {
                HStack(spacing: 13) {
                    ForEach(0..<3, id: \.self) { index in
                        Image(systemName: index < (model.engine?.medal ?? 1) ? "seal.fill" : "seal")
                            .font(.title2).foregroundStyle(index < (model.engine?.medal ?? 1) ? Color.atelierMint : Color.atelierCream.opacity(0.25))
                    }
                }.accessibilityElement(children: .ignore).accessibilityLabel("\(model.engine?.medal ?? 1) of 3 medals").accessibilityIdentifier("medalResult")
                Text("\(model.collected) sparks · \(String(format: "%.1f", model.engine?.elapsed ?? 0)) seconds")
                    .font(.footnote).foregroundStyle(Color.atelierCream.opacity(0.7))
                Text("Dock for one. All sparks for two.\nAll sparks within \(String(format: "%.1f", model.stage.parTime)) s for three.")
                    .font(.caption).foregroundStyle(Color.atelierCream.opacity(0.65)).multilineTextAlignment(.center)
                Button(model.stageIndex == Stage.all.count - 1 ? "View your constellation" : "Next stage") { model.next() }
                    .buttonStyle(AtelierPrimaryButton()).accessibilityIdentifier("nextStage")
            } else {
                Text("Adjust your angle or power. The guide is always there if you need a little help.")
                    .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(Color.atelierCream.opacity(0.7))
            }
            Button { model.retry() } label: {
                Text(model.phase == .won ? "Sketch another route" : "Try again")
                    .font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("retry")
        }
        .padding(22).frame(maxWidth: 310)
        .background(Color.atelierInk.opacity(0.97), in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.atelierMint.opacity(0.25), lineWidth: 1)).padding(14)
    }
}

struct AtelierPrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.atelierInk).frame(maxWidth: .infinity, minHeight: 48)
            .background(Color.atelierMint.opacity(configuration.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: 15))
    }
}
