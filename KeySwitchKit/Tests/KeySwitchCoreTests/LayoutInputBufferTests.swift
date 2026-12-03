import KeySwitchCore
import Testing

@Test
func backspaceRemovesBothCharactersAndSpaceFinishesOnce() throws {
    var buffer = LayoutInputBuffer()
    buffer.append(typed: "g", alternate: "п")
    buffer.append(typed: "r", alternate: "к")
    buffer.backspace()
    buffer.append(typed: "h", alternate: "р")

    let result = buffer.finishWord()
    let candidate = try #require(result)
    #expect(candidate.typed == "gh")
    #expect(candidate.alternate == "пр")
    #expect(buffer.finishWord() == nil)
}

@Test
func resetDropsBothForms() throws {
    var buffer = LayoutInputBuffer()
    buffer.append(typed: "g", alternate: "п")
    buffer.reset()
    buffer.backspace()
    buffer.append(typed: "s", alternate: "і")

    let result = buffer.finishWord()
    let candidate = try #require(result)
    #expect(candidate.typed == "s")
    #expect(candidate.alternate == "і")
}

@Test
func punctuationCanStandForALetterInTheOtherLayout() throws {
    var buffer = LayoutInputBuffer()
    buffer.append(typed: ";", alternate: "ж")

    let result = buffer.finishWord()
    let candidate = try #require(result)
    #expect(candidate.typed == ";")
    #expect(candidate.alternate == "ж")

    buffer.append(typed: "g", alternate: "п")
    buffer.append(typed: "?", alternate: ",")
    #expect(buffer.finishWord() == nil)
}

@Test
func longInputDoesNotProduceATruncatedCandidate() throws {
    var buffer = LayoutInputBuffer()
    for _ in 0...64 { buffer.append(typed: "g", alternate: "п") }
    buffer.backspace()
    buffer.append(typed: "h", alternate: "р")
    #expect(buffer.finishWord() == nil)

    buffer.append(typed: "g", alternate: "п")
    let result = buffer.finishWord()
    #expect(try #require(result).alternate == "п")
}
