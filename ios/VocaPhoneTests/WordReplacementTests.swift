import Foundation
import Testing

/// "Heard → written" replacements, on their own and in the finishing funnel.
/// Ported from VocaMac's replacement tests; mirrored by `WordReplacementTest.kt`.
struct WordReplacementTests {
    private func replaced(_ text: String, _ replacements: [WordReplacement]) -> String {
        WordReplacements.apply(text, replacements: replacements).text
    }

    @Test func ignoresCaseAndWritesTheUsersSpelling() {
        let result = WordReplacements.apply(
            "Push it to get hub please", replacements: [WordReplacement(heard: "get hub", written: "GitHub")]
        )
        #expect(result.text == "Push it to GitHub please")
        #expect(result.written.map { String(result.text[$0]) } == ["GitHub"])
        #expect(replaced("Get Hub is down.", [WordReplacement(heard: "get hub", written: "GitHub")]) == "GitHub is down.")
    }

    @Test func matchesWholeWordsOnly() {
        #expect(replaced("the cattle and the cat", [WordReplacement(heard: "cat", written: "Kat")])
            == "the cattle and the Kat")
        #expect(replaced("concatenate", [WordReplacement(heard: "cat", written: "Kat")]) == "concatenate")
        // A possessive or a full stop after the heard form is fine.
        #expect(replaced("the cat's bowl.", [WordReplacement(heard: "cat", written: "Kat")]) == "the Kat's bowl.")
    }

    /// #470: Chinese, Japanese and Korean put no space around a word in
    /// another script.
    @Test func aChangeBetweenCJKAndAnotherScriptIsAWordBoundary() {
        let code = [WordReplacement(heard: "open code", written: "OpenCode")]
        #expect(replaced("我用open code寫的", code) == "我用OpenCode寫的")
        #expect(replaced("Open Code寫的", code) == "OpenCode寫的")
        #expect(replaced("我用open code。", code) == "我用OpenCode。")
        #expect(replaced("これはopen codeです", code) == "これはOpenCodeです")
        #expect(replaced("サーバーopen codeー", code) == "サーバーOpenCodeー")
        #expect(replaced("저는 open code를 써요", code) == "저는 OpenCode를 써요")
        #expect(replaced("か\u{3099}open code", code) == "か\u{3099}OpenCode")
        // Outside the first Unicode plane too.
        #expect(replaced("\u{20BB7}open code\u{20BB7}", code) == "\u{20BB7}OpenCode\u{20BB7}")
        // Letters outside the common blocks, and a kanji with a variation selector.
        #expect(replaced("〼open code", code) == "〼OpenCode")
        #expect(replaced("\u{1AFF0}open code", code) == "\u{1AFF0}OpenCode")
        #expect(replaced("葛\u{E0100}open code", code) == "葛\u{E0100}OpenCode")
        #expect(replaced("我用c++寫的", [WordReplacement(heard: "c++", written: "C++")]) == "我用C++寫的")
        // Still whole words only.
        #expect(replaced("我用reopen code寫的", code) == "我用reopen code寫的")
        #expect(replaced("我用open codes寫的", code) == "我用open codes寫的")
    }

    @Test func aCJKHeardFormNeedsAChangeOfScriptOrABreak() {
        let name = [WordReplacement(heard: "臺積", written: "台積電")]
        #expect(replaced("ask 臺積, please", name) == "ask 台積電, please")
        #expect(replaced("use臺積API", name) == "use台積電API")
        // Inside a run of CJK nothing says where a word ends.
        #expect(replaced("我在臺積工作", name) == "我在臺積工作")
        // The mark belongs to the kana, which is another letter with it.
        #expect(replaced("か\u{3099}", [WordReplacement(heard: "か", written: "x")]) == "か\u{3099}")
        #expect(replaced("か\u{3099}き", [WordReplacement(heard: "か\u{3099}", written: "x")]) == "か\u{3099}き")
    }

    /// The written form can join the character before it into one: ᄀ and ᅡ
    /// make 가.
    @Test func aWrittenFormThatJoinsItsNeighbourIsNotCountedPastTheEnd() {
        let result = WordReplacements.apply(
            "\u{1100}foo", replacements: [WordReplacement(heard: "foo", written: "\u{1161}")]
        )
        #expect(result.text == "\u{1100}\u{1161}")
        #expect(result.written.count == 1)
    }

    /// "send" right before it would make "my mail" the end of a longer word.
    @Test func aReplacementDoesNotRunOnIntoASnippetTriggerBesideIt() {
        let mail = [Snippet(trigger: "my mail", expansion: "me@example.com")]
        let send = WordReplacement(heard: "送", written: "send")
        let post = WordReplacement(heard: "送", written: "寄")
        #expect(finished("送my mail", language: "zh", snippets: mail, replacements: [send]) == "送me@example.com")
        #expect(finished("送my mail", language: "zh", snippets: mail, replacements: [post]) == "寄me@example.com")
        let address = [Snippet(trigger: "地址", expansion: "221B")]
        let open = WordReplacement(heard: "open", written: "打開")
        #expect(finished("open地址", language: "zh", snippets: address, replacements: [open]) == "Open221B")
    }

    @Test func acceptsSeveralHeardForms() {
        let replacement = WordReplacement(heard: "cube cuttle, cube  control", written: "kubectl")
        #expect(replacement.heardForms == ["cube cuttle", "cube control"])
        #expect(replaced("run cube cuttle then Cube Control", [replacement]) == "run kubectl then kubectl")
    }

    @Test func theLongerHeardFormWins() {
        let replacements = [
            WordReplacement(heard: "open ai", written: "OpenAI"),
            WordReplacement(heard: "open ai studio", written: "AI Studio"),
        ]
        #expect(replaced("open ai studio", replacements) == "AI Studio")
        #expect(replaced("ask open ai", replacements) == "ask OpenAI")
    }

    /// One pass: what a replacement wrote is never matched again.
    @Test func aWrittenFormIsNotReplacedAgain() {
        let replacements = [
            WordReplacement(heard: "jay", written: "J K"),
            WordReplacement(heard: "k", written: "Kay"),
        ]
        #expect(replaced("jay", replacements) == "J K")
    }

    @Test func protectedRangesAreLeftAlone() {
        let text = "send get hub now"
        let trigger = text.range(of: "get hub")!
        let result = WordReplacements.apply(
            text, replacements: [WordReplacement(heard: "get hub", written: "GitHub")], protectedRanges: [trigger]
        )
        #expect(result.text == text)
        #expect(result.written.isEmpty)
    }

    @Test func aHeardFormWithPunctuationNeedsSpaceAroundIt() {
        let replacement = WordReplacement(heard: "c++", written: "C++")
        #expect(replaced("I write c++ daily", [replacement]) == "I write C++ daily")
        #expect(replaced("abc++", [replacement]) == "abc++")
    }

    @Test func invalidRowsDoNothing() {
        #expect(!WordReplacement(heard: " , ", written: "X").isValid)
        #expect(!WordReplacement(heard: "x", written: "  ").isValid)
        #expect(replaced("x marks", [WordReplacement(heard: "x", written: " ")]) == "x marks")
        #expect(replaced("", [WordReplacement(heard: "x", written: "Y")]) == "")
    }

    @Test func hintTargetsAreTheValidWrittenForms() {
        let replacements = [
            WordReplacement(heard: "get hub", written: "GitHub"),
            WordReplacement(heard: "", written: "Nothing"),
            WordReplacement(heard: "my mail", written: "me@example.com"),
        ]
        #expect(WordReplacements.hintTargets(replacements) == ["GitHub", "me@example.com"])
        // RecognitionHints decides which of them reads like a term.
        #expect(RecognitionHints.terms(
            vocabulary: [], replacementTargets: WordReplacements.hintTargets(replacements)
        ) == ["GitHub"])
    }

    // MARK: - Adding

    @Test func addingJoinsARowWithTheSameWrittenForm() {
        var list = WordReplacements.adding(heard: "get hub", written: "GitHub", to: [])
        list = WordReplacements.adding(heard: "git  hub", written: "GitHub", to: list)
        #expect(list.count == 1)
        #expect(list[0].heardForms == ["get hub", "git hub"])
    }

    @Test func addingMovesAHeardFormToItsNewRow() {
        var list = WordReplacements.adding(heard: "cube control", written: "kubectl", to: [])
        list = WordReplacements.adding(heard: "Cube Control", written: "KubeControl", to: list)
        #expect(list.map(\.written) == ["KubeControl"])
        #expect(list[0].heardForms == ["Cube Control"])
    }

    @Test func aCombiningMarkBelongsToTheWordItFollows() {
        let tomorrow = WordReplacement(heard: "कल", written: "tomorrow")
        #expect(WordReplacements.apply("कला", replacements: [tomorrow]).text == "कला")
        #expect(WordReplacements.apply("कल कला", replacements: [tomorrow]).text == "tomorrow कला")
    }

    @Test func addingTakesEveryHeardFormTypedWithCommas() {
        let list = WordReplacements.adding(heard: "get hub, git hub", written: "GitHub", to: [])
        #expect(list.count == 1)
        #expect(list.first?.heardForms == ["get hub", "git hub"])
        #expect(list.first?.written == "GitHub")
        // A form another row had moves, as a single form does.
        let moved = WordReplacements.adding(heard: "git hub, gee hub", written: "Gitea", to: list)
        #expect(moved.first { $0.written == "GitHub" }?.heardForms == ["get hub"])
        #expect(moved.first { $0.written == "Gitea" }?.heardForms == ["git hub", "gee hub"])
    }

    @Test func addingRejectsWhatCannotMatch() {
        #expect(WordReplacements.adding(heard: " , ", written: "C", to: []).isEmpty)
        #expect(WordReplacements.adding(heard: " ", written: "C", to: []).isEmpty)
        #expect(WordReplacements.adding(heard: "a", written: " ", to: []).isEmpty)
    }

    @Test func storedAsJSONAndUnreadableStorageIsEmpty() throws {
        let list = [WordReplacement(heard: "get hub", written: "GitHub")]
        let data = try #require(WordReplacement.encode(list))
        #expect(WordReplacement.decode(data) == list)
        #expect(WordReplacement.decode(Data("not json".utf8)).isEmpty)
        #expect(WordReplacement.decode(nil).isEmpty)
    }

    // MARK: - In the funnel

    private func finished(
        _ raw: String,
        style: WritingStyle = .casual,
        language: String = "en",
        snippets: [Snippet] = [],
        vocabulary: [String] = [],
        replacements: [WordReplacement],
        unsure: Set<String>? = nil
    ) -> String {
        DictatedTranscript.finished(
            raw,
            style: style,
            language: language,
            repairSpeech: false,
            numbersAsDigits: true,
            spokenEmoji: false,
            snippets: snippets,
            vocabulary: vocabulary,
            replacements: replacements,
            lowConfidenceWords: unsure,
            isDictionaryWord: { ["push", "it", "to", "please", "deploy", "cooper", "netties", "now"].contains($0) }
        )
    }

    private let gitHub = WordReplacement(heard: "get hub", written: "GitHub")

    /// After styling, so sentence case cannot undo the user's spelling.
    @Test func replacementsComeAfterStyling() {
        let lower = WordReplacement(heard: "cube control", written: "kubectl")
        #expect(finished("cube control is slow", style: .formal, replacements: [lower]) == "kubectl is slow.")
        #expect(finished("push it to get hub please", replacements: [gitHub]) == "Push it to GitHub please")
    }

    @Test func rawGetsNoReplacements() {
        #expect(finished("get hub", style: .raw, replacements: [gitHub]) == "get hub")
    }

    @Test func everyLanguageGetsReplacements() {
        #expect(finished("schick es an get hub", language: "de", replacements: [gitHub]) == "Schick es an GitHub")
    }

    @Test func aReplacementInAChineseSentenceSurvivesTheWholeFunnel() {
        let code = WordReplacement(heard: "open code", written: "OpenCode")
        #expect(finished("我用open code寫程式", language: "zh", replacements: [code]) == "我用OpenCode寫程式")
    }

    @Test func aSnippetTriggerIsNeverReplaced() {
        let snippet = Snippet(trigger: "get hub", expansion: "https://github.com/me")
        #expect(finished("open get hub", snippets: [snippet], replacements: [gitHub]) == "Open https://github.com/me")
    }

    /// Custom words leave a replacement's text alone: "GitHub" is not a near
    /// miss of anything once the user has said what it is.
    @Test func customWordsDoNotTouchWhatAReplacementWrote() {
        let replacement = WordReplacement(heard: "vocal phone", written: "Vocalphone")
        #expect(finished("try vocal phone", vocabulary: ["VocaPhone"], replacements: [replacement]) == "Try Vocalphone")
        #expect(finished("try vocal phone", vocabulary: ["VocaPhone"], replacements: []) == "Try VocaPhone")
    }

    @Test func theEnginesDoubtReachesCorrection() {
        let text = "deploy to cooper netties now"
        #expect(finished(text, vocabulary: ["Kubernetes"], replacements: [], unsure: ["netties"])
            == "Deploy to Kubernetes now")
        #expect(finished(text, vocabulary: ["Kubernetes"], replacements: [], unsure: [])
            == "Deploy to cooper netties now")
        #expect(finished(text, vocabulary: ["Kubernetes"], replacements: [], unsure: nil)
            == "Deploy to cooper netties now")
    }
}
