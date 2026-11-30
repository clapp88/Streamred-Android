import 'package:flutter_test/flutter_test.dart';
import 'package:streamred_android/services/message_service.dart';

void main() {
  DmMessage msg(String id,
      {String? thread,
      required String category,
      String from = 'alice',
      String to = 'me',
      bool read = true,
      required String at,
      String body = 'hi'}) {
    return DmMessage.fromJson({
      'id': id,
      'threadId': thread,
      'subject': 'Hello',
      'body': body,
      'senderUsername': from,
      'recipientUsername': to,
      'isRead': read,
      'timestamp': at,
      'category': category,
    });
  }

  test('groups a conversation into one thread with the other person as counterpart', () {
    final threads = buildDmThreads([
      msg('1', thread: '7', category: 'inbox', at: '2026-11-30T10:00:00Z', body: 'first'),
      msg('2', thread: '7', category: 'sent', from: 'me', to: 'alice', at: '2026-11-30T10:05:00Z', body: 'reply'),
      msg('3', thread: '7', category: 'inbox', read: false, at: '2026-11-30T10:10:00Z', body: 'latest'),
    ]);
    expect(threads, hasLength(1));
    final t = threads.single;
    expect(t.counterpartUsername, 'alice');
    expect(t.unreadCount, 1);
    expect(t.preview, 'latest');
    expect(t.messages.map((m) => m.id), ['1', '2', '3']);
  });

  test('sent-only thread uses the recipient and newest thread sorts first', () {
    final threads = buildDmThreads([
      msg('1', thread: '1', category: 'sent', from: 'me', to: 'bob', at: '2026-11-30T09:00:00Z'),
      msg('2', category: 'inbox', from: 'carol', at: '2026-11-30T11:00:00Z', read: false),
    ]);
    expect(threads.map((t) => t.counterpartUsername), ['carol', 'bob']);
    expect(threads.first.hasUnread, isTrue);
    expect(threads.last.hasUnread, isFalse);
  });

  test('trashed messages are hidden and isMine falls back to the username', () {
    final m = DmMessage.fromJson({'id': '9', 'senderUsername': 'Me', 'isTrashed': false});
    expect(m.isMine('me'), isTrue);
    expect(m.isMine('someone'), isFalse);
    final threads = buildDmThreads([
      DmMessage.fromJson({'id': '5', 'isTrashed': true, 'category': 'inbox'}),
    ]);
    expect(threads, isEmpty);
  });
}
