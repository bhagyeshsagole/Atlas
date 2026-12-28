import Foundation
import Testing
@testable import Atlas

@MainActor @Suite struct ShowcaseTests {
    private func history(_ body: (IntroHistory, UserDefaults, UUID, UUID) -> Void) {
        let name = UUID().uuidString
        guard let suite = UserDefaults(suiteName: name) else { Issue.record("Missing test defaults"); return }
        defer { suite.removePersistentDomain(forName: name) }
        body(IntroHistory(defaults: suite), suite, UUID(), UUID())
    }

    @Test func updateAndSignIn() {
        history { store, defaults, a, b in
            let signed = EntryPolicy.signedIn(a)
            #expect(!store.needsIntro(signed))
            store.settle(signed)
            #expect(!store.needsIntro(signed))
            store.settle(.unreachable)
            store.settle(.restoring)
            #expect(!store.needsIntro(signed))
            #expect(store.needsIntro(.signedIn(b)))
            store.settle(.signedIn(b))
            #expect(IntroHistory(defaults: defaults).needsIntro(.signedIn(b)))
            store.finish(b)
            store.settle(.welcome)
            #expect(!store.needsIntro(.signedIn(b)))
            #expect(store.needsIntro(signed))
            store.settle(signed)
            store.finish(a)
            IntroHistory.erase(a, defaults: defaults)
            #expect(store.needsIntro(signed))
            #expect(!store.needsIntro(.signedIn(b)))
        }
    }

    @Test func newSignupAndConfirmationLinkSurviveTermination() {
        history { store, defaults, a, b in
            store.settle(.permissions(a))
            #expect(!store.needsIntro(.permissions(a)))
            let restored = IntroHistory(defaults: defaults)
            #expect(restored.needsIntro(.signedIn(a)))
            restored.settle(.signedIn(a))
            restored.finish(a)
            restored.settle(.permissions(a))
            #expect(!restored.needsIntro(.signedIn(a)))
            restored.settle(.welcome)
            let link = IntroHistory(defaults: defaults)
            #expect(link.needsIntro(.signedIn(b)))
            link.settle(.signedIn(b))
            link.settle(.welcome)
            #expect(link.needsIntro(.signedIn(b)))
            #expect(!link.needsIntro(.signedIn(a)))
        }
    }

    @Test func passwordChangesDoNotCreateOrDiscardIntro() {
        history { store, _, a, b in
            store.settle(.signedIn(a))
            store.settle(.welcome, recovering: true)
            store.settle(.permissions(a), recovering: true)
            store.settle(.signedIn(b), recovering: true)
            #expect(!store.needsIntro(.signedIn(a)))
            store.settle(.welcome)
            store.settle(.signedIn(a), recovering: true)
            #expect(store.needsIntro(.signedIn(a)))
            store.settle(.signedIn(a))
            #expect(!store.needsIntro(.signedIn(a), recovering: true))
            #expect(store.needsIntro(.signedIn(a)))
        }
    }

    private func start() -> IntroPlayback {
        let player = IntroPlayback()
        player.configure(visible: true, manual: false)
        player.tick(at: 0)
        player.tick(at: 0.7)
        player.tick(at: 1.7)
        return player
    }

    @Test func clockPausesDuringTouchAndInBackground() {
        let player = start()
        #expect(player.elapsed == 1)
        player.drag(-0.11)
        player.tick(at: 20)
        #expect(player.elapsed == 1)
        player.release(translation: -0.11, predicted: -0.11, velocity: 0)
        player.tick(at: 22)
        player.tick(at: 23)
        #expect(player.offset == 0 && player.card == .day && player.elapsed == 1)
        player.configure(visible: false, manual: false)
        player.tick(at: 80)
        player.configure(visible: true, manual: false)
        player.tick(at: 200)
        #expect(player.elapsed == 1)
        player.togglePause()
        player.tick(at: 230)
        #expect(player.elapsed == 1)
    }

    @Test func swipeCanReverseAndCatchAnAutomaticTurn() {
        let player = start()
        player.tick(at: 6)
        player.tick(at: 6.06)
        let start = player.offset
        #expect(start > 0 && start < 1)
        player.drag(0)
        #expect(player.offset == start)
        player.drag(-0.35)
        player.drag(0.9)
        #expect(player.offset < 0)
        player.release(translation: 0.9, predicted: 1, velocity: 1)
        player.tick(at: 7)
        player.tick(at: 7.5)
        #expect(player.card == .food && player.selections == 1)
        #expect(player.elapsed == 0)
        player.tick(at: 12.5)
        player.tick(at: 13.2)
        #expect(player.card == .food)
        player.tick(at: 13.6)
        player.tick(at: 14.1)
        #expect(player.card == .day && player.selections == 1)
    }

    @Test func flickMovesOneExampleAndExitCanOnlyRunOnce() {
        let player = start()
        player.drag(-0.07)
        player.release(translation: -0.07, predicted: -0.6, velocity: -2)
        player.tick(at: 3)
        player.tick(at: 3.5)
        #expect(player.card == .goal)
        player.drag(0.5)
        var count = 0
        player.leave { count += 1 }
        player.leave { count += 1 }
        #expect(count == 1 && !player.ticking)
    }

    @Test func repeatedLoopsNeverDismissOrTriggerSwipeFeedback() {
        let player = start()
        var order = [IntroCard]()
        var last = player.card
        for frame in 1...5000 {
            player.tick(at: 1.7 + Double(frame) / 60)
            if player.card != last {
                order.append(player.card)
                last = player.card
            }
        }
        #expect(Array(order.prefix(15)) == (1...15).map { IntroCard.day.advanced(by: $0) })
        #expect(!player.finished)
        #expect(player.selections == 0)
    }

    @Test func manualPlaybackIsStillUntilSomeoneMoves() {
        let player = start()
        player.configure(visible: true, manual: true)
        player.tick(at: 800)
        #expect(player.elapsed == ShowcaseTuning.end && !player.ticking)
        player.step(-1)
        player.tick(at: 801)
        player.tick(at: 801.3)
        #expect(player.card == .food && player.elapsed == ShowcaseTuning.end && player.selections == 0)
        let metric = IntroUnits(kg: true, miles: true)
        #expect(metric.volume == 85 * 24 + 60 * 30 + 55 * 36)
        #expect(metric.pace == "8:24 /mi")
        let imperial = IntroUnits(kg: false, miles: false)
        #expect(imperial.volume == 185 * 24 + 135 * 30 + 120 * 36)
        #expect(imperial.pace == "5:15 /km")
    }
}
