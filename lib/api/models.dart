/// 数据模型 —— 与 backend/internal/store/store.go 的 JSON 字段保持一致。

class Agent {
  final int id;
  final String username;
  final String role;
  final String nickname;

  Agent({required this.id, required this.username, required this.role, required this.nickname});

  factory Agent.fromJson(Map<String, dynamic> j) => Agent(
        id: j['id'] is int ? j['id'] : int.tryParse(j['id'].toString()) ?? 0,
        username: j['username']?.toString() ?? '',
        role: j['role']?.toString() ?? 'agent',
        nickname: j['nickname']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        'role': role,
        'nickname': nickname,
      };
}

class Conversation {
  final String id;
  final String visitorId;
  int unread;
  final String status;
  DateTime startedAt;
  DateTime updatedAt;
  final String identifier;
  final String country;
  final String city;
  final String lastPage;
  final String referer;
  final String siteId;
  final String ip;
  final String note;
  final List<String> tags;
  final bool pinned;
  final DateTime? pinnedAt;
  final bool markedUnread;
  final String botState; // 'off' | 'ai' | 'pending_human' | 'human'
  final bool awaitingReply;
  final bool contacted;
  // 最后一条消息预览（拉列表时填，WSS 实时也会维护）
  String lastMessageSender;  // 'agent' / 'visitor' / 'sys' / 'ai' / ''
  String lastMessagePreview; // 文本预览（图片/文件已替换为 [图片]/[文件]）
  // [066] 同步后端 [065]：访客是否真正发过消息或拨打过 voice_call。
  //   true  = 访客主动联系过（文字消息 or voice 通话 sys 事件）
  //   false = 仅浏览 / 仅 page_navigation 等系统事件
  // 后端 ListOpenConversations EXISTS 子查询给出，WSS chat fromVisitor 时本地也会置 true。
  bool hasVisitorMsg;

  Conversation({
    required this.id,
    required this.visitorId,
    this.unread = 0,
    this.status = 'open',
    required this.startedAt,
    required this.updatedAt,
    this.identifier = '',
    this.country = '',
    this.city = '',
    this.lastPage = '',
    this.referer = '',
    this.siteId = '',
    this.ip = '',
    this.note = '',
    this.tags = const [],
    this.pinned = false,
    this.pinnedAt,
    this.markedUnread = false,
    this.botState = 'off',
    this.awaitingReply = false,
    this.contacted = false,
    this.lastMessageSender = '',
    this.lastMessagePreview = '',
    this.hasVisitorMsg = false,
  });

  factory Conversation.fromJson(Map<String, dynamic> j) {
    String lmSender = '';
    String lmContent = '';
    final lm = j['last_message'];
    if (lm is Map) {
      lmSender = lm['sender']?.toString() ?? '';
      lmContent = lm['content']?.toString() ?? '';
    }
    final rawTags = j['tags'];
    final parsedTags = rawTags is List
        ? rawTags
            .map((e) => e?.toString() ?? '')
            .where((e) => e.isNotEmpty)
            .toList(growable: false)
        : const <String>[];
    final rawBotState = j['bot_state']?.toString() ?? '';
    final rawStatus = j['status']?.toString() ?? '';
    final hasMsg = j['has_visitor_msg'] == true;
    final isContactedFlag = j['contacted'] == true || hasMsg;
    return Conversation(
      id: j['id']?.toString() ?? '',
      visitorId: j['visitor_id']?.toString() ?? '',
      unread: j['unread'] is int ? j['unread'] : int.tryParse(j['unread']?.toString() ?? '') ?? 0,
      status: rawStatus.isNotEmpty ? rawStatus : 'open',
      startedAt: _parseDate(j['started_at']),
      updatedAt: _parseDate(j['updated_at']),
      identifier: j['identifier']?.toString() ?? '',
      country: j['country']?.toString() ?? '',
      city: j['city']?.toString() ?? '',
      lastPage: j['last_page']?.toString() ?? '',
      referer: j['referer']?.toString() ?? '',
      siteId: j['site_id']?.toString() ?? '',
      ip: j['ip']?.toString() ?? '',
      note: j['note']?.toString() ?? '',
      tags: parsedTags,
      pinned: j['pinned'] == true,
      pinnedAt: _parseNullableDate(j['pinned_at']),
      markedUnread: j['marked_unread'] == true,
      botState: rawBotState.isNotEmpty ? rawBotState : 'off',
      awaitingReply: j['awaiting_reply'] == true,
      contacted: isContactedFlag,
      lastMessageSender: lmSender,
      lastMessagePreview: lmContent,
      // [066] snake_case → camelCase；后端旧版无此字段时默认 false（fallback 兜底见 isContacted）
      hasVisitorMsg: isContactedFlag,
    );
  }

  /// [066] 可选输出（当前 mobile_app 无本地缓存场景，预留给未来持久化）。
  Map<String, dynamic> toJson() => {
        'id': id,
        'visitor_id': visitorId,
        'unread': unread,
        'status': status,
        'started_at': startedAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'identifier': identifier,
        'country': country,
        'city': city,
        'last_page': lastPage,
        'referer': referer,
        'site_id': siteId,
        'ip': ip,
        'note': note,
        'tags': tags,
        'pinned': pinned,
        'pinned_at': pinnedAt?.toIso8601String(),
        'marked_unread': markedUnread,
        'bot_state': botState,
        'awaiting_reply': awaitingReply,
        'contacted': contacted,
        'has_visitor_msg': hasVisitorMsg,
      };

  /// [066] 复制并覆盖部分字段。注意 unread / hasVisitorMsg 是可变字段，
  /// copyWith 仅在需要"快照式"克隆或替换列表项时使用。
  Conversation copyWith({
    String? id,
    String? visitorId,
    int? unread,
    String? status,
    DateTime? startedAt,
    DateTime? updatedAt,
    String? identifier,
    String? country,
    String? city,
    String? lastPage,
    String? referer,
    String? siteId,
    String? ip,
    String? note,
    List<String>? tags,
    bool? pinned,
    DateTime? pinnedAt,
    bool clearPinnedAt = false,
    bool? markedUnread,
    String? botState,
    bool? awaitingReply,
    bool? contacted,
    String? lastMessageSender,
    String? lastMessagePreview,
    bool? hasVisitorMsg,
  }) {
    final effectiveContacted = contacted ?? (hasVisitorMsg ?? this.contacted);
    final effectiveHasVisitorMsg = hasVisitorMsg ?? this.hasVisitorMsg;
    return Conversation(
      id: id ?? this.id,
      visitorId: visitorId ?? this.visitorId,
      unread: unread ?? this.unread,
      status: status ?? this.status,
      startedAt: startedAt ?? this.startedAt,
      updatedAt: updatedAt ?? this.updatedAt,
      identifier: identifier ?? this.identifier,
      country: country ?? this.country,
      city: city ?? this.city,
      lastPage: lastPage ?? this.lastPage,
      referer: referer ?? this.referer,
      siteId: siteId ?? this.siteId,
      ip: ip ?? this.ip,
      note: note ?? this.note,
      tags: tags ?? this.tags,
      pinned: pinned ?? this.pinned,
      pinnedAt: clearPinnedAt ? null : (pinnedAt ?? this.pinnedAt),
      markedUnread: markedUnread ?? this.markedUnread,
      botState: botState ?? this.botState,
      awaitingReply: awaitingReply ?? this.awaitingReply,
      contacted: effectiveContacted,
      lastMessageSender: lastMessageSender ?? this.lastMessageSender,
      lastMessagePreview: lastMessagePreview ?? this.lastMessagePreview,
      hasVisitorMsg: effectiveHasVisitorMsg,
    );
  }

  /// [067] 口径收紧：「已主动联系」严格只信后端 contacted / has_visitor_msg 字段。
  bool get isContacted => contacted || hasVisitorMsg;

  String get displayName => identifier.isNotEmpty
      ? identifier
      : '访客 ${visitorId.length >= 6 ? visitorId.substring(0, 6) : visitorId}';

  String get titleWithNote => note.trim().isNotEmpty ? note.trim() : displayName;

  String get location {
    final parts = <String>[];
    if (country.isNotEmpty) parts.add(country);
    if (city.isNotEmpty) parts.add(city);
    return parts.join(' · ');
  }

  /// 列表显示用：「我：xxx」/「xxx」/ fallback 到地理位置 / 活动时间
  String get displayPreview {
    if (lastMessagePreview.isNotEmpty) {
      // [144] AI 客服单独标识，不让客服误以为是同事回的
      final prefix = lastMessageSender == 'agent'
          ? '我：'
          : (lastMessageSender == 'ai' ? 'AI：' : '');
      return prefix + lastMessagePreview;
    }
    final loc = location;
    if (loc.isNotEmpty) return loc;
    return '';
  }
}

bool _isConvOpen(Conversation c) => c.status.isEmpty || c.status == 'open';

bool _isConvPinned(Conversation c) => c.pinned || c.pinnedAt != null;

bool _isConvPendingHuman(Conversation c) =>
    _isConvOpen(c) && c.botState == 'pending_human';

bool _isConvAwaitingReply(Conversation c) =>
    c.markedUnread || (_isConvOpen(c) && c.botState != 'ai' && c.awaitingReply);

int _conversationTier(Conversation c) {
  if (_isConvPinned(c)) return 0;
  if (_isConvPendingHuman(c)) return 1;
  if (_isConvAwaitingReply(c)) return 2;
  return 3;
}

/// 在线会话列表优先排序，完全对齐 Web 端 admin/src/modules/conversationSort.js 与后端 SQL：
///   Tier 0 置顶：pinned || pinnedAt != null（档内先按 pinnedAt 降序，再按 pending_human、awaitingReply||markedUnread）
///   Tier 1 待接管：status=='open' && botState=='pending_human'
///   Tier 2 待回复：markedUnread || (status=='open' && botState!='ai' && awaitingReply)
///   Tier 3 普通
/// 最后均按 updatedAt 降序，再按 visitorId 降序。
int compareConversations(Conversation a, Conversation b) {
  final tierA = _conversationTier(a);
  final tierB = _conversationTier(b);
  if (tierA != tierB) return tierA.compareTo(tierB);

  if (tierA == 0) {
    final pinA = a.pinnedAt?.millisecondsSinceEpoch ?? 0;
    final pinB = b.pinnedAt?.millisecondsSinceEpoch ?? 0;
    if (pinA != pinB) return pinB.compareTo(pinA);

    final pendingA = _isConvPendingHuman(a) ? 1 : 0;
    final pendingB = _isConvPendingHuman(b) ? 1 : 0;
    if (pendingA != pendingB) return pendingB.compareTo(pendingA);

    final replyA = _isConvAwaitingReply(a) ? 1 : 0;
    final replyB = _isConvAwaitingReply(b) ? 1 : 0;
    if (replyA != replyB) return replyB.compareTo(replyA);
  }

  final timeA = a.updatedAt.millisecondsSinceEpoch;
  final timeB = b.updatedAt.millisecondsSinceEpoch;
  if (timeA != timeB) return timeB.compareTo(timeA);

  return b.visitorId.compareTo(a.visitorId);
}

class Message {
  final String id;
  final String convId;
  final String sender; // visitor / agent / sys / ai
  final String senderRef;
  final String content;
  final String mediaUrl;
  final String mediaKind; // image / file
  final String mediaName;
  final DateTime createdAt;
  bool read;
  // 页面跳转专用：sender_ref="page:<url>" 时解析出 URL/title
  final String pageUrl;
  final String pageTitle;
  // 客户端乐观消息关联键与发送状态：'sending' / 'sent' / 'failed'
  final String? clientId;
  final String sendStatus;
  final bool recalled;
  final String aiName;
  final String aiAvatar;
  final String extraKind; // 'page_navigation' / 'ai_handoff' / ''
  final bool aiRejected;

  Message({
    required this.id,
    required this.convId,
    required this.sender,
    required this.senderRef,
    required this.content,
    this.mediaUrl = '',
    this.mediaKind = '',
    this.mediaName = '',
    required this.createdAt,
    this.read = false,
    this.pageUrl = '',
    this.pageTitle = '',
    this.clientId,
    this.sendStatus = 'sent',
    this.recalled = false,
    this.aiName = '',
    this.aiAvatar = '',
    this.extraKind = '',
    this.aiRejected = false,
  });

  Message copyWith({
    String? id,
    String? convId,
    String? sender,
    String? senderRef,
    String? content,
    String? mediaUrl,
    String? mediaKind,
    String? mediaName,
    DateTime? createdAt,
    bool? read,
    String? pageUrl,
    String? pageTitle,
    String? clientId,
    String? sendStatus,
    bool? recalled,
    String? aiName,
    String? aiAvatar,
    String? extraKind,
    bool? aiRejected,
  }) {
    return Message(
      id: id ?? this.id,
      convId: convId ?? this.convId,
      sender: sender ?? this.sender,
      senderRef: senderRef ?? this.senderRef,
      content: content ?? this.content,
      mediaUrl: mediaUrl ?? this.mediaUrl,
      mediaKind: mediaKind ?? this.mediaKind,
      mediaName: mediaName ?? this.mediaName,
      createdAt: createdAt ?? this.createdAt,
      read: read ?? this.read,
      pageUrl: pageUrl ?? this.pageUrl,
      pageTitle: pageTitle ?? this.pageTitle,
      clientId: clientId ?? this.clientId,
      sendStatus: sendStatus ?? this.sendStatus,
      recalled: recalled ?? this.recalled,
      aiName: aiName ?? this.aiName,
      aiAvatar: aiAvatar ?? this.aiAvatar,
      extraKind: extraKind ?? this.extraKind,
      aiRejected: aiRejected ?? this.aiRejected,
    );
  }

  factory Message.fromJson(Map<String, dynamic> j) {
    String pickStr(dynamic v) {
      if (v == null) return '';
      if (v is String) return v;
      if (v is Map && v['Valid'] == true) return v['String']?.toString() ?? '';
      return '';
    }

    final sender = j['sender']?.toString() ?? '';
    final senderRef = j['sender_ref']?.toString() ?? '';
    String pageUrl = '';
    String pageTitle = '';
    String extraKind = j['extra_kind']?.toString() ?? '';
    if (extraKind.isEmpty && j['extra'] is Map) {
      extraKind = (j['extra'] as Map)['kind']?.toString() ?? '';
    }
    if (sender == 'sys' && senderRef.startsWith('page:')) {
      pageUrl = senderRef.substring(5);
      final content = j['content']?.toString() ?? '';
      final m = RegExp('「(.+?)」').firstMatch(content);
      if (m != null) pageTitle = m.group(1) ?? '';
      if (extraKind.isEmpty) extraKind = 'page_navigation';
    } else if (sender == 'sys' && senderRef == 'ai_handoff' && extraKind.isEmpty) {
      extraKind = 'ai_handoff';
    }
    return Message(
      id: j['id']?.toString() ?? '',
      convId: j['conv_id']?.toString() ?? '',
      sender: sender,
      senderRef: senderRef,
      content: j['content']?.toString() ?? '',
      mediaUrl: pickStr(j['media_url']),
      mediaKind: pickStr(j['media_kind']),
      mediaName: pickStr(j['media_name']),
      createdAt: _parseDate(j['created_at']),
      read: j['read'] == true,
      pageUrl: pageUrl,
      pageTitle: pageTitle,
      recalled: j['recalled'] == true,
      aiName: j['ai_name']?.toString() ?? '',
      aiAvatar: j['ai_avatar']?.toString() ?? '',
      extraKind: extraKind,
      aiRejected: j['ai_rejected'] == true,
    );
  }

  /// [070] 序列化给本地缓存用（shared_preferences）。字段名对齐后端 JSON，
  /// 这样读回来能直接走 Message.fromJson。pageUrl/pageTitle 不存——
  /// fromJson 会从 sender_ref="page:<url>" 重新解析重建。
  Map<String, dynamic> toCacheJson() => {
        'id': id,
        'conv_id': convId,
        'sender': sender,
        'sender_ref': senderRef,
        'content': content,
        'media_url': mediaUrl,
        'media_kind': mediaKind,
        'media_name': mediaName,
        'created_at': createdAt.toIso8601String(),
        'read': read,
        'recalled': recalled,
        'ai_name': aiName,
        'ai_avatar': aiAvatar,
        'extra_kind': extraKind,
        'ai_rejected': aiRejected,
      };

  bool get isPageNavigation => sender == 'sys' && pageUrl.isNotEmpty;
  bool get isSys => sender == 'sys';
  // [144] AI 客服消息：与人工客服区分显示（独立头像、名字与配色）
  bool get isAi => sender == 'ai';
  bool get isAiHandoff => sender == 'sys' && extraKind == 'ai_handoff';
  bool get canRecall =>
      sender == 'agent' &&
      !recalled &&
      sendStatus == 'sent' &&
      DateTime.now().difference(createdAt).inSeconds <= 120;
}

class ConvListPage {
  final List<Conversation> items;
  final int total;

  ConvListPage({
    required this.items,
    required this.total,
  });
}

class QuickReply {
  final int id;
  final String scope;
  final String title;
  final String content;
  final int sortOrder;

  QuickReply({
    required this.id,
    this.scope = 'personal',
    required this.title,
    required this.content,
    this.sortOrder = 0,
  });

  factory QuickReply.fromJson(Map<String, dynamic> j) => QuickReply(
        id: j['id'] is int ? j['id'] : int.tryParse(j['id']?.toString() ?? '') ?? 0,
        scope: j['scope']?.toString() ?? 'personal',
        title: j['title']?.toString() ?? '',
        content: j['content']?.toString() ?? '',
        sortOrder: j['sort_order'] is int
            ? j['sort_order']
            : int.tryParse(j['sort_order']?.toString() ?? '') ?? 0,
      );
}

class VisitorProfile {
  final String visitorId;
  final String note;
  final List<String> tags;
  final bool pinned;
  final bool markedUnread;
  final bool blocked;
  final String blockReason;
  final bool ipBlocked;

  VisitorProfile({
    required this.visitorId,
    this.note = '',
    this.tags = const [],
    this.pinned = false,
    this.markedUnread = false,
    this.blocked = false,
    this.blockReason = '',
    this.ipBlocked = false,
  });

  factory VisitorProfile.fromJson(Map<String, dynamic> j) {
    final rawTags = j['tags'];
    final parsedTags = rawTags is List
        ? rawTags
            .map((e) => e?.toString() ?? '')
            .where((e) => e.isNotEmpty)
            .toList(growable: false)
        : const <String>[];
    return VisitorProfile(
      visitorId: j['visitor_id']?.toString() ?? '',
      note: j['note']?.toString() ?? '',
      tags: parsedTags,
      pinned: j['pinned'] == true,
      markedUnread: j['marked_unread'] == true,
      blocked: j['blocked'] == true,
      blockReason: j['block_reason']?.toString() ?? '',
      ipBlocked: j['ip_blocked'] == true,
    );
  }
}

class SiteFacet {
  final String site;
  final int count;

  SiteFacet({required this.site, this.count = 0});

  factory SiteFacet.fromJson(Map<String, dynamic> j) => SiteFacet(
        site: j['site']?.toString() ?? '',
        count: j['count'] is int ? j['count'] : int.tryParse(j['count']?.toString() ?? '') ?? 0,
      );
}

class TagFacet {
  final String tag;
  final int count;

  TagFacet({required this.tag, this.count = 0});

  factory TagFacet.fromJson(Map<String, dynamic> j) => TagFacet(
        tag: j['tag']?.toString() ?? '',
        count: j['count'] is int ? j['count'] : int.tryParse(j['count']?.toString() ?? '') ?? 0,
      );
}

DateTime? _parseNullableDate(dynamic v) {
  if (v == null) return null;
  if (v is DateTime) return v.toLocal();
  final s = v.toString().trim();
  if (s.isEmpty) return null;
  try {
    return DateTime.parse(s.replaceFirst(' ', 'T')).toLocal();
  } catch (_) {
    return null;
  }
}

DateTime _parseDate(dynamic v) {
  return _parseNullableDate(v) ?? DateTime.now();
}
