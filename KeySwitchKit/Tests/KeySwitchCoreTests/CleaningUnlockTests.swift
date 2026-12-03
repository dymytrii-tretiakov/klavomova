import KeySwitchCore
import Testing

@Test
func unlockRequiresBothTheWholeCommandAndTheMatchingReturnRelease() {
    var progress = CleaningUnlockProgress()
    let early = progress.consume(.returnDown(36))
    #expect(!early)
    #expect(progress.feedback == .incomplete)
    for character in "unlock" {
        let ended = progress.consume(.letter(character))
        #expect(!ended)
    }
    #expect(progress.feedback == .ready)
    let releaseWithoutSubmit = progress.consume(.returnUp(36))
    #expect(!releaseWithoutSubmit)
    let down = progress.consume(.returnDown(36))
    let otherReturn = progress.consume(.returnUp(76))
    let up = progress.consume(.returnUp(36))
    let secondRelease = progress.consume(.returnUp(36))
    #expect(!down)
    #expect(!otherReturn)
    #expect(up)
    #expect(!secondRelease)
}

@Test
func unlockRecoversAfterAWrongLetterAndSupportsBackspace() {
    var progress = CleaningUnlockProgress()
    _ = progress.consume(.letter("u"))
    _ = progress.consume(.letter("n"))
    _ = progress.consume(.incorrect)
    #expect(progress.matched == 0)
    #expect(progress.feedback == .incorrectLetter)

    for character in "unlun" { _ = progress.consume(.letter(character)) }
    #expect(progress.matched == 2)
    _ = progress.consume(.delete)
    #expect(progress.matched == 1)
    #expect(progress.feedback == .none)
    for character in "nlock" { _ = progress.consume(.letter(character)) }
    _ = progress.consume(.returnDown(76))
    _ = progress.consume(.delete)
    let releasedAfterDelete = progress.consume(.returnUp(76))
    #expect(!releasedAfterDelete)
    #expect(progress.matched == 5)
}

@Test
func cleaningDurationOptionsIncludeTheAgreedDefault() {
    #expect(CleaningDuration.allCases.map(\.rawValue) == [30, 60, 120])
    #expect(CleaningDuration.standard.duration == .seconds(60))
}
