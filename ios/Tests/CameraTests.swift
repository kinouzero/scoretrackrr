import Foundation

extension EngineTests {
    static func verifyCamera(script: URL) throws {
        let analyzer = try CameraAnalyzer(script: script)
        var gray = [UInt8](repeating: 12, count: 10000)
        for x in 20...79 {
            for y in 20...79 where !(43...55).contains(x) || !(43...55).contains(y) {
                gray[y * 100 + x] = 220
            }
        }
        let roll = try analyzer.frame(Data(gray), width: 100, height: 100, dice: true)
        try require(roll.choices(count: 3) == [1, 0, 0], "Missing dice must require a correction")
        try require(roll.dice[0].labelY < 0.2, "Die label covers a pip")
        try require(CameraReading.merged([1, 0, 0], expected: 3, into: [:]) == nil, "Accepted missing faces")
        let next = CameraReading.merged([4, 2, 1], expected: 3, into: ["throws": "2", "keep0": "true"])
        try require(
            next == ["throws": "2", "d1": "4", "d2": "2", "d3": "1"], "Stale keep flag or lost throw count")
        var result = try analyzer.adjust("manual", corners: [])
        for (x, y) in [(0.2, 0.2), (0.5, 0.2), (0.5, 0.7), (0.2, 0.7), (0.3, 0.4), (0.6, 0.4)] {
            result = try analyzer.adjust("tap", corners: result.corners, point: .init(x: x, y: y))
        }
        try require(result.pins.count == 2 && abs(result.distances[0] - 21) < 0.001, "A4 calibration")
        result = try analyzer.frame(Data(repeating: 12, count: 10000), width: 100, height: 100, dice: false)
        for (x, y) in [(0.2, 0.2), (0.5, 0.2), (0.5, 0.7), (0.2, 0.7)] {
            result = try analyzer.adjust("tap", corners: result.corners, point: .init(x: x, y: y))
        }
        try require(
            result.corners.count == 4 && result.pins.isEmpty && result.distances.isEmpty,
            "A new reference retained points from the previous scene")
    }
}
