import Foundation
import KeySwitchCore
import Testing

@Test func parsesUTF8WithBOMBlankLinesAndMixedLineEndings() throws {
    let file = Data("\u{FEFF}  SwiftUI \r\n\r\nKeySwitch\nРозкладка\r".utf8)
    let exceptions = try LayoutExceptionImport.parse(file, language: .ukrainian)
    #expect(exceptions == ["SwiftUI", "KeySwitch", "Розкладка"].map { LayoutException(word: $0, language: .ukrainian) })
}

@Test func rejectsMalformedFilesBeforeImportingAnything() {
    #expect(throws: LayoutExceptionImportError.invalidUTF8) {
        try LayoutExceptionImport.parse(Data([0xC0, 0xAF]), language: .english)
    }
    #expect(throws: LayoutExceptionImportError.tooLarge) {
        try LayoutExceptionImport.parse(Data(count: LayoutExceptionImport.maximumBytes + 1), language: .english)
    }
    #expect(throws: LayoutExceptionImportError.invalidLine(3)) {
        try LayoutExceptionImport.parse(Data("SwiftUI\r\n\r\ninvalid entry".utf8), language: .english)
    }
}
