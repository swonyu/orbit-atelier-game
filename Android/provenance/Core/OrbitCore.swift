import Foundation

/// World coordinates are independent of display size: 360 × 520, positive y down.
public struct Vec: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public static let zero = Vec(0, 0)
    public var length: Double { hypot(x, y) }
    public var isFinite: Bool { x.isFinite && y.isFinite }
    public func distance(to other: Vec) -> Double { (self - other).length }
    public static func + (lhs: Vec, rhs: Vec) -> Vec { Vec(lhs.x + rhs.x, lhs.y + rhs.y) }
    public static func - (lhs: Vec, rhs: Vec) -> Vec { Vec(lhs.x - rhs.x, lhs.y - rhs.y) }
    public static prefix func - (v: Vec) -> Vec { Vec(-v.x, -v.y) }
    public static func * (lhs: Vec, rhs: Double) -> Vec { Vec(lhs.x * rhs, lhs.y * rhs) }
    public static func * (lhs: Double, rhs: Vec) -> Vec { rhs * lhs }
    public static func / (lhs: Vec, rhs: Double) -> Vec { Vec(lhs.x / rhs, lhs.y / rhs) }
    public func dot(_ other: Vec) -> Double { x * other.x + y * other.y }
}

public struct GravityWell: Codable, Equatable, Sendable {
    public var center: Vec
    /// Attraction strength in world-coordinate units. The inner field is softened.
    public var strength: Double
    /// Solid core radius; the luminous halo is not a hazard.
    public var radius: Double
    public var orbit: Vec
    public var phase: Double
    public init(center: Vec, strength: Double, radius: Double = 18, orbit: Vec = .zero, phase: Double = 0) {
        self.center = center; self.strength = strength; self.radius = radius
        self.orbit = orbit; self.phase = phase
    }
    public func position(at time: Double) -> Vec {
        Vec(center.x + orbit.x * sin(time * 0.65 + phase),
            center.y + orbit.y * cos(time * 0.65 + phase))
    }
}

public struct Stage: Identifiable, Sendable {
    public let id: Int
    public let title: String
    public let chapter: String
    public let note: String
    public let start: Vec
    public let dock: Vec
    public let dockRadius: Double
    public let wells: [GravityWell]
    public let sparks: [Vec]
    public let parTime: Double
    /// A verified route, also used by the optional guide. It is never required to advance.
    public let solution: Vec
    public init(id: Int, title: String, chapter: String, note: String, start: Vec, dock: Vec,
                dockRadius: Double = 22, wells: [GravityWell] = [], sparks: [Vec] = [],
                parTime: Double = 8, solution: Vec = Vec(0, -120)) {
        self.id = id; self.title = title; self.chapter = chapter; self.note = note
        self.start = start; self.dock = dock; self.dockRadius = dockRadius
        self.wells = wells; self.sparks = sparks; self.parTime = parTime; self.solution = solution
    }
}

public enum FlightStatus: String, Codable, Sendable { case flying, docked, lost }

public struct FlightState: Codable, Equatable, Sendable {
    public var position: Vec
    public var velocity: Vec
    public var elapsed: Double
    public var collected: Set<Int>
    public var status: FlightStatus
    public init(position: Vec, velocity: Vec, elapsed: Double = 0,
                collected: Set<Int> = [], status: FlightStatus = .flying) {
        self.position = position; self.velocity = velocity; self.elapsed = elapsed
        self.collected = collected; self.status = status
    }
}

/// The same fixed-step simulator drives real flights, previews, hints, and replay tests.
/// Field phases start at zero flight time. Waiting before launch cannot change a puzzle.
public struct Engine: Sendable {
    public static let timestep = 1.0 / 120.0
    public static let maximumFlightTime = 12.0
    public static let craftRadius = 4.0
    public static let sparkRadius = 13.0
    public let stage: Stage
    public var state: FlightState

    public init(stage: Stage, velocity: Vec) {
        self.stage = stage
        self.state = FlightState(position: stage.start, velocity: velocity)
    }
    public init(stage: Stage, state: FlightState) {
        self.stage = stage
        if state.position.isFinite && state.velocity.isFinite && state.elapsed.isFinite &&
            state.elapsed >= 0 && state.elapsed <= Self.maximumFlightTime {
            self.state = state
            self.state.collected = state.collected.filter { stage.sparks.indices.contains($0) }
        } else {
            self.state = FlightState(position: stage.start, velocity: .zero, status: .lost)
        }
    }
    public var position: Vec { get { state.position } set { state.position = newValue } }
    public var velocity: Vec { get { state.velocity } set { state.velocity = newValue } }
    public var elapsed: Double { get { state.elapsed } set { state.elapsed = newValue } }
    public var collected: Set<Int> { get { state.collected } set { state.collected = newValue } }
    public var status: FlightStatus { get { state.status } set { state.status = newValue } }
    public var medal: Int {
        guard status == .docked else { return 0 }
        guard collected.count == stage.sparks.count else { return 1 }
        return elapsed <= stage.parTime ? 3 : 2
    }

    public mutating func step() {
        guard status == .flying else { return }
        guard position.isFinite, velocity.isFinite, elapsed.isFinite else { status = .lost; return }
        guard elapsed < Self.maximumFlightTime else { status = .lost; return }
        // Clip the final interval so no collision or spark can occur beyond the deadline.
        let dt = min(Self.timestep, Self.maximumFlightTime - elapsed)
        let previous = position
        var acceleration = Vec.zero
        for well in stage.wells {
            let delta = well.position(at: elapsed) - position
            let distanceSquared = max(delta.dot(delta), 42.0 * 42.0)
            acceleration = acceleration + delta * (well.strength / pow(distanceSquared, 1.5))
        }
        // Semi-implicit Euler, in a stable, ordered 120 Hz update.
        velocity = velocity + acceleration * dt
        let next = previous + velocity * dt
        var endFraction = 1.0
        var ending: FlightStatus = .flying
        if let contact = Self.circleContact(from: previous, to: next, center: stage.dock, radius: stage.dockRadius) {
            endFraction = contact; ending = .docked
        }
        for well in stage.wells {
            // Relative sweep includes the core's movement during this fixed step.
            let from = previous - well.position(at: elapsed)
            let to = next - well.position(at: elapsed + dt)
            if let contact = Self.circleContact(from: from, to: to, center: .zero, radius: well.radius + Self.craftRadius),
               contact <= endFraction {
                endFraction = contact; ending = .lost
            }
        }
        if let contact = Self.boundaryContact(from: previous, to: next), contact <= endFraction {
            endFraction = contact; ending = .lost
        }
        let finalPosition = previous + (next - previous) * endFraction
        for (index, spark) in stage.sparks.enumerated() where !collected.contains(index) {
            if Self.circleContact(from: previous, to: finalPosition, center: spark, radius: Self.sparkRadius) != nil {
                collected.insert(index)
            }
        }
        position = finalPosition
        elapsed += dt * endFraction
        status = ending
        if elapsed >= Self.maximumFlightTime && status == .flying { status = .lost }
    }

    /// Includes the starting point and exact terminal point. Every intermediate point
    /// is the state after six real physics steps (20 visual samples per second).
    public static func preview(stage: Stage, velocity: Vec) -> [Vec] {
        var engine = Engine(stage: stage, velocity: velocity)
        var points = [stage.start]
        for index in 1...Int(maximumFlightTime / timestep + 2) {
            engine.step()
            if index.isMultiple(of: 6) || engine.status != .flying { points.append(engine.position) }
            if engine.status != .flying { break }
        }
        return points
    }

    /// First segment/circle intersection in [0,1], including an initial overlap.
    private static func circleContact(from a: Vec, to b: Vec, center: Vec, radius: Double) -> Double? {
        let offset = a - center
        let c = offset.dot(offset) - radius * radius
        if c <= 0 { return 0 }
        let direction = b - a
        let aa = direction.dot(direction)
        guard aa > 1e-18 else { return nil }
        let bb = 2 * offset.dot(direction)
        let discriminant = bb * bb - 4 * aa * c
        guard discriminant >= 0 else { return nil }
        let hit = (-bb - sqrt(discriminant)) / (2 * aa)
        return (0...1).contains(hit) ? hit : nil
    }

    private static func boundaryContact(from a: Vec, to b: Vec) -> Double? {
        if a.x < 6 || a.x > 354 || a.y < 6 || a.y > 514 { return 0 }
        var fractions: [Double] = []
        if b.x < 6 { fractions.append((6 - a.x) / (b.x - a.x)) }
        if b.x > 354 { fractions.append((354 - a.x) / (b.x - a.x)) }
        if b.y < 6 { fractions.append((6 - a.y) / (b.y - a.y)) }
        if b.y > 514 { fractions.append((514 - a.y) / (b.y - a.y)) }
        return fractions.min()
    }
}

// Twenty-four fixed stages. Positions are authored world coordinates, not runtime randomness.
extension Stage {
    public static let all: [Stage] = [
        Stage(id: 0, title: "First light", chapter: "Departure",
              note: "Drag away from the craft, then release. The path shows your flight.",
              start: Vec(68.00, 448.00), dock: Vec(154.40, 118.60), dockRadius: 26,
              wells: [],
              sparks: [Vec(87.73, 372.77), Vec(111.20, 283.30), Vec(134.40, 194.85)], parTime: 3.05, solution: Vec(32.00, -122.00)),
        Stage(id: 1, title: "Quiet crossing", chapter: "Departure",
              note: "Sparks are optional. A safe dock always opens the next stage.",
              start: Vec(54.00, 390.00), dock: Vec(298.80, 262.80), dockRadius: 26,
              wells: [],
              sparks: [Vec(110.10, 360.85), Vec(176.40, 326.40), Vec(241.85, 292.39)], parTime: 2.75, solution: Vec(102.00, -53.00)),
        Stage(id: 2, title: "A gentle bend", chapter: "Departure",
              note: "The halo marks gravity. Its bright center is solid.",
              start: Vec(66.00, 451.00), dock: Vec(171.32, 120.39), dockRadius: 22,
              wells: [GravityWell(center: Vec(220.00, 270.00), strength: 190000, radius: 17, orbit: Vec(0.00, 0.00), phase: 0)],
              sparks: [Vec(84.58, 375.82), Vec(109.23, 284.97), Vec(140.12, 194.98)], parTime: 2.90, solution: Vec(31.00, -128.00)),
        Stage(id: 3, title: "Along the rim", chapter: "Departure",
              note: "A wider arc keeps you clear of a gravity core.",
              start: Vec(65.00, 440.00), dock: Vec(295.49, 126.03), dockRadius: 22,
              wells: [GravityWell(center: Vec(250.00, 290.00), strength: 240000, radius: 18, orbit: Vec(0.00, 0.00), phase: 0)],
              sparks: [Vec(108.42, 365.19), Vec(164.43, 275.17), Vec(232.47, 190.69)], parTime: 3.00, solution: Vec(70.00, -122.00)),
        Stage(id: 4, title: "Across the blue", chapter: "Departure",
              note: "Collect all three sparks for a second medal. No need to hurry.",
              start: Vec(56.00, 354.00), dock: Vec(306.72, 226.08), dockRadius: 22,
              wells: [GravityWell(center: Vec(190.00, 185.00), strength: 185000, radius: 18, orbit: Vec(0.00, 0.00), phase: 0)],
              sparks: [Vec(112.93, 329.97), Vec(182.57, 298.52), Vec(251.21, 261.91)], parTime: 2.70, solution: Vec(106.00, -44.00)),
        Stage(id: 5, title: "Homeward", chapter: "Departure",
              note: "Every flight resets the fields to the same starting phase.",
              start: Vec(288.00, 435.00), dock: Vec(102.90, 130.96), dockRadius: 22,
              wells: [GravityWell(center: Vec(100.00, 265.00), strength: 220000, radius: 18, orbit: Vec(0.00, 0.00), phase: 0)],
              sparks: [Vec(253.10, 365.30), Vec(208.33, 280.20), Vec(155.20, 196.29)], parTime: 2.95, solution: Vec(-58.00, -117.00)),
        Stage(id: 6, title: "Tidal garden", chapter: "Tides",
              note: "This field drifts. Your preview includes its full movement.",
              start: Vec(58.00, 450.00), dock: Vec(228.97, 126.73), dockRadius: 22,
              wells: [GravityWell(center: Vec(222.00, 270.00), strength: 220000, radius: 18, orbit: Vec(13.00, 9.00), phase: 0.5)],
              sparks: [Vec(89.38, 376.08), Vec(130.18, 285.68), Vec(179.84, 196.58)], parTime: 2.95, solution: Vec(52.00, -124.00)),
        Stage(id: 7, title: "Moonlit seam", chapter: "Tides",
              note: "Thread the space between the two bright cores.",
              start: Vec(62.00, 450.00), dock: Vec(195.60, 96.19), dockRadius: 22,
              wells: [GravityWell(center: Vec(98.00, 235.00), strength: 110000, radius: 16, orbit: Vec(8.00, 0.00), phase: 0), GravityWell(center: Vec(268.00, 290.00), strength: 200000, radius: 18, orbit: Vec(0.00, 10.00), phase: 1.5)],
              sparks: [Vec(94.71, 374.41), Vec(135.95, 279.70), Vec(170.41, 178.34)], parTime: 3.05, solution: Vec(52.00, -121.00)),
        Stage(id: 8, title: "Velvet current", chapter: "Tides",
              note: "A low, long arc catches the amber sparks.",
              start: Vec(52.00, 384.00), dock: Vec(289.62, 209.27), dockRadius: 22,
              wells: [GravityWell(center: Vec(202.00, 225.00), strength: 205000, radius: 19, orbit: Vec(0.00, 15.00), phase: 1)],
              sparks: [Vec(106.19, 353.21), Vec(173.02, 313.32), Vec(240.47, 263.73)], parTime: 2.80, solution: Vec(96.00, -54.00)),
        Stage(id: 9, title: "Silver wake", chapter: "Tides",
              note: "Pull in a different direction to sculpt another route.",
              start: Vec(300.00, 448.00), dock: Vec(98.92, 116.23), dockRadius: 22,
              wells: [GravityWell(center: Vec(133.00, 276.00), strength: 230000, radius: 18, orbit: Vec(14.00, 8.00), phase: 2)],
              sparks: [Vec(264.62, 370.62), Vec(218.60, 276.60), Vec(158.14, 185.52)], parTime: 3.00, solution: Vec(-57.00, -126.00)),
        Stage(id: 10, title: "Twin lanterns", chapter: "Tides",
              note: "Two fields can bend a flight in opposite directions.",
              start: Vec(63.00, 450.00), dock: Vec(200.26, 75.70), dockRadius: 22,
              wells: [GravityWell(center: Vec(247.00, 302.00), strength: 160000, radius: 18, orbit: Vec(9.00, 8.00), phase: 1), GravityWell(center: Vec(88.00, 195.00), strength: 100000, radius: 16, orbit: Vec(8.00, 0.00), phase: 2)],
              sparks: [Vec(93.80, 367.08), Vec(132.84, 266.08), Vec(170.93, 162.59)], parTime: 3.15, solution: Vec(47.00, -128.00)),
        Stage(id: 11, title: "The soft turn", chapter: "Tides",
              note: "A slower launch gives gravity more time to shape your arc.",
              start: Vec(55.00, 410.00), dock: Vec(335.25, 158.22), dockRadius: 22,
              wells: [GravityWell(center: Vec(218.00, 254.00), strength: 200000, radius: 18, orbit: Vec(14.00, 0.00), phase: 0.4)],
              sparks: [Vec(106.27, 348.33), Vec(171.71, 272.00), Vec(259.42, 200.25)], parTime: 3.05, solution: Vec(82.00, -99.00)),
        Stage(id: 12, title: "Woven sky", chapter: "Confluence",
              note: "The dotted line is a rehearsal, not a guess.",
              start: Vec(64.00, 453.00), dock: Vec(218.00, 113.83), dockRadius: 22,
              wells: [GravityWell(center: Vec(255.00, 320.00), strength: 180000, radius: 18, orbit: Vec(0.00, 13.00), phase: 2), GravityWell(center: Vec(95.00, 176.00), strength: 110000, radius: 17, orbit: Vec(8.00, 6.00), phase: 0.4)],
              sparks: [Vec(96.70, 377.66), Vec(138.17, 286.02), Vec(182.29, 193.11)], parTime: 2.90, solution: Vec(55.00, -128.00)),
        Stage(id: 13, title: "Passing bells", chapter: "Confluence",
              note: "Watch how the two fields shift as you fly.",
              start: Vec(296.00, 447.00), dock: Vec(95.77, 110.50), dockRadius: 22,
              wells: [GravityWell(center: Vec(106.00, 300.00), strength: 185000, radius: 19, orbit: Vec(13.00, 10.00), phase: 1), GravityWell(center: Vec(262.00, 160.00), strength: 100000, radius: 16, orbit: Vec(8.00, 6.00), phase: 2)],
              sparks: [Vec(256.41, 370.37), Vec(205.25, 276.58), Vec(146.65, 184.85)], parTime: 3.05, solution: Vec(-63.00, -123.00)),
        Stage(id: 14, title: "Saffron trail", chapter: "Confluence",
              note: "Follow the sparks around the outside of the first core.",
              start: Vec(53.00, 363.00), dock: Vec(302.71, 227.91), dockRadius: 22,
              wells: [GravityWell(center: Vec(176.00, 189.00), strength: 160000, radius: 18, orbit: Vec(8.00, 12.00), phase: 1), GravityWell(center: Vec(276.00, 426.00), strength: 110000, radius: 16, orbit: Vec(0.00, 8.00), phase: 0)],
              sparks: [Vec(108.59, 335.42), Vec(177.41, 300.59), Vec(246.16, 262.76)], parTime: 2.70, solution: Vec(103.00, -51.00)),
        Stage(id: 15, title: "Between tides", chapter: "Confluence",
              note: "A patient arc can pass through the moving corridor.",
              start: Vec(66.00, 448.00), dock: Vec(196.35, 88.53), dockRadius: 22,
              wells: [GravityWell(center: Vec(91.00, 250.00), strength: 125000, radius: 17, orbit: Vec(8.00, 6.00), phase: 1.4), GravityWell(center: Vec(265.00, 273.00), strength: 220000, radius: 18, orbit: Vec(12.00, 8.00), phase: 0.2)],
              sparks: [Vec(98.59, 372.34), Vec(139.52, 274.68), Vec(171.45, 171.25)], parTime: 3.10, solution: Vec(51.00, -119.00)),
        Stage(id: 16, title: "Returning song", chapter: "Confluence",
              note: "There is no penalty for retrying. Shape the flight at your pace.",
              start: Vec(300.00, 425.00), dock: Vec(73.79, 172.36), dockRadius: 22,
              wells: [GravityWell(center: Vec(135.00, 250.00), strength: 230000, radius: 18, orbit: Vec(10.00, 15.00), phase: 0.5), GravityWell(center: Vec(254.00, 130.00), strength: 85000, radius: 16, orbit: Vec(7.00, 0.00), phase: 2)],
              sparks: [Vec(246.44, 380.44), Vec(180.79, 323.96), Vec(111.61, 246.47)], parTime: 2.85, solution: Vec(-92.00, -76.00)),
        Stage(id: 17, title: "Deep blue", chapter: "Confluence",
              note: "Three fields. One calm line through them.",
              start: Vec(59.00, 455.00), dock: Vec(229.17, 74.40), dockRadius: 22,
              wells: [GravityWell(center: Vec(257.00, 337.00), strength: 155000, radius: 17, orbit: Vec(12.00, 9.00), phase: 1), GravityWell(center: Vec(94.00, 214.00), strength: 95000, radius: 16, orbit: Vec(7.00, 5.00), phase: 2), GravityWell(center: Vec(265.00, 108.00), strength: 130000, radius: 17, orbit: Vec(10.00, 0.00), phase: 0.2)],
              sparks: [Vec(95.57, 372.22), Vec(142.16, 270.11), Vec(187.55, 164.57)], parTime: 3.20, solution: Vec(55.00, -126.00)),
        Stage(id: 18, title: "The observatory", chapter: "Afterglow",
              note: "A new starting shore asks for a new shape.",
              start: Vec(60.00, 393.00), dock: Vec(321.92, 244.72), dockRadius: 22,
              wells: [GravityWell(center: Vec(169.00, 199.00), strength: 175000, radius: 18, orbit: Vec(11.00, 9.00), phase: 0), GravityWell(center: Vec(265.00, 411.00), strength: 115000, radius: 16, orbit: Vec(0.00, 8.00), phase: 1.7)],
              sparks: [Vec(117.84, 361.55), Vec(189.94, 321.91), Vec(262.39, 280.63)], parTime: 2.70, solution: Vec(107.00, -58.00)),
        Stage(id: 19, title: "Pearl passage", chapter: "Afterglow",
              note: "Aim through the open water between these islands of gravity.",
              start: Vec(294.00, 450.00), dock: Vec(98.96, 87.08), dockRadius: 22,
              wells: [GravityWell(center: Vec(98.00, 320.00), strength: 175000, radius: 18, orbit: Vec(11.00, 9.00), phase: 2), GravityWell(center: Vec(268.00, 190.00), strength: 105000, radius: 17, orbit: Vec(7.00, 8.00), phase: 0.3)],
              sparks: [Vec(252.90, 368.48), Vec(200.29, 268.20), Vec(145.15, 168.94)], parTime: 3.20, solution: Vec(-62.00, -124.00)),
        Stage(id: 20, title: "Far constellation", chapter: "Afterglow",
              note: "Keep the arc generous. You have room to explore.",
              start: Vec(58.00, 456.00), dock: Vec(204.21, 81.43), dockRadius: 22,
              wells: [GravityWell(center: Vec(246.00, 320.00), strength: 200000, radius: 18, orbit: Vec(10.00, 12.00), phase: 0.7), GravityWell(center: Vec(88.00, 168.00), strength: 100000, radius: 16, orbit: Vec(6.00, 8.00), phase: 2), GravityWell(center: Vec(278.00, 92.00), strength: 90000, radius: 16, orbit: Vec(9.00, 0.00), phase: 1)],
              sparks: [Vec(87.55, 373.25), Vec(126.68, 272.08), Vec(169.01, 169.37)], parTime: 3.20, solution: Vec(44.00, -126.00)),
        Stage(id: 21, title: "A little infinity", chapter: "Afterglow",
              note: "The fields repeat their dance exactly with every launch.",
              start: Vec(302.00, 435.00), dock: Vec(54.12, 170.80), dockRadius: 22,
              wells: [GravityWell(center: Vec(118.00, 270.00), strength: 205000, radius: 18, orbit: Vec(11.00, 13.00), phase: 1.2), GravityWell(center: Vec(262.00, 145.00), strength: 95000, radius: 16, orbit: Vec(8.00, 0.00), phase: 0.4)],
              sparks: [Vec(257.05, 373.00), Vec(200.58, 296.23), Vec(126.77, 218.02)], parTime: 2.90, solution: Vec(-76.00, -105.00)),
        Stage(id: 22, title: "Celestial loom", chapter: "Afterglow",
              note: "Read the preview, make a small adjustment, then let go.",
              start: Vec(56.00, 455.00), dock: Vec(242.85, 72.09), dockRadius: 22,
              wells: [GravityWell(center: Vec(255.00, 330.00), strength: 175000, radius: 18, orbit: Vec(13.00, 9.00), phase: 1), GravityWell(center: Vec(93.00, 230.00), strength: 120000, radius: 17, orbit: Vec(7.00, 8.00), phase: 2), GravityWell(center: Vec(272.00, 113.00), strength: 120000, radius: 16, orbit: Vec(9.00, 6.00), phase: 0.2)],
              sparks: [Vec(96.95, 371.83), Vec(148.26, 269.19), Vec(196.93, 162.83)], parTime: 3.25, solution: Vec(60.00, -123.00)),
        Stage(id: 23, title: "Atelier of stars", chapter: "Afterglow",
              note: "One final flight. There is always another beautiful route.",
              start: Vec(299.00, 451.00), dock: Vec(106.62, 79.18), dockRadius: 22,
              wells: [GravityWell(center: Vec(106.00, 322.00), strength: 190000, radius: 18, orbit: Vec(12.00, 11.00), phase: 0.7), GravityWell(center: Vec(264.00, 210.00), strength: 105000, radius: 17, orbit: Vec(9.00, 6.00), phase: 2), GravityWell(center: Vec(65.00, 80.00), strength: 100000, radius: 16, orbit: Vec(8.00, 0.00), phase: 1.1)],
              sparks: [Vec(259.60, 368.65), Vec(207.75, 266.75), Vec(153.80, 164.93)], parTime: 3.20, solution: Vec(-59.00, -125.00)),
    ]
}
