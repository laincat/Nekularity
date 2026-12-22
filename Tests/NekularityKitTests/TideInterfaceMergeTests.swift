import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Interface imports write only the validated merge target")
struct TideInterfaceMergeTests {
    private func text(_ id: String, page: String, node: String) -> TideInterfaceText {
        TideInterfaceText(id: id, name: id, root: page, interfaces: [
            TideInterface(id: page, name: page, nodes: [TideNode(id: node, kind: .text, text: node)])
        ])
    }

    @Test func missingTargetAndMalformedInputLeaveNoNewDocuments() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        let bytes = try TideInterfaceCodec.encode(text("incoming", page: "new", node: "node"))
        #expect(throws: TidePageFailure.self) { try store.importInterfaces(bytes, into: "missing") }
        #expect(store.userTexts.isEmpty)
        #expect(TideInterfaceStore(directory: root).userTexts.isEmpty)
        let target = text("target", page: "home", node: "old")
        try store.apply(target)
        #expect(throws: TidePageFailure.self) { try store.importInterfaces(Data("invalid".utf8), into: target.id) }
        #expect(TideInterfaceStore(directory: root).userTexts == [target])
    }

    @Test func twoIndividuallyValidDocumentsCanHaveAnInvalidMerge() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        let target = text("target", page: "home", node: "collision")
        try store.apply(target)
        try store.saveDraft(target)
        let file = root.appending(path: "texts/target.json")
        let original = try Data(contentsOf: file)
        let incoming = text("incoming", page: "next", node: "collision")
        let bytes = try TideInterfaceCodec.encode(incoming)
        #expect(throws: TidePageFailure.self) { try store.importInterfaces(bytes, into: target.id) }
        #expect(try Data(contentsOf: file) == original)
        #expect(store.userTexts == [target])
        let cold = TideInterfaceStore(directory: root)
        #expect(cold.userTexts == [target])
        #expect(cold.active == target && cold.draft == target)
        #expect(cold.versions.count == 1 && cold.history.count == 1)
    }

    @Test func legacyAndCurrentImportsMergeWithoutSavingTheInputOrChangingActive() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        let target = text("target", page: "original", node: "original.title")
        try store.apply(target)
        let extra = text("target", page: "extra", node: "extra.title")
        let v1 = try TidePageCodec.encode(TidePageCodec.official())
        let v2 = try TideInterfaceCodec.encodeLegacyV2(extra)
        let v3 = try TideInterfaceCodec.encode(text("incoming", page: "extra", node: "replacement"))
        for bytes in [v1, v2, v3] {
            let merged = try store.importInterfaces(bytes, into: target.id)
            #expect(merged.id == target.id && merged.root == target.root)
            let reopened = TideInterfaceStore(directory: root)
            #expect(reopened.userTexts == [merged])
            #expect(reopened.active == target)
            #expect(reopened.versions.count == 1 && reopened.history.count == 1)
            let files = try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "texts").path)
            #expect(files == ["target.json"])
        }
        #expect(store.userTexts.first?.interfaces.last?.nodes.first?.id == "replacement")
    }
}
