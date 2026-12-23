import Foundation
import Testing
@testable import RofiFeature

@Suite struct PickerViewModelTests {
    @Test func ranksPrefixThenSubstringThenSubtitleThenMeta() throws {
        // PickerViewModel ranking: prefix > substring > subtitle > meta
        let vm = PickerViewModel()
        vm.configure(args: ["-mesg", "Initial banner", "-kb-custom-1", "Alt+r"])
        #expect(vm.message == "Initial banner", "Parsed -mesg flag")

        let rankItems = [
            RofiItem(id: 0, originalIndex: 0, rawLine: "My Tool", subtitle: "other", meta: "zen browser"),
            RofiItem(id: 1, originalIndex: 1, rawLine: "Another", subtitle: "zen helper"),
            RofiItem(id: 2, originalIndex: 2, rawLine: "Cozen App"),
            RofiItem(id: 3, originalIndex: 3, rawLine: "Zen Browser")
        ]
        vm.setItems(rankItems)
        vm.searchText = "zen"
        #expect(vm.filteredItems.map(\.displayText) == ["Zen Browser", "Cozen App", "Another", "My Tool"], "Ranking puts prefix > substring > subtitle > meta")
    }

    @Test func hasNoPromptUnlessAsked() {
        let vm = PickerViewModel()
        vm.configure(args: ["-show", "combi"])
        #expect(vm.prompt.isEmpty)
        vm.configure(args: ["-dmenu", "-p", "Pick"])
        #expect(vm.prompt == "Pick")
        vm.configure(args: ["-dmenu"])
        #expect(vm.prompt.isEmpty, "The last session's prompt is gone")
    }

    @Test func skipsNonselectableRows() throws {
        let vm = PickerViewModel()
        // Nonselectable skipping
        let nonSelItems = [
            RofiItem(id: 0, originalIndex: 0, rawLine: "Section Header\0nonselectable\u{1F}true"),
            RofiItem(id: 1, originalIndex: 1, rawLine: "Action One"),
            RofiItem(id: 2, originalIndex: 2, rawLine: "Divider\0nonselectable\u{1F}true"),
            RofiItem(id: 3, originalIndex: 3, rawLine: "Action Two")
        ]
        vm.setItems(nonSelItems)
        #expect(vm.selectedIndex == 1, "Initial selection skips nonselectable row 0")
        vm.moveSelection(delta: 1)
        #expect(vm.selectedIndex == 3, "Moving down skips nonselectable row 2")
        vm.moveSelection(delta: 1)
        #expect(vm.selectedIndex == 1, "Wrapping down skips nonselectable row 0")
        vm.moveSelection(delta: -1)
        #expect(vm.selectedIndex == 3, "Wrapping up skips nonselectable row 2 and 0")
    }

    @Test func ranksPinnedMatchesFirst() throws {
        let converted = MenuBarManager.toRofiItems(
            entries: sampleMenuEntries,
            pinnedKeys: ["Photo › Edit In › Edit in Adobe Photoshop…"]
        )
        let vm = PickerViewModel()
        vm.configure(prompt: "Lightroom", args: ["-show", "menubar", "-p", "Lightroom"], rawLines: [])
        vm.setItems(converted)

        // "photo" is a tier-0 prefix match on "Photo Merge" and tier-1 substring match on "Edit in Adobe Photoshop…"
        // Because "Edit in Adobe Photoshop…" is pinned, it MUST rank above "Photo Merge".
        vm.searchText = "photo"
        #expect(vm.filteredItems.count == 2, "Both photo-matching items returned")
        #expect(vm.filteredItems[0].displayText == "Edit in Adobe Photoshop…", "Pinned matching item ranks above unpinned prefix match")
        #expect(vm.filteredItems[1].displayText == "Photo Merge", "Unpinned prefix match follows pinned match")

        // Non-matching pinned item must NOT appear for unrelated queries
        vm.searchText = "export"
        #expect(vm.filteredItems.count == 1, "Only matching item returned")
        #expect(vm.filteredItems[0].displayText == "Export…", "Non-matching pinned item excluded")

        // Multi-token match across breadcrumb + title via meta
        vm.searchText = "file folder"
        #expect(vm.filteredItems.count == 1, "Multi-token search matches across breadcrumb and title")
        #expect(vm.filteredItems[0].displayText == "New Folder", "Matched New Folder via File + Folder")
    }
}
