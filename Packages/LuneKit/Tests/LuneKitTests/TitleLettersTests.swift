import Testing
@testable import LuneKit

@Suite("Title letters")
struct TitleLettersTests {
    private let series = [
        TitleLetterDTO(letter: "A", offset: 0, count: 2),
        TitleLetterDTO(letter: "M", offset: 2, count: 1),
        TitleLetterDTO(letter: "Z", offset: 3, count: 1),
    ]
    private let films = [
        TitleLetterDTO(letter: "#", offset: 0, count: 3),
        TitleLetterDTO(letter: "B", offset: 3, count: 300),
        TitleLetterDTO(letter: "T", offset: 303, count: 40),
    ]

    @Test("Both lists' letters, in the server's order")
    func present() throws {
        let letters = try #require(TitleLetters(series: series, films: films, wantsSeries: true, wantsFilms: true))
        #expect(letters.present == ["#", "A", "B", "M", "T", "Z"])
        #expect(letters.titleCount == 347)
        #expect(letters.nearest(to: "C") == "M")
        #expect(letters.nearest(to: "other") == "Z")
    }

    @Test("Films are loaded far enough to show a letter's series too")
    func filmsNeeded() throws {
        let letters = try #require(TitleLetters(series: series, films: films, wantsSeries: true, wantsFilms: true))
        #expect(letters.filmsNeeded(for: "#") == 1)
        #expect(letters.filmsNeeded(for: "A") == 4)
        #expect(letters.filmsNeeded(for: "M") == 304)
        #expect(letters.filmsNeeded(for: "Z") == 343)
    }

    @Test("No letters from an older server means no strip")
    func olderServer() {
        #expect(TitleLetters(series: series, films: nil, wantsSeries: true, wantsFilms: true) == nil)
        #expect(TitleLetters(series: nil, films: nil, wantsSeries: true, wantsFilms: false) == nil)
        #expect(TitleLetters(series: nil, films: films, wantsSeries: false, wantsFilms: true)?.present == ["#", "B", "T"])
    }
}
