#!/usr/bin/env python3
"""CJK glyph-table generator for NiubeeGame (writes runtime/font_cjk_data.blood).

REGENERATION COMMAND (from the repo root; bundled Python with Pillow 12.3.0):

    /Users/lan/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/bin/python3 \\
        scripts/gen-cjk-font.py --limit 1000

Optional flags (defaults shown):

    --font PATH        /System/Library/Fonts/STHeiti Medium.ttc
    --face-index N     1          (0 = 'Heiti TC', 1 = 'Heiti SC' - Simplified
                                   face; the subset is Simplified-first)
    --size N           16         (LOCKED to 16 in v1 - font_cjk.blood
                                   hardcodes the cell geometry; see below)
    --threshold N      128        (8-bit luminance >= threshold -> ink bit)
    --limit N          1000       (how many ranked hanzi to embed; max 7422)
    --out PATH         runtime/font_cjk_data.blood

GLYPH ENCODING (mirrors runtime/font.blood's 5x7 conventions, widened):
  - Cell: 16x16 (at --size 16), one glyph per cell, em-box placement taken
    from the font itself (drawn at canvas origin; consistent across glyphs).
  - Binarization: grayscale pixel value >= threshold (default 128, the 8-bit
    midpoint) becomes an ink bit. NO antialiasing survives: the renderers
    (font_emit quads / fb_set_pixel blocks) are 1-bit per font pixel by
    construction, so a coverage-weighted encoding would have no consumer.
    Antialiased support is a documented additive extension (alpha-capable
    draw path), not a table-format change.
  - Bit layout: row 0 = TOP; within a row, bit 15 = LEFTMOST column (col 0),
    bit 0 = rightmost (col 15) - the font.blood "bit W-1 = left" convention.
  - Table layout: CJK_ROWS is row-major with 16 rows per glyph, indexed
    glyph*16 + row; CJK_CPS[i] is the codepoint of glyph i, strictly
    ascending (the binary-search contract of font_cjk_index).

SUBSET (default --limit 1000 + a fixed punctuation supplement):
  1. The top-N most frequent Simplified Chinese hanzi, ranked by the
     "六億知乎語料通規漢字字頻表" (Zhihu-answers corpus, ~600M characters,
     filtered to the PRC 通用规范汉字表, frequency-descending; Apache-2.0):
     https://github.com/forfudan/chinese-characters-frequency
     file tables/六億知乎語料通規漢字字頻表.csv, retrieved 2026-12-31.
     The full ranked list (7422 hanzi) is embedded below in rank order; the
     source table's single non-han artifact ('#' at source rank 7090) was
     dropped when embedding. Coverage of character TOKENS in that corpus
     (cumulative frequency at the cut):
         top-500  80.04%   top-1000  91.62%   top-1500  96.04%
         top-2000 98.13%   top-2500  99.12%   top-3000  99.58%
         top-3500 99.80%
     Rationale for the 1000 default: the task brief's sweet spot - ~92% token
     coverage for ~1017 glyphs (~163 KB of generated source), versus ~500 KB
     at the 3500-char level. Extensibility: re-run with --limit 2500/3500
     (no code change; the ranked list is embedded), or swap the embedded list
     for another ranked source (e.g. GB2312-80 level-1, derivable from the
     gb2312 codec without any external list).
  2. A fixed 17-glyph CJK punctuation supplement (see PUNCTUATION below):
     the source frequency table is hanzi-only, and complete sentences need
     ，。！？ etc. These are NOT frequency-derived; they are the common
     punctuation set of modern Chinese prose (cf. GB/T 15834-2011
     《标点符号用法》). Extend via the same list + regenerate.
  Dispatch precedence note: font_cjk_emit tries the Latin-1 5x7 path FIRST,
  so a codepoint present in BOTH tables (none today: U+00B7 is deliberately
  kept out of the supplement because font.blood already covers it) resolves
  to the 5x7 glyph.

FONT SOURCE + LICENSING NOTE:
  /System/Library/Fonts/STHeiti Medium.ttc is Apple-proprietary. The emitted
  bitmap DATA is derived from it; keep redistribution of the generated table
  within whatever licensing terms apply to that font on your target platform.
  For open redistribution, regenerate against an OFT/Apache font instead -
  e.g. Noto Sans CJK SC / Source Han Sans (--font /path/to/NotoSansCJKsc-
  Regular.otf --face-index 0) - the generator accepts any TTF/TTC/OTF and the
  table format is font-independent. The committed default follows the task
  brief's verified macOS font.

DETERMINISM: rendering is a pure function of (font, face, size, threshold,
subset); the emitted file carries no timestamp, so regenerating with identical
inputs yields a byte-identical file. Self-checks run on every generation:
codepoints strictly ascending and unique, BMP-only and surrogate-free,
double-render identity, plus informational reports of empty glyphs and
glyphs whose ink touches the cell border.
"""

import argparse
import os
import sys

try:
    from PIL import Image, ImageDraw, ImageFont
except ImportError:
    sys.stderr.write("Pillow is required; run with the bundled Python:\n"
                     "  /Users/lan/.dsh/dsh-runtimes/dsh-primary-runtime/"
                     "dependencies/python/bin/python3 scripts/gen-cjk-font.py\n")
    sys.exit(2)

# ---------------------------------------------------------------------------
# Frequency-ranked hanzi, ranks 1..7422, frequency-DESCENDING.
# Provenance: "六億知乎語料通規漢字字頻表" (Zhihu-answers corpus, ~600M chars,
# filtered to the PRC 通用规范汉字表), Apache-2.0,
# https://github.com/forfudan/chinese-characters-frequency
# (tables/六億知乎語料通規漢字字頻表.csv), retrieved 2026-12-31.
# Order preserved exactly from the source; the source's single non-han
# artifact ('#') was dropped. 64 chars per line for reviewability.
# ---------------------------------------------------------------------------
RANKED_HAN = [
    "的是一不我有个这人在了就你大要以来为上都时也到说自能没可看很会他么多和好学还中对得后过们那生国出下然家年如小问想本但而用最去于所"
    "实子己现天里之什发经只分比其前面当开主因成种作地方心点觉做些真果着高回答无知事题同理道定感样被女几情意业起从老行别给两手体三更工"
    "关文常法第正她公者动打性相身全直机候力把次太美部明间重电让先内外长应度男新再喜或每数爱基友认进考原完少并日接合加解结等二已非特话"
    "欢又论社吃东提名通算才信平十怎代该水跟单表区各教入与目反需较活位头见产且买像西至网类朋世量放何系找始车写化科期专影场首品师总计物"
    "变选受语民程资白难带件图利记思听清书制观越口门视此路确价安气孩简保强习游交玩边市神眼流设建校走月谢容金格使任必微四读刚界钱死风今"
    "儿妈推处战请收哪百海万及管它质整张拿医历便干试司传技北某英级哈马字片求色导识由花向包黑差注服根术台评线音讲政式深毕条运半持近光商"
    "照转指乐早快复五空员精虽段改易义望装案据够统决立般房拉住周初亲言标概演斯叫往存将满准节告研超联普绝球军优角除离城南证错句形远随功"
    "许务费达画却另故广造脑具德戏王调底值低希晚热参极未众失即规轻母院华队报权适班备连客剧声仅细帮排山站背模取况户验乎领谁宝治型红似父"
    "效支留谈投火星换尔终甚步足博楼消显士象跑爸拍配怕展笑命假养引补千课曾际靠号史群病否穿歌独妹食态职断创致办慢究古版竟共择遇切维修粉"
    "克突例续属速八压奇器哥岁环组练集诉按脸则充兴挺啊衣左团愿议卖坐肯京搞源皮懂双飞饭睡层牛婚词翻杀争尽肉艺洗米济素率族害软护依称毛室"
    "互育青元印讨布汉味官店营智血阿严卡待久倒巴恋追念黄居逼负约聊香预送伤块息境板项举票状围掉响罗狗份控示林圈六套夜列限编查酒啥油笔牌"
    "供须土武敢朝偏顺赛破坚销亚料企落律景纯喝奶努缺赞温姐短助恶荐丝承贴熟苦李谓篇增健防局击冷刻免七构爷异款药材吸富永测吧获势激省责虑"
    "频享阶欧码继招略抱股置私既划升唱铁福鸡端阳姑介江硬怀付冲痛州混积刷暴幸龙止货操纪括银志录韩春爆趣菜麻帝键波夫紧核迷右云减典善警章"
    "触停判默益钟疑娘财弟旅跳训曲兰梦尤苏购猫占盘灵木良借述邀忘估亮石乱农误范秀蛋偶颜担怪密贵唯坏惊忍脚索遍闻搜尼斗归移佛础若陆府党弹"
    "静播险床恐序析输批杂退九辑融顶舍洲牙庭漫镜耳辈浪载港肤鲜察架描礼脱顾豆偷均含赚释鱼午攻腿纸兵楚卫域村夏阅河采松婆稳毒骂街犯暗吐宣"
    "折派余降针检弃策湾藏摄避惯园野挑呵络伙媒嘴培临餐哭魔座附傻守宗骨刘淘弱巨尊航抗竞毫伴轮搭虚距挂威射割救著康隔露执莫您困宿审拥草醒"
    "陈沉译令封奥沙绩零骗透忽售抽累胜皇舒季败赶漂冰散刺刀盖抓纳厂渐劳旁残旧肌弄堂急彩阴逻欲掌绿圣丽雷隐申签胡符末烧吹呼稍疗馆狂链川托"
    "屏貌悲雪孤穷奖堆罪碰烈桌租休童症俩遗淡尝巧杨固茶陪诗危仍幕舞雄蓝龄忆握泡摸洋织胸甲忙萌雨酸鞋叔炸绍剩迎顿副兄拼妆丰禁帅槽烦腾喷烟"
    "骑岛蒙革协湖寻君宜抢额胖枪闹摆伦伊昨冬幻监插鬼删粗雅勇诸俗饮涉灯敏委凡田厌束妇苹综侵患拒聚登祖诚授施阵吉厉树探税途凭尾疼损厚尚净"
    "逐钢闲肥截页拜扯匿亿坑丢汽宁玉孙荣唐替库恰鼓详俄缘坦震屁征乡仔耐摩圆潜磨睛筑纠炮戴闭炒迫杯辛锅卷拖染废烂霸旦秒懒墙幼献倾猪寒伟猜"
    "逃灭蛮怒鼻敌暖抑瓶鲁询惜诺启叶档宽泪币嫌延丑卧搬丁恩甜侧塞妻姓冠伯柔潮佳夸抄瘦宫宇箱汇庆呆汤贝聪敬窗腰豪杰秋辣冒秘迪亡繁洁奋萨壁"
    "沟瞬疯泰糖剑亦哲裤绪撕滑仿麦央欺暂账抛辩访爽薪挥徒琴扎渣赵滚吵兼违羊郁咖缩乏摇彻齐恨旗脏棒塔驾赢悉穆抵糊硕熊吴袋县液洞炼迅吓邮喊"
    "奏啦篮森朗衡谱镇咱酷脂妙碎焦剪盗姨蜜讯虎缓扣仙姿辅船欣洛垃闪犹娱矛孕灰横宋耗歧尖颗疾赏彼扫郭毁嘲爹填盛奔障谷咨挣伪铺植逛辆浅魅逆"
    "爬屋润殊峰薄届拟涨擦跨锁贷厅仰尴陷姆瞎拔袭浮辞祝乳允递撞册扩玛阻梅瓜浓孔珍挖订晒锻励澳湿惨乘滴遭尿咬添啪幅刑泛贫曼督鸟扔鉴撒饰珠"
    "勤肚罢扬暑踏艾腹岗撑污循乌胎拆映怨柜凉帖塑仁胆菲桥嫁腐戒瑞夹盟躺醉厨陌嘛晨劝皆鹿莱框械勒梁籍厕纷涂忠奈赖宠羞呢伸裁轨仪肩劲侠凌粹"
    "甘纹糟妥崩舰丹趋悟痘魂秦墨烤碗诊愤膜拳迟凑予绕鼠傲谋夺胞番悠稀啡牵朱乔酱逗乃津紫绘倍弯崇旋晓池娃玻壮尸慕挤储迹嘉坛狼姻兔泥慎饱泻"
    "兽胶凯圾裂盾熬亏漏虫抬吊扰荒尺郑眉徐聘饿纵佩猎斤戚怖盈闺览讽席钻鄙癌庸悔宾胃寝慰砸扮驱渠曹脆氛宙寄煮赋脉裸咋抖勾荷氧氏杜盒摘幽狠"
    "汗挡圳敲径梯肠覆妖盆炎眠贪扭寸泽恢抹帽丧宅屈踩脾璃燃辨虐邪棋蠢庄姥贡劣邻凤滋呀促赔卓井债歪盲仇奉骚朵欠砖绑卑瓣疆奸谨锤翼飘饼躲坡"
    "践粘猛锋耀贸忧窝哎衰桃娇裙摔剂寿返甩捷诞浙炫踢榜稿耍摊羽腔赌罚沿堪羡丈杭艳惠辱哦喂尬磁齿串函愚谅埋跌奴荡臭殖宏扑遥闷耻跪栏贼券跃"
    "伏恒粮援舌岸掏寂碍忌乖赤勉糕瓦愉擅肃泄郎娜扶仓玄渴艰浏掩屎屠傅叙唇雾杆媳叹悬砍颠捧猴盐遮趁惑怜菌泳迁箭匹萝邦催灾谣诱畅隆粒卸慧尘"
    "吗浑捡惧俱凶驶叠壳贯泉肿勿葩吾狱茫炉矫愈澡衬蒸役撸蹲浩遵黎挨臣舅堵詹淫桶奢侣廉涯卵溜吻腻灌葡歉赫晋垫誉懵霍舆御颇汪洪矿纽嘿携悦喵"
    "埃谦轰拾苍振肝邓疲娶牺叛伍贬召燕晰晶涵淋膝缝渡撩弥逊莉冻悄痴朴竹鸭蒋鸣孝呈骄昏贾蛇耶肺慈盯昆偿妄纲董斥疫契垂葛凝颈辉魏狐巾棉汁剥"
    "乙址椅筹洒措俊莲臂贤嗯牲蹭堡妨拓脖婴滤哀缠哄晕疏柯惹贱弗溃柱叉憋豫扇厦萄蒂桑沈迈夕锦煎雕捐浴蟹巅袖沾寺蜂腊笼泼芝轴柴矩牢姜庞侯睁"
    "岳驳揭晃逢嘻驻攒捕拨戳祸肪挽吞勃恭陶粤披矮扒毅犬愧钓椒罐抚墓撤狭削斜唤烫於蔡柏漠碑阔柳弦晗昂痕虾沃捏刮丫劫曝瑟牧肾囊绵谐袁咸敦衷"
    "仗卢碧捉咳咪啤刊贩芯杠丸枯儒巡槛哇旺舔樱僧趴铜碳昧瓷蔽肢岩掘琐帐躁匆筋萧胁袜弊拦纤衍梳押铃膏僵霜腺棍卜椎塌煤苗昌驰狮刹拐芬孟螺帕"
    "吼鹅揣枝辐憾蔬嫉玫厘爵浸畏拯剖捂蹦岂笨斑衫侮祭徽歹韦佬恼耽筛膀氓冯瑜滥禅栗蹈肆菩稚梗罩慌辽饥涌廷嫩锐侃肖藤枕愁泌芳寡薇诈绳裔崛沦"
    "瞧佐惩黛莎钥叨枚雇斩辜堕韵桂翘侦挫宪瘾陵哒妮鼎寨捞侈薛菊碾翔裹兮遂暧寞鸿霉蕾脊卦擎窃慨闯誓葱阐嗓靖宵蓄谎歇舟缴夷祥巫扛绒沫骤搅赠"
    "仲拌晴吕滨熙猥伐噪俺崔龟伞趟蚊弓愣痒兜燥胀踪爪纱玲溢妒逸敷垄匪蓉喻扁噩涩戈钉兹瑰茨琢裕诡酬芒馈茄陀秩瘤屑漆譬浦郊攀葬汰怼逝溶庙雀"
    "隶搏厢署颖磕婊丘辟陕伽臀湘凰抠兑哼劈潘撼姚罕筒蝶俯寓挪膨锡胳宰拘啃姬咒淀媚虹巷滩亭砂渊赴哑鹰丛渲曰菇阁竖乞饺甄苟凸硅屡栋渔梨蒜醋"
    "冤幂揉婉彭募怂颤履赘掰蜡稻黏喉呜哗铅灿沸畜贺冥坠乒坊剃潇昭橙勺浆咽芦馒渗嚷哔韧摧搓盼涛轩岭驴腕耕蜀沪匙匀揍喘壶澄嗨掐烘薯猩廊窄筷"
    "殿匠嚼遣嘤蚁妃嫖橡耿煽拎寥鸦恕琳惶皂恍奕皱倡谊翅膊鞭辰蛤乾陋捅颁泊铭佣讶榨碌凳蚂宴掀酿淮霾橘艇畸瞒舱芙艘傍坞腥苛蓬瞄妞蛙莓捣滞嘘"
    "嘟旨钦豹糙杉唧缸淹贞浇唠瑕刃荆嵌粥炖坎诵霞拽氢飙芭煌酵吟穴撇咧吨驼猿捆彦茅妓懦蝙辖蛛鹏睫顽钩沧溪峡缅熏烹惭狸帆嫂帘勋髓谴恳梵翠拙"
    "鞠嚣塘棵谭祈讪榴翰啧坟棚瞪氨碟坨瘫咕蝠搁嗷乓绅僚挠鹤笛叮衔蝴谬乍卿粪饶喇枉哨颂倦阀弈魄溺巢毋斧匈酥呐翁赐睹柠溯绎霆怡杏雌咯啰瞅蘑"
    "窥撰蝇枣暮垮崎磊凄粑馨琪竭蜘犀漱兢疤蕴兆涡揪癖冈卤倚惟剔肛挚袍汕熄煲掺芽饲甸珊伺壤拧僻铲钞嘱嗦殷渺炭绣哺侍醇琼昔敛窦秃婷帧蕉仆隙"
    "躯栈稣仑谜掠崖凹沐倘泣哟诠戾铝琅逮讼囚硫萎矢赎侄郡遛煞秉柄轿馅叽惰蔑毙碱弧呕殴悍诛丙迭絮肋棕弘窍拢豁诀抒烛檬逍靴搂剁淇奠绞丐荧巩"
    "菠栽嬛蝎汝茂亨敞吁揽噜涕眯疮嘎睿拇鲍麟哆襄喧唾祛刁俘羁臆葫颓锈懈禽澜鲸棱柿桐菱彪恤焰钮咔踹钙毯匮胺嗅褒绰祁瞳椰缚魁橄讳狄涅怯糯斋"
    "绊梭狙楷淳辄憧莹噱迦拷肘厥晦坤佑靡俭朕徘鸽屯淑晾榄桩莆靶诅刨滔唬孰旬嵩腌隋唉漓驭锥焚枢蹄稽呦熔蟑盔厮阉暇旷抨骼垒谍叼淆畴闽螂钗腮"
    "渤枫婶哩纺喀卒豚锯橱纬孜墅嗜蜗瑶雯邱趾彬莞棺祷竿铸咚磅虔楠靓朽蝉焊狡隧啸彰灸饪诟坂拱摹绷吱螃骏疚隘仕驯甫迄眨妾赁灼亩藩诋悖癫辗凛"
    "茎咏浊褪圭嬉蚕惺蔓雏韬雍樊肮氪讹嗑亵逾惫杖嚎凿谩埔疙琊窜浒蘸雁叭蚀痞韭廓俏慑猝扳宛玺尹鲨筝蹬澎醛哮撮篡辫株灶旭厄潭倪侥荤扼耸诧佼"
    "栖踝朦霓瞻觅缀倩骁焙貂缕骆斌仨吝秤莽惮焕羯棠沛惕捍栓翩匡憎巍窒葵嗤焖沮呻汹昼妍哉诩藻崽眷亢诫氯躬芥悚惋颊坪倔聂岔坝酶秽掷庇芸萍麒"
    "庚贿冗荔氮嫣辍矜憬屉矶囤聋痰慷颌惚侬酌勘绯娼绽啼阎昵忐镀胚轼侨挟邋盏噢歼砌俞钠翡抉篷阪孽鳖喱沥胰冕鳞牟硝棘牡痹拂濒胧窟沌疹吭冶焉"
    "嗽旱嗡紊芹颅汶庐阑咆闸禄唏怠蒲茬酮苯呃憨朔鲤呗璋楞溅黯眶烙屿虞豌寇彤惦裆衅洽悯钝嘶琉麽脐捋蛾缔酪绸斐痔澈唔禧亥呛丞砰笃粽攘涮咀噗"
    "肇龈坷摁婪痊斟穗悼娓芷睾邹袱柚荀锂薰襟郝冉柬鳄狩陨虏苑馋咙汀廖窘腋磷擒奎犊茉籽烯镖胯酋褶甭皓嘀晏跋嗣桓渝椭帜湛萃疵堤梧颐荟峻惬缪"
    "釜昊簧濡榻哧鸳彷孵笋岚壕剿咩琦脓稠笙垢淤鑫膳鬓烊拗邵吏徊拣幌檀恬噬跤檐懿敖荫跆尧遏潦桔芋闵阮咐霖寅茸泵苔蜕咎瞩舶聆庶漾懊缉箍遁嘈"
    "镶皈拭殆夭阱锣眸蔚栅媲瀑戮禹璐骇嗖绮凋殉冀涤祯馍枭妊幺龚壹茜畔膛窑蟆枷喃掂娅炙馄筐糜芜祀恃腼蛊嘚忏瘟绚沁玮釉戛腆茵藕級钳洱伶骷鹦"
    "怦缆沽娴猖宦媛萤喳芈腱尉瓢弩峨鞍宕绛瞥眩邂嫡婿曦藉弛铂汲氟兀佟痤陛忑慵霹粟缥瘩辕琵嗔钛湃槟髦睦俨莺酝烁拴拈倭琶珀鱿咦铠谤穹诽恿褐"
    "禀喋怅酣珑逞缭疡蔻颧腑崭泸锵谙泯忒熵淌赡杞舜鸯鄂呱臃傀礁龌滕卯镑睑骰咄渍蹋皿陡酗赦瘸螳仄甥迂烨娥俑薏裴遢炽恪漩蜷荼箫洼蒿娠撬桨溥"
    "黍扪捶戎喔奄姊伎祎恺茧梢褂瑾迢寐蔷垣袒庵瀚讥诏暨妩沼槿墟枸冢髅缈诣脯沓惆钵钧噼禾噎徙膺篆擂驹镁嗒婧阈迥哏扉浣姗盎撅茹渭丕炊阜痣钾"
    "摒酯樟酰筱纶瘪痪氰绫蔼匕痉鸥珂羹侏匣篱瞌谔铮髋雳吆椿梓矣霄瑚蹿镰赃锄衩帷邢舵戊苇墩稼俐韶蛀蠕蜻渎蹊晖泱鹊胱桀纣陇诬崴羲昕殡撂辙瞰"
    "嗲莠碉碘攥鸠戟娩羚憔藐鹉吒嗝轶糗蚝噔烩轧赣缜敝滇湄祺缤掖蹩燎骸诃坍羔谑簇沂嚓璀琥奘彝皖榆膈邑铛涟邃蔗抡哽蝗荚蹂粱蛆逅拮猕醍蟾瞟孢"
    "鳗啬衙咣捎烷靳漉腩摞娟濑彗蕃喽屹祠肱悸蚯瘴槃噶呸镯簸啕爻呲炕玷璧弑垠曙遐轲醐喆抿炬锢棣臊峙烽偕狈宥暄萦茴裘螨叩痫札妲垦鞑颦谛枇犁"
    "幢睽嚏醺馥唆町踌睐辘壬槐龋驿炳竺熨毗暹锌簿峥贻裳赂皎谥邯熠羌惘鼬龊谄纨祟饨吮俪猾胭耦擀腓泷奚幡炅迸踮馏鳌铐绥胥萱吠眺裱胤徕汐粕撵"
    "剽儡嬴杷挎闰笠曳跻捺罔褚狰谚黝捻卉蜥徨珞柑遑猬璨胫菁鬟砒璞酚寰锚痿皙籁叱跺搔蹴偌搪殃娲骛饕蝌饵榔褥躇訇亘帚坯疟袄愕咻昙蚓珅岐楂唰"
    "湮啄鞅旮咿惴瘠蜓俾漳搀栩挛孺鸵苓彧殇蹉嬷糅阙胛戌忿佰娄谌岌挝偎蚤讷蚌汾堰熹孚汞琛麾麓闫挞砺谏蟠栀佯泾鞘踞砥蜈跷岱曜恣璇臻阂飒荨岑"
    "骡蕊蛰芮簪糠炯袤玥囔黔蹶忡蟒疱獒羿鹃薅攸眈纫嫦哐骜钰诙袅镐篓颚磋砚癞掳扈郜箔骶酉渚腚纰臼瞭躏埠廿睬渥鳝罹稷孑怔髂潍疣麝唑肽顷榕夯"
    "掇觊肴婢骋瑛毂淞娆烬耘鲫搐霎咤囿嗟绡姣髌隅竣毓癸踵倜雎淼郸箴焗狞蓦涎舀咫啵冽谧炀蛳孱旯魇榷峭荞羟刍煜崂瞠鲲琏鼾嘣逵裨焯杵窖礴苷豉"
    "啾馊蔺谆蜚窈隽捯吩蝼涝苞晤铆缄纂潢痧绔掣蚪徵剌叵夙踊玖塾俚飓叟鹌踱卞瑙饬觎偃悴脍阖昱缎婕戍啫娑秧涣毡桎犷楔诨巳磐龅樵噌诘蛔聒硌铀"
    "臧蚣镊铬湍榈拄虱嫔潸佗贮斓淅锰铢翟瘙诌剐蛐珉餮罂绢镂缇蛟佚缰痂芃嚯帛溉犄晁铉眦蹑莘蹒踉樽蔫菅痨瀛遴氦攫潺亟骥瞿禺癣刽怆跶悻诲衲杳"
    "耷湫秸囫愫弼揶歆茁谕铿隼翱桧瘀髯隍涓恻囵轱镣茱泗蜴篝榛铎吖鹭洙珈贰嘞鞣遨犒炜梆桦玟鹑忱谟嘬潼砧窕讴匍鳍羸茗碴驮膑俳劾砝镭豺嵇镍搡"
    "唢艮旌咂耙蜍飕蓑佃堑蛎煸壑镕霰谀鲱昀睨鹫秆跄饷麋鸾峪淄罄瘢婺舷虬魑蚩聿昴汴琰肄箩抻斡藿濮跎麸鳕皑晟盂膻揄蚱恁榫绉簌赳傥涧铤荏匐荃"
    "洵湉伫锲桢擤呷跚箕葆魍笺趸跖腭颞鲈鹜蜿赅淬铰罡沱忪泞侗觑祐缨撺鸩庾晌矬戬嘌鲠蠡硼鳅犸鸢啜芍僭庖褴匝钨蜒揩饽骊煦筠槌佝瞑捭藓匾蕙浚"
    "掸檄襁颉砷啮旻齁筵贲闾蹙苻惇瘁噫俸牍啖孪佻蜉傣漪莴憩硒儆蓓牦茕氤霏癜靥茯宸睥祚栾姝獠祇娈鸨蓟稹郅泫窿獗啷呤霁锺髻疝邺锉黠鹘狍褓榭"
    "燮矗狒廪浃滓涸懑盹谶偻馕搽跛钣玑敕侩靼颍赊砾雉溏厝橇膘皋泓睢殄鲛佘畿珐碜镳偈盅窸涿荠蟋俎铳瓮郫寮弋驸砭钏觥欸衢赈鏖醚衮疸鬣骈昇锹"
    "殓飨呓囱岷徜幄邸陲袈缮翌钴垛蜃漕菏溟烃阡芡钊岖倏叁幔粼圃筏觞谪澍窣侑鹄祗嵘噤糍诿峦孬觐竽垩氲笆奂碇舐霭芊锏黜忤炝兖狷藜嵋蜇浜锃濠"
    "溴殚鹧怏葭咛翎褛擞蜊斛苣滂甬沅吡愎獭柒笞谲讧蛹牯婀邈襦黩嶙鬃忖趵尻痱龇瑁癔鄱锭嘹犟婵揖瓯喙瘘鲑谡沏滟嘭琨缱胄铱酊鸪踽焘桅堇臾骺粲"
    "祉翦豢瘆诂蒹枳腴佞馗楣芪颔铣梏魉媾酩郃翊轭埼旖髡桉玳赝笈莅鼹燧鳃恸汛蝈瓒耆泠骞窠煨蕨卟夔沆氙耄帼恙锆腘挈徉陂誊氐夥鹈殒埂肓谒鲷磡"
    "锱聩珩滁祢杼掮阆馁伢墉貔晔弭醪濯睚噻睇洇衾稔绦赓绾菀蟀浔喏雹黢刎缢裟佤袂仃邕荻羧囡怵苜锟岿剜哞泔瓴舛宓螯郴粿胴侘悱瓤掬泮毽汜桡痢"
    "遒仞湎戕巽啐镫繇怄鲇鹗踟獾覃绀涪鹂镌摈叻珺汩忻岫佶邬缦麂甾稗岘驷鲅簋骐喑纾迩栉斫囹愠饯骠萋瑄撷粳醴谗缛镉龛猢淖伉淝颛鹳铡蠹鳜嵊啉"
    "橹徇娉怛垭萼衽澹纭骧徭螈钜郦噙涠诳枞挲炆盥铄椟嗪缙赧啶牒蘼銮鎏灞炷玹叕妪熘弁鄢苒寤灏獐呋菡蒯酐狲苋膦鲢哙鲟裾唳耋汨懋隈矾焱铵蛭鹕"
    "醅潋蝣旸舂峋荥翳乜噘豇祆蚍濂琬樯旎卅嗳钡箸蓿颏忝璟僖喟垚锒崮邝锷芫绻姒哂湟俟猷汆珲歙秣韪赟阚镚讣瀣鲵窨饴砣诹笳茼谯蘅蝰洄稞绺尕遽"
    "矍貅吲猹钺槊铨镲痍鳏筚儋蛞碣侪桁妁耨褙铩萘哝沣榉峒蜢聱疽龃忾讦珏砟辎蜱祜傕涔苕仟爰菖杈纥殍疥笏疖狎喹姹绶孳箪钼鬻嗬楹骅蓼筮瓠靛愍"
    "璜顼棹檎诰狺鹞亳钿薮猗钯氘垵楦氚蹇嫪溧屐荸璎戡孀荇琮蹰钎臬诤啻勖鄞趔姘镛曷凇槁崆揆葳颀牝瑷葚滦桠枰恹钚殁莒孛哌迤蛄坳腈瑭莳豕埙闱"
    "聃颢诓蓖珪漯萸煊炔潴擘虢悌昶鹮扦郢俅籼箓倌诒痼艋菟鲣犰酞倨煅舸楸猞椴烀酢赭澧掴椽髀鳟嘧瘊嵬哚铊舫氩揠垓潞莜薹刈蛏蚜鸱砼耵蹚冼縻唁"
    "坩阇擢脲玠毐阕阄犍悭郗阗俶珥皲萜僮轸鲧馐毳豸鼋鲮芾崧甯恫滢闳禛邶篦逡跬荪驽廋柘栎傩粢嗫隗胍厩痈妣篁虻盱澶蚬勐鼯邳茭缟屙箜莪妯垆阋"
    "沤笄菽纮焓苡抟韫貘脘嶷掼螅嬗锑醌娣蕖氡椁莼贽瞋圄骓劭抔隰邙铪臜畲铍郓樨笤蒟晞粝穰癀苎铯泅笫镬犇楫鲎甑蒽骢髁潟碚晷矞艏篾辇孓撄郯彘"
    "圩馔簟蕞柩蒺喾枥陟蝮逖镗釐迨橼柞媞葺倬趿胗侉忸貉脩翕圻龢钒刿锗岬荽蹼崤蝤秾嚅綦凫瓞腧聍镠玘腠樾闩倥鸮伥圜眙戗挹乩鲀渌僳佥鲳蕤芩埗"
    "樘槲浥饸仝獬涐恽娌嗞皴堃唷翀壅苌磬藁砀珰硁雒鳉蝓舢瑗桷逶罅搴旃淦狳趺瞽糨肼秭鲔杓浐曌锴帏邰篌殳胪邛鲞蝾轫歃鸷螭訾怙砗禳妤骟恚苄箧"
    "镓苾衿沭祕菰坻燊戆勰燚绌曩讫欹醮阊仵齑洹鹬搋猁傈蠊罴霈嵯爨咝妫彳碛耒庑俣胼镝楪胝鳙艄兕烜唛邨蓁茆埚鸸蟥悝蕲媪槎柰淙馑螟龉纡阏乂垕"
    "鬲髭痦枋郤篙鲥馓疴鼐鳎辔捩篑怩蚺沔蚰辋帙逋棂襜謇薜虺膂蒻颟铋黻讵虓纛檗橐蟪碓趄邡糁鼩萩郧燔笥洺渑秕唵谵嫚檫镧樗逯蚧鸫鳐鄯蓍卮雠溷"
    "暌赑曈爿峤蚶洮嵛羰璘涞囟亓暝肟帑闼蒐薨蕈锨蛩拊焐詈徂鹩哓黥铧猡菘畀畦劼箬呔塬鹋珙逑媸婳埵缶棨槭烝螽磲潲糌秫赍鲭杲掾馃蕻诔菂蹀罘褡"
    "铟嶂缬狻眇氅婠渟洎甪闿蛉缁莨祼氖荜跹芎殛柊黟縠陉鳇畈蚴冏偾酆踯缯谖昺怿亍桴榧躞茔髫姮峁薤锔愆郾钕洌遄缃椹滘箐褰畹澪毖溱顸梃竦攮骖"
    "襞苁帔溽巯蛲荑楝殂氾锶钽毌貊苫锕烔钹褫饹橛嘁昉豨盍鼙郏柝彀笕鳔逦溘脔栊捌茛铒昳忉袪旒庠跏邾裢埭嫘孖璩靺亶隹骘餍躅疳嵴恂蚨磔啭芗倓"
    "钤幞搦旄猱魃蛸檩铗迳谝涑铷摽辂奁筅蓊谮萁菔牖刬舾鼍棰骝朐矸缣芘窅缂楯偲猇螫戢蒡鬘埕驺蝽縢璈熜蝲琇蠖芨疠鋆妗鳊绨豳圪怍铙鲂锝跗铖剡"
    "徼鸬筲荦鲩峄畋赉飏嗾鏊筼蠲邗奭硪匏剋镒缳蔹茑搠疍栳鹚酡跣庥墀榖蘖颙瘿凼菪鲦罽悒姽蛴砵缫屃璁蠓祧椋跐搛仡蒌燹洧蘧獴萏跂钋酹玡鸶圉煳"
    "茏丏桕鲽圯甏猊踅喁竑鲋魈溍缗眄旆醢隳弇鄠蜩棻啁疔觳鄣卺诮絜扽俦媵畚辚漭觇芣缵刳嗵囷胠弢绐颡瓿尥唿镞髑芰蜣钪蟊蠃罨劬蜮赀揸笊酽伛僦"
    "筌蹁璠硚埸嶝锛伲咥铌筜瑀卬汊楮雩汧鹖皤欻夤诼跸昝鞨镏玕垴鲻焜蘩佾叆柽怫麹轳圊礌葑黾彖迺黼猃艿坭裰栲艉旰朓堙醯阒尨溆谿堉黧圮钍逄佺"
    "崃觚甡郄瘌姞澌錾邠铑嫫艽柁镔陬麈澂喈鄄瘗珣禊邴钇郇蓣鲊蒗鹡荩绂吽溲仫铫舴锜郿籴畎琲砻酾舳咺锘髎魆篼袢狨疃蓥镋僰湓圬瀼稂鍪翮葸泺癯"
    "慊狯邽谂穑祲辊洸鸲嗉湜埴苴扞舻呖柢鳢籀烺傧濉鲐恓狴褊垡铘鄘亹眭鄜滹芟揿昃鹣愀圹琚谠嬖妘炘嗥邲愦鲼碲摭肫綮瓘滏惛煋爝苠鲆飧髹嫠浠呒"
    "庹砜羑跽嬿钬蛱颎帨螵鹎刖沩欤玢掊骉芼粜嫱蕹屾炻瞢骎杌虮蒴悛杪咍蓐箅犴阍墒陞筇砹梼玦滗珧潆缑觌掎涘乸苧蝥呶枧诜璆愔俜襕湣狁浉岢劓濞"
    "鸺磴苤懔俵耜鳑枹嘏岙觋翛廑岜骀楗觏饧悫爇栝儇祓钆嗄浞畬臑鬯埏鬈庋缊橦锇镡甦蚋胙瞀罍栌衄伧鲕瀹塍诎轾晡钐遘鸰翥钫扺锖罾菹帻砮栴蓠鞫"
    "颃伋鼱鹇赜劢夬萑黉埤篪倞罟纩翚忮皞鸹偬硖尢淯巉饫镴裎绗劁镪叚泚羼垟峣琯羝杻巇坰椤鲺鬏鹾窳憷潾麀鲉鳣鲏眬栟倻趯鳘笮鲚鳀沇坉捽殪滉橞"
    "斝哱螠癃酎螣塱躐酤鲗屣杧笾癍岽郛遹羕缒廛狃檞湲氍屺袷靸戥铈倮鲌暾虿翃茌甍浯艨湔拶龁瘕茳麑憙谰踬墁胬葶陔踦嘡梿璮鳡汔垈霪蠼媄笪猄轵"
    "氕澼玎刭滠暅蔟洴姤圐嚭浼舣泙铏磙骙侂偁洫嫒镆畯堠鹪鹱荬艟扃飔瘐泐钌鞯獯夐怃尜哳蝻惝鳓骃絷飑赪矻埒莩彟矧硐宬龠厣骍吣圌桫嗌蕺鲙榅藠"
    "钭沄婼唼茀蓇颥棪硇耧缧鲘耱鲃堌鱽廨铼廆珦鬒钲骒毹镢棐宄卣悰浈葖轺鸻劄铕鱾菼浍鲒趼裒渫鲡鲴玙鲰忭淏噀堞枘钷缡裈鹀酺鳛鳚茝椪硗檠甓舁"
    "芴浡袆孥柃龆硙熇侔瘰舄渼垸蓰惔辏僇屦柈摛崁绁洿坌籥鋈拃琤鞬鼗碏桯鬷溁铚嶅鲖祾鲝燠枨蟮簰擐燏枵畤伾鲹忞绲岍珽镵鳁桲茚谇傒慬潽媭镃驵"
    "潵脞耰祏酃绖衒鳠踣辿鳈鲾茈馘砉惎暵熛唣鄫雱崞飐嫄汭噂犨噍谳湴楙浬鄑葙铥敔藦繄窭瀍脒椐鸼薷踺贳崚棼桄玚芤谞篯鄚晢氆篥冁姱晙赙榇杕埽"
    "菥酏氇叇幛泖礅徛觜牂娵蜾辒勍轹锎龀嗐煺佽镥洑菝洳铹唪砑镱簠禔伈佁黹镅澉镤瘥哢濩铽蕰舯皭櫆睃掞堍撙簃廙镦嚄甗崄蒉攉衎咴偓堾嵫戽锍垌"
    "坜羖藨岈鲯鞮鲬鲪唝鲿鳂鳒勔麇觫嵖槜獍畛滃埝荭阃崾缐倕裥肸愐敫斠黪钖貆帱裼馇揕镨槠玼葎翙垍螋迕郚鹟漶胨簕锸瓖慥禚匜薳瞍窊侁灈穜醑皛"
    "踔眚嵝昡莙嚆眊鄗詟堽仳皦抃熥柷瘵缌敉锽珵爔牾掭憺躔亸穸髽绱磻簖栻咉訄燋缲崒朏氿胂蒨辀鹆鹁磉昄搌梠簏禘锊酦坼笱鞴莸荄銎玒葜潏偰臌慭"
    "崀曛塄砬阌齉陴嫽硎筢鼒翾糒趱旿嵚堎迓翂悃垲夼琎埯堐岵珢脬艚呣骣椀滪蘘迮笸疰镘蹯芑盦郪绤鹯苈噇珝髃骕揳耪疬擿瑱菉呙酲垞嬬鹢昪螬俙篚"
    "仉滆猰锫厾镮尪檑绹觖雊墣饔鐾霅琡阼晅漦埘槚玭砆勠埇禋嶦襻忳傺辌狝粞舥郐壸奓萚坋饩遆垱俍涴葴锧鼷鞒猯偭眵阘瘼苘酴垿鹠稃腙湑荛瑝醵劂"
    "裛蹽炟莛鼢睄鹔椑鹛颋馌纻蹾锬剀婞橥倧裉禤锩诐玓戋毵耑椠娀榱靿怊螗澭媱慝溻昫靬莰忺歅惙庼溦琭岣棽瑳浟沚沨蜞蟛蒎瘅堼黡崦垧凘凓鸧鹍蹅"
    "莶脎埌蔸祃跱洨昽垤酂摅酅嶒奡疐秬钔哕渰桤栒萹珖墡圫俫祊墼梾糇蹐褯萣恧轪茓箦漷愃楩阽葰弶艅稆剞憭瑅塝锳蔀咡呇咇笯墘虷蓂杩攽瑢鳤蝘铞"
    "茽鸤傃砫瑔漴跞觱骦岞痓漈撖扊镄棬劐橑瀔箨偡浭耇圙嵎婍戤芠鄹糈愭槱痄炱醭绋玃嫕鄀瀵哃鞔仂屼峛嫭脶焞礓琀鬶裣鞲柙漖桊峘匦墚藟晫剟牥锾"
    "匼嶓戭窬洈瑨弆筶榍蛘膙穄稌槔筦弨僔韂魋茺簉栐埪骱焌瑑邘馉饳糵墐睎羓璪浰碹萳褟筘慆筥穟悢蔊禒碃滍虤镎觯萆蕗鼽溇挓耤竫硔耖爟梴瑧冮瘃"
    "璺荖煴辁薸沘冱漻讻喤剕伭摴蒱幖碈廒矼僬赒梣岊锞淠袗荙鞁暲醨鞧盉捃蚆拤澥僎虼窀宧瑆庱芏舲恝溚坫觿贶癿墦弸墈浛霨矰羱爚牻垯豮厍硭"
]
HANZI_RANK_ORDER = "".join(RANKED_HAN)

# Fixed punctuation supplement (NOT frequency-derived; see module docstring).
# (codepoint, name) pairs, listed in no particular order - the generator sorts.
PUNCTUATION = [
    (0x3001, "IDEOGRAPHIC COMMA 、"),
    (0x3002, "IDEOGRAPHIC FULL STOP 。"),
    (0x300A, "LEFT DOUBLE ANGLE BRACKET 《"),
    (0x300B, "RIGHT DOUBLE ANGLE BRACKET 》"),
    (0x2018, "LEFT SINGLE QUOTATION MARK \u2018"),
    (0x2019, "RIGHT SINGLE QUOTATION MARK \u2019"),
    (0x201C, "LEFT DOUBLE QUOTATION MARK \u201c"),
    (0x201D, "RIGHT DOUBLE QUOTATION MARK \u201d"),
    (0x2026, "HORIZONTAL ELLIPSIS …"),
    (0x2014, "EM DASH —"),
    (0xFF01, "FULLWIDTH EXCLAMATION MARK ！"),
    (0xFF08, "FULLWIDTH LEFT PARENTHESIS （"),
    (0xFF09, "FULLWIDTH RIGHT PARENTHESIS ）"),
    (0xFF0C, "FULLWIDTH COMMA ，"),
    (0xFF1A, "FULLWIDTH COLON ："),
    (0xFF1B, "FULLWIDTH SEMICOLON ；"),
    (0xFF1F, "FULLWIDTH QUESTION MARK ？"),
]


def build_subset(limit):
    """Return the sorted (codepoint, kind) subset: top-`limit` ranked hanzi
    plus the punctuation supplement. Fails loudly on any invariant break."""
    if limit < 1 or limit > len(HANZI_RANK_ORDER):
        sys.exit(f"--limit must be 1..{len(HANZI_RANK_ORDER)}, got {limit}")
    hanzi = HANZI_RANK_ORDER[:limit]
    if len(set(hanzi)) != len(hanzi):
        sys.exit("embedded ranked list contains duplicates")
    for ch in hanzi:
        cp = ord(ch)
        if not (0x4E00 <= cp <= 0x9FFF):
            sys.exit(f"ranked list holds non-han U+{cp:04X} at position "
                     f"{hanzi.index(ch)}")
    items = [(ord(ch), "han") for ch in hanzi]
    items += [(cp, "punct") for cp, _name in PUNCTUATION]
    cps = [cp for cp, _k in items]
    if len(set(cps)) != len(cps):
        dupes = sorted({cp for cp in cps if cps.count(cp) > 1})
        sys.exit(f"subset overlap between hanzi and punctuation: "
                 f"{[hex(c) for c in dupes]}")
    items.sort(key=lambda t: t[0])
    return items


def rasterize(font_path, face_index, size, threshold, chars):
    """Render each char into a size x size 'L' image at the canvas origin and
    binarize. Returns {char: [row_bits,...]} with bit (size-1-col) = col."""
    try:
        font = ImageFont.truetype(font_path, size, index=face_index)
    except Exception as exc:  # noqa: BLE001 - report any font-load failure
        sys.exit(f"cannot load font {font_path!r} index {face_index}: {exc}")
    name = font.getname()
    print(f"font: {font_path!r} index {face_index} -> {name}")
    hi = size - 1
    out = {}
    for ch in chars:
        img = Image.new("L", (size, size), 0)
        draw = ImageDraw.Draw(img)
        draw.text((0, 0), ch, fill=255, font=font)
        # Double-render identity: same inputs, same bits (pure computation).
        img2 = Image.new("L", (size, size), 0)
        ImageDraw.Draw(img2).text((0, 0), ch, fill=255, font=font)
        if img.tobytes() != img2.tobytes():
            sys.exit(f"nondeterministic raster for U+{ord(ch):04X}")
        px = img.load()
        rows = []
        for y in range(size):
            bits = 0
            for x in range(size):
                if px[x, y] >= threshold:
                    bits |= 1 << (hi - x)
            rows.append(bits)
        out[ch] = rows
    return out, name


def emit_blood(out_path, items, glyphs, name, args, size):
    count = len(items)
    rows_total = count * size
    lines = []
    ap = lines.append
    ap("namespace niubee.runtime")
    ap("")
    ap("// -----------------------------------------------------------------------")
    ap("// GENERATED FILE - DO NOT EDIT BY HAND.")
    ap("// Regenerate (repo root):")
    ap("//   /Users/lan/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/"
       "python/bin/python3 \\")
    ap(f"//       scripts/gen-cjk-font.py --limit {args.limit}"
       + ("" if args.size == 16 else f" --size {args.size}")
       + ("" if args.threshold == 128 else f" --threshold {args.threshold}"))
    ap(f"// Font: {args.font!r} face {args.face_index} ({name[0]}, {name[1]})")
    ap(f"// Cell: {size}x{size}; ink bit = luminance >= {args.threshold} "
       "(binarized, no antialiasing)")
    ap("// Bits: row 0 = top, bit %d = leftmost column (font.blood convention)."
       % (size - 1))
    ap(f"// Subset: top-{args.limit} frequency hanzi (Zhihu-corpus ranking, "
       "Apache-2.0,")
    ap("//   github.com/forfudan/chinese-characters-frequency, retrieved "
       "2026-12-31)")
    ap(f"//   + {len(PUNCTUATION)}-glyph CJK punctuation supplement; codepoints "
       "sorted ascending.")
    ap("// Layout: CJK_ROWS row-major, %d rows/glyph, index glyph*%d + row;"
       % (size, size))
    ap("//   CJK_CPS[i] = codepoint of glyph i (strictly ascending - the")
    ap("//   font_cjk_index binary-search contract). See scripts/gen-cjk-font.py")
    ap("//   header for subset rationale, coverage curve and licensing note.")
    ap("// -----------------------------------------------------------------------")
    ap("")
    ap(f"pub const CJK_GLYPH_COUNT: u64 = {count}u64")
    ap("")
    ap(f"/// Row bitmasks per glyph: {size} rows each, row-major, indexed "
       f"glyph*{size} + row.")
    ap(f"/// Bit {size - 1} = leftmost column; row 0 = top. Generated - see "
       "file header.")
    ap(f"const CJK_ROWS: [u64; {rows_total}] = [")
    for cp, kind in items:
        ch = chr(cp)
        rows = glyphs[ch]
        vals = ", ".join("0x%04X" % r for r in rows)
        ap(f"    {vals}, // U+{cp:04X} {ch} [{kind}]")
    ap("]")
    ap("")
    ap(f"/// Codepoints of the {count} glyphs, strictly ascending, parallel to "
       "glyph indices.")
    ap("/// Generated - see file header.")
    ap(f"const CJK_CPS: [u32; {count}] = [")
    row = []
    for cp, _kind in items:
        row.append("0x%04X," % cp)
        if len(row) == 16:
            ap("    " + " ".join(row))
            row = []
    if row:
        ap("    " + " ".join(row))
    ap("]")
    ap("")
    text = "\n".join(lines)
    tmp = out_path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write(text)
    os.replace(tmp, out_path)
    print(f"wrote {out_path} ({len(text)} bytes, {count} glyphs, "
          f"{rows_total} row entries)")


def main():
    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--font", default="/System/Library/Fonts/STHeiti Medium.ttc")
    p.add_argument("--face-index", type=int, default=1)
    p.add_argument("--size", type=int, default=16)
    p.add_argument("--threshold", type=int, default=128)
    p.add_argument("--limit", type=int, default=1000)
    p.add_argument("--out", default=os.path.join(repo_root, "runtime",
                                                 "font_cjk_data.blood"))
    args = p.parse_args()
    if not (0 <= args.threshold <= 255):
        sys.exit("--threshold must be 0..255")
    if args.size != 16:
        sys.exit("--size is locked to 16 in v1: runtime/font_cjk.blood "
                 "hardcodes CJK_GLYPH_W/H = 16 and the bit-15 shift. A "
                 "different cell size needs a coordinated update of that "
                 "module (constants + shifts + layout model) first.")
    items = build_subset(args.limit)
    chars = [chr(cp) for cp, _k in items]
    glyphs, name = rasterize(args.font, args.face_index, args.size,
                             args.threshold, chars)
    # Informational self-checks: empty glyphs and border-touching ink.
    empty = [chr(cp) for cp, _k in items if not any(glyphs[chr(cp)])]
    if empty:
        print(f"WARNING: {len(empty)} empty glyphs: "
              f"{''.join(empty[:40])!r}")
    border = []
    for cp, _k in items:
        rows = glyphs[chr(cp)]
        touches = (rows[0] or rows[-1] or any(r & (1 << (args.size - 1))
                                              or r & 1 for r in rows))
        if touches:
            border.append(chr(cp))
    print(f"self-check: {len(items)} glyphs; {len(empty)} empty; "
          f"{len(border)} touch the cell border "
          f"(informational: {''.join(border[:24])!r}...)")
    emit_blood(args.out, items, glyphs, name, args, args.size)


if __name__ == "__main__":
    main()