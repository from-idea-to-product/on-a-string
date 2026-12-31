import Foundation

/// What the misses are said to do has to come from the misses, not from the day they were hit on.
func checkContrast() {
    func shot(_ kind: ShotKind?, backswing: Double) -> Swing {
        let phases = #"{"address":0,"addressIsClear":true,"top":1,"impact":1.3,"finish":2}"#
        let kind = kind.map { #""kind":"\#($0.rawValue)","# } ?? ""
        let json = #"{"id":"\#(UUID())","impact":1,"autoStart":0,"autoEnd":2,"start":0,"end":2,"state":"kept","clues":[],\#(kind)"#
            + #""motion":{"phases":\#(phases),"values":["\#(Metric.backswing.rawValue)",\#(backswing)],"keyPoses":[]}}"#
        return try! JSONDecoder().decode(Swing.self, from: Data(json.utf8))
    }
    func practice(good: [Double], miss: [Double], rest: [Double] = []) -> [Swing] {
        good.map { shot(.good, backswing: $0) } + miss.map { shot(.miss, backswing: $0) } + rest.map { shot(nil, backswing: $0) }
    }

    let hurried = [practice(good: [1.4, 1.5, 1.5], miss: [1.0, 1.1]), practice(good: [1.0, 1.1], miss: [0.6, 0.7])]
    precondition(MotionReview.contrast(over: hurried).first.map { $0.metric == .backswing && $0.value < $0.usual } == true,
                 "a habit that shows in every practice is missed")

    // One slow day with good shots and one quick day with misses, at the pace of all other shots of that day.
    let days = [practice(good: [1.5, 1.6, 1.5], miss: [], rest: [1.5, 1.6]), practice(good: [], miss: [0.9, 0.8, 0.9], rest: [0.9, 0.8])]
    precondition(MotionReview.contrast(over: days).isEmpty, "the difference between two days passes for a habit")

    precondition(MotionReview.contrast(over: [practice(good: [1.5, 1.5], miss: [0.8, 0.8, 0.8])]).isEmpty, "two good shots say enough")
}
