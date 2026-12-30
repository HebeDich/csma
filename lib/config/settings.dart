import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// 应用持久化配置（后端 URL、登录 token、agent 资料）。
///
/// 设计：单实例 ChangeNotifier 外面套；这里只暴露 async getter/setter。
/// 切换服务器时会自动清掉 token + agent（强制重新登录）。
class Settings {
  /// 固定后端服务地址，不再要求用户手动填写或切换服务器。
  static const String fixedBackendUrl = 'https://cs.wanai.de';

  static const _keyAgentToken = 'agent_token';
  static const _keyAgentJson = 'agent_json';
  static const _keySavedUsername = 'saved_username';
  static const _keySavedPassword = 'saved_password';
  static const _keyRememberCredentials = 'remember_credentials';

  static Future<SharedPreferences> get _sp => SharedPreferences.getInstance();

  // ===== backend URL（固定） =====
  static Future<String> getBackendUrl() async => fixedBackendUrl;

  static Future<void> setBackendUrl(String url) async {}

  static Future<void> clearBackendUrl() async {}

  // ===== 记住账号密码 =====
  static Future<bool> getRememberCredentials() async {
    return (await _sp).getBool(_keyRememberCredentials) ?? true;
  }

  static Future<String> getSavedUsername() async {
    return (await _sp).getString(_keySavedUsername) ?? '';
  }

  static Future<String> getSavedPassword() async {
    return (await _sp).getString(_keySavedPassword) ?? '';
  }

  static Future<void> saveLoginCredentials({
    required String username,
    required String password,
    required bool remember,
  }) async {
    final sp = await _sp;
    await sp.setBool(_keyRememberCredentials, remember);
    final trimmedUser = username.trim();
    if (trimmedUser.isNotEmpty) {
      await sp.setString(_keySavedUsername, trimmedUser);
    }
    if (remember) {
      await sp.setString(_keySavedPassword, password);
    } else {
      await sp.remove(_keySavedPassword);
    }
  }

  static Future<void> clearSavedPassword() async {
    final sp = await _sp;
    await sp.remove(_keySavedPassword);
  }

  // ===== Agent session =====
  static Future<String?> getAgentToken() async {
    return (await _sp).getString(_keyAgentToken);
  }

  static Future<Map<String, dynamic>?> getAgent() async {
    final raw = (await _sp).getString(_keyAgentJson);
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static Future<void> setSession(String token, Map<String, dynamic> agent) async {
    final sp = await _sp;
    await sp.setString(_keyAgentToken, token);
    await sp.setString(_keyAgentJson, jsonEncode(agent));
  }

  /// [064] 仅更新 token，不动 agent json。
  /// /agent/login/refresh 接口只返新 token 不返 agent 资料（agent 资料没变），
  /// 调用方拿到新 token 后直接 setAgentToken 就行。
  static Future<void> setAgentToken(String token) async {
    final sp = await _sp;
    await sp.setString(_keyAgentToken, token);
  }

  static Future<void> clearSession() async {
    final sp = await _sp;
    await sp.remove(_keyAgentToken);
    await sp.remove(_keyAgentJson);
  }

  // ===== [070] 消息本地缓存（进会话秒显，冷启动也不丢）=====
  // 每会话一个 key 'msgs:<convId>' 存最近 N 条消息 JSON；另用 'msgs:_index'
  // 维护 convId 的 LRU 顺序，超过 _maxCachedConvs 个会话就淘汰最旧的，防止
  // shared_preferences 无限膨胀。客服场景会话/消息量可控，够用且零额外依赖。
  static const _msgCachePrefix = 'msgs:';
  static const _msgIndexKey = 'msgs:_index';
  static const _maxCachedConvs = 60;
  static const _maxMsgsPerConv = 200;

  static Future<List<Map<String, dynamic>>> getCachedMessages(String convId) async {
    final raw = (await _sp).getString('$_msgCachePrefix$convId');
    if (raw == null) return const [];
    try {
      final v = jsonDecode(raw);
      if (v is List) return v.cast<Map<String, dynamic>>();
    } catch (_) {}
    return const [];
  }

  static Future<void> setCachedMessages(String convId, List<Map<String, dynamic>> msgs) async {
    final sp = await _sp;
    final trimmed = msgs.length > _maxMsgsPerConv
        ? msgs.sublist(msgs.length - _maxMsgsPerConv)
        : msgs;
    await sp.setString('$_msgCachePrefix$convId', jsonEncode(trimmed));
    // 更新 LRU index + 淘汰最旧会话缓存
    List<String> idx = const [];
    final idxRaw = sp.getString(_msgIndexKey);
    if (idxRaw != null) {
      try { idx = (jsonDecode(idxRaw) as List).cast<String>(); } catch (_) {}
    }
    final next = <String>[convId, ...idx.where((c) => c != convId)];
    while (next.length > _maxCachedConvs) {
      final evict = next.removeLast();
      await sp.remove('$_msgCachePrefix$evict');
    }
    await sp.setString(_msgIndexKey, jsonEncode(next));
  }

  static Future<void> clearMessageCache() async {
    final sp = await _sp;
    final idxRaw = sp.getString(_msgIndexKey);
    if (idxRaw != null) {
      try {
        for (final c in (jsonDecode(idxRaw) as List).cast<String>()) {
          await sp.remove('$_msgCachePrefix$c');
        }
      } catch (_) {}
    }
    await sp.remove(_msgIndexKey);
  }

  // ===== 在线升级 GitHub 下载代理设置 =====
  static const _keyUpdateProxyPrefix = 'update_github_proxy_prefix';
  static const _keyUpdateCustomProxy = 'update_github_custom_proxy';

  static Future<String> getUpdateProxyPrefix() async {
    return (await _sp).getString(_keyUpdateProxyPrefix) ?? '';
  }

  static Future<void> setUpdateProxyPrefix(String prefix) async {
    final sp = await _sp;
    final trimmed = prefix.trim();
    if (trimmed.isEmpty) {
      await sp.remove(_keyUpdateProxyPrefix);
    } else {
      await sp.setString(_keyUpdateProxyPrefix, trimmed);
    }
  }

  static Future<String> getUpdateCustomProxy() async {
    return (await _sp).getString(_keyUpdateCustomProxy) ?? '';
  }

  static Future<void> setUpdateCustomProxy(String prefix) async {
    final sp = await _sp;
    final trimmed = prefix.trim();
    if (trimmed.isEmpty) {
      await sp.remove(_keyUpdateCustomProxy);
    } else {
      await sp.setString(_keyUpdateCustomProxy, trimmed);
    }
  }

  // ===== Emoji 最近使用持久化（上限 18，对齐 Web 端 emoji.js）=====
  static const _recentEmojisKey = 'emoji_recent_v1';
  static const _maxRecentEmojis = 18;

  static Future<List<String>> getRecentEmojis() async {
    final raw = (await _sp).getString(_recentEmojisKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final v = jsonDecode(raw);
      if (v is List) {
        return v.map((e) => e.toString()).where((e) => e.isNotEmpty).take(_maxRecentEmojis).toList();
      }
    } catch (_) {}
    return const [];
  }

  static Future<void> setRecentEmojis(List<String> emojis) async {
    final sp = await _sp;
    final trimmed = emojis.where((e) => e.isNotEmpty).take(_maxRecentEmojis).toList();
    await sp.setString(_recentEmojisKey, jsonEncode(trimmed));
  }

  /// 把 http://host:port → ws://host:port 转换（用于 WSS endpoint）
  static String httpToWs(String backendUrl) {
    if (backendUrl.startsWith('https://')) {
      return 'wss://' + backendUrl.substring(8);
    }
    if (backendUrl.startsWith('http://')) {
      return 'ws://' + backendUrl.substring(7);
    }
    return backendUrl;
  }
}
