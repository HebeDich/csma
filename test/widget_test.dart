import 'package:flutter_test/flutter_test.dart';

import 'package:custom_service_app/api/models.dart';

void main() {
  group('Agent model', () {
    test('fromJson and toJson handle int and string id', () {
      final agent = Agent.fromJson({
        'id': '42',
        'username': 'alice',
        'role': 'admin',
        'nickname': '小爱',
      });

      expect(agent.id, 42);
      expect(agent.username, 'alice');
      expect(agent.role, 'admin');
      expect(agent.nickname, '小爱');
      expect(agent.toJson(), {
        'id': 42,
        'username': 'alice',
        'role': 'admin',
        'nickname': '小爱',
      });
    });
  });

  group('Conversation model', () {
    test('fromJson parses nested last_message and helpers', () {
      final conv = Conversation.fromJson({
        'id': 'conv-1',
        'visitor_id': 'vis-12345678',
        'unread': '3',
        'started_at': '2026-05-21 14:30:01',
        'updated_at': '2026-05-21T14:35:00+08:00',
        'identifier': '',
        'country': '中国',
        'city': '上海',
        'last_page': 'https://example.com/pricing',
        'referer': 'https://google.com',
        'last_message': {
          'sender': 'agent',
          'content': '您好，请问有什么可以帮您？',
        },
        'has_visitor_msg': true,
      });

      expect(conv.id, 'conv-1');
      expect(conv.visitorId, 'vis-12345678');
      expect(conv.unread, 3);
      expect(conv.displayName, '访客 vis-12');
      expect(conv.location, '中国 · 上海');
      expect(conv.displayPreview, '我：您好，请问有什么可以帮您？');
      expect(conv.isContacted, isTrue);

      final aiConv = conv.copyWith(
        identifier: 'VIP 客户',
        lastMessageSender: 'ai',
        lastMessagePreview: '已为您查询订单',
        hasVisitorMsg: false,
      );
      expect(aiConv.displayName, 'VIP 客户');
      expect(aiConv.displayPreview, 'AI：已为您查询订单');
      expect(aiConv.isContacted, isFalse);

      final locOnlyConv = conv.copyWith(
        lastMessageSender: '',
        lastMessagePreview: '',
      );
      expect(locOnlyConv.displayPreview, '中国 · 上海');

      // 单字段覆写 contacted 保持 hasVisitorMsg 现有值
      final contactedOnly = conv.copyWith(contacted: false);
      expect(contactedOnly.contacted, isFalse);
      expect(contactedOnly.hasVisitorMsg, isTrue);
      expect(contactedOnly.isContacted, isTrue);
    });

    test('compareConversations enforces pinned > pending_human > awaitingReply/markedUnread > normal', () {
      final base = DateTime.utc(2026, 5, 21, 10, 0);
      Conversation makeConv({
        required String id,
        required String visitorId,
        DateTime? updatedAt,
        bool pinned = false,
        DateTime? pinnedAt,
        String status = 'open',
        String botState = 'off',
        bool awaitingReply = false,
        bool markedUnread = false,
      }) {
        return Conversation(
          id: id,
          visitorId: visitorId,
          status: status,
          startedAt: base,
          updatedAt: updatedAt ?? base,
          pinned: pinned,
          pinnedAt: pinnedAt,
          botState: botState,
          awaitingReply: awaitingReply,
          markedUnread: markedUnread,
        );
      }

      final normalNewer = makeConv(
        id: 'normal-new',
        visitorId: 'v-normal-new',
        updatedAt: base.add(const Duration(minutes: 50)),
      );
      final aiAwaiting = makeConv(
        id: 'ai-await',
        visitorId: 'v-ai-await',
        botState: 'ai',
        awaitingReply: true,
        updatedAt: base.add(const Duration(minutes: 40)),
      );
      final awaitingReplyConv = makeConv(
        id: 'awaiting',
        visitorId: 'v-await',
        awaitingReply: true,
        updatedAt: base.add(const Duration(minutes: 20)),
      );
      final markedUnreadConv = makeConv(
        id: 'marked',
        visitorId: 'v-marked',
        markedUnread: true,
        updatedAt: base.add(const Duration(minutes: 30)),
      );
      final pendingHumanConv = makeConv(
        id: 'pending',
        visitorId: 'v-pending',
        botState: 'pending_human',
        updatedAt: base.add(const Duration(minutes: 10)),
      );
      final pinnedOlder = makeConv(
        id: 'pinned-old',
        visitorId: 'v-pin-old',
        pinned: true,
        pinnedAt: base.add(const Duration(minutes: 1)),
        updatedAt: base,
      );
      final pinnedNewer = makeConv(
        id: 'pinned-new',
        visitorId: 'v-pin-new',
        pinned: true,
        pinnedAt: base.add(const Duration(minutes: 5)),
        updatedAt: base,
      );

      final list = [
        normalNewer,
        aiAwaiting,
        awaitingReplyConv,
        markedUnreadConv,
        pendingHumanConv,
        pinnedOlder,
        pinnedNewer,
      ]..sort(compareConversations);

      expect(
        list.map((c) => c.id).toList(),
        [
          'pinned-new',
          'pinned-old',
          'pending',
          'marked',
          'awaiting',
          'normal-new',
          'ai-await',
        ],
      );
    });
  });

  group('QuickReply & VisitorProfile models', () {
    test('QuickReply.fromJson parses int/string fields and defaults', () {
      final qr = QuickReply.fromJson({
        'id': '15',
        'scope': 'team',
        'title': '开场白',
        'content': '您好，请问有什么可以帮您？',
        'sort_order': '3',
      });

      expect(qr.id, 15);
      expect(qr.scope, 'team');
      expect(qr.title, '开场白');
      expect(qr.content, '您好，请问有什么可以帮您？');
      expect(qr.sortOrder, 3);

      final fallback = QuickReply.fromJson({});
      expect(fallback.id, 0);
      expect(fallback.scope, 'personal');
      expect(fallback.title, '');
      expect(fallback.content, '');
      expect(fallback.sortOrder, 0);
    });

    test('VisitorProfile.fromJson parses tags, flags, and defaults', () {
      final profile = VisitorProfile.fromJson({
        'visitor_id': 'vis-99',
        'note': '大客户，优先响应',
        'tags': ['VIP', '', null, '复购'],
        'pinned': true,
        'marked_unread': true,
        'blocked': true,
        'block_reason': '恶意刷屏',
        'ip_blocked': true,
      });

      expect(profile.visitorId, 'vis-99');
      expect(profile.note, '大客户，优先响应');
      expect(profile.tags, ['VIP', '复购']);
      expect(profile.pinned, isTrue);
      expect(profile.markedUnread, isTrue);
      expect(profile.blocked, isTrue);
      expect(profile.blockReason, '恶意刷屏');
      expect(profile.ipBlocked, isTrue);

      final empty = VisitorProfile.fromJson({});
      expect(empty.visitorId, '');
      expect(empty.tags, isEmpty);
      expect(empty.pinned, isFalse);
      expect(empty.blocked, isFalse);
      expect(empty.ipBlocked, isFalse);
    });
  });

  group('Message model', () {
    test('fromJson parses standard, sql.NullString media, and page navigation', () {
      final mediaMsg = Message.fromJson({
        'id': 'msg-1',
        'conv_id': 'conv-1',
        'sender': 'visitor',
        'sender_ref': 'vis-1',
        'content': '[图片]',
        'media_url': {'Valid': true, 'String': '/uploads/a.png'},
        'media_kind': {'Valid': true, 'String': 'image'},
        'media_name': {'Valid': false, 'String': 'ignored.png'},
        'created_at': '2026-05-21T14:30:01+08:00',
        'read': true,
      });

      expect(mediaMsg.id, 'msg-1');
      expect(mediaMsg.convId, 'conv-1');
      expect(mediaMsg.mediaUrl, '/uploads/a.png');
      expect(mediaMsg.mediaKind, 'image');
      expect(mediaMsg.mediaName, '');
      expect(mediaMsg.read, isTrue);
      expect(mediaMsg.clientId, isNull);
      expect(mediaMsg.sendStatus, 'sent');
      expect(mediaMsg.isSys, isFalse);
      expect(mediaMsg.isAi, isFalse);

      final pageMsg = Message.fromJson({
        'id': 'msg-2',
        'conv_id': 'conv-1',
        'sender': 'sys',
        'sender_ref': 'page:https://example.com/checkout',
        'content': '访客访问了页面「结算页」',
        'created_at': '2026-05-21 14:31:00',
      });

      expect(pageMsg.isSys, isTrue);
      expect(pageMsg.isPageNavigation, isTrue);
      expect(pageMsg.pageUrl, 'https://example.com/checkout');
      expect(pageMsg.pageTitle, '结算页');

      final cached = pageMsg.toCacheJson();
      final restored = Message.fromJson(cached);
      expect(restored.pageUrl, 'https://example.com/checkout');
      expect(restored.pageTitle, '结算页');
    });

    test('copyWith updates clientId, sendStatus and preserves untouched fields', () {
      final createdAt = DateTime.utc(2026, 5, 21, 6, 30);
      final optimistic = Message(
        id: 'local-1',
        convId: 'conv-1',
        sender: 'agent',
        senderRef: '7',
        content: '正在发送',
        createdAt: createdAt,
        clientId: 'cid-100',
        sendStatus: 'sending',
      );

      final sent = optimistic.copyWith(
        id: 'srv-100',
        sendStatus: 'sent',
        read: true,
      );

      expect(sent.id, 'srv-100');
      expect(sent.convId, 'conv-1');
      expect(sent.content, '正在发送');
      expect(sent.clientId, 'cid-100');
      expect(sent.sendStatus, 'sent');
      expect(sent.read, isTrue);
      expect(sent.createdAt, createdAt);

      final failed = sent.copyWith(
        clientId: 'cid-101',
        sendStatus: 'failed',
      );
      expect(failed.clientId, 'cid-101');
      expect(failed.sendStatus, 'failed');
    });

    test('Message.isAiHandoff and Message.recalled parse and behave correctly', () {
      final handoffByExtra = Message.fromJson({
        'id': 'msg-handoff-1',
        'conv_id': 'conv-1',
        'sender': 'sys',
        'sender_ref': 'system',
        'content': '访客请求转人工',
        'extra': {'kind': 'ai_handoff'},
        'created_at': '2026-05-21T14:32:00+08:00',
      });
      expect(handoffByExtra.isSys, isTrue);
      expect(handoffByExtra.isAiHandoff, isTrue);
      expect(handoffByExtra.extraKind, 'ai_handoff');

      final handoffByRef = Message.fromJson({
        'id': 'msg-handoff-2',
        'conv_id': 'conv-1',
        'sender': 'sys',
        'sender_ref': 'ai_handoff',
        'content': '已转接人工客服',
        'created_at': '2026-05-21T14:33:00+08:00',
      });
      expect(handoffByRef.isAiHandoff, isTrue);

      final nonSysHandoff = Message.fromJson({
        'id': 'msg-handoff-3',
        'conv_id': 'conv-1',
        'sender': 'visitor',
        'sender_ref': 'vis-1',
        'content': '人工',
        'extra_kind': 'ai_handoff',
        'created_at': '2026-05-21T14:34:00+08:00',
      });
      expect(nonSysHandoff.isAiHandoff, isFalse);

      final recentAgentMsg = Message.fromJson({
        'id': 'msg-agent-1',
        'conv_id': 'conv-1',
        'sender': 'agent',
        'sender_ref': '7',
        'content': '刚刚发出',
        'created_at': DateTime.now().toIso8601String(),
        'recalled': false,
      });
      expect(recentAgentMsg.recalled, isFalse);
      expect(recentAgentMsg.canRecall, isTrue);

      final recalledMsg = recentAgentMsg.copyWith(recalled: true, content: '');
      expect(recalledMsg.recalled, isTrue);
      expect(recalledMsg.canRecall, isFalse);

      final recalledFromJson = Message.fromJson({
        'id': 'msg-agent-2',
        'conv_id': 'conv-1',
        'sender': 'agent',
        'sender_ref': '7',
        'content': '',
        'created_at': DateTime.now().toIso8601String(),
        'recalled': true,
      });
      expect(recalledFromJson.recalled, isTrue);
      expect(recalledFromJson.canRecall, isFalse);
      expect(recalledFromJson.toCacheJson()['recalled'], isTrue);
    });
  });
}
