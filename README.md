# Orbit Atelier

Launch a small craft past moving gravity fields and into the mint-colored dock. The campaign has 24 stages. A safe landing opens the next stage. Collect sparks or finish quickly to earn extra medals.

## Aim a flight

Drag away from the direction of travel, check the dotted trajectory and release. The Angle and Power controls offer a second way to aim. Moving fields start in the same positions on each attempt, so small changes to the launch are easy to compare.

## Build and test

Open [OrbitAtelier.xcodeproj](OrbitAtelier.xcodeproj) in Xcode and run the **OrbitAtelier** scheme on an iPhone simulator. No network service or API key is needed.

Run `swift test` on macOS to check [the simulation](Core/OrbitCore.swift), local saves and cosmetic rewards. The Android client and the original comparison fixtures live in [Android](Android).

For the Android logic on a Mac, set `JAVA_HOME` to a JDK that supports Java 8 as a release target, such as JDK 17. Run `python3 Android/tools/build_android.py core-tests` from the repository root. The JDK option in the script's help takes precedence over `JAVA_HOME`. The checks defer while another compiler is active. Keep the generated logs in `Android/Evidence/AndroidQA/` local because they include paths from your machine.

This repository contains development source. Desktop tests do not measure device frame rates, touch interaction or accessibility.
