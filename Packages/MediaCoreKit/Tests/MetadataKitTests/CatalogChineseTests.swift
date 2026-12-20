import Testing
@testable import MetadataKit

@Suite("Chinese catalog display only")
struct CatalogChineseTests {
    @Test func unseenGenresAndProductiveLabels() {
        #expect(CatalogChinese.label("サイバーパンク") == "赛博朋克")
        #expect(CatalogChinese.label("温泉特集") == "温泉专题")
        #expect(CatalogChinese.label("ＳＦ・サバイバル") == "科幻 · 生存")
        #expect(CatalogChinese.label("９時間以上") == "9 小时以上")
        #expect(CatalogChinese.label("時代劇＆ミステリー") == "古装剧 · 悬疑")
        #expect(CatalogChinese.label("映画／新しい作品名") == "映画／新しい作品名")
        #expect(CatalogChinese.label("HDR10+") == "HDR10+")
        #expect(CatalogChinese.display("女主人", for: "actor") == "女主人")
    }

    @Test func englishJapaneseAndFallback() {
        #expect(CatalogChinese.labels(["ドラマ", "Drama", "剧情", "sci-fi", "ＳＦ", "総集編", "独占配信"]) == ["剧情", "科幻", "合集", "独家发行"])
        #expect(CatalogChinese.label("  High   Definition ") == "高清")
        #expect(CatalogChinese.label("单独未收录词") == "单独未收录词")
        #expect(CatalogChinese.label("Original Film 01.mkv") == "Original Film 01.mkv")
        #expect(CatalogChinese.label("HDR10+") == "HDR10+")
    }
    @Test func localizedCompoundsAndVariants() {
        #expect(CatalogChinese.label("コラボ作品") == "合作作品")
        #expect(CatalogChinese.label("サンプル動画") == "样片")
        #expect(CatalogChinese.label("ﾏｯｻｰｼﾞ・温泉") == "按摩 · 温泉")
        #expect(CatalogChinese.label("温泉／自定义") == "温泉／自定义")
        #expect(CatalogChinese.label("和服・浴衣") == "和服与浴衣")
        #expect(CatalogChinese.display("女優", for: "genre") == "女演员")
        #expect(CatalogChinese.display("女優", for: "actor") == "女優")
        let menu = CatalogChinese.menuTitles(["メガネ", "めがね", "メガネ"], for: "genre")
        #expect(Set(menu.values) == Set(["眼镜（1）", "眼镜（2）"]))
    }
    @Test func disambiguatedMenus() {
        let raw = ["Drama", "ドラマ", "剧情", "Romance"]
        let names = CatalogChinese.menuTitles(raw, for: "genre")
        #expect(names.count == 4)
        #expect(Set(names.values).count == 4)
        #expect(names["Drama"] == "剧情（1）")
        #expect(names["ドラマ"] == "剧情（2）")
        #expect(names["Romance"] == "爱情")
        #expect(CatalogChinese.display("Drama", for: "actor") == "Drama")
        #expect(CatalogChinese.display("2026", for: "year") == "2026")
        #expect(CatalogChinese.display("R", for: "edition") == "去码版 R")
        #expect(CatalogChinese.display("Restored", for: "edition") == "去码版 R")
        #expect(CatalogChinese.label("Uncensored") == "无码")
        #expect(CatalogChinese.display("original", for: "edition") == "原版")
    }
}
