import Foundation

/// The phone stands somewhere else every time, and now and then it is moved in the middle of a practice.
func checkFraming() {
    /// A golfer whose feet are at this place, as a share of the picture's width and height.
    func shot(x: Double, feet: Double, tall: Double) -> Swing {
        let low = (1 - feet) * 16 / 9, high = low + tall * 16 / 9
        let points = [[x - 0.2 * tall, low], [x + 0.2 * tall, low], [x - 0.35 * tall, high], [x + 0.2 * tall, high]]
            .map { #"{"x":\#($0[0]),"y":\#($0[1])}"# }.joined(separator: ",")
        let motion = #"{"phases":{"address":0,"addressIsClear":true,"top":1,"impact":1.3,"finish":2},"values":[],"#
            + #""keyPoses":[{"name":"准备","time":0,"points":[\#(points)]}]}"#
        let json = #"{"id":"\#(UUID())","impact":1,"autoStart":0,"autoEnd":2,"start":0,"end":2,"state":"kept","clues":[],"motion":\#(motion)}"#
        return try! JSONDecoder().decode(Swing.self, from: Data(json.utf8))
    }

    let space = CGSize(width: 200, height: 470)
    let places = [(0.4, 0.82, 0.35), (0.45, 0.77, 0.25), (0.5, 0.85, 0.5), (0.42, 0.9, 0.42), (0.55, 0.8, 0.3)].map { x, feet, tall in
        Focus([shot(x: x, feet: feet, tall: tall)], ball: Point(x: x + 0.7 * tall, y: feet))
    }
    for own in places {
        for other in places {
            let a = Framing.place(own.pair, (own, other), in: space), b = Framing.place(other.pair, (other, own), in: space)
            precondition(abs(a.height * own.height - b.height * other.height) < 1, "one golfer looks taller than the other")
            precondition(a.minX <= 0.01 && a.minY <= 0.01 && a.maxX >= 199.99 && a.maxY >= 469.99, "the edge of the video shows")
        }
    }

    let before = (0..<12).map { _ in shot(x: 0.4, feet: 0.82, tall: 0.35) }, after = (0..<4).map { _ in shot(x: 0.55, feet: 0.74, tall: 0.28) }
    let whole = Focus(before + after)
    precondition(abs(whole.near(after[0]).height - 0.28) < 0.001 && abs(whole.near(before[0]).height - 0.35) < 0.001,
                 "a phone moved during the practice spoils the picture")
}
