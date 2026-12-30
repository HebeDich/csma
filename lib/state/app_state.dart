import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../api/http_client.dart';
import '../api/models.dart';
import '../api/notification_service.dart';
import '../api/sound.dart' as snd;
import '../api/ws_client.dart';
import '../config/settings.dart';
import 'voice_controller.dart';

/// 全局应用状态。负责：
///   - 维护当前 agent / token / backendUrl
///   - 维护会话列表 + 当前打开的会话消息
///   - 管理唯一 WSS 连接（agent 长连）
///
/// 用 ChangeNotifier + Provider。轻量、零魔法。
class AppState extends ChangeNotifier {
  // ===== Session =====
  String? backendUrl;
  String? token;
  Agent? agent;

  // ===== Conversation list =====
  final List<Conversation> convs = [];
  Conversation? activeConv;
  // [070/090] messages = 「当前活动客户的消息列表」，按 visitorId 聚合跨会话段消息。
  //   进会话先用缓存秒显、再后台增量补；不再每次 clear→空转圈。
  List<Message> messages = [];
  // [090] 按客户(visitorId)聚合的内存消息缓存：cacheKey(visitorId/convId) → 消息列表。
  final Map<String, List<Message>> _msgCache = {};
  // 他人在线接待只读提示：convId → 当前接待客服名称（40303 时记录）
  final Map<String, String> _readOnlyOwnerByConv = {};

  // 分页、筛选、分面与快捷回复状态
  String convMode = 'all'; // 'all' | 'contacted'
  String? selectedSite;
  String? selectedTag;
  int convsTotal = 0;
  bool hasMoreConvs = false;
  bool loadingMoreConvs = false;
  List<SiteFacet> sites = [];
  List<TagFacet> tags = [];
  List<QuickReply> quickReplies = [];

  // 聊天历史翻页与草稿隔离
  final Map<String, bool> _hasMoreHistory = {};
  final Set<String> _loadingMoreHistory = {};
  final Map<String, String> _drafts = {};

  // Typing 节流与下行状态
  DateTime? _lastTypingSentAt;
  String? _lastTypingConvId;
  final Map<String, DateTime> _visitorTypingUntil = {};
  Timer? _typingGcTimer;

  // 前后台状态与通知回调钩子（供 P1-2 / P1-3 接入）
  bool isAppInForeground = true;
  void Function(String convId, String title, String body)? onNewMessageNotify;
  void Function(String callId, String callerName)? onIncomingCallNotify;
  VoidCallback? onCallEndedNotify;

  void setAppForeground(bool fg) {
    isAppInForeground = fg;
  }

  String _cacheKeyForConv(Conversation c) =>
      c.visitorId.isNotEmpty ? 'v:${c.visitorId}' : c.id;

  String _cacheKeyForConvId(String convId) {
    final c = findConvById(convId);
    if (c != null && c.visitorId.isNotEmpty) return 'v:${c.visitorId}';
    return convId;
  }

  String? readOnlyOwnerOf(String convId) => _readOnlyOwnerByConv[convId];

  bool isReadOnlyConv(String convId) {
    final owner = _readOnlyOwnerByConv[convId];
    return owner != null && owner.isNotEmpty;
  }

  bool hasMoreHistory(String convId) => _hasMoreHistory[_cacheKeyForConvId(convId)] ?? true;

  bool isLoadingMoreHistory(String convId) => _loadingMoreHistory.contains(_cacheKeyForConvId(convId));

  bool get loadingMoreHistory =>
      activeConv != null && _loadingMoreHistory.contains(_cacheKeyForConv(activeConv!));

  String getDraft(String convId) => _drafts[convId] ?? '';

  void setDraft(String convId, String text) {
    if (text.isEmpty) {
      _drafts.remove(convId);
    } else {
      _drafts[convId] = text;
    }
  }

  void clearDraft(String convId) {
    _drafts.remove(convId);
  }

  bool isVisitorTyping(String convId) {
    final until = _visitorTypingUntil[convId];
    if (until == null) return false;
    return until.isAfter(DateTime.now());
  }

  // [066] 「全部 / 已联系」过滤模式（同步 [065] admin Console 行为）。
  //   'all'       : 所有会话
  //   'contacted' : 仅已联系会话（c.isContacted）
  // 保留 ValueNotifier 兼容现有 ConversationsPage，并与 convMode 同步。
  final ValueNotifier<String> filterMode = ValueNotifier<String>('all');

  /// [066] 按 filterMode 过滤后的会话列表（UI 列表的真实数据源）。
  List<Conversation> get filteredConvs {
    if (filterMode.value == 'contacted') {
      return convs.where((c) => c.isContacted).toList(growable: false);
    }
    return convs;
  }

  /// [066] 「已联系」计数（用于 SegmentedButton 上的 `已联系 (M)` 标签）。
  int get contactedCount => convs.where((c) => c.isContacted).length;

  /// [066] 切换 filter 并通知 UI；同步更新 convMode 并刷新后端分页列表。
  void setFilterMode(String mode) {
    if (mode != 'all' && mode != 'contacted') return;
    if (filterMode.value == mode && convMode == mode) return;
    filterMode.value = mode;
    convMode = mode;
    notifyListeners();
    refreshConvs();
  }

  // ===== WSS =====
  AgentWS? _ws;
  bool get wsAlive => _ws?.isAlive ?? false;
  // 自己 WSS 连接 ID（从 hello envelope 拿）—— 多端同步去重的关键
  String? myConnId;
  // 最近一次 WS error 帧的错误提示（供 UI 展示 / 排查）
  String? lastWsError;
  // 客服端通知音色（admin 才能拉到完整设置，普通客服 fallback 默认）
  String agentSound = 'agent1';

  // ===== Voice 通话控制器（全局单例，UI 用 ListenableBuilder 监听） =====
  final VoiceController voice = VoiceController();

  Future<void> loadAgentSound() async {
    if (agent?.role != 'admin') return;
    try {
      final s = await Api.getSettings();
      agentSound = (s['agent_notify_sound'] ?? 'agent1').toString();
    } catch (_) {}
  }

  // [064] 监听 Api.authFailedStream：token 完全失效（超过宽限期 / agent 禁用）时
  // 自动清理本地会话让顶层 _Root 跳到 LoginPage（不调 /agent/logout，避免吊销其他端会话）。
  StreamSubscription<void>? _authFailedSub;
  StreamSubscription<String>? _tokenRefreshedSub;

  Future<void> bootstrap() async {
    backendUrl = await Settings.getBackendUrl();
    token = await Settings.getAgentToken();
    final a = await Settings.getAgent();
    if (a != null) agent = Agent.fromJson(a);
    // [064] 订阅 401 失效广播（http_client.dart / ws_client.dart 触发）
    _authFailedSub ??= Api.authFailedStream.listen((_) async {
      if (token == null) return;
      await logout(revokeServer: false);
    });
    // 订阅 token 静默刷新广播，同步内存与 WS 实例中的最新 token
    _tokenRefreshedSub ??= Api.tokenRefreshedStream.listen((newToken) {
      if (newToken.isEmpty) return;
      token = newToken;
      _ws?.updateToken(newToken);
      notifyListeners();
    });
    notifyListeners();
  }

  /// 在恢复前台等时机检查当前 token 是否临期/过期，静默续期。
  Future<void> ensureFreshToken() async {
    final tk = token;
    if (tk == null || tk.isEmpty) return;
    if (!_isTokenExpiringSoon(tk)) return;
    final status = await Api.refreshTokenPublic();
    if (status == TokenRefreshStatus.dead) {
      await Api.notifyAuthFailed();
    }
  }

  static bool _isTokenExpiringSoon(String jwt) {
    try {
      final parts = jwt.split('.');
      if (parts.length != 3) return false;
      var payload = parts[1].replaceAll('-', '+').replaceAll('_', '/');
      payload = payload.padRight(payload.length + (4 - payload.length % 4) % 4, '=');
      final decoded = jsonDecode(utf8.decode(base64.decode(payload)));
      if (decoded is Map && decoded['exp'] is int) {
        final expMs = (decoded['exp'] as int) * 1000;
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        // 距离过期不足 1 天时主动续期（配合 7 天 TTL，日常使用基本不会等到真正过期）
        return (expMs - nowMs) < const Duration(hours: 24).inMilliseconds;
      }
    } catch (_) {}
    return false;
  }

  @override
  void dispose() {
    _authFailedSub?.cancel();
    _authFailedSub = null;
    _tokenRefreshedSub?.cancel();
    _tokenRefreshedSub = null;
    _typingGcTimer?.cancel();
    _typingGcTimer = null;
    filterMode.dispose();
    super.dispose();
  }

  // ===== Login / Logout =====
  /// 登录并返回后端完整结果（code / msg / captcha_id / captcha_svg 等），
  /// 成功时返回 `{'code': 0}`，方便 LoginPage 处理 40105 / 40106 图形验证码等分支。
  Future<Map<String, dynamic>> login(
    String username,
    String password, {
    String? captchaId,
    String? captchaCode,
  }) async {
    try {
      final r = await Api.login(
        username,
        password,
        captchaId: captchaId,
        captchaCode: captchaCode,
      );
      if (r['code'] != 0) {
        return {
          'code': r['code'],
          'msg': r['msg']?.toString() ?? '登录失败',
          if (r['captcha_id'] != null) 'captcha_id': r['captcha_id']?.toString(),
          if (r['captcha_svg'] != null) 'captcha_svg': r['captcha_svg']?.toString(),
        };
      }
      final tk = r['token']?.toString() ?? '';
      final ag = Agent.fromJson(Map<String, dynamic>.from(r['agent'] ?? {}));
      await Settings.setSession(tk, ag.toJson());
      Api.invalidate();
      token = tk;
      agent = ag;
      notifyListeners();
      return {'code': 0};
    } catch (e) {
      return {'code': -1, 'msg': '网络错误：$e'};
    }
  }

  Future<void> logout({bool revokeServer = true}) async {
    if (revokeServer) {
      await Api.logout();
    }
    stopWs();
    try {
      await NotificationService.instance.stopKeepAlive();
      await NotificationService.instance.cancelIncomingCallNotification();
    } catch (_) {}
    convs.clear();
    activeConv = null;
    messages = [];
    _msgCache.clear();                   // [070] 清内存缓存
    _readOnlyOwnerByConv.clear();
    _hasMoreHistory.clear();
    _loadingMoreHistory.clear();
    _drafts.clear();
    _visitorTypingUntil.clear();
    _typingGcTimer?.cancel();
    _typingGcTimer = null;
    sites = [];
    tags = [];
    quickReplies = [];
    convsTotal = 0;
    hasMoreConvs = false;
    loadingMoreConvs = false;
    await Settings.clearMessageCache();  // [070] 清持久化缓存（换账号不串数据）
    await Settings.clearSession();
    Api.invalidate();
    token = null;
    agent = null;
    notifyListeners();
  }

  Future<void> setBackend(String url) async {
    // 后端地址固定为 Settings.fixedBackendUrl，不再支持切换。
    backendUrl = Settings.fixedBackendUrl;
    notifyListeners();
  }

  // ===== Conversations =====
  Conversation? findConvById(String convId) {
    for (final c in convs) {
      if (c.id == convId) return c;
    }
    if (activeConv?.id == convId) return activeConv;
    return null;
  }

  Conversation? findConvByVisitorId(String visitorId) {
    for (final c in convs) {
      if (c.visitorId == visitorId) return c;
    }
    if (activeConv?.visitorId == visitorId) return activeConv;
    return null;
  }

  Future<void> refreshConvs() async {
    try {
      final page = await Api.listConvsPage(
        mode: convMode == 'contacted' ? 'contacted' : null,
        limit: 50,
        offset: 0,
        site: selectedSite,
        tag: selectedTag,
      );
      final sorted = List<Conversation>.from(page.items)
        ..sort(compareConversations);
      convs
        ..clear()
        ..addAll(sorted);
      convsTotal = page.total;
      hasMoreConvs = page.items.length >= 50 && convs.length < page.total;
      // 同步刷新 activeConv 引用（若仍在列表中）
      if (activeConv != null) {
        final idx = convs.indexWhere((c) => c.id == activeConv!.id);
        if (idx >= 0) {
          activeConv = convs[idx];
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> loadMoreConvs() async {
    if (loadingMoreConvs || !hasMoreConvs) return;
    loadingMoreConvs = true;
    notifyListeners();
    try {
      final page = await Api.listConvsPage(
        mode: convMode == 'contacted' ? 'contacted' : null,
        limit: 50,
        offset: convs.length,
        site: selectedSite,
        tag: selectedTag,
      );
      final byId = <String, Conversation>{
        for (final c in convs) c.id: c,
      };
      for (final c in page.items) {
        byId[c.id] = c;
      }
      final merged = byId.values.toList()..sort(compareConversations);
      convs
        ..clear()
        ..addAll(merged);
      convsTotal = page.total;
      hasMoreConvs = page.items.length >= 50 && convs.length < page.total;
    } catch (_) {
    } finally {
      loadingMoreConvs = false;
      notifyListeners();
    }
  }

  Future<void> setConvFilter({
    String? mode,
    String? site,
    String? tag,
    bool clearSite = false,
    bool clearTag = false,
  }) async {
    if (mode != null && (mode == 'all' || mode == 'contacted')) {
      convMode = mode;
      if (filterMode.value != mode) {
        filterMode.value = mode;
      }
    }
    if (clearSite) {
      selectedSite = null;
    } else if (site != null) {
      selectedSite = site.isEmpty ? null : site;
    }
    if (clearTag) {
      selectedTag = null;
    } else if (tag != null) {
      selectedTag = tag.isEmpty ? null : tag;
    }
    notifyListeners();
    await refreshConvs();
  }

  Future<void> loadFacets() async {
    try {
      final results = await Future.wait<dynamic>([
        Api.listSites().catchError((_) => <SiteFacet>[]),
        Api.listTags().catchError((_) => <TagFacet>[]),
      ]);
      sites = results[0] as List<SiteFacet>;
      tags = results[1] as List<TagFacet>;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> loadQuickReplies() async {
    try {
      quickReplies = await Api.listQuickReplies();
      notifyListeners();
    } catch (_) {}
  }

  Future<String?> createQuickReply({
    required String scope,
    required String title,
    required String content,
    int sortOrder = 0,
  }) async {
    try {
      final r = await Api.createQuickReply(
        scope: scope,
        title: title,
        content: content,
        sortOrder: sortOrder,
      );
      if (r['code'] != 0) {
        return r['msg']?.toString() ?? '新建快捷回复失败';
      }
      await loadQuickReplies();
      return null;
    } catch (e) {
      return '新建快捷回复失败：$e';
    }
  }

  Future<String?> updateQuickReply(
    int id, {
    required String title,
    required String content,
    int sortOrder = 0,
  }) async {
    try {
      final r = await Api.updateQuickReply(
        id,
        title: title,
        content: content,
        sortOrder: sortOrder,
      );
      if (r['code'] != 0) {
        return r['msg']?.toString() ?? '更新快捷回复失败';
      }
      await loadQuickReplies();
      return null;
    } catch (e) {
      return '更新快捷回复失败：$e';
    }
  }

  Future<String?> deleteQuickReply(int id) async {
    try {
      final r = await Api.deleteQuickReply(id);
      if (r['code'] != 0) {
        return r['msg']?.toString() ?? '删除快捷回复失败';
      }
      await loadQuickReplies();
      return null;
    } catch (e) {
      return '删除快捷回复失败：$e';
    }
  }

  void _replaceConv(Conversation updated, {bool resort = true}) {
    final idx = convs.indexWhere((c) => c.id == updated.id);
    if (idx >= 0) {
      convs[idx] = updated;
      if (resort) convs.sort(compareConversations);
    }
    if (activeConv?.id == updated.id) {
      activeConv = updated;
    }
  }

  Future<void> pinVisitor(Conversation c, bool pinned) async {
    final optimistic = c.copyWith(
      pinned: pinned,
      pinnedAt: pinned ? DateTime.now() : null,
      clearPinnedAt: !pinned,
    );
    _replaceConv(optimistic);
    notifyListeners();
    try {
      await Api.setVisitorPinned(c.visitorId, pinned);
    } finally {
      await refreshConvs();
    }
  }

  Future<void> setVisitorUnread(Conversation c, bool unread) async {
    final optimistic = c.copyWith(
      markedUnread: unread,
      unread: unread ? (c.unread > 0 ? c.unread : 1) : 0,
    );
    _replaceConv(optimistic);
    notifyListeners();
    try {
      await Api.setVisitorUnread(c.visitorId, unread);
      if (!unread && c.unread > 0) {
        try {
          await Api.markRead(c.id);
        } catch (_) {
          _sendRead(c.id);
        }
      }
    } finally {
      await refreshConvs();
    }
  }

  Future<void> closeConv(Conversation c) async {
    final optimistic = c.copyWith(
      status: 'closed',
      botState: 'off',
      awaitingReply: false,
      unread: 0,
    );
    _replaceConv(optimistic);
    notifyListeners();
    try {
      await Api.closeConv(c.id);
    } finally {
      await refreshConvs();
    }
  }

  Future<void> blockVisitor(
    Conversation c, {
    required bool blocked,
    String reason = '',
    bool blockIp = false,
  }) async {
    if (blocked) {
      final optimistic = c.copyWith(
        status: 'closed',
        botState: 'off',
        awaitingReply: false,
        markedUnread: false,
        unread: 0,
      );
      _replaceConv(optimistic);
      notifyListeners();
    }
    try {
      await Api.setVisitorBlocked(
        c.visitorId,
        blocked: blocked,
        reason: reason,
        blockIp: blockIp,
      );
    } finally {
      await refreshConvs();
    }
  }

  Future<void> deleteVisitor(Conversation c) async {
    await deleteVisitorsBatch([c.visitorId]);
  }

  Future<BatchActionResult> clearVisitorsAwaitingReply(List<String> visitorIds) async {
    final ids = visitorIds.where((e) => e.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return const BatchActionResult();
    for (var i = 0; i < convs.length; i++) {
      if (ids.contains(convs[i].visitorId)) {
        convs[i] = convs[i].copyWith(awaitingReply: false);
      }
    }
    if (activeConv != null && ids.contains(activeConv!.visitorId)) {
      activeConv = activeConv!.copyWith(awaitingReply: false);
    }
    notifyListeners();
    try {
      return await Api.clearVisitorsAwaitingReply(ids);
    } finally {
      await refreshConvs();
    }
  }

  Future<BatchActionResult> closeVisitorsConversations(List<String> visitorIds) async {
    final ids = visitorIds.where((e) => e.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return const BatchActionResult();
    for (var i = 0; i < convs.length; i++) {
      if (ids.contains(convs[i].visitorId)) {
        convs[i] = convs[i].copyWith(
          status: 'closed',
          botState: 'off',
          awaitingReply: false,
          unread: 0,
        );
      }
    }
    if (activeConv != null && ids.contains(activeConv!.visitorId)) {
      activeConv = activeConv!.copyWith(
        status: 'closed',
        botState: 'off',
        awaitingReply: false,
        unread: 0,
      );
    }
    notifyListeners();
    try {
      return await Api.closeVisitorsConversations(ids);
    } finally {
      await refreshConvs();
    }
  }

  Future<BatchActionResult> deleteVisitorsBatch(List<String> visitorIds) async {
    final ids = visitorIds.where((e) => e.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return const BatchActionResult();
    final removedConvIds = convs
        .where((item) => ids.contains(item.visitorId))
        .map((item) => item.id)
        .toList();
    convs.removeWhere((item) => ids.contains(item.visitorId));
    for (final vid in ids) {
      _msgCache.remove('v:$vid');
      _hasMoreHistory.remove('v:$vid');
    }
    for (final cid in removedConvIds) {
      _msgCache.remove(cid);
      _hasMoreHistory.remove(cid);
      _drafts.remove(cid);
      _readOnlyOwnerByConv.remove(cid);
    }
    if (activeConv != null && ids.contains(activeConv!.visitorId)) {
      activeConv = null;
      messages = [];
      loadingMessages = false;
    }
    notifyListeners();
    try {
      return await Api.deleteVisitorsWithResult(ids);
    } finally {
      await refreshConvs();
    }
  }

  // ===== Visitor Profile & AI Reject =====
  Future<VisitorProfile?> loadVisitorProfile(String vid) async {
    try {
      return await Api.getVisitorProfile(vid);
    } catch (_) {
      return null;
    }
  }

  Future<String?> saveVisitorProfile(
    String vid, {
    required String note,
    required List<String> tags,
  }) async {
    try {
      await Api.saveVisitorProfile(vid, note: note, tags: tags);
      final normalizedTags = List<String>.from(tags);
      for (var i = 0; i < convs.length; i++) {
        if (convs[i].visitorId == vid) {
          convs[i] = convs[i].copyWith(note: note, tags: normalizedTags);
        }
      }
      if (activeConv?.visitorId == vid) {
        activeConv = activeConv!.copyWith(note: note, tags: normalizedTags);
      }
      notifyListeners();
      return null;
    } catch (e) {
      return '保存客户资料失败：$e';
    }
  }

  // 标记答得不对：只下架对应知识并标错该条消息，绝不把会话改为 human / pending_human。
  // 转人工只能由访客手动点按钮，或客服自己手动接管会话。
  Future<String?> rejectAiReply(String convId, Message msg) async {
    try {
      final res = await Api.rejectAiReply(msg.id);
      if (res['code'] != 0) {
        return res['msg']?.toString() ?? '操作失败';
      }
      _applyLocalAiRejected(convId, msg.id);
      return null;
    } catch (e) {
      return '提交纠错失败：$e';
    }
  }

  void _applyLocalAiRejected(String convId, String msgId) {
    final keys = <String>{
      _cacheKeyForConvId(convId),
      if (activeConv != null) _cacheKeyForConv(activeConv!),
    };
    var touched = false;
    bool markInList(List<Message>? list) {
      if (list == null) return false;
      var changed = false;
      for (var i = 0; i < list.length; i++) {
        if (list[i].id == msgId && !list[i].aiRejected) {
          list[i] = list[i].copyWith(aiRejected: true);
          changed = true;
        }
      }
      return changed;
    }

    for (final key in keys) {
      if (markInList(_msgCache[key])) {
        touched = true;
        _persist(key);
      }
    }
    if (markInList(messages)) touched = true;
    if (touched) notifyListeners();
  }

  Future<String?> recallMessage(String convId, Message msg) async {
    try {
      final res = await Api.recallMessage(msg.id);
      if (res['code'] != 0) {
        return res['msg']?.toString() ?? '撤回失败';
      }
      _applyLocalRecall(convId, msg.id);
      refreshConvs();
      return null;
    } catch (e) {
      return '撤回失败：$e';
    }
  }

  void _applyLocalRecall(String convId, String msgId) {
    final resolvedKey = convId.isNotEmpty ? _cacheKeyForConvId(convId) : '';
    final targetKeys = resolvedKey.isNotEmpty && _msgCache.containsKey(resolvedKey)
        ? <String>[resolvedKey]
        : _msgCache.keys.toList(growable: false);
    var changed = false;
    String? matchedConvId;
    List<Message>? matchedList;
    int matchedIdx = -1;

    for (final key in targetKeys) {
      final list = _msgCache[key];
      if (list == null) continue;
      final idx = list.indexWhere((m) => m.id == msgId);
      if (idx >= 0) {
        final realConvId = list[idx].convId.isNotEmpty ? list[idx].convId : convId;
        list[idx] = list[idx].copyWith(
          recalled: true,
          content: '',
          mediaUrl: '',
          mediaKind: '',
          mediaName: '',
        );
        if (activeConv != null && _cacheKeyForConv(activeConv!) == key) {
          messages = list;
        }
        _persist(key);
        changed = true;
        matchedConvId = realConvId;
        matchedList = list;
        matchedIdx = idx;
        break;
      }
    }
    if (!changed && activeConv != null && (convId.isEmpty || activeConv!.id == convId)) {
      final idx = messages.indexWhere((m) => m.id == msgId);
      if (idx >= 0) {
        messages[idx] = messages[idx].copyWith(
          recalled: true,
          content: '',
          mediaUrl: '',
          mediaKind: '',
          mediaName: '',
        );
        changed = true;
        matchedConvId = activeConv!.id;
        matchedList = messages;
        matchedIdx = idx;
      }
    }
    if (changed && matchedConvId != null && matchedList != null && matchedIdx >= 0) {
      int lastNonPageNavIdx = -1;
      for (var i = matchedList.length - 1; i >= 0; i--) {
        final item = matchedList[i];
        if (!item.isPageNavigation && item.extraKind != 'page_navigation') {
          lastNonPageNavIdx = i;
          break;
        }
      }
      if (lastNonPageNavIdx == matchedIdx) {
        final conv = findConvById(matchedConvId);
        if (conv != null) {
          _replaceConv(conv.copyWith(lastMessagePreview: '[已撤回]'), resort: false);
        } else if (activeConv?.id == matchedConvId) {
          activeConv = activeConv!.copyWith(lastMessagePreview: '[已撤回]');
        }
      }
    }
    if (changed) notifyListeners();
  }

  // ===== Typing =====
  void sendTyping(String convId) {
    if (convId.isEmpty) return;
    final now = DateTime.now();
    if (_lastTypingConvId == convId &&
        _lastTypingSentAt != null &&
        now.difference(_lastTypingSentAt!).inMilliseconds < 1500) {
      return;
    }
    final ok = _ws?.send({
      'type': 'typing',
      'conv': convId,
    }) ?? false;
    if (ok) {
      _lastTypingConvId = convId;
      _lastTypingSentAt = now;
    }
  }

  void _scheduleTypingGc() {
    _typingGcTimer?.cancel();
    _typingGcTimer = null;
    if (_visitorTypingUntil.isEmpty) return;
    final now = DateTime.now();
    DateTime? earliest;
    for (final until in _visitorTypingUntil.values) {
      if (earliest == null || until.isBefore(earliest)) {
        earliest = until;
      }
    }
    if (earliest == null) return;
    final wait = earliest.difference(now);
    final delay = wait.isNegative
        ? const Duration(milliseconds: 50)
        : wait + const Duration(milliseconds: 50);
    _typingGcTimer = Timer(delay, () {
      final cur = DateTime.now();
      final beforeCount = _visitorTypingUntil.length;
      _visitorTypingUntil.removeWhere((_, until) => !until.isAfter(cur));
      if (_visitorTypingUntil.isNotEmpty) {
        _scheduleTypingGc();
      } else {
        _typingGcTimer = null;
      }
      if (_visitorTypingUntil.length != beforeCount) {
        notifyListeners();
      }
    });
  }

  /// [051] 加载状态标志：openConv 立刻返、ChatPage 据此显示 spinner
  /// true = 后台 HTTP 拉消息中；false = 拉完（或失败/无消息）
  bool loadingMessages = false;

  /// [070] 即时切换 + 微信级秒显。三段式：
  ///   1) 内存缓存有 → 立即显示，0 转圈
  ///   2) 内存没有 → 读持久化缓存（冷启动场景），读到立刻显示停转圈
  ///   3) 后台同步：有本地真实消息走「增量」(after) 只补新的，否则「全量」首拉；merge 去重后落盘
  /// 防 race：所有回调都用 reqConvId 快照守卫，用户快速切走时旧结果不污染新会话。
  void openConv(Conversation c) {
    activeConv = c;
    final reqConvId = c.id;
    final reqVisitorId = c.visitorId;
    final cacheKey = _cacheKeyForConv(c);
    final mem = _msgCache[cacheKey];
    if (mem != null && mem.isNotEmpty) {
      messages = mem;            // 内存缓存秒显，完全不转圈
      loadingMessages = false;
    } else {
      messages = _msgCache[cacheKey] = <Message>[];
      loadingMessages = true;    // 内存没有 → 先转圈，下面尽快用持久化/网络填上
    }
    notifyListeners();

    () async {
      // 第二段：内存空 → 读持久化缓存
      if (messages.isEmpty) {
        try {
          final pj = await Settings.getCachedMessages(cacheKey);
          if (activeConv?.id == reqConvId && pj.isNotEmpty) {
            final pcached = pj.map(Message.fromJson).toList()
              ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
            _msgCache[cacheKey] = pcached;
            messages = pcached;
            loadingMessages = false;
            notifyListeners();
          }
        } catch (_) {}
      }
      // 第三段：后台同步（按客户 visitorId 聚合跨会话段历史，对齐 Web 端）
      try {
        final lastReal = _lastRealMessageId(cacheKey);
        final raw = reqVisitorId.isNotEmpty
            ? (lastReal != null
                ? await Api.listVisitorMessages(reqVisitorId, after: lastReal, limit: 200)
                : await Api.listVisitorMessages(reqVisitorId, limit: 50))
            : (lastReal != null
                ? await Api.listMessages(reqConvId, after: lastReal, limit: 200)
                : await Api.listMessages(reqConvId, limit: 50));
        if (activeConv?.id != reqConvId) return;
        final fetched = raw.map(Message.fromJson).toList();
        if (lastReal == null) {
          _hasMoreHistory[cacheKey] = fetched.length >= 50;
        }
        _mergeMessages(cacheKey, fetched, replace: lastReal == null);
        final assignRes = await Api.assignConvResult(reqConvId, connId: myConnId);
        if (activeConv?.id != reqConvId) return;
        if (assignRes['code'] == 40303) {
          final owner = assignRes['owner']?.toString() ?? '其他客服';
          _readOnlyOwnerByConv[reqConvId] = owner;
        } else {
          _readOnlyOwnerByConv.remove(reqConvId);
          final latestConv = findConvById(reqConvId);
          if (latestConv != null) {
            _replaceConv(latestConv.copyWith(unread: 0), resort: false);
          } else {
            c.unread = 0;
          }
          for (final m in messages) {
            if (m.sender == 'visitor') m.read = true;
          }
          _sendRead(reqConvId);
        }
        _persist(cacheKey);
      } catch (_) {
        // 静默：网络出错时已显示的缓存不受影响；无缓存则保持空
      } finally {
        if (activeConv?.id == reqConvId) {
          loadingMessages = false;
          notifyListeners();
        }
      }
    }();
  }

  /// 向上翻页加载更早的历史消息（按客户跨会话段每次 50 条）。
  Future<void> loadOlderMessages(String convId) async {
    final conv = findConvById(convId);
    final cacheKey = conv != null ? _cacheKeyForConv(conv) : _cacheKeyForConvId(convId);
    if (_loadingMoreHistory.contains(cacheKey) || !hasMoreHistory(convId)) return;
    final oldestId = _oldestRealMessageId(cacheKey);
    if (oldestId == null) {
      _hasMoreHistory[cacheKey] = false;
      notifyListeners();
      return;
    }
    _loadingMoreHistory.add(cacheKey);
    notifyListeners();
    try {
      final raw = (conv != null && conv.visitorId.isNotEmpty)
          ? await Api.listVisitorMessages(conv.visitorId, before: oldestId, limit: 50)
          : await Api.listMessages(convId, before: oldestId, limit: 50);
      final fetched = raw.map(Message.fromJson).toList();
      if (fetched.length < 50) {
        _hasMoreHistory[cacheKey] = false;
      }
      if (fetched.isNotEmpty) {
        _mergeMessages(cacheKey, fetched, replace: false);
        _persist(cacheKey);
      }
    } catch (_) {
    } finally {
      _loadingMoreHistory.remove(cacheKey);
      notifyListeners();
    }
  }

  bool _isLocalOptimistic(Message m) =>
      m.id.startsWith('local-') || m.sendStatus != 'sent';

  /// 某会话内存缓存里最早的一条「真实」消息 id（跳过乐观消息），用于向上翻页 before。
  String? _oldestRealMessageId(String convId) {
    final list = _msgCache[convId];
    if (list == null) return null;
    for (var i = 0; i < list.length; i++) {
      if (!_isLocalOptimistic(list[i]) && list[i].id.isNotEmpty) {
        return list[i].id;
      }
    }
    return null;
  }

  /// [070] 某会话内存缓存里最后一条「真实」消息 id（跳过乐观消息），用于增量 after。
  String? _lastRealMessageId(String convId) {
    final list = _msgCache[convId];
    if (list == null) return null;
    for (var i = list.length - 1; i >= 0; i--) {
      if (!_isLocalOptimistic(list[i])) return list[i].id;
    }
    return null;
  }

  /// [070] 合并服务器消息到会话缓存。
  ///   replace=true（全量）以服务器列表为基础，同时保留 openConv 期间通过 WSS 刚收到的
  ///   时间戳晚于接口返回最新消息的真实消息（避免被覆盖丢弃）；replace=false（增量）并入已有真实消息。
  ///   去重按 message.id；乐观消息：已被服务器确认（同 id / clientId / agent+content+media+时间≈）的丢弃，
  ///   未确认的保留继续显示。最后按 createdAt 排序。
  void _mergeMessages(String convId, List<Message> incoming, {required bool replace}) {
    final cur = _msgCache[convId] ?? <Message>[];
    final localPending = cur.where(_isLocalOptimistic).toList();
    final byId = <String, Message>{};
    if (!replace) {
      for (final m in cur) {
        if (!_isLocalOptimistic(m)) byId[m.id] = m;
      }
    } else {
      DateTime? latestIncoming;
      for (final m in incoming) {
        if (latestIncoming == null || m.createdAt.isAfter(latestIncoming)) {
          latestIncoming = m.createdAt;
        }
      }
      for (final m in cur) {
        if (!_isLocalOptimistic(m) &&
            (latestIncoming == null || m.createdAt.isAfter(latestIncoming))) {
          byId[m.id] = m;
        }
      }
    }
    for (final m in incoming) {
      byId[m.id] = m;
    }
    final realList = byId.values.toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    bool confirmed(Message lo) => realList.any((r) =>
        r.id == lo.id ||
        (lo.clientId != null && r.id == lo.clientId) ||
        (r.sender == 'agent' &&
            r.content == lo.content &&
            r.mediaUrl == lo.mediaUrl &&
            (r.createdAt.difference(lo.createdAt).inSeconds).abs() <= 120));
    final stillPending = localPending.where((lo) => !confirmed(lo)).toList();
    final merged = <Message>[...realList, ...stillPending]
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    _msgCache[convId] = merged;
    if (activeConv != null && _cacheKeyForConv(activeConv!) == convId) {
      messages = merged;
    }
  }

  /// [070] 会话消息落盘（只存真实消息，不存乐观消息）。fire-and-forget。
  void _persist(String cacheKey) {
    final list = _msgCache[cacheKey];
    if (list == null) return;
    final real = list
        .where((m) => !_isLocalOptimistic(m))
        .map((m) => m.toCacheJson())
        .toList();
    Settings.setCachedMessages(cacheKey, real);
  }

  void closeActive() {
    // [070] 离开会话：保留 _msgCache 供下次秒显，只把当前指针置空 + 落盘最新真实消息。
    final c = activeConv;
    final key = c != null ? _cacheKeyForConv(c) : null;
    activeConv = null;
    messages = [];
    loadingMessages = false;
    notifyListeners();
    if (key != null) _persist(key);
  }

  // [068] 防 race 设计说明（mobile 端）：
  //   mobile_app 现状已天然不串台 —— ChatPage 是 push 新页面方式打开，
  //   每个 conv 对应一个独立 _ChatPageState 实例，其 _input (TextEditingController)
  //   随 ChatPage 生命周期独立创建/销毁（见 chat_page.dart line 19 / line 38-43），
  //   切换会话走 pop+push 必然换新实例，输入框文本 0 串台。
  //   但仍按「snapshot-on-entry」防御范式（与 admin Console [068] 对齐）：
  //   在 sendChat / uploadAndSendFile 入口立即锁定 convId snapshot，
  //   后续 ws.send 的 conv 字段、Message.convId、本地乐观渲染守卫全部使用 snapshot，
  //   防止未来重构在函数体中多次读 activeConv.id 时被中途切走的 race 触发数据错配。
  String _nextClientId() => 'c-${DateTime.now().microsecondsSinceEpoch}';

  Future<void> sendChat(String text) async {
    final conv = activeConv;
    if (conv == null || text.trim().isEmpty || agent == null) return;
    final convIdSnap = conv.id;              // [068] 入口锁定 conv，杜绝中途切走
    final cacheKeySnap = _cacheKeyForConv(conv);
    final textSnap = text.trim();            // [068] 入口锁定文本
    final now = DateTime.now();
    final clientId = _nextClientId();
    final sentOk = _ws?.send({
      'type': 'chat',
      'id': clientId,
      'client_id': clientId,
      'conv': convIdSnap,
      'content': textSnap,
      'ts': now.millisecondsSinceEpoch,
      'prio': 0,
    }) ?? false;
    final msg = Message(
      id: clientId,
      clientId: clientId,
      sendStatus: sentOk ? 'sending' : 'failed',
      convId: convIdSnap,
      sender: 'agent',
      senderRef: agent!.id.toString(),
      content: textSnap,
      createdAt: now,
    );
    final list = _msgCache.putIfAbsent(cacheKeySnap, () => <Message>[]);
    list.add(msg);
    if (sentOk) {
      clearDraft(convIdSnap);
    }
    if (activeConv != null && _cacheKeyForConv(activeConv!) == cacheKeySnap) {
      messages = list;
      notifyListeners();
    }
  }

  /// sendChat 别名，方便语义化调用。
  Future<void> sendText(String text) => sendChat(text);

  /// [041] 客服上传文件并发出 media 消息（图片 / 文件，跟 admin web Console.vue 对齐）。
  /// 失败返回 false，调用方可用来 toast / 重试。
  /// [068] 入口 snapshot convIdSnap，上传 / ws.send / 乐观渲染全部锁定原 conv，
  ///   防止上传期间 (await Api.uploadFile) 用户切走导致文件挂到错误会话。
  Future<bool> uploadAndSendFile(File file) async {
    final conv = activeConv;
    if (conv == null || agent == null) return false;
    final convIdSnap = conv.id;              // [068] 入口锁定 conv
    final cacheKeySnap = _cacheKeyForConv(conv);
    final res = await Api.uploadFile(file, convIdSnap);
    if (res == null) return false;
    final url = res['url']?.toString() ?? '';
    if (url.isEmpty) return false;
    final kind = res['kind']?.toString() ?? '';
    final name = res['name']?.toString() ?? '';
    final size = (res['size'] is int) ? res['size'] as int : 0;
    final now = DateTime.now();
    final clientId = _nextClientId();
    final sentOk = _ws?.send({
      'type': 'chat',
      'id': clientId,
      'client_id': clientId,
      'conv': convIdSnap,
      'content': '',
      'media': url,
      'mkind': kind,
      'mname': name,
      'msize': size,
      'ts': now.millisecondsSinceEpoch,
      'prio': 0,
    }) ?? false;
    final msg = Message(
      id: clientId,
      clientId: clientId,
      sendStatus: sentOk ? 'sending' : 'failed',
      convId: convIdSnap,
      sender: 'agent',
      senderRef: agent!.id.toString(),
      content: '',
      mediaUrl: url,
      mediaKind: kind,
      mediaName: name,
      createdAt: now,
    );
    final list = _msgCache.putIfAbsent(cacheKeySnap, () => <Message>[]);
    list.add(msg);
    if (activeConv != null && _cacheKeyForConv(activeConv!) == cacheKeySnap) {
      messages = list;
      notifyListeners();
    }
    return true;
  }

  /// 点击失败消息触发重发：沿用/补齐 clientId，状态切回 'sending' 后重新发送 WS chat 帧。
  Future<void> retrySendMessage(String convId, Message msg) async {
    if (agent == null) return;
    final cacheKey = _cacheKeyForConvId(convId);
    final list = _msgCache[cacheKey] ?? _msgCache[convId];
    if (list == null) return;
    final idx = list.indexWhere((m) =>
        (msg.clientId != null && m.clientId == msg.clientId) || m.id == msg.id);
    if (idx < 0) return;

    final cid = (msg.clientId != null && msg.clientId!.isNotEmpty)
        ? msg.clientId!
        : _nextClientId();
    final now = DateTime.now();
    final payload = <String, dynamic>{
      'type': 'chat',
      'id': cid,
      'client_id': cid,
      'conv': convId,
      'content': msg.content,
      'ts': now.millisecondsSinceEpoch,
      'prio': 0,
      if (msg.mediaUrl.isNotEmpty) 'media': msg.mediaUrl,
      if (msg.mediaKind.isNotEmpty) 'mkind': msg.mediaKind,
      if (msg.mediaName.isNotEmpty) 'mname': msg.mediaName,
    };
    final sentOk = _ws?.send(payload) ?? false;
    list[idx] = list[idx].copyWith(
      clientId: cid,
      sendStatus: sentOk ? 'sending' : 'failed',
    );
    if (activeConv != null && _cacheKeyForConv(activeConv!) == cacheKey) {
      messages = list;
    }
    notifyListeners();
  }

  /// 按 clientId（或匹配消息 id）更新会话缓存中的消息；convId 为空时遍历所有缓存兜底。
  void _updateMessageByClientId({
    required String convId,
    required String clientId,
    required Message Function(Message m) updater,
    bool persistAfter = false,
  }) {
    final resolvedKey = convId.isNotEmpty ? _cacheKeyForConvId(convId) : '';
    final targetKeys = resolvedKey.isNotEmpty && _msgCache.containsKey(resolvedKey)
        ? <String>[resolvedKey]
        : _msgCache.keys.toList(growable: false);
    var changed = false;
    for (final key in targetKeys) {
      final list = _msgCache[key];
      if (list == null) continue;
      final idx = list.indexWhere((m) => m.clientId == clientId || m.id == clientId);
      if (idx >= 0) {
        list[idx] = updater(list[idx]);
        if (activeConv != null && _cacheKeyForConv(activeConv!) == key) {
          messages = list;
        }
        if (persistAfter) _persist(key);
        changed = true;
        break;
      }
    }
    if (changed) notifyListeners();
  }

  void _sendRead(String convId) {
    _ws?.send({
      'type': 'read',
      'conv': convId,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  // ===== WSS =====
  void startWs() {
    if (_ws != null || backendUrl == null || token == null) return;
    final wsBase = Settings.httpToWs(backendUrl!);
    _ws = AgentWS(
      wsBaseUrl: wsBase,
      token: token!,
      onOpen: () => notifyListeners(),
      onClose: () => notifyListeners(),
      onEnvelope: _onEnvelope,
    );
    _ws!.start();
    // 注入信令发送 + agent 身份到 VoiceController
    voice.sendEnvelope = (m) => _ws?.send(m);
    voice.agentId = agent?.id.toString() ?? '';
    voice.agentNickname = agent?.nickname ?? '';
  }

  void stopWs() {
    _ws?.stop();
    _ws = null;
    myConnId = null;
  }

  void _onEnvelope(Map<String, dynamic> env) {
    final type = env['type']?.toString();
    if (type == 'pong') return;
    // 语音通话信令统一分发到 VoiceController（独立状态机，不污染 AppState）
    if (type != null && type.startsWith('voice_')) {
      voice.handleSignal(env);
      if (type == 'voice_call') {
        final extra = env['extra'] is Map ? env['extra'] as Map : null;
        final callId = extra?['call_id']?.toString() ?? '';
        final fromStr = env['from']?.toString() ?? '';
        final vid = fromStr.contains(':') ? fromStr.split(':').last : fromStr;
        String callerName = voice.callerLabel;
        if (callerName.isEmpty) {
          callerName = vid.length >= 6 ? '访客 ${vid.substring(0, 6)}' : '访客';
        }
        for (final c in convs) {
          if (c.visitorId == vid && vid.isNotEmpty) {
            callerName = c.titleWithNote;
            break;
          }
        }
        onIncomingCallNotify?.call(callId, callerName);
      } else if (type == 'voice_taken' || type == 'voice_end' || type == 'voice_finished') {
        onCallEndedNotify?.call();
      }
      return;
    }
    if (type == 'hello') {
      // 记住自己 connID（多端去重必需）
      final extra = env['extra'];
      if (extra is Map && extra['conn_id'] is String) {
        myConnId = extra['conn_id'] as String;
      }
      return;
    }
    if (type == 'sys' ||
        type == 'conversations_updated' ||
        type == 'conversations_deleted' ||
        type == 'profile_updated') {
      // [139] 访客进入不再提醒：这一刻访客还没有任何内容，问候语是系统替他发的。
      // 这里只当「会话列表刷新信号」，提醒统一由访客真实消息（chat from=visitor）触发。
      refreshConvs();
      return;
    }

    if (type == 'recall') {
      final msgId = env['id']?.toString() ?? '';
      final convIdRecall = env['conv']?.toString() ?? '';
      if (msgId.isNotEmpty) {
        _applyLocalRecall(convIdRecall, msgId);
      }
      refreshConvs();
      return;
    }

    if (type == 'typing') {
      final fromTyping = env['from']?.toString() ?? '';
      final convIdTyping = env['conv']?.toString() ?? '';
      if (fromTyping.startsWith('visitor:') && convIdTyping.isNotEmpty) {
        _visitorTypingUntil[convIdTyping] =
            DateTime.now().add(const Duration(seconds: 4));
        _scheduleTypingGc();
        notifyListeners();
      }
      return;
    }

    if (type == 'ack') {
      final serverId = env['id']?.toString() ?? '';
      final clientId = env['client_id']?.toString() ?? '';
      final convIdAck = env['conv']?.toString() ?? '';
      final key = clientId.isNotEmpty ? clientId : serverId;
      if (key.isNotEmpty) {
        _updateMessageByClientId(
          convId: convIdAck,
          clientId: key,
          updater: (m) => m.copyWith(
            id: serverId.isNotEmpty ? serverId : m.id,
            sendStatus: 'sent',
            deliveryStatus: m.read
                ? 'read'
                : (m.deliveredWs || m.deliveryStatus == 'delivered' ? 'delivered' : 'persisted'),
          ),
          persistAfter: true,
        );
      }
      return;
    }

    if (type == 'delivery') {
      final msgId = env['id']?.toString() ?? '';
      final convIdDel = env['conv']?.toString() ?? '';
      if (msgId.isNotEmpty) {
        _updateMessageByClientId(
          convId: convIdDel,
          clientId: msgId,
          updater: (m) => m.copyWith(
            deliveredWs: true,
            deliveryStatus: m.read ? 'read' : 'delivered',
          ),
          persistAfter: true,
        );
      }
      return;
    }

    if (type == 'error') {
      final errMsg = env['content']?.toString() ?? '消息发送失败';
      final clientId = env['client_id']?.toString() ?? '';
      final msgId = env['id']?.toString() ?? '';
      final convIdErr = env['conv']?.toString() ?? '';
      final key = clientId.isNotEmpty ? clientId : msgId;
      lastWsError = errMsg;
      debugPrint('[ws][error] conv=$convIdErr clientId=$clientId id=$msgId msg=$errMsg');
      if (key.isNotEmpty) {
        _updateMessageByClientId(
          convId: convIdErr,
          clientId: key,
          updater: (m) => m.copyWith(sendStatus: 'failed'),
        );
      } else {
        notifyListeners();
      }
      return;
    }

    final myId = agent?.id.toString() ?? '';
    final convId = env['conv']?.toString() ?? '';

    if (type == 'ai_rejected') {
      final extra = env['extra'] is Map ? Map<String, dynamic>.from(env['extra'] as Map) : null;
      final targetMsgId = (extra?['msg_id'] ?? env['id'])?.toString() ?? '';
      if (targetMsgId.isNotEmpty && convId.isNotEmpty) {
        _applyLocalAiRejected(convId, targetMsgId);
      }
      return;
    }
    if (type == 'read') {
      final from = env['from']?.toString() ?? '';
      final fromAgent = from.startsWith('agent:');
      final isFromMyAccount = fromAgent && from.split(':').last == myId;
      // 同账号在另一端（web/app）读了 → 同步清掉本端该 conv 的 unread
      if (isFromMyAccount && env['conn']?.toString() != myConnId) {
        final idx = convs.indexWhere((c) => c.id == convId);
        if (idx >= 0 && convs[idx].unread > 0) {
          convs[idx].unread = 0;
          notifyListeners();
        }
        return;
      }
      // 访客读了客服消息 → 当前会话（或同客户缓存）标 mine 已读
      if (activeConv == null || convId != activeConv!.id) return;
      if (from.startsWith('visitor:')) {
        final ts = env['ts'] is int ? env['ts'] : 0;
        final upTo = DateTime.fromMillisecondsSinceEpoch(ts);
        var changed = false;
        for (var i = 0; i < messages.length; i++) {
          final m = messages[i];
          if (m.sender == 'agent' &&
              m.senderRef == myId &&
              !m.read &&
              m.createdAt.compareTo(upTo) <= 0) {
            messages[i] = m.copyWith(
              read: true,
              deliveredWs: true,
              deliveryStatus: 'read',
            );
            changed = true;
          }
        }
        if (changed) {
          _persist(_cacheKeyForConv(activeConv!));
          notifyListeners();
        }
      }
      return;
    }
    if (type != 'chat') return;

    final from = env['from']?.toString() ?? '';
    final fromAgent = from.startsWith('agent:');
    final fromVisitor = from.startsWith('visitor:');
    final fromSys = from == 'sys';
    // [144] AI 客服：服务端下发的 from 就是 'ai'（不带冒号前缀）。
    // 与 fromAgent 互斥：AI 消息不能被当成人工客服发出的内容。
    final fromAi = from == 'ai';
    // 多端去重：只有自己这一端的 connID 才算"回声"跳过；
    // 同账号其他端发的消息正常接受（实现双端同步）
    final isMyConnEcho = env['conn']?.toString() == myConnId && myConnId != null && myConnId!.isNotEmpty;
    if (isMyConnEcho) return;

    final extra = env['extra'] is Map ? Map<String, dynamic>.from(env['extra']) : null;
    final kind = extra?['kind']?.toString() ?? '';

    final isPageNav = fromSys && kind == 'page_navigation';
    final isAiHandoff = fromSys && kind == 'ai_handoff';
    final handoffBotState = isAiHandoff
        ? ((extra?['bot_state']?.toString().isNotEmpty == true)
            ? extra!['bot_state'].toString()
            : 'pending_human')
        : null;
    final senderRef = isPageNav
        ? 'page:' + (extra?['url']?.toString() ?? '')
        : (isAiHandoff
            ? 'ai_handoff'
            : (fromAi
                ? 'ai'
                : (from.contains(':') ? from.split(':').last : (fromSys ? 'system' : ''))));

    final m = Message(
      id: env['id']?.toString() ?? '',
      convId: convId,
      sender: fromAi ? 'ai' : (fromAgent ? 'agent' : (fromSys ? 'sys' : 'visitor')),
      senderRef: senderRef,
      content: env['content']?.toString() ?? '',
      mediaUrl: env['media']?.toString() ?? '',
      mediaKind: env['mkind']?.toString() ?? '',
      mediaName: env['mname']?.toString() ?? '',
      createdAt: env['ts'] is int
          ? DateTime.fromMillisecondsSinceEpoch(env['ts'])
          : DateTime.now(),
      pageUrl: isPageNav ? (extra?['url']?.toString() ?? '') : '',
      pageTitle: isPageNav ? (extra?['title']?.toString() ?? '') : '',
      aiName: fromAi ? (extra?['display_name']?.toString() ?? extra?['ai_name']?.toString() ?? '') : '',
      aiAvatar: fromAi ? (extra?['avatar_text']?.toString() ?? extra?['ai_avatar']?.toString() ?? '') : '',
      extraKind: kind,
    );

    if (fromVisitor && convId.isNotEmpty) {
      _visitorTypingUntil.remove(convId);
    }

    // 计算预览文本（图片/文件占位）
    String preview = m.content;
    if (preview.isEmpty && m.mediaKind == 'image') preview = '[图片]';
    else if (preview.isEmpty && m.mediaUrl.isNotEmpty) preview = '[文件]';
    // [144] AI 消息也属于「客服侧」：预览前缀、已读回执、未读计数都同口径；
    // 但不能当成人工客服，所以 senderTag 仍是独立的 'ai'。
    final senderTag = fromAi ? 'ai' : (fromAgent ? 'agent' : (fromSys ? 'sys' : 'visitor'));

    final isPendingHumanHandoff = isAiHandoff && handoffBotState == 'pending_human';

    void maybeNotify(Conversation? targetConv) {
      if (!fromVisitor && !isPendingHumanHandoff) return;
      if (isAppInForeground && activeConv?.id == convId) return;
      final title = targetConv != null
          ? targetConv.titleWithNote
          : (isPendingHumanHandoff ? '转人工请求' : '新访客消息');
      final body = preview.isNotEmpty
          ? preview
          : (isPendingHumanHandoff ? '访客请求人工客服接入' : '发来一条新消息');
      onNewMessageNotify?.call(convId, title, body);
    }

    // [067] 口径收紧：voice 通话事件不再算「已主动联系」。
    //   - 访客文字 (fromVisitor)              → hasVisitorMsg=true（+ unread++ 仍走原逻辑）
    //   - 访客 voice 通话事件 (fromSys + kind='voice') → 仅刷新预览/排序，不动 hasVisitorMsg、不动 unread
    //   - 其余 sys（page_navigation 等）        → 不动 hasVisitorMsg、不动 unread
    // 与 admin Console + 后端 SQL EXISTS 严格对齐：只有 messages.sender='visitor' 才翻牌。

    // 辅助：在列表中按 id 或 clientId == m.id 去重，存在则就地替换为已确认（sendStatus='sent'），否则追加
    void upsertMsg(List<Message> list, Message incoming) {
      final confirmed = incoming.copyWith(sendStatus: 'sent');
      final existIdx = incoming.id.isNotEmpty
          ? list.indexWhere((x) => x.id == incoming.id || x.clientId == incoming.id)
          : -1;
      if (existIdx >= 0) {
        list[existIdx] = confirmed;
      } else {
        list.add(confirmed);
      }
    }

    final activeKey = activeConv != null ? _cacheKeyForConv(activeConv!) : '';
    final incomingKey = _cacheKeyForConvId(convId);
    // 静默浏览轨迹：page_navigation 只并入聊天记录与 last_page，不刷新 updatedAt/未读/声音/通知。
    if (isPageNav) {
      final vid = extra?['visitor_id']?.toString() ?? '';
      Conversation? target;
      for (final c in convs) {
        if (c.id == convId || (vid.isNotEmpty && c.visitorId == vid)) {
          target = c;
          break;
        }
      }
      if (target == null && activeConv != null &&
          (activeConv!.id == convId || (vid.isNotEmpty && activeConv!.visitorId == vid))) {
        target = activeConv;
      }
      if (target != null) {
        final tKey = _cacheKeyForConv(target);
        final cached = _msgCache[tKey] ?? <Message>[];
        upsertMsg(cached, m);
        _msgCache[tKey] = cached;
        _persist(tKey);
        if (activeConv != null && _cacheKeyForConv(activeConv!) == tKey) {
          messages = cached;
        }
        if (m.pageUrl.isNotEmpty) {
          final updated = target.copyWith(lastPage: m.pageUrl);
          _replaceConv(updated, resort: false);
          if (activeConv != null && activeConv!.visitorId == updated.visitorId) {
            activeConv = activeConv!.copyWith(lastPage: m.pageUrl);
          }
        }
        notifyListeners();
      } else if (vid.isNotEmpty) {
        refreshConvs();
      }
      return;
    }

    if (activeConv != null && (convId == activeConv!.id || (activeKey.isNotEmpty && incomingKey == activeKey))) {
      final cached = _msgCache[activeKey];
      if (cached != null) {
        upsertMsg(cached, m);
        if (!identical(messages, cached)) {
          upsertMsg(messages, m);
        }
        messages = cached;
        _persist(activeKey);
      } else {
        upsertMsg(messages, m);
        _msgCache[activeKey] = messages;
        _persist(activeKey);
      }
      // [072] 页面访问只显示在聊天记录，不更新会话预览/时间（不影响列表排序）
      if (!isPageNav) {
        activeConv!.lastMessageSender = senderTag;
        activeConv!.lastMessagePreview = preview;
        activeConv!.updatedAt = m.createdAt;
      }
      if (fromVisitor) {
        activeConv!.hasVisitorMsg = true;
        _sendRead(convId);
        snd.playSound(agentSound);
      }
      if (isAiHandoff && handoffBotState != null) {
        final updated = activeConv!.copyWith(
          botState: handoffBotState,
          awaitingReply: handoffBotState == 'pending_human' ? true : activeConv!.awaitingReply,
          updatedAt: m.createdAt,
          lastMessageSender: senderTag,
          lastMessagePreview: preview,
        );
        _replaceConv(updated);
        if (isPendingHumanHandoff) {
          snd.playSound(agentSound);
        }
      } else if (!isPageNav) {
        convs.sort(compareConversations);
      }
      // [071] 访客来电（voice 通话事件）也算已联系——爷爷：有来电就算（含秒挂）
      if (fromSys && kind == 'voice_finished') {
        activeConv!.hasVisitorMsg = true;
      }
      maybeNotify(activeConv);
      notifyListeners();
      return;
    }

    // 非当前会话：若已有内存缓存，同步去重写入并落盘
    final cachedList = _msgCache[incomingKey];
    if (cachedList != null) {
      upsertMsg(cachedList, m);
      _persist(incomingKey);
    }

    // 非当前会话：本地 unread++ + 按优先级重排（不走 HTTP，0 延迟）
    final idx = convs.indexWhere((x) => x.id == convId);
    if (idx >= 0) {
      var c = convs[idx];
      if (fromVisitor) {
        c.unread++;
        c.hasVisitorMsg = true;
        c = c.copyWith(
          contacted: true,
          hasVisitorMsg: true,
          awaitingReply: c.botState != 'ai' ? true : c.awaitingReply,
        );
        convs[idx] = c;
        snd.playSound(agentSound);
      }
      if (isAiHandoff && handoffBotState != null) {
        c = c.copyWith(
          botState: handoffBotState,
          awaitingReply: handoffBotState == 'pending_human' ? true : c.awaitingReply,
        );
        convs[idx] = c;
        if (isPendingHumanHandoff) {
          snd.playSound(agentSound);
        }
      }
      // [071] 访客来电也算已联系（爷爷：有来电就算）；voice 不计未读、不外加提示音
      if (fromSys && kind == 'voice_finished') {
        c.hasVisitorMsg = true;
      }
      // [072] 页面访问不更新时间/预览/不上浮（浏览动作不顶起会话）
      if (!isPageNav) {
        c.updatedAt = m.createdAt;
        c.lastMessageSender = senderTag;
        c.lastMessagePreview = preview;
        convs.sort(compareConversations);
      }
      maybeNotify(c);
      notifyListeners();
    } else if (fromVisitor || (fromSys && !isPageNav)) {
      // 列表里还没有这个 conv → 拉接口（后端会带 has_visitor_msg=true 给前端）
      // [072] 纯页面访问不触发刷新（只浏览没联系的会话不拉进列表）
      refreshConvs();
      if (fromVisitor || isPendingHumanHandoff) snd.playSound(agentSound);
      maybeNotify(null);
    }
  }
}
