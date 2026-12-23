/// 聊天表情包数据与纯逻辑，对齐 Web 端 admin/src/modules/emoji.js。
/// 所有表情均以 Unicode 码点数组存储、运行期用 String.fromCharCodes 生成。

class EmojiItem {
  final String emoji;
  final String label;
  final String keywords;

  const EmojiItem({
    required this.emoji,
    required this.label,
    required this.keywords,
  });
}

class EmojiCategory {
  final String id;
  final String label;
  final List<EmojiItem> items;

  const EmojiCategory({
    required this.id,
    required this.label,
    required this.items,
  });
}

class EmojiInsertResult {
  final String value;
  final int cursor;
  final bool truncated;

  const EmojiInsertResult({
    required this.value,
    required this.cursor,
    required this.truncated,
  });
}

const int recentEmojiLimit = 18;

EmojiItem _e(List<int> cps, String label, String keywords) => EmojiItem(
      emoji: String.fromCharCodes(cps),
      label: label,
      keywords: '$label $keywords'.toLowerCase(),
    );

final List<EmojiCategory> emojiCategories = List.unmodifiable([
  EmojiCategory(
    id: 'smileys',
    label: '表情',
    items: List.unmodifiable([
      _e([0x1F600], '咧嘴笑', '笑 开心 微笑 smile grin'),
      _e([0x1F604], '开心大笑', '笑 开心 高兴 laugh happy'),
      _e([0x1F601], '露齿笑', '笑 开心 嘻嘻 grin'),
      _e([0x1F602], '笑哭', '哈哈 笑死 搞笑 lol joy'),
      _e([0x1F923], '笑到打滚', '哈哈 笑死 爆笑 rofl'),
      _e([0x1F60A], '微笑', '开心 礼貌 友好 smile blush'),
      _e([0x1F642], '淡淡微笑', '微笑 礼貌 ok smile'),
      _e([0x1F609], '眨眼', '调皮 眨眼 wink'),
      _e([0x1F60D], '花痴喜欢', '喜欢 爱心 称赞 love heart'),
      _e([0x1F970], '温暖开心', '喜欢 感动 谢谢 暖心 love'),
      _e([0x1F618], '飞吻', '亲亲 么么哒 kiss'),
      _e([0x1F60B], '馋嘴', '美味 开心 yum'),
      _e([0x1F60E], '墨镜酷', '酷 厉害 没问题 cool'),
      _e([0x1F929], '星星眼', '厉害 崇拜 惊喜 star'),
      _e([0x1F973], '庆祝', '恭喜 祝贺 开心 party'),
      _e([0x1F60F], '得意', '得意 邪笑 smirk'),
      _e([0x1F914], '思考', '思考 想想 疑问 think'),
      _e([0x1F928], '挑眉疑惑', '疑惑 纳闷 hmm'),
      _e([0x1F610], '无语', '平静 无语 neutral'),
      _e([0x1F611], '面无表情', '无语 淡定'),
      _e([0x1F644], '翻白眼', '无语 白眼'),
      _e([0x1F605], '尴尬汗', '尴尬 苦笑 擦汗 sweat'),
      _e([0x1F613], '流汗', '尴尬 辛苦 汗 sweat'),
      _e([0x1F60C], '松一口气', '放心 安心 轻松 relieved'),
      _e([0x1F634], '困觉', '困 晚安 睡觉 sleep'),
      _e([0x1F633], '害羞脸红', '不好意思 害羞 脸红 shy'),
      _e([0x1F97A], '恳求委屈', '拜托 委屈 可怜 please'),
      _e([0x1F622], '流泪', '难过 抱歉 哭 cry sad'),
      _e([0x1F62D], '大哭', '崩溃 大哭 难过 sob cry'),
      _e([0x1F624], '生气喷气', '生气 哼 angry'),
      _e([0x1F621], '愤怒', '生气 愤怒 投诉 angry'),
      _e([0x1F631], '震惊', '惊讶 吓到 震惊 shock'),
      _e([0x1F635], '晕了', '头晕 晕 dizzy'),
      _e([0x1F917], '抱抱', '拥抱 安慰 欢迎 hug'),
      _e([0x1F92D], '捂嘴笑', '偷笑 不好意思 oops'),
      _e([0x1F92B], '嘘保密', '保密 安静 shh'),
      _e([0x1F913], '学霸眼镜', '专业 认真 nerd'),
      _e([0x1F911], '发财', '钱 发财 红包 money'),
      _e([0x1F976], '冷汗发抖', '冷 冻'),
      _e([0x1F975], '热到流汗', '热 辛苦 hot'),
    ]),
  ),
  EmojiCategory(
    id: 'gestures',
    label: '手势',
    items: List.unmodifiable([
      _e([0x1F44D], '点赞', '赞 好的 收到 棒 ok good like'),
      _e([0x1F44E], '踩', '不好 反对 no'),
      _e([0x1F44C], 'OK', '好的 没问题 收到 ok'),
      _e([0x1F90F], '一点点', '一点 稍等'),
      _e([0x270C, 0xFE0F], '耶胜利', '胜利 开心 剪刀手 peace'),
      _e([0x1F91E], '祝好运', '祝好 祈祷 luck'),
      _e([0x1F919], '666', '厉害 666 联系 call'),
      _e([0x1F44B], '挥手你好', '你好 您好 再见 欢迎 hi hello bye'),
      _e([0x1F91D], '握手合作', '合作 感谢 成交 愉快 handshake'),
      _e([0x1F64F], '感谢拜托', '谢谢 感谢 辛苦 拜托 抱歉 thanks please'),
      _e([0x1F44F], '鼓掌', '赞 恭喜 欢迎 棒 clap'),
      _e([0x1F64C], '举手欢呼', '太好了 庆祝 耶'),
      _e([0x1F4AA], '加油努力', '加油 努力 力量 strong'),
      _e([0x1F91B], '碰拳', '加油 兄弟 合作 fist'),
      _e([0x261D, 0xFE0F], '提醒注意', '注意 提示 重要 point'),
      _e([0x1F449], '指向右', '看这里 提示 right'),
      _e([0x1F448], '指向左', '看这里 left'),
      _e([0x1F447], '指向下', '看下面 点击下方 down'),
      _e([0x1F446], '指向上', '看上面 up'),
      _e([0x270D, 0xFE0F], '记录登记', '记录 填写 备注 write'),
      _e([0x1F932], '双手承接', '接受 请'),
      _e([0x1FAF6], '比心', '感谢 喜欢 爱心 heart'),
      _e([0x1F468, 0x200D, 0x1F4BB], '技术支持', '客服 技术 开发 工程师 tech support'),
      _e([0x1F469, 0x200D, 0x1F4BC], '专属顾问', '客服 经理 顾问 办公 agent'),
    ]),
  ),
  EmojiCategory(
    id: 'hearts',
    label: '心意',
    items: List.unmodifiable([
      _e([0x2764, 0xFE0F], '红心', '爱心 喜欢 感谢 heart love'),
      _e([0x1F9E1], '橙心', '温暖 爱心 heart'),
      _e([0x1F49B], '黄心', '开心 爱心 heart'),
      _e([0x1F49A], '绿心', '健康 安心 heart'),
      _e([0x1F499], '蓝心', '信任 专业 heart'),
      _e([0x1F49C], '紫心', '高贵 爱心 heart'),
      _e([0x1F495], '双心', '喜欢 感谢 hearts'),
      _e([0x1F496], '闪亮爱心', '闪亮 喜欢 sparkle'),
      _e([0x1F49D], '礼物爱心', '福利 礼物 gift'),
      _e([0x2764, 0xFE0F, 0x200D, 0x1F525], '炽热红心', '热情 非常喜欢 fire heart'),
      _e([0x1F4AF], '100分', '满分 棒 没问题 100'),
      _e([0x1F525], '热门火热', '火 热门 爆款 厉害 fire hot'),
      _e([0x2728], '闪耀亮点', '亮点 新功能 漂亮 sparkle'),
      _e([0x2B50], '五星好评', '好评 推荐 收藏 star'),
      _e([0x1F31F], '闪亮星星', '推荐 好评 star'),
      _e([0x1F389], '礼花庆祝', '恭喜 活动 优惠 庆祝 party'),
      _e([0x1F38A], '彩带', '庆祝 恭喜 confetti'),
      _e([0x1F381], '礼物福利', '礼品 赠品 福利 优惠 gift'),
      _e([0x1F388], '气球', '活动 开心 balloon'),
      _e([0x1F3C6], '奖杯第一', '第一 优秀 冠军 trophy'),
      _e([0x1F339], '玫瑰花', '感谢 祝福 玫瑰 rose flower'),
      _e([0x1F490], '花束', '感谢 祝贺 鲜花 bouquet'),
      _e([0x1F340], '四叶草', '好运 祝福 clover'),
      _e([0x2600, 0xFE0F], '太阳早安', '早安 晴天 开心 sun'),
    ]),
  ),
  EmojiCategory(
    id: 'service',
    label: '客服',
    items: List.unmodifiable([
      _e([0x2705], '已完成', '完成 确认 通过 好的 ok check done'),
      _e([0x2611, 0xFE0F], '已勾选', '确认 核对 check'),
      _e([0x274C], '已取消', '错误 取消 失败 no cancel'),
      _e([0x26A0, 0xFE0F], '注意提醒', '提醒 警告 重要 warn'),
      _e([0x2757], '重要感叹', '重要 紧急 注意 alert'),
      _e([0x2753], '疑问咨询', '问题 疑问 咨询 question'),
      _e([0x1F4A1], '提示建议', '建议 提示 办法 方案 idea tip'),
      _e([0x1F4CC], '置顶重点', '重点 置顶 留意 pin'),
      _e([0x1F4CE], '附件文档', '附件 文件 文档 file'),
      _e([0x1F4CB], '清单订单', '订单 清单 记录 order list'),
      _e([0x1F4E6], '包裹发货', '发货 物流 快递 包裹 package'),
      _e([0x1F69A], '物流配送', '快递 配送 运输 发货 delivery'),
      _e([0x1F4B0], '金额费用', '费用 退款 优惠 价格 money'),
      _e([0x1F4B3], '支付账单', '付款 支付 银行卡 pay'),
      _e([0x1F9FE], '发票凭证', '发票 收据 凭证 receipt'),
      _e([0x1F514], '通知提醒', '通知 提醒 公告 notify bell'),
      _e([0x23F0], '稍等定时', '时间 稍等 马上 催促 time'),
      _e([0x23F3], '处理中', '等待 处理中 审核中 wait'),
      _e([0x1F4DE], '电话联系', '电话 联系 热线 phone call'),
      _e([0x1F4AC], '消息沟通', '咨询 聊天 留言 chat'),
      _e([0x1F4E7], '邮件联系', '邮箱 邮件 mail'),
      _e([0x1F512], '安全隐私', '安全 加密 隐私 lock safe'),
      _e([0x1F6E1, 0xFE0F], '售后保障', '保障 售后 安全 shield'),
      _e([0x1F4BB], '电脑端', '电脑 网页 后台 pc'),
      _e([0x1F4F1], '手机端', '手机 移动 app phone'),
      _e([0x1F50D], '查询核实', '查询 核实 搜索 search check'),
      _e([0x1F527], '排查修复', '修复 调试 技术 fix tool'),
      _e([0x1F680], '极速处理', '快速 升级 加速 rocket fast'),
    ]),
  ),
  EmojiCategory(
    id: 'life',
    label: '日常',
    items: List.unmodifiable([
      _e([0x2615], '咖啡提神', '咖啡 休息 辛苦 coffee'),
      _e([0x1F375], '喝茶歇会', '茶 客气 请用茶 tea'),
      _e([0x1F382], '生日蛋糕', '生日 祝福 cake'),
      _e([0x1F37B], '干杯', '庆祝 开心 干杯 cheers'),
      _e([0x1F349], '西瓜', '夏天 吃瓜 watermelon'),
      _e([0x1F353], '草莓', '水果 甜 strawberry'),
      _e([0x1F354], '汉堡', '吃饭 午餐 burger'),
      _e([0x1F35C], '面条', '吃饭 晚餐 noodles'),
      _e([0x1F436], '小狗', '可爱 汪 dog'),
      _e([0x1F431], '小猫', '可爱 喵 cat'),
      _e([0x1F43C], '熊猫', '国宝 可爱 panda'),
      _e([0x1F308], '彩虹', '美好 晴朗 rainbow'),
      _e([0x1F319], '晚安月亮', '晚安 晚上 moon night'),
      _e([0x1F3B5], '音乐', '轻松 音乐 music'),
      _e([0x1F3AE], '游戏', '娱乐 游戏 game'),
      _e([0x2708, 0xFE0F], '出行飞机', '出行 旅游 出差 flight'),
      _e([0x1F3E0], '回家', '家庭 住所 home'),
      _e([0x1F4F7], '拍照截图', '截图 拍照 图片 photo'),
      _e([0x1F4C5], '日期日程', '日期 预约 安排 calendar'),
      _e([0x1F4A4], '休息晚安', '晚安 休息 离线 zzz'),
    ]),
  ),
]);

final List<EmojiItem> allEmojis = List.unmodifiable(
  emojiCategories.expand((c) => c.items),
);

final Set<String> _validEmojiSet = allEmojis.map((e) => e.emoji).toSet();
final Map<String, EmojiItem> _emojiByChar = {
  for (final e in allEmojis) e.emoji: e,
};

EmojiItem? findEmojiItem(String emoji) => _emojiByChar[emoji];

List<EmojiItem>? filterEmojis(String keyword) {
  final q = keyword.trim().toLowerCase();
  if (q.isEmpty) return null;
  final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
  return allEmojis
      .where((item) => tokens.every((t) => item.keywords.contains(t)))
      .toList(growable: false);
}

List<String> normalizeRecentEmojis(List<String> list, {int limit = recentEmojiLimit}) {
  final out = <String>[];
  final seen = <String>{};
  for (final raw in list) {
    if (!_validEmojiSet.contains(raw) || seen.contains(raw)) continue;
    seen.add(raw);
    out.add(raw);
    if (out.length >= limit) break;
  }
  return out;
}

List<String> recordRecentEmoji(
  List<String> list,
  String emoji, {
  int limit = recentEmojiLimit,
}) {
  if (!_validEmojiSet.contains(emoji)) {
    return normalizeRecentEmojis(list, limit: limit);
  }
  return normalizeRecentEmojis([emoji, ...list], limit: limit);
}

EmojiInsertResult insertEmojiAtCursor(
  String text,
  String emoji,
  int start,
  int end, {
  int maxLength = 0,
}) {
  final len = text.length;
  final safeStart = start < 0 ? len : start.clamp(0, len);
  final safeEnd = end < safeStart ? safeStart : end.clamp(safeStart, len);
  final before = text.substring(0, safeStart);
  final after = text.substring(safeEnd);
  final next = '$before$emoji$after';
  if (maxLength > 0 && next.runes.length > maxLength) {
    return EmojiInsertResult(value: text, cursor: safeEnd, truncated: true);
  }
  return EmojiInsertResult(
    value: next,
    cursor: before.length + emoji.length,
    truncated: false,
  );
}

/// 判断气泡正文是否属于「纯少量 Emoji」（1~3 个 Emoji、无其他非空白字符），
/// 与 Web 端 isEmojiOnlyMessage 保持一致。
bool isEmojiOnlyMessage(String text) {
  final compact = text.replaceAll(RegExp(r'\s+'), '');
  if (compact.isEmpty || compact.length > 32) return false;
  var rest = compact;
  var count = 0;
  // 优先匹配内置词表（含 ZWJ 与 FE0F 序列，按长度降序贪心匹配）
  final sorted = allEmojis.map((e) => e.emoji).toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  while (rest.isNotEmpty) {
    String? matched;
    for (final candidate in sorted) {
      if (rest.startsWith(candidate)) {
        matched = candidate;
        break;
      }
    }
    if (matched != null) {
      rest = rest.substring(matched.length);
      count++;
      if (count > 3) return false;
      continue;
    }
    // 兜底匹配常见 Unicode Emoji 码点（U+1F300..U+1FAFF / U+2600..U+27BF，含可选 FE0F）
    final runes = rest.runes.toList();
    final cp = runes.first;
    final isCommonEmoji = (cp >= 0x1F300 && cp <= 0x1FAFF) ||
        (cp >= 0x2600 && cp <= 0x27BF);
    if (!isCommonEmoji) return false;
    var consume = String.fromCharCode(cp).length;
    if (runes.length > 1 && runes[1] == 0xFE0F) {
      consume += String.fromCharCode(0xFE0F).length;
    }
    rest = rest.substring(consume);
    count++;
    if (count > 3) return false;
  }
  return count >= 1 && count <= 3;
}
