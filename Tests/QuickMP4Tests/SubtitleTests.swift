import Foundation
import Testing

@testable import QuickMP4Core

struct SubtitleTests {
  @Test(arguments: [
    ("Tom &amp; Jerry", "Tom & Jerry"),
    ("a < b and c > d", "a <\u{2060} b and c > d"),
    ("&lt;3", "<\u{2060}3"),
    ("{\\an8}Top line", "Top line"),
    ("<font color=\"#ffff00\">Yellow</font>", "Yellow"),
    ("<ruby>漢<rt>kan</rt></ruby>", "漢kan"),
    ("x <00:00:01.000>karaoke", "x karaoke"),
    ("One\\NTwo", "One\nTwo"),
    ("{laughs} Yes", "{laughs} Yes"),
    ("<i>open", "<i>open</i>"),
    ("<I>One\nTwo</I>", "<i>One</i>\n<i>Two</i>"),
    ("<b>Bold</b> <u>line</u>", "<b>Bold</b> <u>line</u>"),
    ("One\n\n \nTwo", "One\nTwo"),
    ("<v Roger>Hi</v> <c.yellow>there</c>", "Hi there"),
    ("&eacute;t&#233; &#x266A;", "été ♪"),
    ("C:\\new", "C:\\\u{2060}new"),
    ("שלום", "שלום"),
    ("  ", ""),
  ])
  func cleansMarkup(_ input: String, _ expected: String) {
    #expect(SubtitleCleaner.markup(input) == expected)
  }

  private static let styles = ASSStyles(
    header: """
      [V4+ Styles]
      Format: Name, Fontname, Fontsize, PrimaryColour, Bold, Italic, Alignment
      Style: Default,Arial,70,&H00FFFFFF,-1,0,2
      Style: Thought,Arial,70,&H00FFFFFF,0,-1,2
      """)

  @Test(arguments: [
    ("Default", "{\\p1}m 0 0 l 100 0{\\p0}", ""),
    ("Default", "{\\p1}m 0 0 l 5 5{\\p0}Text", "Text"),
    ("Default", "{\\pos(960,100)}Sign", "Sign"),
    ("Default", "{\\pbo4}Sign", "Sign"),
    ("Default", "{comment only}", ""),
    ("Default", "a\\hb", "a\u{A0}b"),
    ("Default", "One\\NTwo", "One\nTwo"),
    ("Default", "{\\i1}First{\\i0} line", "<i>First</i> line"),
    ("Default", "Bold style", "Bold style"),
    ("Default", "{\\b1}Bold{\\b0} {\\b700}x{\\r}y", "<b>Bold</b> <b>x</b>y"),
    ("Default", "{\\t(0,500,\\fscx120\\i1)}Grow", "Grow"),
    ("Default", "{\\k20}ka{\\k30}ra", "kara"),
    ("Default", "{\\rThought}In{\\r}Out", "<i>In</i>Out"),
    ("Thought", "Hmm {\\i0}no", "<i>Hmm </i>no"),
    ("Thought", "Hmm {\\i0}no{\\i} yes", "<i>Hmm </i>no<i> yes</i>"),
    ("Default", "1 < 2", "1 <\u{2060} 2"),
  ])
  func cleansASS(_ style: String, _ input: String, _ expected: String) {
    #expect(Self.styles.clean(input, style: style) == expected)
  }

  @Test func readsASSEvents() {
    #expect(Self.styles.clean(event: "4,0,Thought,,0,0,0,,Hello, you") == "<i>Hello, you</i>")
    #expect(Self.styles.clean(event: "broken").isEmpty)
  }

  @Test func splitsOverlappingLines() {
    let cues = [
      Cue(start: 8000, end: 10000, text: "A"), Cue(start: 9000, end: 11000, text: "B"),
      Cue(start: 12000, end: 12000, text: "Nothing"),
    ]
    #expect(
      SubtitleTimeline.flatten(cues) == [
        Cue(start: 8000, end: 9000, text: "A"), Cue(start: 9000, end: 10000, text: "A\nB"),
        Cue(start: 10000, end: 11000, text: "B"),
      ])
  }

  @Test func keepsRepeatedLinesSeparateAndMergesCopies() {
    let repeated = [Cue(start: 0, end: 10, text: "A"), Cue(start: 10, end: 20, text: "A")]
    #expect(SubtitleTimeline.flatten(repeated) == repeated)
    let copies = [Cue(start: 0, end: 10, text: "A"), Cue(start: 0, end: 10, text: "A")]
    #expect(SubtitleTimeline.flatten(copies) == [Cue(start: 0, end: 10, text: "A")])
  }

  @Test func writesTimestamps() {
    #expect(SubtitleTimeline.timestamp(3_723_004) == "01:02:03,004")
    #expect(SubtitleTimeline.timestamp(360_000_000) == "100:00:00,000")
  }

  @Test func decodesOldEncodings() {
    #expect(SubtitleReader.decode([[0xC7, 0x61], [0x41]]) == ["Ça", "A"])
    #expect(SubtitleReader.decode([Array("Ça".utf8)]) == ["Ça"])
    #expect(SubtitleReader.decode([[0x48, 0, 0x69, 0]]) == ["Hi"])
    #expect(SubtitleReader.decode([[0xFE, 0xFF, 0, 0x48, 0, 0x69]]) == ["Hi"])
    #expect(SubtitleReader.decode([]) == [])
  }

  @Test func detectsLanguagesOnlyWhenReliable() {
    func cues(_ text: String) -> [Cue] { [Cue(start: 0, end: 1, text: text)] }
    let english = cues("I never thought I would see you here again after all these years.")
    #expect(LanguageDetector.language(of: english) == "en")
    let finnish = cues("En koskaan uskonut näkeväni sinua täällä kaikkien näiden vuosien jälkeen.")
    #expect(LanguageDetector.language(of: finnish) == nil)
    #expect(LanguageDetector.language(of: cues("♪ 123")) == nil)
    #expect(LanguageDetector.chineseScript(of: cues("這個問題還沒有解決，請聽我說")) == "zh-Hant")
    #expect(LanguageDetector.chineseScript(of: cues("这个问题还没有解决，请听我说")) == "zh-Hans")
  }
}
