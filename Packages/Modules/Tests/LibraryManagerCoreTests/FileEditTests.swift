import Core
import Foundation
import Testing
@testable import LibraryManagerCore

@Suite struct FileEditTests {
    let qualities = [
        QualityOption(id: 1, name: "SDTV", raw: .object(["id": .number(1), "name": .string("SDTV")])),
        QualityOption(id: 3, name: "WEBDL-1080p", raw: .object(["id": .number(3), "name": .string("WEBDL-1080p")])),
        QualityOption(id: 7, name: "Bluray-1080p", raw: .object(["id": .number(7), "name": .string("Bluray-1080p")])),
    ]
    let languages = [LanguageOption(id: 1, name: "English"), LanguageOption(id: 8, name: "Japanese")]

    func file(_ id: Int, quality: Int? = 1, languages: [Int] = [1], group: String? = "GRP", type: FileReleaseType? = .singleEpisode) -> MediaFile {
        MediaFile(id: id, size: 1, qualityName: "q", relativePath: "f.mkv", releaseGroup: group, releaseType: type, qualityID: quality, languageIDs: languages)
    }

    func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    @Test func singleFileDraftStartsAtItsValues() {
        let draft = FileEditDraft(files: [file(1, quality: 3, languages: [1, 8])])
        #expect(draft.qualityID == 3)
        #expect(draft.languageIDs == [1, 8])
        #expect(draft.releaseGroup == "GRP")
        #expect(draft.releaseType == .singleEpisode)
    }

    @Test func bulkDraftUnchangedWhereFilesDiffer() {
        let draft = FileEditDraft(files: [file(1, quality: 1, languages: [1]), file(2, quality: 3, languages: [8], type: .seasonPack)])
        #expect(draft.qualityID == nil)
        #expect(draft.languageIDs == nil)
        #expect(draft.releaseGroup == "GRP")
        #expect(draft.releaseType == nil)
    }

    @Test func untouchedDraftMakesEmptyEdit() {
        let draft = FileEditDraft(files: [file(1), file(2, quality: 3)])
        #expect(draft.edit(qualities: qualities, languages: languages).isEmpty)
    }

    @Test func editHoldsOnlyChangedFields() {
        var draft = FileEditDraft(files: [file(1)])
        draft.qualityID = 7
        let edit = draft.edit(qualities: qualities, languages: languages)
        #expect(edit.quality?.id == 7)
        #expect(edit.languages == nil)
        #expect(edit.releaseGroup == nil)
        #expect(edit.releaseType == nil)
        #expect(!edit.isEmpty)
    }

    @Test func changedLanguagesComeInListOrder() {
        var draft = FileEditDraft(files: [file(1)])
        draft.languageIDs = [8, 1]
        #expect(draft.edit(qualities: qualities, languages: languages).languages?.map(\.id) == [1, 8])
    }

    @Test func clearingReleaseGroupIsAChange() {
        var draft = FileEditDraft(files: [file(1)])
        draft.releaseGroup = "  "
        #expect(draft.edit(qualities: qualities, languages: languages).releaseGroup == "")
    }

    @Test func spacesOnFilesWithoutAGroupAreNotAChange() {
        // Typing only spaces (or typing and deleting) leaves the group unset.
        var draft = FileEditDraft(files: [file(1, group: nil)])
        draft.releaseGroup = "   "
        #expect(!draft.isChanged(.releaseGroup))
        #expect(draft.edit(qualities: qualities, languages: languages).releaseGroup == nil)
        draft.releaseGroup = ""
        #expect(!draft.isChanged(.releaseGroup))
        var both = FileEditDraft(files: [file(1, group: nil), file(2, group: nil)])
        both.releaseGroup = " "
        #expect(both.edit(qualities: qualities, languages: languages).isEmpty)
    }

    @Test func releaseGroupIsTrimmed() {
        var draft = FileEditDraft(files: [file(1)])
        draft.releaseGroup = " NEW "
        #expect(draft.edit(qualities: qualities, languages: languages).releaseGroup == "NEW")
    }

    @Test func qualityKeepsRevision() throws {
        let raw = try json(#"{"id":4,"quality":{"quality":{"id":1,"name":"SDTV"},"revision":{"version":2,"real":0,"isRepack":true}}}"#)
        let result = FileEdit(quality: qualities[2]).apply(to: raw)
        #expect(result["quality"]?["quality"] == qualities[2].raw)
        #expect(result["quality"]?["revision"] == raw["quality"]?["revision"])
    }

    @Test func applyReplacesOnlyEditedKeys() throws {
        let raw = try json(#"{"id":4,"sceneName":"s","customFormats":[{"id":2}],"mediaInfo":{"a":1},"releaseGroup":"OLD","releaseType":"singleEpisode"}"#)
        var result = FileEdit(releaseGroup: "NEW").apply(to: raw)
        #expect(result["releaseGroup"] == .string("NEW"))
        result["releaseGroup"] = .string("OLD")
        #expect(result == raw)
    }

    @Test func untouchedFieldsKeepEachFilesValue() throws {
        let first = try json(#"{"id":4,"languages":[{"id":1,"name":"English"}]}"#)
        let second = try json(#"{"id":5,"languages":[{"id":8,"name":"Japanese"}]}"#)
        let edit = FileEdit(releaseGroup: "NEW")
        #expect(edit.apply(to: first)["languages"] == first["languages"])
        #expect(edit.apply(to: second)["languages"] == second["languages"])
    }

    @Test func languagesWrittenAsIdAndName() throws {
        let result = FileEdit(languages: [LanguageOption(id: 1, name: "English")]).apply(to: try json(#"{"id":4}"#))
        #expect(result["languages"] == .array([.object(["id": .number(1), "name": .string("English")])]))
    }

    @Test func releaseTypeWrittenAsRawValue() throws {
        let result = FileEdit(releaseType: .seasonPack).apply(to: try json(#"{"id":4}"#))
        #expect(result["releaseType"] == .string("seasonPack"))
    }

    @Test func resetReturnsFieldToUnchanged() {
        var draft = FileEditDraft(files: [file(1, group: "A"), file(2, group: "B")])
        draft.releaseGroup = ""
        #expect(draft.isChanged(.releaseGroup))
        #expect(draft.edit(qualities: qualities, languages: languages).releaseGroup == "")
        draft.reset(.releaseGroup)
        #expect(draft.releaseGroup == nil)
        #expect(!draft.isChanged(.releaseGroup))
        #expect(draft.edit(qualities: qualities, languages: languages).isEmpty)
    }

    @Test func resetQualityRestoresSharedValue() {
        var draft = FileEditDraft(files: [file(1, quality: 7), file(2, quality: 7)])
        draft.qualityID = 3
        #expect(draft.isChanged(.quality))
        draft.reset(.quality)
        #expect(draft.qualityID == 7)
        #expect(!draft.isChanged(.quality))
        #expect(draft.edit(qualities: qualities, languages: languages).isEmpty)
    }

    @Test func resetLanguagesAndReleaseType() {
        var draft = FileEditDraft(files: [file(1, languages: [1]), file(2, languages: [8], type: .seasonPack)])
        draft.languageIDs = [1]
        draft.releaseType = .multiEpisode
        #expect(draft.isChanged(.languages) && draft.isChanged(.releaseType))
        draft.reset(.languages)
        draft.reset(.releaseType)
        #expect(draft.languageIDs == nil && draft.releaseType == nil)
        #expect(draft.edit(qualities: qualities, languages: languages).isEmpty)
    }

    @Test func fileLanguagesDropAnyAndOriginal() {
        let all = [LanguageOption(id: -2, name: "Original"), LanguageOption(id: -1, name: "Any"),
                   LanguageOption(id: 1, name: "English"), LanguageOption(id: 2, name: "French")]
        #expect(LanguageOption.forFiles(all).map(\.id) == [1, 2])
    }

    @Test func trailingSpaceIsNotAChange() {
        var draft = FileEditDraft(files: [file(1, group: "NTb")])
        draft.releaseGroup = "NTb "
        #expect(!draft.isChanged(.releaseGroup))
        #expect(draft.edit(qualities: qualities, languages: languages).releaseGroup == nil)
    }
}
