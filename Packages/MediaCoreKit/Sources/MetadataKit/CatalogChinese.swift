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
        18岁|18歳
        30岁段|三十路
        40岁段|四十路
        50岁段|五十路
        AV女演员|AV女優
        Deruderu 系列|デルデルシリーズ
        FANZA 独家发行|FANZA独占配信
        G罩杯|Gカップ
        H罩杯|Hカップ
        三人|3P
        三人或四人|3P・4P
        上司
        下属与同事|部下・同僚
        不情愿|Reluctant
        两次射精|2射精
        个人拍摄|個人撮影|個撮
        中文字幕|中国語字幕付き
        丰臀|巨尻
        主动女性|痴女
        主动搭讪|逆ナン
        主题咖啡厅|コンカフェ
        乳交|パイズリ
        乳晕|乳輪
        亚洲女演员|アジア女優
        人体美|美裸体
        人气素人|推しの素人
        企划|企画
        传教士式|正常位
        体操服与运动短裤|体操着・ブルマ
        假阳具|ディルド
        偶像艺人|アイドル・芸能人
        偷拍与偷窥|盗撮・のぞき
        傲娇|ツンデレ
        免手口交|ノーハンドフェラ
        兔女郎|バニーガール
        全新拍摄|撮りおろし|撮り下ろし
        全高清|フルハイビジョン(FHD)
        公路电影|Road Movie|ロードムービー
        六九式|69|シックスナイン
        其他偏好|その他フェチ
        内射|中だし|中出し
        出轨|浮気
        出道作品|デビュー作品
        初次拍摄|初撮り
        制服女生|制服女子
        前台接待|受付嬢
        剥离|剥き
        剧场版|劇場版
        剧集|連続ドラマ
        办公室|事務所
        动作片|アクション映画
        动画电影|Animated Film|アニメ映画
        医生|医師
        医院与诊所|病院・クリニック
        十几岁|10代
        千金小姐|お嬢様・令嬢
        即刻口交|即尺フェラ
        原作联动|原作コラボ
        双手比耶|ダブルピース
        双马尾|ツインテール
        受孕|孕ませ|種付け
        受虐女性|M女
        受虐男性|M男
        口交|フェラ
        口交专题|フェラモノ
        口内射精|口内発射
        古装剧|時代もの|時代劇|時代物
        可爱|かわいい|可愛い
        各类职业|職業色々
        合作作品|Collaboration|コラボ|コラボ作品
        名器
        名流|セレブ
        后入式|バック
        后宫|ハーレム
        后庭|ケツマンコ
        吞精|ごっくん
        和服与浴衣|和服・浴衣|着物・浴衣
        啦啦队|チア
        四人|4P
        围裙|エプロン
        圣诞节|Christmas|クリスマス
        圣诞装扮|サンタ
        坐脸|顔面騎乗
        壮汉|巨漢
        处男|童貞
        复古|レトロ
        外国人
        外射|ぶっかけ
        多人|多人数|複数|複數
        多人互动|複数プレー
        多集|複数話
        大胸|巨乳
        大自然|Nature|自然
        大量潮喷|大量潮吹き
        大量颜射|大量顔射
        失神表情|アヘ顔
        夺爱与被夺爱|寝取り・寝取られ
        夺爱与被夺爱 NTR|寝取り・寝取られ・NTR
        奇幻冒险|ファンタジーアドベンチャー
        女上司
        女主播|女子アナ|女子アナウンサー
        女医生|女医
        女同性恋|レズ|レズビアン
        女大学生|女子大生
        女学生|女子校生
        女店主|女将・女主人
        女性接吻|レズキス
        女演员|Actress|俳優（女性）|女優
        女演员精选集|女優ベスト・総集編
        女警|女性警官|婦人警官
        女调查员|女捜査官
        奶奶|お婆ちゃん
        好身材|美ボディ
        妄想族
        姐妹|姉・妹|姉妹
        娃娃脸|童顔
        娇小|ミニ系
        娱乐|Entertainment|エンタメ
        婚外情|不倫
        孕妇|妊婦
        学生制服|学生服
        实战协商|本番交渉
        宫颈|ポルチオ
        家庭教师|家庭教師|家庭教師もの
        寡妇|未亡人
        小个子|低身長
        小便|おしっこ
        小甜心|ハニーちゃん
        小胸|微乳
        局部特写|局部アップ
        巨根|デカチン|デカチン・巨根
        已婚女性|人妻・主婦
        巴士|バス
        巴士导游|バスガイド
        幕后制作|メイキング映像
        平胸|貧乳
        平胸与小胸|貧乳・微乳
        年度|年間
        年轻妻子|若妻|若妻・幼妻
        异物插入|異物挿入
        微胖|ぽちゃ
        怀孕|妊娠
        性奴|肉便器
        恋胸|巨乳フェチ
        恋腿|脚フェチ
        恋臀|尻フェチ
        恶作剧|イタズラ
        成熟女性与人妻|熟女/人妻
        成熟美女|美熟女
        户外与暴露|野外・露出
        户外暴露|野外露出
        手交|手コキ
        打屁股|スパンキング
        扩阴器|クスコ
        护士|看護婦|看護婦・ナース
        抬腿体位|マングリ返し
        拳交|フィスト
        拷打|拷問
        指交|指マン
        按摩理疗|マッサージ・リフレ
        挑逗言语|淫語
        挑逗言语专题|淫語モノ
        捆绑|縛り
        捆绑与绳缚|縛り・緊縛
        排尿|放尿
        排尿与失禁|放尿・失禁
        排尿与漏尿|放尿・お漏らし
        接吻|キス・接吻
        搭讪|ナンパ
        摸触|Groping
        支持在线播放|ストリーミング対応
        放荡|ビッチ
        敏感
        教学|How To
        教师|教師
        教练|インストラクター|コーチ
        数字马赛克|デジモ
        新娘|ウェディング|花嫁
        旅行|トラベル|旅
        无|無
        无内裤|ノーパン
        无套|生ハメ
        无毛|パイパン
        无胸罩|ノーブラ
        日文字幕|日本語字幕
        旧作
        最新作品|新作
        未公开片段|未公開映像
        束缚|拘束
        束缚装|ボンテージ
        校园|学園
        校园题材|学園もの
        样片|Sample Video|サンプル|サンプル動画
        模特|モデル系
        正太|ショタ
        残酷|鬼畜
        残酷人事|鬼畜人事
        残酷场面|残虐表現
        母乳
        母亲|お母さん
        水手服|セーラー服
        汗流浃背|汗だく
        流媒体|ストリーミング
        浴衣|ゆかた
        浴衣与和服|浴衣・着物
        润滑液与精油|ローション・オイル
        淋浴|シャワー
        淫乱
        淫乱与重口味|淫乱・ハード系
        深喉|イラマチオ
        深度口交|濃厚フェラ
        清洁口交|お掃除フェラ
        清秀|清楚
        清纯|清純
        潮喷|潮吹|潮吹き
        灌肠|浣腸
        灾难|Disaster|ディザスター|災害
        爆乳
        爷爷|お爺ちゃん
        特大胸围|メガパイ
        独家作品|独占作品
        猥亵|痴漢
        猫耳与兽装|ネコミミ・獣系
        玩具|おもちゃ
        瑜伽|ヨガ
        电动按摩棒|電マ
        电视节目|TV Show|テレビ番組
        男性潮喷|男の潮吹き
        男扮女装|女装・男の娘
        男演员|Actor|男優
        痉挛|痙攣
        白皙|色白
        监禁|監禁
        直接进入|即ハメ
        眼镜|めがね
        着衣写真|着エロ
        睡衣|パジャマ
        短裙|ミニスカート
        社团与经理|部活・マネージャー
        秘书|秘書
        空乘|CA|スチュワーデス
        立体电影|3D映画
        竞速与校园泳装|競泳・スクール水着
        第一视角|ハメ撮り
        答谢|感謝
        粉丝答谢与探访|ファン感謝・訪問
        精液|ザーメン
        精液注入|ザーメン注入
        精选合集|ベスト/オムニバス|ベスト・オムニバス
        紧身裙|ボディコン
        纤细|華奢
        纪实与纪录片|実録/ドキュメンタリー
        继母|義母
        绳缚|緊縛
        综艺|Variety|バラエティ
        美容护理|エステ
        美容按摩|エステ・マッサージ
        美少女
        美胸|美乳
        美腿|美脚
        美臀|美尻
        羞耻|羞恥
        羞耻与羞辱|羞恥・辱め
        羞辱|辱め
        群交|乱交
        翻白眼与昏厥|白目・失神
        联谊|合コン
        聚会与联谊|飲み会・合コン
        聚会饮酒|飲み会
        肉感|プニ
        肌肉|筋肉
        肛交|アナルセックス
        肛门|アナル
        胸臀专题|おっぱい・お尻キャンペーン
        胸部|おっぱい
        胸部走光|胸チラ
        腹肌|腹筋
        臀部|尻
        自慰|オナニー
        自慰辅助|オナサポ
        舒适感|気持ちいい
        舔肛|アナル舐め
        舔足|足舐め
        舔阴|クンニ
        舞蹈|Dance|ダンス
        艾曼纽|エマニエル
        苗条|細身
        英文字幕|英語字幕
        药物|ドラッグ
        药物与催情剂|ドラッグ・媚薬
        萝莉|ロリ
        蒙面与面具|覆面・マスク
        薄码|ギリモザ
        被夺爱|寝取られ
        裙底走光|パンチラ
        西装|スーツ
        角色扮演|コス
        调教|Training
        赛车女郎|レースクィーン
        超大胸围|超乳
        超级 VIP|超VIP
        足交|足コキ
        跨性别女性|ニューハーフ
        跳蛋|ローター
        身材出众|スタイル抜群
        车内性爱|カーセックス
        辣妹|ギャル
        运动短裤|ブルマー
        近亲关系|近親相姦
        连体紧身衣|レオタード
        连续高潮|連続絶頂
        连裤袜|パンストモノ
        连裤袜与紧身袜|パンスト・タイツ
        迟到|遅刻
        迷你裙|ミニスカ
        选美|ミスコン
        醉酒|泥酔
        重口味|ハード系
        重度受虐|ドM
        野外性爱|青姦
        阴蒂|クリ
        阴部|まん
        阿姨|叔母さん
        限时发行|期間限定
        陪酒与风俗女郎|キャバ嬢・風俗嬢
        隐蔽拍摄|こっそり撮影
        震动棒|バイブ
        露天温泉|露天風呂
        露脸|顔出し
        青梅竹马|幼なじみ
        颜射|顔射
        风俗业|風俗
        风俗女郎|風俗嬢
        风俗浴场|ヘルス・ソープ
        飞机杯|オナホコキ
        餐厅|レストラン
        饮尿|飲尿
        首次无码|初裏
        骑乘式|騎乗位
        高个子|長身
        高品质|高品質
        高潮|アクメ|アクメ・オーガズム|イキ
        黑人男演员|黒人男優
        黑色连裤袜|黒パンスト
        """
        var map: [String: String] = [:]
        for line in source.split(separator: "\n") {
            let parts = line.split(separator: "|").map(String.init)
            guard let label = parts.first else { continue }
            for alias in parts { map[key(alias)] = label }
        }
        return map
    }()

    public static func label(_ raw: String) -> String {
        let normalized = key(raw)
        if let exact = vocabulary[normalized] { return exact }
        // Prefer exact compounds. Only compose a new label if all components are known.
        let parts = normalized.split(omittingEmptySubsequences: false) { "・/、".contains($0) }
        guard parts.count > 1 else { return raw }
        let localized = parts.compactMap { vocabulary[key(String($0))] }
        return localized.count == parts.count ? localized.joined(separator: " · ") : raw
    }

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
        var ordinal: [String: Int] = [:]
        for raw in names.keys.sorted() {
            guard let title = names[raw], counts[title, default: 0] > 1 else { continue }
            ordinal[title, default: 0] += 1
            names[raw] = "\(title)（\(ordinal[title, default: 0])）"
        }
        return names
    }
}
