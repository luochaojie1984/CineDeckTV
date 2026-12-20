import Foundation

/// View-only, offline vocabulary. Raw values remain the identity and server query.
/// Never apply to titles, filenames, people, studios, series or arbitrary prose.
public enum CatalogChinese {
    private static func key(_ raw: String) -> String {
        let folded = raw.folding(options: [.widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return folded.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private static let vocabulary: [String: String] = {
        let source = """
        剧情|ドラマ|Drama|Dramas|劇情
        爱情|恋愛|ラブロマンス|ロマンス|Romance|Love Story|愛情
        纪录片|ドキュメンタリー|Documentary|Documentaries|紀錄片
        动作|アクション|Action|動作
        科幻|Sci-Fi|Sci Fi|Science Fiction|SF|サイエンスフィクション
        喜剧|Comedy|コメディ|コメディー|喜劇
        恐怖|Horror|ホラー
        悬疑|Mystery|ミステリー|サスペンス|懸疑
        惊悚|Thriller|スリラー|驚悚
        犯罪|Crime|クライム
        动画|Anime|アニメ|Animation|アニメーション|動畫
        奇幻|Fantasy|ファンタジー
        冒险|Adventure|冒険|アドベンチャー|冒險
        历史|History|Historical|歴史|歷史
        战争|War|戦争|戰爭
        音乐|Music|音楽|音樂
        音乐剧|Musical|ミュージカル
        运动|Sports|Sport|スポーツ|運動
        家庭|Family|ファミリー
        传记|Biography|Biographical|伝記|傳記
        西部|Western|西部劇
        短片|Short|Short Film|短編
        长片|Feature Film|長編
        幕后花絮|Behind the Scenes|メイキング
        访谈|Interview|インタビュー
        预告片|Trailer|Trailers|予告編|預告片
        特典|Bonus|Extras|映像特典
        真人秀|Reality|Reality TV|リアリティーショー
        电视剧|TV Series|TV Drama|テレビドラマ|電視劇
        电影|Movie|Film|映画|電影
        合集|Compilation|Omnibus|総集編|オムニバス|ダイジェスト|總集篇
        精选集|Best Of|ベスト|ベスト版|ベスト・総集編|精選集
        系列|Series|シリーズ
        经典|Classic|Classics|名作|經典
        首次亮相|Debut|デビュー|初登場
        新人|新人デビュー|Newcomer
        独家发行|Exclusive|独占配信|独占|獨家發行
        独家首发|Exclusive Premiere|独占先行配信
        限定发行|Limited Edition|限定配信|限定版
        网络发行|Web Release|配信限定|配信専用
        抢先发行|先行配信|Early Access
        单人作品|Single Actress|Solo|単体作品|単体|單體作品
        多人作品|Multiple Actresses|複数出演|複数人
        共演|共演作品|Co-starring
        高清|High Definition|High-Definition|HD|ハイビジョン|ハイビジョン作品|高画質
        全高清|Full HD|FullHD|フルハイビジョン
        超高清|Ultra HD|Ultra High Definition|UHD|超高画質
        4K 影片|4K作品|4K動画
        蓝光|Blu-ray|BluRay|ブルーレイ|藍光
        字幕版|Subtitled|字幕付き|字幕版
        中文字幕|Chinese Subtitles|Chinese Subbed|中国語字幕|中文字幕付き
        简体中文|Simplified Chinese|簡体字|簡體中文
        繁体中文|Traditional Chinese|繁体字|繁體中文
        日语|Japanese Language|日本語
        英语|English|英語
        配音版|Dubbed|吹替|吹き替え
        未删减|Uncut|ノーカット|未刪減
        完整版|Full Version|Complete Edition|完全版
        导演剪辑版|Director's Cut|ディレクターズカット
        加长版|Extended|Extended Edition|拡張版
        重制版|Remastered|Remaster|リマスター|數位修復
        原版|Original|Original Version|オリジナル|オリジナル版
        去码版 R|Restored|Decensored|去码|去碼|去码版|去碼版|去碼版 R|モザイク除去
        无码|Uncensored|無修正|無碼|モザイクなし
        有码|Censored|修正あり|モザイクあり|有碼
        其他|Others|Other|その他
        未分类|Uncategorized|Unclassified|未分類
        写真|グラビア|Gravure|イメージビデオ
        偶像|アイドル|Idol
        角色扮演|Cosplay|コスプレ
        情景剧|シチュエーション|Scenario
        制服|Uniform|コスチューム
        职场|Office|オフィス|職場
        职场女性|Office Lady|OL|オフィスレディ
        护士|Nurse|ナース|看護師
        女教师|女教師|Female Teacher
        空乘|Flight Attendant|キャビンアテンダント
        女仆|Maid|メイド
        模特|Model|モデル
        已婚女性|Married Woman|人妻
        成熟女性|Mature|熟女
        素人|Amateur|素人作品
        姐姐系|お姉さん|姉系
        美女|美人|Beautiful Woman
        高个子|Tall|高身長
        娇小|Petite|小柄
        丰满|Curvy|ぽっちゃり
        苗条|Slim|スレンダー
        长发|Long Hair|ロングヘア
        短发|Short Hair|ショートカット
        金发|Blonde|金髪
        黑发|Black Hair|黒髪
        眼镜|Glasses|メガネ|眼鏡
        泳装|Swimsuit|水着
        比基尼|Bikini|ビキニ
        和服|Kimono|着物
        内衣|Lingerie|下着|ランジェリー
        丝袜|Stockings|ストッキング|絲襪
        连裤袜|Pantyhose|パンスト
        高跟鞋|High Heels|ハイヒール
        运动服|Sportswear|スポーツウェア
        温泉|Hot Spring|Onsen|温泉旅行
        浴室|Bathroom|お風呂|バスルーム
        酒店|Hotel|ホテル
        户外|Outdoor|Outdoors|野外|屋外
        室内|Indoor|Indoors|屋内
        海滩|Beach|ビーチ
        旅行|Travel|旅行もの
        约会|Date|デート
        情侣|Couple|カップル
        夫妻|Married Couple|夫婦
        接吻|Kiss|Kissing|キス
        按摩|Massage|マッサージ
        第一视角|POV|主観|主観映像|主観視点
        近景特写|Close-up|接写
        自拍|Selfie|自撮り
        多视角|Multi-angle|マルチアングル
        虚拟现实|Virtual Reality|バーチャルリアリティ
        4 小时以上|4時間以上|4時間以上作品|4時間以上の作品
        8 小时以上|8時間以上|8時間以上作品
        """
        var map: [String: String] = [:]
        for line in source.split(separator: "\n") {
            let parts = line.split(separator: "|").map(String.init)
            guard let label = parts.first else { continue }
            for alias in parts { map[key(alias)] = label }
        }
        return map
    }()

    public static func label(_ raw: String) -> String { vocabulary[key(raw)] ?? raw }

    public static func labels(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.map(label).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public static func display(_ raw: String, for facet: String) -> String {
        guard facet == "genre" || facet == "edition" else { return raw }
        if facet == "edition" && key(raw) == "r" { return "去码版 R" }
        return label(raw)
    }

    /// Do not merge different server predicates just because the labels coincide.
    public static func menuTitles(_ values: [String], for facet: String) -> [String: String] {
        guard facet == "genre" || facet == "edition" else { return [:] }
        var names: [String: String] = [:]
        var counts: [String: Int] = [:]
        for raw in values where names[raw] == nil {
            let title = display(raw, for: facet)
            names[raw] = title
            counts[title, default: 0] += 1
        }
        for raw in values {
            let title = display(raw, for: facet)
            if counts[title, default: 0] > 1 && title != raw { names[raw] = "\(title)（\(raw)）" }
        }
        return names
    }
}
