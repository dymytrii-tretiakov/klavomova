import Foundation
import KeySwitchCore

@main
enum CalibrationMain {
    @MainActor
    static func main() {
        do {
            try run()
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
    }

    @MainActor
    private static func run() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 4 else {
            throw CalibrationError.usage
        }
        let english = try sentences(at: args[0])
        let ukrainian = try sentences(at: args[1])
        let checks = try JSONDecoder().decode([CuratedCase].self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
        guard !english.isEmpty, !ukrainian.isEmpty, !checks.isEmpty else { throw CalibrationError.emptyInput }

        let spelling = CachedSystemSpelling()
        guard spelling.validity(of: "hello", in: .english) == .valid,
              spelling.validity(of: "привіт", in: .ukrainian) == .valid else {
            throw CalibrationError.spellService
        }
        guard var replay = CalibrationReplay(spelling: spelling) else { throw CalibrationError.inputSources }

        var benchmark = CorpusBenchmark()
        benchmark.measure(english, language: .english, replay: &replay)
        benchmark.measure(ukrainian, language: .ukrainian, replay: &replay)
        let curatedFailures = runCurated(checks, replay: &replay)
        guard !spelling.hadUnavailableDictionary else { throw CalibrationError.spellService }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(benchmark.falseReplacements).write(to: URL(fileURLWithPath: args[3]), options: .atomic)

        print(ProcessInfo.processInfo.operatingSystemVersionString)
        print("English source: \(replay.englishSource); Ukrainian source: Ukrainian-PC; keyboard type: ANSI (40)")
        print("English sentences: \(english.count); Ukrainian sentences: \(ukrainian.count)")
        report("EN → UK", metrics: benchmark.englishInput)
        report("UK → EN", metrics: benchmark.ukrainianInput)
        let total = CalibrationMetrics.combine(benchmark.englishInput, benchmark.ukrainianInput)
        report("Combined", metrics: total)
        print("Numeric threshold (precision ≥ 99.5%, automatic decisions ≥ 200): \(total.passesNumericGate ? "PASS" : "FAIL")")
        print("Curated checks: \(checks.count - curatedFailures.count)/\(checks.count)")
        for failure in curatedFailures { print("  \(failure)") }
    }

    private static func sentences(at path: String) throws -> [Substring] {
        let text = try String(contentsOfFile: path, encoding: .utf8)
        return text.split(whereSeparator: \.isNewline)
    }

    private static func runCurated(_ checks: [CuratedCase], replay: inout CalibrationReplay) -> [String] {
        checks.compactMap { check in
            replay.beginField()
            replayPrefix(check.prefix, language: check.prefixLanguage ?? check.language, replay: &replay)
            let outcome = replay.observe(check.typed, in: check.language)
            let actual = CuratedCase.Action(outcome.action)
            let correct = check.expected.map { outcome.alternate?.utf16.elementsEqual($0.utf16) == true } ?? true
            guard actual != check.action || !correct else { return nil }
            let proposed = outcome.alternate ?? "n/a"
            return "\(check.id): expected \(check.action.rawValue), observed \(actual.rawValue), layout candidate \(proposed)"
        }
    }

    private static func replayPrefix(_ prefix: String, language: LayoutLanguage, replay: inout CalibrationReplay) {
        var token = ""
        for character in prefix {
            if character.isWhitespace {
                if character == " ", !token.isEmpty {
                    _ = replay.observe(token, in: language)
                } else {
                    replay.commitWithoutCorrection(token + String(character))
                }
                token.removeAll(keepingCapacity: true)
            } else {
                token.append(character)
            }
        }
        if !token.isEmpty { _ = replay.observe(token, in: language) }
    }

    private static func report(_ label: String, metrics: CalibrationMetrics) {
        print("""

        \(label)
          Evaluated tokens: \(metrics.tokens)
          Simulated mistakes: \(metrics.expectedCorrections)
          Automatic decisions: \(metrics.automatic) (correct \(metrics.correctAutomatic), false \(metrics.falseAutomatic))
          Suggestions: \(metrics.suggestions) (correct \(metrics.correctSuggestions), false \(metrics.falseSuggestions))
          Automatic precision: \(percent(metrics.precision))
          Automatic recall: \(percent(metrics.recall))
          Recall with suggestions: \(percent(metrics.assistedRecall))
          Suggestion rate: \(percent(metrics.suggestionRate))
        """)
    }

    private static func percent(_ ratio: Double?) -> String {
        ratio.map { String(format: "%.3f%%", locale: Locale(identifier: "en_US_POSIX"), $0 * 100) } ?? "n/a"
    }
}

private struct CorpusBenchmark {
    private(set) var englishInput = CalibrationMetrics()
    private(set) var ukrainianInput = CalibrationMetrics()
    private(set) var falseReplacements: [FalseReplacement] = []

    mutating func measure(_ lines: [Substring], language: LayoutLanguage, replay: inout CalibrationReplay) {
        for (index, line) in lines.enumerated() {
            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            let lineNumber = index + 1
            replay.beginField()
            for (position, token) in tokens.enumerated() {
                let outcome = replay.observe(token, in: language)
                record(outcome, expected: nil, language: language, typed: token, line: lineNumber, token: position + 1)
            }

            // Select one reversible word per sentence independently of the spell checker's decisions.
            let convertible = tokens.enumerated().compactMap { position, text -> (Int, CalibrationReplay.InjectedWord)? in
                guard text.count >= 2, text.allSatisfy(\.isLetter),
                      let typed = replay.mistyped(text, intendedLanguage: language) else { return nil }
                return (position, typed)
            }
            guard !convertible.isEmpty else { continue }
            let (position, injected) = convertible[(index &* 131 &+ 17) % convertible.count]
            replay.beginField()
            for preceding in tokens.prefix(position) {
                _ = replay.observe(preceding, in: language)
            }
            let outcome = replay.observe(injected.typed, in: language.alternate, injected: injected)
            record(
                outcome, expected: tokens[position], language: language.alternate,
                typed: injected.typed, line: lineNumber, token: position + 1
            )
        }
    }

    private mutating func record(
        _ outcome: CalibrationOutcome, expected: String?, language: LayoutLanguage,
        typed: String, line: Int, token: Int
    ) {
        if language == .english {
            englishInput.record(outcome, expected: expected)
        } else {
            ukrainianInput.record(outcome, expected: expected)
        }
        if outcome.action == .replace, let alternate = outcome.alternate,
           expected?.utf16.elementsEqual(alternate.utf16) != true {
            falseReplacements.append(.init(
                inputLanguage: language, corpusLanguage: expected == nil ? language : language.alternate,
                line: line, token: token,
                typed: typed, proposed: alternate, expected: expected
            ))
        }
    }

    struct FalseReplacement: Encodable {
        let inputLanguage: LayoutLanguage
        let corpusLanguage: LayoutLanguage
        let line: Int
        let token: Int
        let typed: String
        let proposed: String
        let expected: String?
    }
}

private struct CuratedCase: Decodable {
    enum Action: String, Decodable {
        case keep, suggest, replace

        init(_ action: LayoutAction) {
            switch action {
            case .keep: self = .keep
            case .suggest: self = .suggest
            case .replace: self = .replace
            }
        }
    }

    let id: String
    let language: LayoutLanguage
    let prefixLanguage: LayoutLanguage?
    let prefix: String
    let typed: String
    let expected: String?
    let action: Action
}

private enum CalibrationError: Error, CustomStringConvertible {
    case usage
    case emptyInput
    case spellService
    case inputSources

    var description: String {
        switch self {
        case .usage:
            "Usage: LayoutCalibration <english.txt> <ukrainian.txt> <curated.json> <false-replacements.json>"
        case .emptyInput:
            "Both corpora and the curated cases must contain entries."
        case .spellService:
            "The macOS English or Ukrainian spell service was unavailable. Measurements are invalid."
        case .inputSources:
            "Could not load the system ABC, U.S., and Ukrainian-PC layout data."
        }
    }
}
