import Testing
@testable import ScreenshotUtility

struct CommentDictationTests {
    @Test func progressiveResultsReplaceOnlyTheUnfinishedPhrase() {
        var text = CommentTranscript()
        #expect(text.receive("Move it left", isFinal: false) == "Move it left")
        #expect(text.receive("Move it right", isFinal: false) == "Move it right")
        #expect(text.finalized.isEmpty)
        #expect(text.receive("Move it right.", isFinal: true) == "Move it right.")
        #expect(text.receive(" Make the teal", isFinal: false) == "Move it right. Make the teal")
        #expect(text.receive(" Make the title bigger.", isFinal: true) == "Move it right. Make the title bigger.")
        #expect(text.finalized == "Move it right. Make the title bigger.")
    }

    @Test func anEmptyRevisionClearsTheLiveGuessAndKeepsFinalWords() {
        var text = CommentTranscript()
        _ = text.receive("Keep this.", isFinal: true)
        _ = text.receive(" Extra", isFinal: false)
        #expect(text.receive("", isFinal: false) == "Keep this.")
        #expect(text.finalized == "Keep this.")
        #expect(text.receive("🎯", isFinal: true) == "Keep this.🎯")
    }

    @Test func aLivePreviewIsNeverPartOfTheFinalTextTwice() {
        var text = CommentTranscript()
        for _ in 0..<10 { _ = text.receive("Same words", isFinal: false) }
        #expect(text.receive("Same words.", isFinal: true) == "Same words.")
        _ = text.receive(" Same", isFinal: false)
        #expect(text.receive(" Same words.", isFinal: true) == "Same words. Same words.")
    }
}
