import Foundation
import Testing
@testable import SharedKit

struct TrackpadMotionTests {
    @Test func maintienSansGlissement() {
        let origin = CGPoint(x: 153, y: 195)
        var motion = TrackpadMotion(origin: origin, time: 0)
        motion.move(to: origin, time: 1)
        let steps = motion.takeSteps()
        #expect(steps.characters == 0 && steps.words == 0 && steps.lines == 0)
    }

    @Test(arguments: [30, 60, 80, 120])
    func gesteRapideParMot(_ frames: Int) {
        var motion = TrackpadMotion(origin: .zero, time: 0)
        var words = 0
        for frame in 1...frames {
            let time = Double(frame) / Double(frames)
            motion.move(to: CGPoint(x: -400 * time, y: 0), time: time)
            let steps = motion.takeSteps()
            words += steps.words
            #expect(steps.characters == 0 && steps.lines == 0)
        }
        #expect(words == -22)
        #expect(motion.takeSteps().words == 0)
    }

    @Test func gesteLentParLettre() {
        var motion = TrackpadMotion(origin: .zero, time: 0)
        var characters = 0
        for i in 1...30 {
            motion.move(to: CGPoint(x: i, y: 0), time: Double(i) / 40)
            let steps = motion.takeSteps()
            #expect(steps.words == 0)
            #expect(steps.characters == 0 || steps.characters == 1)
            characters += steps.characters
        }
        #expect(characters == 2)
    }

    @Test func ralentirPuisRepartirSansLeverLeDoigt() {
        var motion = TrackpadMotion(origin: .zero, time: 0)
        motion.move(to: CGPoint(x: 32, y: 0), time: 0.03)
        #expect(motion.takeSteps().words == 1)
        var characters = 0
        for i in 1...20 {
            motion.move(to: CGPoint(x: 32 + i, y: 0), time: 0.03 + Double(i) / 60)
            let steps = motion.takeSteps()
            #expect(steps.words == 0)
            characters += steps.characters
        }
        #expect(characters > 0)
        motion.move(to: CGPoint(x: 12, y: 0), time: 0.39)
        #expect(motion.takeSteps().words == -2)
    }

    @Test func demiTourEtRetourALaPrecision() {
        var motion = TrackpadMotion(origin: .zero, time: 0)
        motion.move(to: CGPoint(x: 35, y: 0), time: 0.03)
        #expect(motion.takeSteps().words == 1)
        motion.move(to: CGPoint(x: 17, y: 0), time: 0.05)
        #expect(motion.takeSteps().words == -1)
        motion.move(to: CGPoint(x: 0, y: 0), time: 0.07)
        #expect(motion.takeSteps().words == 0)
        motion.move(to: CGPoint(x: -1, y: 0), time: 0.09)
        #expect(motion.takeSteps().words == 0)
    }

    @Test func verticaleEtDiagonale() {
        var motion = TrackpadMotion(origin: .zero, time: 0)
        motion.move(to: CGPoint(x: 6, y: -38), time: 0.02)
        let vertical = motion.takeSteps()
        #expect(vertical.characters == 0 && vertical.words == 0 && vertical.lines == -2)
        motion.move(to: CGPoint(x: -14, y: -19), time: 0.04)
        let diagonal = motion.takeSteps()
        #expect(diagonal.words == -1 && diagonal.lines == 1)
    }

    @Test func motsDansLesDeuxSens() {
        #expect(TrackpadWords(text: "👍🏽🙂!").position(from: 0, by: 1) == 1)
        #expect(TrackpadWords(text: "").position(from: 0, by: -1) == 0)
        let words = TrackpadWords(text: "un très long mot")
        #expect(words.position(from: 0, by: 1) == 3)
        #expect(words.position(from: 3, by: 2) == 13)
        #expect(words.position(from: 13, by: -1) == 8)
        #expect(words.position(from: 6, by: -1) == 3)
        #expect(words.position(from: 6, by: 1) == 8)
        #expect(words.position(from: 0, by: -1) == 0)
        #expect(words.position(from: 16, by: 1) == 16)
        #expect(words.position(from: 16, by: -4) == 0)
    }

    @Test func apostrophesTiretsEtPonctuation() {
        let text = "L’été,  aujourd'hui !\n👍🏽 rendez-vous 2026."
        let words = TrackpadWords(text: text)
        let starts = ["L’été", "aujourd'hui", "rendez-vous", "2026"].map { word in
            text.distance(from: text.startIndex, to: text.range(of: word)!.lowerBound)
        }
        var cursor = text.count
        for start in starts.reversed() {
            cursor = words.position(from: cursor, by: -1)
            #expect(cursor == start)
        }
        for start in starts.dropFirst() + [text.count] {
            cursor = words.position(from: cursor, by: 1)
            #expect(cursor == start)
        }
    }
}
