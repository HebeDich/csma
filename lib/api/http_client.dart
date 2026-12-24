import 'dart:io';
import 'dart:async';
import 'package:dio/dio.dart';
import '../config/settings.dart';
import 'models.dart';

/// Refresh 尝试结果三态：
///   - ok：续期成功，新 token 已落盘
///   - dead：服务端明确拒绝（401/403/40103/40104/40105），会话已彻底失效需重新登录
///   - retry：网络超时/断开/5xx 等临时错误，保留本地登录态等待下次重试
enum TokenRefreshStatus { ok, dead, retry }

/// 全局 HTTP 客户端。每次 baseUrl 变化都重建。
///
/// [064] 加 401 自动 refresh 拦截器解决 [068] App token 过期死循环：
///   - onError 拦截 401，如果是 token 过期（code=40102）→ 调 /agent/login/refresh
///   - refreshTokenLock 互斥锁：多个并发 401 只触发 1 次 refresh
///   - refresh 成功 → 自动用新 token 重试原请求
///   - refresh 明确失效（dead）→ 触发 authFailedStream，上层监听后跳登录页
///   - 网络抖动/超时（retry）→ 不清本地登录态，避免误踢回登录页
class Api {
  static Dio? _dio;
  static String? _baseUrl;
  static String? _token;

  // [064] refresh 互斥锁：多个 API 同时 401 → 只调 1 次 /agent/login/refresh
  static Completer<TokenRefreshStatus>? _refreshLock;

  // [064] token 完全失效（超过宽限期或账号禁用）→ 广播通知上层跳登录页
  static final StreamController<void> _authFailedController =
      StreamController<void>.broadcast();
  static Stream<void> get authFailedStream => _authFailedController.stream;

  // token 静默刷新成功后广播新 token，同步更新 AppState.token
  static final StreamController<String> _tokenRefreshedController =
      StreamController<String>.broadcast();
  static Stream<String> get tokenRefreshedStream => _tokenRefreshedController.stream;

  static Future<Dio> _ensure() async {
    final url = await Settings.getBackendUrl();
    final token = await Settings.getAgentToken();
    if (_dio == null || _baseUrl != url || _token != token) {
      _baseUrl = url;
      _token = token;
      _dio = Dio(BaseOptions(
        baseUrl: '$url/api',
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
        headers: {
          'Content-Type': 'application/json',
          if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
        },
      ));

      // [064] Dio 401 拦截器：自动 refresh + retry
      _dio!.interceptors.add(InterceptorsWrapper(
        onError: (DioException err, handler) async {
          final res = err.response;
          if (res?.statusCode != 401) {
            return handler.next(err);
          }
          // 登录接口本身返回 401（如 40105 密码错、40106 需图形验证码），
          // 不触发 _onAuthFailed()，直接交回调用方解析响应。
          final path = err.requestOptions.path;
          if (path == '/agent/login' || path.endsWith('/agent/login')) {
            return handler.next(err);
          }
          // 显式要求跳过默认 401 重试的请求（例如流式下载 dio.download 不能通过 fetch 重试），
          // 直接透传给调用方自行 refresh + 重新下载。
          if (err.requestOptions.extra['skip_401_retry'] == true) {
            return handler.next(err);
          }
          // 区分错误码：
          //   40102 token expired → 走 refresh 流程
          //   其他 (40101 未登录 / 40103 token 无效 / 40108 被吊销) → 直接走 auth failed
          final code = (res?.data is Map) ? res!.data['code'] : null;
          if (code != 40102) {
            await _onAuthFailed();
            return handler.next(err);
          }
          // 试图 refresh
          final status = await _refreshToken();
          if (status == TokenRefreshStatus.dead) {
            await _onAuthFailed();
            return handler.next(err);
          }
          if (status == TokenRefreshStatus.retry) {
            // 网络抖动/服务端临时异常，不清除本地登录态
            return handler.next(err);
          }
          // refresh 成功 → 用新 token 重试原请求一次
          try {
            final newToken = await Settings.getAgentToken();
            final opts = err.requestOptions;
            opts.headers['Authorization'] = 'Bearer $newToken';
            // 注意：用 fetch 而非 dio.request，避免触发 baseUrl 拼接（opts 里已是完整 path）
            final retryDio = await _ensure();
            final retry = await retryDio.fetch(opts);
            return handler.resolve(retry);
          } on DioException catch (retryErr) {
            // 仅当重试依然返回 401 时才判定登录失效；普通网络波动不清本地 session
            if (retryErr.response?.statusCode == 401) {
              await _onAuthFailed();
            }
            return handler.next(retryErr);
          } catch (_) {
            return handler.next(err);
          }
        },
      ));
    }
    return _dio!;
  }

  /// [064] 用现有 token 换新 token。
  /// 并发安全：_refreshLock 互斥锁防多个 401 同时触发；同一时刻只 1 次 refresh。
  static Future<TokenRefreshStatus> _refreshToken() async {
    // 已经在 refresh 中：等待并复用结果
    if (_refreshLock != null) {
      return _refreshLock!.future;
    }
    final lock = Completer<TokenRefreshStatus>();
    _refreshLock = lock;
    try {
      final oldToken = await Settings.getAgentToken();
      if (oldToken == null || oldToken.isEmpty) {
        lock.complete(TokenRefreshStatus.dead);
        return TokenRefreshStatus.dead;
      }
      // 总是实时读取 backendUrl，避免 _ensure() 未初始化或 invalidate() 后 _baseUrl 为 null
      final baseUrl = (_baseUrl != null && _baseUrl!.isNotEmpty)
          ? _baseUrl!
          : await Settings.getBackendUrl();
      // 单独的 Dio 不带 interceptor，避免无限递归
      final tmpDio = Dio(BaseOptions(
        baseUrl: '$baseUrl/api',
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $oldToken',
        },
      ));
      Response r;
      try {
        r = await tmpDio.post('/agent/login/refresh');
      } on DioException catch (e) {
        final st = e.response?.statusCode;
        final body = e.response?.data;
        final code = (body is Map) ? body['code'] : null;
        if (st == 401 ||
            st == 403 ||
            code == 40101 ||
            code == 40103 ||
            code == 40104 ||
            code == 40105 ||
            code == 40108) {
          lock.complete(TokenRefreshStatus.dead);
          return TokenRefreshStatus.dead;
        }
        lock.complete(TokenRefreshStatus.retry);
        return TokenRefreshStatus.retry;
      } catch (_) {
        lock.complete(TokenRefreshStatus.retry);
        return TokenRefreshStatus.retry;
      }
      if (r.statusCode == 200 && r.data is Map && r.data['code'] == 0) {
        final newToken = r.data['token'] as String?;
        if (newToken != null && newToken.isNotEmpty) {
          await Settings.setAgentToken(newToken);
          // 强制下次 _ensure() 重建 Dio 拿新 token header
          invalidate();
          _tokenRefreshedController.add(newToken);
          lock.complete(TokenRefreshStatus.ok);
          return TokenRefreshStatus.ok;
        }
      }
      final code = (r.data is Map) ? r.data['code'] : null;
      if (code == 40101 || code == 40103 || code == 40104 || code == 40105 || code == 40108) {
        lock.complete(TokenRefreshStatus.dead);
        return TokenRefreshStatus.dead;
      }
      lock.complete(TokenRefreshStatus.retry);
      return TokenRefreshStatus.retry;
    } catch (_) {
      lock.complete(TokenRefreshStatus.retry);
      return TokenRefreshStatus.retry;
    } finally {
      // 100ms 后释放锁，给等待中的 caller 一点时间拿到结果再清
      Future.delayed(const Duration(milliseconds: 100), () {
        if (_refreshLock == lock) _refreshLock = null;
      });
    }
  }

  /// [064] 公开入口给 ws_client.dart / app_state.dart 主动 refresh 用
  static Future<TokenRefreshStatus> refreshTokenPublic() async {
    return _refreshToken();
  }

  /// token 完全失效 → 清 session + 广播让上层跳登录页
  static Future<void> _onAuthFailed() async {
    await Settings.clearSession();
    invalidate();
    _authFailedController.add(null);
  }

  /// 供 WS 等外部在服务端明确拒绝 token 时触发统一登出
  static Future<void> notifyAuthFailed() => _onAuthFailed();

  /// 当 token 或 url 变化时主动清掉单例。
  static void invalidate() {
    _dio = null;
    _baseUrl = null;
    _token = null;
  }

  // ===== Auth =====
  static Future<Map<String, dynamic>> login(
    String username,
    String password, {
    String? captchaId,
    String? captchaCode,
  }) async {
    final dio = await _ensure();
    final payload = <String, dynamic>{
      'username': username,
      'password': password,
      if (captchaId != null && captchaId.isNotEmpty) 'captcha_id': captchaId,
      if (captchaCode != null && captchaCode.isNotEmpty) 'captcha_code': captchaCode,
    };
    try {
      final r = await dio.post('/agent/login', data: payload);
      return Map<String, dynamic>.from(r.data);
    } on DioException catch (e) {
      if (e.response?.data is Map) {
        return Map<String, dynamic>.from(e.response!.data as Map);
      }
      rethrow;
    }
  }

  static Future<void> logout() async {
    try {
      final dio = await _ensure();
      await dio.post('/agent/logout');
    } catch (_) {}
  }

  static Future<Map<String, dynamic>> health() async {
    final dio = await _ensure();
    final r = await dio.get('/health');
    return Map<String, dynamic>.from(r.data);
  }

  /// 拉 WebRTC TURN/STUN 凭证（24h 短期）。
  /// 失败返回 null —— 调用方应 fallback 到默认 STUN 让通话至少能尝试 P2P。
  /// 详见 backend/internal/service/turn.go + turn/README.md（[035]）
  static Future<Map<String, dynamic>?> turnCredential() async {
    try {
      final dio = await _ensure();
      final r = await dio.get('/agent/turn-credential');
      if (r.data is Map && r.data['code'] == 0 && r.data['data'] is Map) {
        return Map<String, dynamic>.from(r.data['data']);
      }
    } catch (_) { /* 静默：调用方做 fallback */ }
    return null;
  }

  /// 用临时 baseUrl 测 health，不污染全局 _dio——服务器配置页用，避免提前
  /// notifyListeners 导致页面 dispose 后 setState 报错。
  static Future<Map<String, dynamic>> healthAt(String baseUrl) async {
    final tmpDio = Dio(BaseOptions(
      baseUrl: baseUrl + '/api',
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      headers: {'Content-Type': 'application/json'},
    ));
    final r = await tmpDio.get('/health');
    return Map<String, dynamic>.from(r.data);
  }

  // ===== Upload [041] =====
  /// 客服上传图片 / 文件。POST /api/upload multipart：file + uploader=agent + conv_id
  /// 后端校验：authorizeUpload 用 Bearer JWT + 校验 conv_id 是当前 agent 能接管的会话
  /// 后端返回：{id, url, kind, size, name, mime}（无 code 包装）
  /// 失败返回 null，调用方静默或自己提示
  static Future<Map<String, dynamic>?> uploadFile(File file, String convId) async {
    try {
      final dio = await _ensure();
      // 文件名兼容 Windows 路径分隔符（Mac/iOS 是 /，但 Path 类一致更稳）
      final filename = file.path.split(Platform.pathSeparator).last;
      final fd = FormData.fromMap({
        'file': await MultipartFile.fromFile(file.path, filename: filename),
        'uploader': 'agent',
        'conv_id': convId,
      });
      // 显式去掉 application/json 默认头，让 dio 自动按 multipart 拼 Content-Type + boundary
      final r = await dio.post(
        '/upload',
        data: fd,
        options: Options(headers: {'Content-Type': 'multipart/form-data'}),
      );
      if (r.data is Map) return Map<String, dynamic>.from(r.data);
    } catch (_) { /* 静默 */ }
    return null;
  }

  /// 下载附件（图片/文件）到本地路径，自动携带 Bearer token。
  /// urlPath 可为相对路径（如 /api/uploads/xxx 或 /uploads/xxx）或完整 URL。
  /// 若遇到 401 / code==40102 Token 过期，因 dio.download 为流式写入无法通过拦截器 fetch 重试，
  /// 故通过 extra['skip_401_retry']=true 跳过默认重试，由本方法显式刷新 Token 后重下一次。
  static Future<void> downloadFile(String urlPath, String savePath) async {
    Future<void> doDownload() async {
      final dio = await _ensure();
      final token = await Settings.getAgentToken();
      final base = (_baseUrl ?? '').replaceFirst(RegExp(r'/+$'), '');
      final fullUrl = (urlPath.startsWith('http://') || urlPath.startsWith('https://'))
          ? urlPath
          : '$base${urlPath.startsWith('/') ? urlPath : '/$urlPath'}';
      await dio.download(
        fullUrl,
        savePath,
        deleteOnError: true,
        options: Options(
          headers: {
            if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
          },
          extra: const {'skip_401_retry': true},
          receiveTimeout: const Duration(seconds: 60),
        ),
      );
    }

    try {
      await doDownload();
    } on DioException catch (e) {
      final res = e.response;
      if (res?.statusCode != 401) rethrow;
      // 响应体可能是 Map（JSON）或被 responseType=stream/bytes 返回；优先识别 40102
      int? code;
      final data = res?.data;
      if (data is Map) {
        final rawCode = data['code'];
        code = rawCode is int ? rawCode : int.tryParse(rawCode?.toString() ?? '');
      }
      // 清理可能残留的空/半截临时文件
      try {
        final f = File(savePath);
        if (await f.exists()) await f.delete();
      } catch (_) {}

      if (code != null && code != 40102) {
        await _onAuthFailed();
        rethrow;
      }
      final status = await _refreshToken();
      if (status == TokenRefreshStatus.dead) {
        await _onAuthFailed();
        rethrow;
      }
      if (status == TokenRefreshStatus.retry) {
        rethrow;
      }
      // 使用刷新后的新 Token 重新执行一次流式下载
      try {
        await doDownload();
      } on DioException catch (retryErr) {
        if (retryErr.response?.statusCode == 401) {
          await _onAuthFailed();
        }
        rethrow;
      }
    }
  }

  // ===== Conversations =====
  /// 分页/筛选拉取会话列表（GET /agent/conversations）。
  /// 仅在非空时传入 mode / site / tag，解析 data 与 total 返回 ConvListPage。
  static Future<ConvListPage> listConvsPage({
    String? mode,
    int limit = 50,
    int offset = 0,
    String? site,
    String? tag,
  }) async {
    final dio = await _ensure();
    final qp = <String, dynamic>{
      'limit': limit,
      'offset': offset,
      if (mode != null && mode.isNotEmpty) 'mode': mode,
      if (site != null && site.isNotEmpty) 'site': site,
      if (tag != null && tag.isNotEmpty) 'tag': tag,
    };
    final r = await dio.get('/agent/conversations', queryParameters: qp);
    final body = r.data is Map ? Map<String, dynamic>.from(r.data as Map) : const <String, dynamic>{};
    final rawList = body['data'];
    final items = rawList is List
        ? rawList
            .whereType<Map>()
            .map((e) => Conversation.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <Conversation>[];
    final rawTotal = body['total'];
    final total = rawTotal is int
        ? rawTotal
        : int.tryParse(rawTotal?.toString() ?? '') ?? items.length;
    return ConvListPage(items: items, total: total);
  }

  /// 便捷方法：返回 Conversation 列表（供支持新模型的调用方使用）。
  static Future<List<Conversation>> listConvs({
    String? mode,
    int limit = 50,
    int offset = 0,
    String? site,
    String? tag,
  }) async {
    return (await listConvsPage(
      mode: mode,
      limit: limit,
      offset: offset,
      site: site,
      tag: tag,
    ))
        .items;
  }

  /// 兼容旧签名（history_page.dart 等页面直接消费原始 Map 列表）。
  static Future<List<Map<String, dynamic>>> listConversations({
    String? mode,
    int limit = 50,
    int offset = 0,
    String? site,
    String? tag,
  }) async {
    final dio = await _ensure();
    final qp = <String, dynamic>{
      'limit': limit,
      'offset': offset,
      if (mode != null && mode.isNotEmpty) 'mode': mode,
      if (site != null && site.isNotEmpty) 'site': site,
      if (tag != null && tag.isNotEmpty) 'tag': tag,
    };
    final r = await dio.get('/agent/conversations', queryParameters: qp);
    final data = r.data['data'];
    if (data is List) return data.cast<Map<String, dynamic>>();
    return const [];
  }

  /// [070] 加 after 增量同步参数：传 after=<本地最后一条消息 id> 只拉比它更新的消息，
  /// 用于进会话先显本地缓存、再后台补这段增量（before 仍用于向上翻历史）。
  static Future<List<Map<String, dynamic>>> listMessages(String convId, {int limit = 100, String? before, String? after}) async {
    final dio = await _ensure();
    final r = await dio.get('/agent/conversations/$convId/messages',
        queryParameters: {
          'limit': limit,
          if (before != null) 'before': before,
          if (after != null) 'after': after,
        });
    final data = r.data['data'];
    if (data is List) return data.cast<Map<String, dynamic>>();
    return const [];
  }

  /// [090] 按客户(visitor_id)拉取跨会话段的完整历史消息，对齐网页端 Console.vue。
  static Future<List<Map<String, dynamic>>> listVisitorMessages(
    String visitorId, {
    int limit = 50,
    String? before,
    String? after,
  }) async {
    final dio = await _ensure();
    final r = await dio.get(
      '/agent/visitor/$visitorId/messages',
      queryParameters: {
        'limit': limit,
        if (before != null) 'before': before,
        if (after != null) 'after': after,
      },
    );
    final data = r.data['data'];
    if (data is List) return data.cast<Map<String, dynamic>>();
    return const [];
  }

  static Future<void> assignConv(String convId, {String? connId}) async {
    final dio = await _ensure();
    await dio.post(
      '/agent/conversations/$convId/assign',
      options: (connId != null && connId.isNotEmpty)
          ? Options(headers: {'X-CS-Conn': connId})
          : null,
    );
  }

  /// 接管会话并返回详细结果（40303 时返回 owner 名字供前端展示只读提示）。
  static Future<Map<String, dynamic>> assignConvResult(String convId, {String? connId}) async {
    final dio = await _ensure();
    try {
      final r = await dio.post(
        '/agent/conversations/$convId/assign',
        options: (connId != null && connId.isNotEmpty)
            ? Options(headers: {'X-CS-Conn': connId})
            : null,
      );
      if (r.data is Map) return Map<String, dynamic>.from(r.data as Map);
      return {'code': 0};
    } on DioException catch (e) {
      if (e.response?.data is Map) {
        return Map<String, dynamic>.from(e.response!.data as Map);
      }
      rethrow;
    }
  }

  /// 兼容旧名，转发到 assignConv。
  static Future<void> assign(String convId, {String? connId}) =>
      assignConv(convId, connId: connId);

  static Future<void> markRead(String convId) async {
    final dio = await _ensure();
    await dio.post('/agent/conversations/$convId/read');
  }

  static Future<void> closeConv(String convId) async {
    final dio = await _ensure();
    await dio.post('/agent/conversations/$convId/close');
  }

  // ===== Visitor actions / Profile / Facets / Quick Replies =====
  static Future<void> setVisitorPinned(String vid, bool pinned) async {
    final dio = await _ensure();
    await dio.post('/agent/visitor/$vid/pin', data: {'pinned': pinned});
  }

  static Future<void> setVisitorUnread(String vid, bool unread) async {
    final dio = await _ensure();
    await dio.post('/agent/visitor/$vid/unread', data: {'unread': unread});
  }

  static Future<void> setVisitorBlocked(
    String vid, {
    required bool blocked,
    String reason = '',
    bool blockIp = false,
  }) async {
    final dio = await _ensure();
    await dio.post('/agent/visitor/$vid/block', data: {
      'blocked': blocked,
      'reason': reason,
      'block_ip': blockIp,
    });
  }

  static Future<void> deleteVisitors(List<String> visitorIds) async {
    await deleteVisitorsWithResult(visitorIds);
  }

  static Future<BatchActionResult> deleteVisitorsWithResult(List<String> visitorIds) async {
    final dio = await _ensure();
    final r = await dio.post('/agent/visitors/delete', data: {'visitor_ids': visitorIds});
    final data = (r.data is Map && r.data['data'] is Map)
        ? Map<String, dynamic>.from(r.data['data'] as Map)
        : const <String, dynamic>{};
    return BatchActionResult.fromJson(data);
  }

  static Future<BatchActionResult> clearVisitorsAwaitingReply(List<String> visitorIds) async {
    final dio = await _ensure();
    final r = await dio.post('/agent/visitors/clear-awaiting', data: {'visitor_ids': visitorIds});
    final data = (r.data is Map && r.data['data'] is Map)
        ? Map<String, dynamic>.from(r.data['data'] as Map)
        : const <String, dynamic>{};
    return BatchActionResult.fromJson(data);
  }

  static Future<BatchActionResult> closeVisitorsConversations(List<String> visitorIds) async {
    final dio = await _ensure();
    final r = await dio.post('/agent/visitors/close', data: {'visitor_ids': visitorIds});
    final data = (r.data is Map && r.data['data'] is Map)
        ? Map<String, dynamic>.from(r.data['data'] as Map)
        : const <String, dynamic>{};
    return BatchActionResult.fromJson(data);
  }

  static Future<List<SiteFacet>> listSites() async {
    final dio = await _ensure();
    final r = await dio.get('/agent/sites');
    final data = r.data is Map ? r.data['data'] : null;
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => SiteFacet.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
    return const [];
  }

  static Future<List<TagFacet>> listTags() async {
    final dio = await _ensure();
    final r = await dio.get('/agent/tags');
    final data = r.data is Map ? r.data['data'] : null;
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => TagFacet.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
    return const [];
  }

  static Future<List<QuickReply>> listQuickReplies() async {
    final dio = await _ensure();
    final r = await dio.get('/agent/quick-replies');
    final data = r.data is Map ? r.data['data'] : null;
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => QuickReply.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
    return const [];
  }

  static Future<Map<String, dynamic>> createQuickReply({
    required String scope,
    required String title,
    required String content,
    int sortOrder = 0,
  }) async {
    final dio = await _ensure();
    try {
      final r = await dio.post('/agent/quick-replies', data: {
        'scope': scope,
        'title': title,
        'content': content,
        'sort_order': sortOrder,
      });
      if (r.data is Map) return Map<String, dynamic>.from(r.data as Map);
      return {'code': 0};
    } on DioException catch (e) {
      if (e.response?.data is Map) {
        return Map<String, dynamic>.from(e.response!.data as Map);
      }
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> updateQuickReply(
    int id, {
    required String title,
    required String content,
    int sortOrder = 0,
  }) async {
    final dio = await _ensure();
    try {
      final r = await dio.post('/agent/quick-replies/$id/update', data: {
        'title': title,
        'content': content,
        'sort_order': sortOrder,
      });
      if (r.data is Map) return Map<String, dynamic>.from(r.data as Map);
      return {'code': 0};
    } on DioException catch (e) {
      if (e.response?.data is Map) {
        return Map<String, dynamic>.from(e.response!.data as Map);
      }
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> deleteQuickReply(int id) async {
    final dio = await _ensure();
    try {
      final r = await dio.post('/agent/quick-replies/$id/delete');
      if (r.data is Map) return Map<String, dynamic>.from(r.data as Map);
      return {'code': 0};
    } on DioException catch (e) {
      if (e.response?.data is Map) {
        return Map<String, dynamic>.from(e.response!.data as Map);
      }
      rethrow;
    }
  }

  // ===== Search / Related / Blocked / Export / Stats / AI KB =====
  static Future<List<SearchHit>> searchMessages(String query, {int limit = 30}) async {
    final dio = await _ensure();
    final r = await dio.get('/agent/search', queryParameters: {
      'q': query.trim(),
      'limit': limit.clamp(1, 50),
    });
    final data = r.data is Map ? r.data['data'] : null;
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => SearchHit.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
    return const [];
  }

  static Future<List<RelatedVisitor>> listRelatedVisitors(String vid) async {
    final dio = await _ensure();
    final r = await dio.get('/agent/visitor/$vid/related');
    final data = r.data is Map ? r.data['data'] : null;
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => RelatedVisitor.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
    return const [];
  }

  static Future<BlockedVisitorPage> listBlockedVisitors({
    int limit = 50,
    int offset = 0,
  }) async {
    final dio = await _ensure();
    final r = await dio.get('/agent/blocked', queryParameters: {
      'limit': limit,
      'offset': offset,
    });
    final body = r.data is Map ? Map<String, dynamic>.from(r.data as Map) : const <String, dynamic>{};
    final rawList = body['data'];
    final items = rawList is List
        ? rawList
            .whereType<Map>()
            .map((e) => BlockedVisitor.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <BlockedVisitor>[];
    final rawTotal = body['total'];
    final total = rawTotal is int
        ? rawTotal
        : int.tryParse(rawTotal?.toString() ?? '') ?? items.length;
    return BlockedVisitorPage(items: items, total: total);
  }

  /// 导出单个客户聊天记录到本地文件（format: 'xlsx' | 'txt'）。
  static Future<void> exportVisitor(
    String vid,
    String savePath, {
    String format = 'xlsx',
  }) async {
    final fmt = format == 'txt' ? 'txt' : 'xlsx';
    await downloadFile('/api/agent/visitor/$vid/export?format=$fmt', savePath);
  }

  /// 批量导出多位客户聊天记录到本地文件（最多 50 位，format: 'xlsx' | 'txt'）。
  static Future<void> exportVisitors(
    List<String> visitorIds,
    String savePath, {
    String format = 'xlsx',
  }) async {
    final fmt = format == 'txt' ? 'txt' : 'xlsx';
    Future<void> doPostExport() async {
      final dio = await _ensure();
      final r = await dio.post<List<int>>(
        '/agent/export',
        data: {
          'visitor_ids': visitorIds,
          'format': fmt,
        },
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 60),
          extra: const {'skip_401_retry': true},
        ),
      );
      final bytes = r.data;
      if (bytes == null || bytes.isEmpty) {
        throw Exception('导出文件为空');
      }
      await File(savePath).writeAsBytes(bytes, flush: true);
    }

    try {
      await doPostExport();
    } on DioException catch (e) {
      if (e.response?.statusCode != 401) rethrow;
      final status = await _refreshToken();
      if (status == TokenRefreshStatus.dead) {
        await _onAuthFailed();
        rethrow;
      }
      if (status == TokenRefreshStatus.retry) {
        rethrow;
      }
      try {
        await doPostExport();
      } on DioException catch (retryErr) {
        if (retryErr.response?.statusCode == 401) {
          await _onAuthFailed();
        }
        rethrow;
      }
    }
  }

  static Future<StatsData> getStats({int days = 7}) async {
    final dio = await _ensure();
    final r = await dio.get('/agent/stats', queryParameters: {
      'days': days.clamp(1, 90),
    });
    final data = (r.data is Map && r.data['data'] is Map)
        ? Map<String, dynamic>.from(r.data['data'] as Map)
        : const <String, dynamic>{};
    return StatsData.fromJson(data);
  }

  static Future<List<KBFromConvItem>> previewKBFromConv(String convId) async {
    final dio = await _ensure();
    final r = await dio.post('/agent/ai/kb/from-conv/preview', data: {'conv_id': convId});
    final data = r.data is Map ? r.data['data'] : null;
    final rawItems = data is Map ? data['items'] : null;
    if (rawItems is List) {
      return rawItems
          .whereType<Map>()
          .map((e) => KBFromConvItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
    return const [];
  }

  static Future<KBFromConvSaveResult> saveKBFromConv(
    String convId,
    List<Map<String, dynamic>> items,
  ) async {
    final dio = await _ensure();
    final r = await dio.post('/agent/ai/kb/from-conv/save', data: {
      'conv_id': convId,
      'items': items,
    });
    if (r.data is Map && r.data['code'] != 0) {
      throw Exception(r.data['msg']?.toString() ?? '存入知识库失败');
    }
    final data = (r.data is Map && r.data['data'] is Map)
        ? Map<String, dynamic>.from(r.data['data'] as Map)
        : const <String, dynamic>{};
    return KBFromConvSaveResult.fromJson(data);
  }

  static Future<Map<String, dynamic>> recallMessage(String msgId) async {
    final dio = await _ensure();
    try {
      final r = await dio.post('/agent/messages/$msgId/recall');
      if (r.data is Map) return Map<String, dynamic>.from(r.data as Map);
      return {'code': 0};
    } on DioException catch (e) {
      if (e.response?.data is Map) {
        return Map<String, dynamic>.from(e.response!.data as Map);
      }
      rethrow;
    }
  }

  static Future<VisitorProfile> getVisitorProfile(String vid) async {
    final dio = await _ensure();
    final r = await dio.get('/agent/visitor/$vid/profile');
    final data = (r.data is Map && r.data['data'] is Map)
        ? Map<String, dynamic>.from(r.data['data'] as Map)
        : <String, dynamic>{'visitor_id': vid};
    return VisitorProfile.fromJson(data);
  }

  static Future<void> saveVisitorProfile(
    String vid, {
    required String note,
    required List<String> tags,
  }) async {
    final dio = await _ensure();
    await dio.post('/agent/visitor/$vid/profile', data: {
      'note': note,
      'tags': tags,
    });
  }

  static Future<Map<String, dynamic>> rejectAiReply(String msgId) async {
    final dio = await _ensure();
    try {
      final r = await dio.post('/agent/messages/$msgId/ai-reject');
      if (r.data is Map) return Map<String, dynamic>.from(r.data as Map);
      return {'code': 0};
    } on DioException catch (e) {
      if (e.response?.data is Map) {
        return Map<String, dynamic>.from(e.response!.data as Map);
      }
      rethrow;
    }
  }

  // ===== Settings (admin only) =====
  static Future<Map<String, dynamic>> getSettings() async {
    final dio = await _ensure();
    final r = await dio.get('/admin/settings');
    return Map<String, dynamic>.from(r.data['data'] ?? {});
  }

  static Future<void> saveSettings(Map<String, String> payload) async {
    final dio = await _ensure();
    await dio.post('/admin/settings', data: payload);
  }

  // ===== Agents (admin only) =====
  static Future<List<Map<String, dynamic>>> listAgents() async {
    final dio = await _ensure();
    final r = await dio.get('/admin/agents');
    final data = r.data['data'];
    if (data is List) return data.cast<Map<String, dynamic>>();
    return const [];
  }

  static Future<int> createAgent({
    required String username,
    required String password,
    required String role,
    required String nickname,
  }) async {
    final dio = await _ensure();
    final r = await dio.post('/admin/agents', data: {
      'username': username,
      'password': password,
      'role': role,
      'nickname': nickname,
    });
    final id = r.data['id'];
    return id is int ? id : int.tryParse(id.toString()) ?? 0;
  }

  static Future<void> setAgentActive(int id, bool active) async {
    final dio = await _ensure();
    await dio.post('/admin/agents/active', data: {'id': id, 'active': active});
  }
}
