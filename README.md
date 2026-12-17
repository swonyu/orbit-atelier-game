# Orbit Atelier

Guide a craft past moving gravity fields across 24 stages. Dock safely for one medal and access to the next stage. Collect all three sparks on that flight for a second medal. Meet the time target as well for a third.

<p align="center">
  <a href="docs/play.jpg"><img src="docs/play.jpg" width="280" alt="A dotted path runs from the craft to the dock above the Angle, Power and Launch controls."></a><br>
  <em>Stage 21 on the iPhone simulator. The route guide lines up a safe landing with all three sparks.</em>
</p>

## Aim a flight

Open [OrbitAtelier.xcodeproj](OrbitAtelier.xcodeproj) in Xcode. Run **OrbitAtelier** on an iPhone simulator with iOS 17 or later.

Choose **Begin orbit** after the introduction. Tap **Route guide** and look for **safe dock** and **3/3 sparks**. Tap **Launch** without moving the sliders. You should earn three medals and unlock stage 2.

To aim by hand, drag away from the direction of travel and release, or adjust **Angle** and **Power** before launching. After a miss, tap **Try again**. The fields start at the same positions every time.

## Compare a flight with its preview

If the craft leaves the dotted path, pause in [AtelierModel.swift](Sources/AtelierModel.swift). Compare `stage` and `velocity` in `refreshPreview()` and `launch()`. Moving either slider clears the guide.

[OrbitCore.swift](Core/OrbitCore.swift) advances the flight 120 times per second. The preview records every sixth step and always includes the final position, even if the craft docks between samples. The [preview test](Tests/OrbitCoreTests/OrbitCoreTests.swift) checks every stage.

## Build and test

Run `swift test --jobs 2` from the repository root with Swift 6 on macOS. This covers the simulation, local saves and cosmetic rewards.

The [Android project](Android) includes the original comparison fixtures. Run its host tests from the repository root with Python 3 and JDK 17 on macOS.

```sh
jdk=$(/usr/libexec/java_home -v 17) &&
JAVA_HOME="$jdk" python3 Android/tools/build_android.py core-tests
```

The script targets Java 8. An explicit JDK path takes precedence over `JAVA_HOME`. If it defers to another build, rerun it when that build finishes. Keep `Android/Evidence/AndroidQA/` local because the logs include paths from your Mac.

These development builds need no service keys. Frame rates, touch controls and accessibility still need device testing.
