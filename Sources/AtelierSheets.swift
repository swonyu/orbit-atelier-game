import SwiftUI

struct StageGallery: View {
    @Bindable var model: AtelierModel
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .title2) private var stageNumberWidth: CGFloat = 38
    private var chapters: [String] { Array(Set(Stage.all.map(\.chapter))).sorted { a,b in Stage.all.firstIndex(where:{$0.chapter == a})! < Stage.all.firstIndex(where:{$0.chapter == b})! } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("An atlas of small journeys").font(.system(.largeTitle, design: .serif))
                        Text("\(model.completed) of \(Stage.all.count) safe arrivals · \(model.totalMedals) medals")
                            .font(.subheadline).foregroundStyle(Color.atelierMint)
                        Text(model.completed == Stage.all.count ? "Your constellation is complete. Return to any stage and sketch a different path through the stars." : "One safe arrival opens the next orbit. Sparks and medals are yours to chase, at your own pace.")
                            .font(.subheadline).foregroundStyle(Color.atelierCream.opacity(0.65))
                    }.padding(.top, 8)
                    ForEach(chapters, id: \.self) { chapter in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(chapter.uppercased()).font(.system(.caption, design: .monospaced).weight(.semibold)).tracking(3).foregroundStyle(Color.atelierMint)
                            ForEach(Stage.all.filter { $0.chapter == chapter }) { stage in
                                Button { model.selectStage(stage.id); dismiss() } label: {
                                    HStack(spacing: 14) {
                                        Text(String(format: "%02d", stage.id + 1)).font(.system(.title2, design: .serif)).foregroundStyle(Color.atelierMint.opacity(stage.id <= model.unlocked ? 1 : 0.25)).frame(width: stageNumberWidth)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(stage.title).font(.headline)
                                            Text(stage.id > model.unlocked ? "Complete the previous stage" : stage.note).font(.caption).foregroundStyle(Color.atelierCream.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
                                        }
                                        Spacer(minLength: 2)
                                        if stage.id > model.unlocked {
                                            Image(systemName: "lock.fill").foregroundStyle(Color.atelierCream.opacity(0.3))
                                        } else if model.medals[stage.id] > 0 {
                                            HStack(spacing: 2) { ForEach(0..<model.medals[stage.id], id: \.self) { _ in Image(systemName: "seal.fill").font(.caption2) } }.foregroundStyle(Color.atelierMint)
                                        } else { Image(systemName: "arrow.up.right").foregroundStyle(Color.atelierMint) }
                                    }
                                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.atelierPanel.opacity(stage.id == model.stageIndex ? 1 : 0.45), in: RoundedRectangle(cornerRadius: 18))
                                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.atelierMint.opacity(stage.id == model.stageIndex ? 0.5 : 0.06), lineWidth: 1))
                                }
                                .buttonStyle(.plain).disabled(stage.id > model.unlocked)
                                .accessibilityLabel("Stage \(stage.id+1), \(stage.title), \(stage.id > model.unlocked ? "locked" : "\(model.medals[stage.id]) medals")")
                                .accessibilityIdentifier("stage_\(stage.id)")
                            }
                        }
                    }
                }.padding(22)
            }
            .background(Color.atelierInk).foregroundStyle(Color.atelierCream)
            .navigationTitle("The atlas").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("closeStages") } }
        }.tint(.atelierMint)
    }
}

struct AtelierSettingsView: View {
    @Bindable var model: AtelierModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false
    var body: some View {
        NavigationStack {
            Form {
                if let message = model.saveStatusMessage {
                    Section("Local saving") {
                        Text(message).accessibilityIdentifier("localSaveStatus")
                        if model.canRetrySave {
                            Button("Try saving again") { model.save() }
                                .accessibilityIdentifier("retrySessionSave")
                        }
                    }
                }
                Section("Feel & sound") {
                    Toggle("Sound effects", isOn: $model.settings.sound).accessibilityIdentifier("soundToggle")
                    Toggle("Haptics", isOn: $model.settings.haptics).accessibilityIdentifier("hapticsToggle")
                }
                Section {
                    Toggle("Calmer visuals", isOn: $model.settings.reduceMotion).accessibilityIdentifier("motionToggle")
                    Toggle("Stronger field lines", isOn: $model.settings.highContrast).accessibilityIdentifier("contrastToggle")
                } header: { Text("Accessibility") } footer: {
                    Text("Calmer visuals removes trails and atmospheric glows. System Reduce Motion is respected too. The craft and gravity fields still move during flight. Angle, power and route guide controls offer an alternative to dragging.")
                }
                if model.rewardedCosmetics.roseTrailUnlocked {
                    Section("Your trail") {
                        Toggle("Rose comet trail", isOn: Binding(
                            get: { model.rewardedCosmetics.useRoseTrail },
                            set: { model.rewardedCosmetics.toggleRoseTrail($0) }
                        )).accessibilityIdentifier("settingsRoseTrailToggle")
                        Text("An optional color choice. Calmer visuals and Reduce Motion still take priority.")
                    }
                }
                #if DEBUG
                if model.rewardedCosmetics.isLocalPreviewEnabled {
                    Section("Local test") {
                        NavigationLink("Trail studio") {
                            AtelierTrailStudio(rewardedCosmetics: model.rewardedCosmetics)
                        }.accessibilityIdentifier("openTrailStudio")
                    }
                }
                #endif
                Section("A little guidance") {
                    NavigationLink("How to play") { InstructionsView() }
                    NavigationLink("Privacy & local saves") {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 18) {
                                Text("A private little universe").font(.system(.largeTitle, design: .serif))
                                Text("This build works entirely offline. It has no accounts, live advertising, analytics, tracking, purchases or third-party services.")
                                Text("Your progress, current flight, preferences and cosmetic choices are stored only in this app’s local storage on your device. The app makes no network requests. Your device’s normal backup settings may include app data.")
                                Text("Reset progress removes stages and medals from this device. Deleting the app removes its local data. No data is sent to us.")
                            }.padding(24).foregroundStyle(Color.atelierCream)
                        }.background(Color.atelierInk).navigationTitle("Privacy").navigationBarTitleDisplayMode(.inline)
                    }
                }
                Section {
                    Button("Reset progress", role: .destructive) { confirmReset = true }
                } footer: { Text("Orbit Atelier · 1.0\n24 handcrafted orbits. Made to be explored at your own pace.") }
            }
            .scrollContentBackground(.hidden).background(Color.atelierInk).tint(.atelierMint)
            .navigationTitle("Your observatory").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("closeSettings") } }
            .alert("Reset all stage progress and medals?", isPresented: $confirmReset) {
                Button("Reset progress", role: .destructive) { model.resetProgress() }
                Button("Keep my progress", role: .cancel) {}
            } message: { Text("This removes your saved flight and medals. Your sound, accessibility settings and unlocked trail choices will stay.") }
        }
    }
}

struct InstructionsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Sketch a path through gravity.").font(.system(.largeTitle, design: .serif))
                instruction("01", "Pull back. Let go.", "Touch near the tiny craft and pull opposite the direction you want to fly. The dotted line previews your exact path. Release to launch.")
                instruction("02", "Borrow a little gravity.", "The ringed worlds pull your craft. Stay clear of their solid cores. Moving fields always start in the same position when you launch, so you can learn each route.")
                instruction("03", "Bring the light home.", "The open mint ring is your dock. A safe arrival opens the next stage, even if you miss every spark. Collect all sparks for a second medal, and beat the stage’s time for a third.")
                instruction("04", "There’s always another way.", "Use Angle and Power to aim with controls. Route guide aligns a safe course whenever you need one. Retry as often as you like. Pause or leave the app to save your flight.")
            }.padding(24).foregroundStyle(Color.atelierCream)
        }.background(Color.atelierInk).navigationTitle("How to play").navigationBarTitleDisplayMode(.inline)
    }
    private func instruction(_ number: String, _ title: String, _ copy: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(number).font(.system(.caption, design: .monospaced)).foregroundStyle(Color.atelierMint)
            Text(title).font(.system(.title2, design: .serif))
            Text(copy).font(.body).foregroundStyle(Color.atelierCream.opacity(0.65))
        }
    }
}

struct AtelierOnboarding: View {
    let model: AtelierModel
    @State private var page = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    private let titles = ["A small craft.\nAn open universe.", "Sketch with gravity.", "Bring a little\nlight home."]
    private let copies = ["Twenty-four quiet journeys through a moving sky. No lives to lose. Reach each dock at your own pace, with optional medals for sparks and quick routes.", "Pull back from the craft, then release. A dotted path shows where you’ll fly. Prefer controls? Adjust Angle and Power, or align a Route guide.", "Collect the sparks you can and reach the open ring. Every safe arrival opens the next stage. Pause anytime: your exact flight is saved."]
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.atelierInk.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        let headingLayout = typeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                        headingLayout {
                            Text("ORBIT ATELIER")
                                .font(.system(.footnote, design: .monospaced, weight: .semibold))
                                .kerning(2)
                                .foregroundStyle(Color.atelierMint)
                                .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                            Text("\(page+1) / 3")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(Color.atelierCream.opacity(0.65)).fixedSize()
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        OnboardingOrbit(page: page).frame(height: typeSize.isAccessibilitySize ? 200 : min(geometry.size.height * 0.4, 320)).accessibilityHidden(true)
                        Text(titles[page]).font(.system(.largeTitle, design: .serif)).fixedSize(horizontal: false, vertical: true)
                        Text(copies[page]).font(.body).foregroundStyle(Color.atelierCream.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 7) {
                            ForEach(0..<3) { index in Capsule().fill(index == page ? Color.atelierMint : Color.atelierCream.opacity(0.18)).frame(width: index == page ? 26 : 7, height: 5) }
                        }.padding(.vertical, 4).accessibilityHidden(true)
                        Button(page == 2 ? "Begin orbit" : "Continue") {
                            if page < 2 { page += 1 } else { model.finishOnboarding() }
                        }.buttonStyle(AtelierPrimaryButton()).accessibilityIdentifier("onboardContinue")
                        if page > 0 {
                            Button { page -= 1 } label: {
                                Text("Back").font(.footnote).frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).foregroundStyle(Color.atelierCream.opacity(0.7))
                                .accessibilityIdentifier("onboardBack")
                        }
                    }
                    .padding(28).frame(minHeight: geometry.size.height, alignment: .center)
                }
            }.foregroundStyle(Color.atelierCream)
        }
        .interactiveDismissDisabled()
    }
}

private struct OnboardingOrbit: View {
    let page: Int
    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height
            ZStack {
                ForEach(0..<4) { i in
                    Ellipse().stroke(Color.atelierMint.opacity(0.09 + Double(i) * 0.025), lineWidth: 1)
                        .frame(width:w * (0.45 + CGFloat(i)*0.17), height:h * (0.36 + CGFloat(i)*0.14)).rotationEffect(.degrees(-32))
                }
                Circle().fill(LinearGradient(colors:[Color.atelierCoral,Color.atelierPanel], startPoint:.topLeading,endPoint:.bottomTrailing))
                    .frame(width:94,height:94).overlay(Circle().stroke(Color.atelierCoral.opacity(0.7),lineWidth:1))
                Ellipse().stroke(Color.atelierCream.opacity(0.4),lineWidth:1).frame(width:151,height:27).rotationEffect(.degrees(-24))
                Image(systemName:"location.north.fill").font(.system(size:29)).rotationEffect(.degrees(35))
                    .foregroundStyle(Color.atelierCream).offset(x:-w*0.30,y:h*0.27)
                Circle().trim(from:0.04,to:0.92).stroke(Color.atelierMint,style:StrokeStyle(lineWidth:2,dash:[10,4])).frame(width:40,height:40).offset(x:w*0.30,y:-h*0.26)
                ForEach(0..<3) { i in
                    Image(systemName:"sparkle").font(.system(size:14)).foregroundStyle(Color.atelierCream)
                        .offset(x:CGFloat(i-1)*w*0.24, y: -h*0.28 + CGFloat(i%2)*h*0.07)
                }
                Text(["DEPARTURE", "A LINE BECOMES AN ORBIT", "LIGHT, DELIVERED"][page])
                    .font(.system(size:9,weight:.medium,design:.monospaced)).tracking(3).foregroundStyle(Color.atelierMint.opacity(0.6)).offset(y:h*0.47)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
}
