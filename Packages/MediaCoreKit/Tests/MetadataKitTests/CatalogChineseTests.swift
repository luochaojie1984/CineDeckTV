import Testing
@testable import MetadataKit

@Suite("Chinese catalog display only")
struct CatalogChineseTests {
    @Test func englishJapaneseAndFallback() {
        #expect(CatalogChinese.labels(["ドラマ", "Drama", "剧情", "sci-fi", "ＳＦ", "総集編", "独占配信"]) == ["剧情", "科幻", "合集", "独家发行"])
        #expect(CatalogChinese.label("  High   Definition ") == "高清")
        #expect(CatalogChinese.label("单独未收录词") == "单独未收录词")
        #expect(CatalogChinese.label("Original Film 01.mkv") == "Original Film 01.mkv")
        #expect(CatalogChinese.label("HDR10+") == "HDR10+")
    }
    @Test func disambiguatedMenus() {
        let raw = ["Drama", "ドラマ", "剧情", "Romance"]
        let names = CatalogChinese.menuTitles(raw, for: "genre")
        #expect(names.count == 4)
        #expect(Set(names.values).count == 4)
        #expect(names["Drama"] == "剧情（Drama）")
        #expect(names["Romance"] == "爱情")
        #expect(CatalogChinese.display("Drama", for: "actor") == "Drama")
        #expect(CatalogChinese.display("2026", for: "year") == "2026")
        #expect(CatalogChinese.display("R", for: "edition") == "去码版 R")
        #expect(CatalogChinese.display("Restored", for: "edition") == "去码版 R")
        #expect(CatalogChinese.label("Uncensored") == "无码")
        #expect(CatalogChinese.display("original", for: "edition") == "原版")
    }
}
