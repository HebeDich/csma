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
  bool deliveredWs;
  bool read;
  // 后端单调送达态：'persisted' / 'delivered' / 'read' / ''
  final String deliveryStatus;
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
    this.deliveredWs = false,
    this.read = false,
    this.deliveryStatus = '',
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
    bool? deliveredWs,
    bool? read,
    String? deliveryStatus,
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
      deliveredWs: deliveredWs ?? this.deliveredWs,
      read: read ?? this.read,
      deliveryStatus: deliveryStatus ?? this.deliveryStatus,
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
      deliveredWs: j['delivered_ws'] == true || j['status'] == 'delivered' || j['status'] == 'read',
      read: j['read'] == true || j['status'] == 'read',
      deliveryStatus: j['status']?.toString() ?? '',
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
        'delivered_ws': deliveredWs,
        'read': read,
        'status': effectiveStatus == 'sending' || effectiveStatus == 'failed'
            ? ''
            : effectiveStatus,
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

  /// 单调送达态，对齐 Web 端 admin/src/modules/messageState.js：
  /// failed < sending < persisted < delivered < read
  String get effectiveStatus {
    if (sendStatus == 'failed') return 'failed';
    if (sendStatus == 'sending') return 'sending';
    if (read || deliveryStatus == 'read') return 'read';
    if (deliveredWs || deliveryStatus == 'delivered') return 'delivered';
    return 'persisted';
  }

  String get deliveryStatusLabel {
    switch (effectiveStatus) {
      case 'sending':
        return '发送中…';
      case 'failed':
        return '未发送 · 点击重发';
      case 'delivered':
        return '已送达';
      case 'read':
        return '已读';
      case 'persisted':
      default:
        return '已发送';
    }
  }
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
  final DateTime? updatedAt;

  QuickReply({
    required this.id,
    this.scope = 'personal',
    required this.title,
    required this.content,
    this.sortOrder = 0,
    this.updatedAt,
  });

  factory QuickReply.fromJson(Map<String, dynamic> j) => QuickReply(
        id: j['id'] is int ? j['id'] : int.tryParse(j['id']?.toString() ?? '') ?? 0,
        scope: j['scope']?.toString() ?? 'personal',
        title: j['title']?.toString() ?? '',
        content: j['content']?.toString() ?? '',
        sortOrder: j['sort_order'] is int
            ? j['sort_order']
            : int.tryParse(j['sort_order']?.toString() ?? '') ?? 0,
        updatedAt: _parseNullableDate(j['updated_at']),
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

int _parseInt(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '') ?? fallback;
}

class BatchActionResult {
  final int visitors;
  final int conversations;
  final int messages;
  final int skipped;

  const BatchActionResult({
    this.visitors = 0,
    this.conversations = 0,
    this.messages = 0,
    this.skipped = 0,
  });

  int get affected => visitors > 0 ? visitors : conversations;

  factory BatchActionResult.fromJson(Map<String, dynamic> j) => BatchActionResult(
        visitors: _parseInt(j['visitors']),
        conversations: _parseInt(j['conversations']),
        messages: _parseInt(j['messages']),
        skipped: _parseInt(j['skipped']),
      );
}

class SearchHit {
  final String messageId;
  final String convId;
  final String visitorId;
  final String identifier;
  final String sender;
  final String snippet;
  final DateTime createdAt;

  SearchHit({
    required this.messageId,
    required this.convId,
    required this.visitorId,
    this.identifier = '',
    this.sender = '',
    this.snippet = '',
    required this.createdAt,
  });

  factory SearchHit.fromJson(Map<String, dynamic> j) => SearchHit(
        messageId: j['message_id']?.toString() ?? '',
        convId: j['conv_id']?.toString() ?? '',
        visitorId: j['visitor_id']?.toString() ?? '',
        identifier: j['identifier']?.toString() ?? '',
        sender: j['sender']?.toString() ?? '',
        snippet: j['snippet']?.toString() ?? '',
        createdAt: _parseDate(j['created_at']),
      );

  String get displayName => identifier.isNotEmpty
      ? identifier
      : '访客 ${visitorId.length >= 6 ? visitorId.substring(0, 6) : visitorId}';

  String get senderLabel {
    switch (sender) {
      case 'visitor':
        return '访客';
      case 'agent':
        return '客服';
      case 'ai':
        return 'AI';
      default:
        return '系统';
    }
  }
}

class RelatedVisitor {
  final String vid;
  final String identifier;
  final String ip;
  final String country;
  final String city;
  final DateTime? lastSeen;
  final DateTime? firstSeen;

  RelatedVisitor({
    required this.vid,
    this.identifier = '',
    this.ip = '',
    this.country = '',
    this.city = '',
    this.lastSeen,
    this.firstSeen,
  });

  factory RelatedVisitor.fromJson(Map<String, dynamic> j) => RelatedVisitor(
        vid: j['vid']?.toString() ?? j['visitor_id']?.toString() ?? '',
        identifier: j['identifier']?.toString() ?? '',
        ip: j['ip']?.toString() ?? '',
        country: j['country']?.toString() ?? '',
        city: j['city']?.toString() ?? '',
        lastSeen: _parseNullableDate(j['last_seen']),
        firstSeen: _parseNullableDate(j['first_seen']),
      );

  String get displayName => identifier.isNotEmpty
      ? identifier
      : '访客 ${vid.length >= 6 ? vid.substring(0, 6) : vid}';

  String get location {
    final parts = <String>[];
    if (country.isNotEmpty) parts.add(country);
    if (city.isNotEmpty) parts.add(city);
    return parts.join(' · ');
  }
}

class BlockedVisitor {
  final String visitorId;
  final String identifier;
  final String ip;
  final String reason;
  final String blockedBy;
  final DateTime? blockedAt;
  final bool ipBlocked;

  BlockedVisitor({
    required this.visitorId,
    this.identifier = '',
    this.ip = '',
    this.reason = '',
    this.blockedBy = '',
    this.blockedAt,
    this.ipBlocked = false,
  });

  factory BlockedVisitor.fromJson(Map<String, dynamic> j) => BlockedVisitor(
        visitorId: j['visitor_id']?.toString() ?? '',
        identifier: j['identifier']?.toString() ?? '',
        ip: j['ip']?.toString() ?? '',
        reason: j['reason']?.toString() ?? '',
        blockedBy: j['blocked_by']?.toString() ?? '',
        blockedAt: _parseNullableDate(j['blocked_at']),
        ipBlocked: j['ip_blocked'] == true,
      );

  String get displayName => identifier.isNotEmpty
      ? identifier
      : '访客 ${visitorId.length >= 6 ? visitorId.substring(0, 6) : visitorId}';
}

class BlockedVisitorPage {
  final List<BlockedVisitor> items;
  final int total;

  const BlockedVisitorPage({required this.items, required this.total});
}

class StatsRange {
  final int days;
  final String since;
  final String until;

  const StatsRange({this.days = 7, this.since = '', this.until = ''});

  factory StatsRange.fromJson(Map<String, dynamic> j) => StatsRange(
        days: _parseInt(j['days'], 7),
        since: j['since']?.toString() ?? '',
        until: j['until']?.toString() ?? '',
      );
}

class StatsLive {
  final int openConversations;
  final int waitingAgent;
  final int unreadAgentTotal;
  final int unreadVisitorTotal;
  final int onlineVisitors;
  final int onlineAgents;

  const StatsLive({
    this.openConversations = 0,
    this.waitingAgent = 0,
    this.unreadAgentTotal = 0,
    this.unreadVisitorTotal = 0,
    this.onlineVisitors = 0,
    this.onlineAgents = 0,
  });

  factory StatsLive.fromJson(Map<String, dynamic> j) => StatsLive(
        openConversations: _parseInt(j['open_conversations']),
        waitingAgent: _parseInt(j['waiting_agent']),
        unreadAgentTotal: _parseInt(j['unread_agent_total']),
        unreadVisitorTotal: _parseInt(j['unread_visitor_total']),
        onlineVisitors: _parseInt(j['online_visitors']),
        onlineAgents: _parseInt(j['online_agents']),
      );
}

class StatsTotals {
  final int conversations;
  final int visitors;
  final int repliedConversations;
  final int engagedConversations;
  final int closedConversations;
  final int visitorMessages;
  final int agentMessages;
  final int systemMessages;
  final int totalMessages;

  const StatsTotals({
    this.conversations = 0,
    this.visitors = 0,
    this.repliedConversations = 0,
    this.engagedConversations = 0,
    this.closedConversations = 0,
    this.visitorMessages = 0,
    this.agentMessages = 0,
    this.systemMessages = 0,
    this.totalMessages = 0,
  });

  factory StatsTotals.fromJson(Map<String, dynamic> j) => StatsTotals(
        conversations: _parseInt(j['conversations']),
        visitors: _parseInt(j['visitors']),
        repliedConversations: _parseInt(j['replied_conversations']),
        engagedConversations: _parseInt(j['engaged_conversations']),
        closedConversations: _parseInt(j['closed_conversations']),
        visitorMessages: _parseInt(j['visitor_messages']),
        agentMessages: _parseInt(j['agent_messages']),
        systemMessages: _parseInt(j['system_messages']),
        totalMessages: _parseInt(j['total_messages']),
      );

  double get replyRate =>
      engagedConversations > 0 ? repliedConversations / engagedConversations : 0;
  double get engageRate =>
      conversations > 0 ? engagedConversations / conversations : 0;
  double get closeRate =>
      conversations > 0 ? closedConversations / conversations : 0;
}

class StatsDay {
  final String date;
  final int conversations;
  final int visitors;
  final int visitorMessages;
  final int agentMessages;

  const StatsDay({
    required this.date,
    this.conversations = 0,
    this.visitors = 0,
    this.visitorMessages = 0,
    this.agentMessages = 0,
  });

  factory StatsDay.fromJson(Map<String, dynamic> j) => StatsDay(
        date: j['date']?.toString() ?? '',
        conversations: _parseInt(j['conversations']),
        visitors: _parseInt(j['visitors']),
        visitorMessages: _parseInt(j['visitor_messages']),
        agentMessages: _parseInt(j['agent_messages']),
      );
}

class StatsSiteRow {
  final String site;
  final int conversations;
  final int visitors;

  const StatsSiteRow({
    required this.site,
    this.conversations = 0,
    this.visitors = 0,
  });

  factory StatsSiteRow.fromJson(Map<String, dynamic> j) => StatsSiteRow(
        site: j['site']?.toString() ?? '',
        conversations: _parseInt(j['conversations']),
        visitors: _parseInt(j['visitors']),
      );
}

class StatsAgentRow {
  final int agentId;
  final String username;
  final String nickname;
  final int conversations;
  final int replied;
  final int agentMessages;

  const StatsAgentRow({
    required this.agentId,
    this.username = '',
    this.nickname = '',
    this.conversations = 0,
    this.replied = 0,
    this.agentMessages = 0,
  });

  factory StatsAgentRow.fromJson(Map<String, dynamic> j) => StatsAgentRow(
        agentId: _parseInt(j['agent_id']),
        username: j['username']?.toString() ?? '',
        nickname: j['nickname']?.toString() ?? '',
        conversations: _parseInt(j['conversations']),
        replied: _parseInt(j['replied']),
        agentMessages: _parseInt(j['agent_messages']),
      );

  String get displayName => nickname.isNotEmpty ? nickname : username;
}

class StatsData {
  final StatsRange range;
  final StatsLive live;
  final StatsTotals totals;
  final List<StatsDay> daily;
  final List<StatsSiteRow> sites;
  final List<StatsAgentRow> agents;
  final String serverNow;

  const StatsData({
    required this.range,
    required this.live,
    required this.totals,
    this.daily = const [],
    this.sites = const [],
    this.agents = const [],
    this.serverNow = '',
  });

  factory StatsData.fromJson(Map<String, dynamic> j) {
    final rangeMap = j['range'] is Map ? Map<String, dynamic>.from(j['range'] as Map) : const <String, dynamic>{};
    final liveMap = j['live'] is Map ? Map<String, dynamic>.from(j['live'] as Map) : const <String, dynamic>{};
    final totalsMap = j['totals'] is Map ? Map<String, dynamic>.from(j['totals'] as Map) : const <String, dynamic>{};
    final rawDaily = j['daily'];
    final rawSites = j['sites'];
    final rawAgents = j['agents'];
    return StatsData(
      range: StatsRange.fromJson(rangeMap),
      live: StatsLive.fromJson(liveMap),
      totals: StatsTotals.fromJson(totalsMap),
      daily: rawDaily is List
          ? rawDaily.whereType<Map>().map((e) => StatsDay.fromJson(Map<String, dynamic>.from(e))).toList()
          : const [],
      sites: rawSites is List
          ? rawSites.whereType<Map>().map((e) => StatsSiteRow.fromJson(Map<String, dynamic>.from(e))).toList()
          : const [],
      agents: rawAgents is List
          ? rawAgents.whereType<Map>().map((e) => StatsAgentRow.fromJson(Map<String, dynamic>.from(e))).toList()
          : const [],
      serverNow: j['server_now']?.toString() ?? '',
    );
  }
}

class KBFromConvPart {
  final String msgId;
  final String content;
  final String sender;
  final String createdAt;
  final bool needsReview;

  const KBFromConvPart({
    required this.msgId,
    this.content = '',
    this.sender = 'agent',
    this.createdAt = '',
    this.needsReview = false,
  });

  factory KBFromConvPart.fromJson(Map<String, dynamic> j) => KBFromConvPart(
        msgId: j['msg_id']?.toString() ?? '',
        content: j['content']?.toString() ?? '',
        sender: j['sender']?.toString() ?? 'agent',
        createdAt: j['created_at']?.toString() ?? '',
        needsReview: j['needs_review'] == true,
      );
}

class KBFromConvItem {
  final String answerMsgId;
  final int kbId;
  final String existingOrigin;
  final String existingStatus;
  final String existingQuestion;
  final String existingAnswer;
  final bool fromAi;
  final bool needsReview;
  final String question;
  final String answer;
  final List<KBFromConvPart> answerParts;

  const KBFromConvItem({
    required this.answerMsgId,
    this.kbId = 0,
    this.existingOrigin = '',
    this.existingStatus = '',
    this.existingQuestion = '',
    this.existingAnswer = '',
    this.fromAi = false,
    this.needsReview = false,
    this.question = '',
    this.answer = '',
    this.answerParts = const [],
  });

  factory KBFromConvItem.fromJson(Map<String, dynamic> j) {
    final rawParts = j['answer_parts'];
    final parsedParts = rawParts is List && rawParts.isNotEmpty
        ? rawParts
            .whereType<Map>()
            .map((e) => KBFromConvPart.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <KBFromConvPart>[
            KBFromConvPart(
              msgId: j['answer_msg_id']?.toString() ?? '',
              content: j['answer']?.toString() ?? '',
              sender: j['from_ai'] == true ? 'ai' : 'agent',
              needsReview: j['needs_review'] == true,
            ),
          ];
    return KBFromConvItem(
      answerMsgId: j['answer_msg_id']?.toString() ?? '',
      kbId: _parseInt(j['kb_id']),
      existingOrigin: j['existing_origin']?.toString() ?? '',
      existingStatus: j['existing_status']?.toString() ?? '',
      existingQuestion: j['existing_question']?.toString() ?? '',
      existingAnswer: j['existing_answer']?.toString() ?? '',
      fromAi: j['from_ai'] == true,
      needsReview: j['needs_review'] == true,
      question: j['question']?.toString() ?? '',
      answer: j['answer']?.toString() ?? '',
      answerParts: parsedParts,
    );
  }
}

class KBFromConvSaveResult {
  final int created;
  final int updated;
  final int pending;

  const KBFromConvSaveResult({this.created = 0, this.updated = 0, this.pending = 0});

  String get summaryText {
    final parts = <String>[];
    if (created > 0) parts.add('新增 $created 条');
    if (updated > 0) parts.add('更新 $updated 条');
    if (pending > 0) parts.add('待审核 $pending 条');
    return parts.isEmpty ? '已存入知识库' : '已存入知识库：${parts.join('，')}';
  }

  factory KBFromConvSaveResult.fromJson(Map<String, dynamic> j) => KBFromConvSaveResult(
        created: _parseInt(j['created']),
        updated: _parseInt(j['updated']),
        pending: _parseInt(j['pending']),
      );
}

DateTime _parseDate(dynamic v) {
  return _parseNullableDate(v) ?? DateTime.now();
}
