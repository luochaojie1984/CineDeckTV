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
        爱情喜剧|ラブコメ|ラブコメディ|Romantic Comedy|Rom-Com
        爱情片|ロマンス映画
        青春|青春もの|青春ドラマ|青春映画|Coming of Age
        校园剧|学園ドラマ|学園モノ
        悬疑推理|推理|ミステリー・サスペンス|探偵|Detective
        黑色电影|フィルム・ノワール|フィルムノワール|Film Noir|Film-Noir|Neo-Noir
        警匪|刑事|刑事ドラマ|警察|警察ドラマ|Police
        黑帮|ヤクザ|任侠|極道|マフィア|Gangster|Mafia
        间谍|スパイ|Spy|Espionage
        谍战|スパイ映画
        犯罪悬疑|Crime Thriller
        追逐|カーチェイス|Chase
        武侠|武俠|Wuxia
        武术|武術|カンフー|Kung Fu|Martial Arts
        格斗|格闘|格闘技|格闘アクション|Fighting
        忍者|忍者もの|Ninja
        武士|侍|サムライ|剣劇|Samurai
        奇幻世界|異世界|異世界転生|Isekai
        超能力|超能力者|Superpower
        超级英雄|スーパーヒーロー|ヒーロー|Superhero|Superheroes
        女英雄|ヒロイン|戦闘ヒロイン|Heroine
        特摄|特撮|特撮ヒーロー|Tokusatsu
        怪兽|怪獣|怪物|モンスター|Monster|Kaiju
        机器人|ロボット|巨大ロボット|Mecha|Robot
        太空|宇宙|スペース|Outer Space|Space
        外星人|宇宙人|異星人|エイリアン|Alien|Aliens
        赛博朋克|サイバーパンク|Cyberpunk
        蒸汽朋克|スチームパンク|Steampunk
        时间旅行|タイムトラベル|タイムスリップ|Time Travel
        穿越|タイムリープ
        平行世界|パラレルワールド|Parallel World
        末日|終末世界|ポストアポカリプス|Post-Apocalyptic|Apocalypse
        反乌托邦|ディストピア|Dystopia|Dystopian
        生存|サバイバル|Survival
        丧尸|ゾンビ|Zombie|Zombies
        吸血鬼|ヴァンパイア|Vampire
        超自然|超常現象|オカルト|Supernatural|Paranormal
        灵异|心霊|幽霊|怪談|Ghost
        惊悚恐怖|サイコホラー|Psychological Horror
        心理|心理サスペンス|サイコ|Psychological
        魔法|魔法使い|魔女|Magic
        神话|神話|Mythology
        童话|おとぎ話|童話|Fairy Tale
        剑与魔法|剣と魔法
        古代|古代史|Ancient
        时代剧|時代劇映画|Period Drama
        宫廷|宮廷|Royalty
        家庭剧|ホームドラマ|Family Drama
        儿童|子供向け|こども向け|キッズ|Kids|Children|Children's
        成长|成長|Growing Up
        友情|友達|友人|Friendship
        日常|日常系|Slice of Life
        治愈|癒やし|癒し|癒し系|Healing
        悲剧|悲劇|Tragedy
        感人|泣ける|感動|感動作
        恶搞|パロディ|パロディー|Parody|Spoof
        黑色幽默|ブラックコメディ|Dark Comedy|Black Comedy
        讽刺|風刺|Satire
        搞笑|お笑い|ギャグ|Comedy Show
        单口喜剧|スタンドアップ|Stand-Up Comedy
        真人改编|実写化|実写版|Live Action|Live-Action
        漫画改编|漫画原作|コミック原作|マンガ原作|Based on Manga
        小说改编|小説原作|原作小説|Based on Novel
        游戏改编|ゲーム原作|Based on Video Game
        真实事件|実話|実話に基づく|Based on a True Story
        翻拍|リメイク|Remake
        续集|続編|Sequel
        前传|前日譚|Prequel
        外传|外伝|スピンオフ|Spin-Off
        独立电影|インディーズ映画|Independent|Indie
        艺术电影|アート映画|アートハウス|Arthouse|Art House
        邪典电影|カルト映画|Cult
        默片|サイレント映画|無声映画|Silent Film
        黑白|白黒|モノクロ|Black and White
        获奖作品|受賞作品|受賞作|Award Winning
        电影节|映画祭|Film Festival
        幕后|舞台裏
        现场演出|ライブ|公演|コンサート|ライブ映像|Concert|Live Concert
        音乐视频|ミュージックビデオ|Music Video
        古典音乐|クラシック音楽|Classical Music
        歌舞|歌と踊り
        舞台剧|舞台|演劇|舞台作品|Theater
        歌剧|オペラ|Opera
        芭蕾|バレエ|Ballet
        乐队|バンド|Band
        体育赛事|スポーツ中継|Sports Event
        棒球|野球|Baseball
        足球|サッカー|Soccer|Football
        篮球|バスケットボール|Basketball
        网球|テニス|Tennis
        排球|バレーボール|Volleyball
        游泳|水泳|競泳|Swimming
        体操|新体操|Gymnastics
        拳击|ボクシング|Boxing
        摔跤|プロレス|レスリング|Wrestling
        赛车|レース|カーレース|Racing
        健身|フィットネス|トレーニング|Workout|Fitness
        科学|サイエンス|Science
        教育|教養|教育番組|Education|Educational
        自然纪录|自然ドキュメンタリー|Wildlife|Nature Documentary
        动物|動物|アニマル|Animals
        宠物|ペット|Pets
        美食|グルメ|料理|クッキング|Food|Cooking
        旅行纪录|紀行|旅番組|Travelogue
        建筑|建築|Architecture
        文化|カルチャー|Culture
        艺术|芸術|アート|Art
        医疗|医療|メディカル|Medical
        法律|法廷|裁判|Legal
        政治|政治ドラマ|Politics
        军事|軍事|ミリタリー|Military
        新闻|ニュース|報道|News
        脱口秀|トークショー|トーク番組|Talk Show
        游戏节目|ゲームショー|Game Show
        电视电影|テレビ映画|TV Movie
        电视动画|テレビアニメ|TVアニメ|TV Animation
        迷你剧|ミニシリーズ|Miniseries|Mini-Series
        日剧|日本ドラマ|国内ドラマ|Japanese Drama
        韩剧|韓流ドラマ|韓国ドラマ|K-Drama
        美剧|アメリカドラマ|米国ドラマ|US TV
        华语剧|中国ドラマ|華流ドラマ
        海外剧|海外ドラマ
        日本电影|邦画|日本映画|Japanese Movie
        外国电影|洋画|外国映画|Foreign
        日本|日本人|日本国内|Japan|Japanese
        韩国|韓国|韓国人|Korea|Korean
        中国|中国人|China
        中国香港|香港|Hong Kong
        中国台湾|台湾|Taiwan
        亚洲|アジア|Asian|Asia
        欧美|欧米|欧米人|Western Countries
        欧洲|ヨーロッパ|欧州|Europe|European
        美国|アメリカ|米国|米国人|USA|American
        英国|イギリス|UK|British
        法国|フランス|France|French
        德国|ドイツ|Germany|German
        意大利|イタリア|Italy|Italian
        西班牙|スペイン|Spain|Spanish
        俄罗斯|ロシア|Russia|Russian
        印度|インド|India|Indian
        泰国|タイ|Thailand|Thai
        拉丁美洲|ラテン|Latin
        男主角|男性主人公|Male Lead
        女主角|女性主人公|Female Lead
        新人演员|新人女優|新人男優
        素人演员|素人女優|素人出演
        知名演员|人気女優|有名女優|有名人
        独演|単独出演|単独作品
        双人作品|二人組|2人組|二人出演|Duo
        全明星|オールスター|All Star
        女团|アイドルグループ
        嘉宾|ゲスト|Guest
        家庭主妇|専業主婦|主婦|Housewife
        母亲|ママ|お母様|母親|Mother
        父亲|父親|お父さん|パパ|Father
        兄弟|兄弟もの|Brothers
        姐姐|お姉ちゃん|姉|姉さん|Older Sister
        妹妹|妹|妹系|Younger Sister
        继父|義父
        继姐|義姉
        继妹|義妹
        继女|義娘
        岳母|姑|妻の母
        亲属|親戚|親族
        邻居|隣人|隣の奥さん|近所|Neighbor
        朋友|親友|友だち|Friend
        男友|彼氏|Boyfriend
        女友|彼女|Girlfriend
        前男友|元彼|元カレ
        前女友|元彼女|元カノ
        未婚妻|婚約者|Fiancée
        婚礼|結婚式|Wedding
        新婚|新婚生活|新婚夫婦|新婚妻|Newlywed
        离婚|離婚|Divorce
        单亲妈妈|シングルマザー|Single Mother
        办公室恋情|社内恋愛|オフィスラブ
        同居|同棲|同居人|Cohabitation
        异地恋|遠距離恋愛
        初恋|First Love
        暗恋|片想い|片思い
        重逢|再会|Reunion
        同学会|同窓会|クラス会
        师生|先生と生徒
        上班族|サラリーマン|会社員|Office Worker
        同事|同僚|Coworker
        下属|部下
        前辈|先輩
        后辈|後輩
        新员工|新入社員|新人社員
        社长|社長|社長夫人
        经理|マネージャー
        女社长|女社長
        女秘书|女性秘書
        女老板|オーナー|女主人
        店员|店員|ショップ店員
        服务员|ウェイトレス|ウエイトレス|Waitress
        餐馆服务员|飲食店店員
        保姆|家政婦|ベビーシッター|Babysitter
        保育员|保育士|保母さん
        美容师|美容師|エステティシャン
        理发师|理容師
        按摩师|マッサージ師|セラピスト
        健身教练|スポーツインストラクター
        运动员|アスリート|スポーツ選手|Athlete
        运动女生|スポーツ女子
        赛车女郎|レースクイーン
        导游|ガイド|観光ガイド
        司机|運転手|ドライバー|Driver
        警匪|警察官|ポリス
        搜查官|捜査官
        律师|弁護士|Lawyer
        侦探|探偵もの
        牙医|歯科医
        牙科助理|歯科助手|歯科衛生士
        护理员|介護士
        女护士|ナース服
        巫女|みこ
        修女|シスター|修道女
        公主|お姫様|姫|Princess
        女王|女王様|Queen
        女战士|女戦士|戦う女性
        女忍者|くノ一
        女特工|女スパイ
        女仆装|メイド服
        学生|学生もの|生徒|Student
        大学生|女子大学生|College
        白领女性|OL・オフィスレディ
        办公室|会社|事務室|オフィスビル
        家中|自宅|居宅|Home
        公寓|マンション|アパート|Apartment
        客厅|居間|リビング
        卧室|寝室|ベッドルーム|Bedroom
        床上|ベッド|Bed
        厨房|キッチン|台所|Kitchen
        厕所|トイレ|お手洗い|Toilet
        更衣室|ロッカールーム
        走廊|廊下
        电梯|エレベーター|Elevator
        阳台|ベランダ
        楼梯|階段
        屋顶|屋上
        旅馆|旅館|民宿|Inn
        温泉|温泉宿
        情侣酒店|ラブホテル|ラブホ
        泳池|プール|屋内プール|Pool
        桑拿|サウナ|Sauna
        公共浴室|銭湯|大浴場
        混浴|混浴温泉
        学校|学校もの|校内|School
        教室|Classroom
        图书馆|図書館|Library
        医务室|保健室
        医院|病院|Hospital
        诊所|クリニック
        病房|病室
        健身房|ジム|スポーツジム|Gym
        咖啡厅|喫茶店|カフェ|Cafe
        酒吧|バー|Bar
        夜店|クラブ|キャバクラ|Nightclub
        商店|お店|ショップ|Store
        便利店|コンビニ
        超市|スーパー
        电影院|映画館|Cinema Hall
        卡拉OK|カラオケ|Karaoke
        公园|公園|Park
        露营|キャンプ|Camping
        野营车|キャンピングカー
        海边|海|海辺|海水浴|Seaside
        山林|山|山奥|森林
        乡村|田舎|農村|Countryside
        街头|街中|街角|路上|Street
        车内|車内|車中|車|車中泊
        出租车|タクシー|Taxi
        电车|電車|満員電車|Train
        地铁|地下鉄|Subway
        车站|駅|駅構内
        飞机|飛行機|機内|Airplane
        海外|海外撮影|海外ロケ
        出差|出張|出張先
        夜晚|夜|夜間|Night
        早晨|朝|Morning
        夏季|夏|夏休み|Summer
        冬季|冬|Winter
        春季|春|Spring
        秋季|秋|Autumn
        雨天|雨|雨の日
        节日|祝日|イベント
        情人节|バレンタイン|Valentine's Day
        万圣节|ハロウィン|Halloween
        新年|お正月|正月|New Year
        生日|誕生日|Birthday
        派对|パーティー|Party
        运动会|運動会
        校庆|文化祭|学園祭
        毕业|卒業|卒業式
        重制高清版|HDリマスター|デジタルリマスター
        修复版|修復版|Restored Edition
        无字幕|字幕なし|No Subtitles
        双语字幕|二ヶ国語字幕|Dual Subtitles
        日语配音|日本語吹替|吹き替え版
        原声|原音|Original Audio
        多语言|多言語|Multilingual
        环绕声|サラウンド|Surround
        高帧率|ハイフレームレート|High Frame Rate
        长时长|長時間|ロング
        短篇集|短編集
        完整版合集|完全収録|コンプリート
        下集|後編
        上集|前編
        特别篇|特別編|スペシャル|Special
        豪华版|豪華版|Deluxe Edition
        未公开|未公開
        新作发行|新作配信
        首次发行|初配信
        再次发行|再配信|再発売
        打折促销|セール|キャンペーン|割引
        免费|無料|無料配信
        预告|予告|予告編動画
        花絮|オフショット|NG集|Outtakes
        特写|アップ|クローズアップ|Close Up
        固定机位|固定カメラ|定点カメラ
        手持拍摄|手持ちカメラ
        竖屏|縦動画|縦型動画|Vertical Video
        实景拍摄|ロケ撮影
        真实记录|実録|リアル
        纪录形式|ドキュメント
        居家拍摄|ホームビデオ|Home Video
        手机拍摄|スマホ撮影|携帯撮影
        相机|カメラ
        体验|体験|初体験
        剧情作品|ドラマ作品|ストーリー
        剧情向|ドラマ仕立て
        合拍|コラボレーション
        面试|面接|オーディション|Audition
        挑战|チャレンジ|Challenge
        实验|実験|Experiment
        游戏|ゲーム|Game
        换装|着替え|お着替え
        泳衣|スクール水着|ワンピース水着
        工作服|作業着|作業服
        白大褂|白衣
        正装|リクルートスーツ
        裙装|スカート|Skirt
        短裤|ショートパンツ|短パン
        牛仔裤|ジーンズ|デニム
        连衣裙|ワンピース|Dress
        婚纱|ウェディングドレス|ウエディングドレス
        旗袍|チャイナドレス|チャイナ服
        汉服|漢服
        民族服装|民族衣装
        毛衣|セーター|ニット
        开衫|カーディガン
        衬衫|シャツ|ワイシャツ|Yシャツ
        背心|タンクトップ
        运动装|ジャージ
        紧身衣|全身タイツ|タイツ
        瑜伽裤|ヨガパンツ|レギンス
        晚礼服|ドレス
        皮革|レザー|革
        蕾丝|レース生地
        胸罩|ブラジャー|ブラ
        内裤|パンツ|ショーツ
        丁字裤|Tバック|Tバックショーツ
        吊带袜|ガーターベルト|ガーター
        过膝袜|ニーハイ|ニーハイソックス
        长筒袜|ハイソックス
        袜子|靴下|ソックス
        白色丝袜|白ストッキング|白タイツ
        黑色丝袜|黒ストッキング|黒タイツ
        网袜|網タイツ
        靴子|ブーツ
        皮鞋|革靴
        口罩|マスク
        蒙眼|目隠し
        装扮|仮装
        兽耳|獣耳|ネコミミ
        马尾|ポニーテール
        卷发|巻き髪
        棕发|茶髪
        齐刘海|ぱっつん
        素颜|すっぴん
        浓妆|濃いメイク
        美白|美肌
        小麦肤色|日焼け|褐色|小麦色
        纹身|タトゥー|刺青
        混血|ハーフ
        健美|マッチョ
        娇小身材|ミニマム
        苗条身材|スリム
        丰满身材|むっちり|ムチムチ
        美背|背中
        美足|足裏
        长腿|脚長|長い脚
        身材曲线|くびれ
        自然风格|ナチュラル
        可爱系|カワイイ|キュート
        成熟系|大人の女性|大人系
        冷艳|クール
        温柔|優しい|優しさ
        害羞|恥ずかしがり屋
        傲慢|高飛車
        强势|強気
        年长|年上
        年下|年下男性
        年龄差|年の差|年齢差
        男性向|男性向け
        女性向|女性向け
        情侣向|カップル向け
        恋爱|恋|恋愛もの
        拥抱|抱擁|ハグ
        约会情境|デートもの
        耳语|ささやき|囁き
        秘密|内緒
        隐瞒身份|顔隠し|顔出しNG
        大集合|大集結
        精选|厳選|傑作選|セレクション
        排行榜|ランキング
        其他题材|その他ジャンル
        未设置|未設定|未登録|未指定
        未知|不明|Unknown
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
        guard !normalized.isEmpty, normalized.count <= 160 else { return raw }
        // Preserve unknown components rather than sending private labels to a cloud translator.
        let parts = normalized.split(omittingEmptySubsequences: false) { "・/、,×&+｜|".contains($0) }
        guard parts.count > 1 else { return component(normalized) ?? raw }
        let localized = parts.compactMap { component(key(String($0))) }
        return localized.count == parts.count ? localized.joined(separator: " · ") : raw
    }

    private static func component(_ part: String) -> String? {
        if let exact = vocabulary[part] { return exact }
        if part.hasSuffix("カップ"), part.count == 4, let letter = part.first, letter.isASCII && letter.isLetter {
            return String(letter).uppercased() + "罩杯"
        }
        let digits = part.prefix { $0.isASCII && $0.isNumber }
        if let n = Int(digits), n > 0, n <= 10000 {
            switch part.dropFirst(digits.count) {
            case "時間以上": return "\(n) 小时以上"
            case "時間": return "\(n) 小时"
            case "分以上": return "\(n) 分钟以上"
            case "分未満": return "不足 \(n) 分钟"
            case "分": return "\(n) 分钟"
            case "年代": return "\(n) 年代"
            case "代": return "\(n) 岁段"
            case "歳": return "\(n) 岁"
            case "人", "人出演": return "\(n) 人"
            case "本収録": return "收录 \(n) 部"
            case "作品": return "\(n) 部作品"
            case "話": return "\(n) 集"
            case "本": return "\(n) 部"
            default: break
            }
        }
        for (suffix, zh) in [("シリーズ", "系列"), ("総集編", "合集"), ("特集", "专题"),
                             ("作品", "作品"), ("もの", "题材"), ("モノ", "题材"), ("系", "类"),
                             ("動画", "视频"), ("編", "篇"), ("限定", "限定"), ("向け", "向")] {
            if part.hasSuffix(suffix), let base = vocabulary[key(String(part.dropLast(suffix.count)))] {
                return base + zh
            }
        }
        for (prefix, zh) in [("人気", "人气"), ("完全", "完整"), ("超", "超"), ("初", "首次"),
                             ("新作", "最新"), ("厳選", "精选"), ("高画質", "高清")] {
            if part.hasPrefix(prefix), let base = vocabulary[key(String(part.dropFirst(prefix.count)))] {
                return zh + base
            }
        }
        return nil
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
