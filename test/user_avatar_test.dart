import 'package:flutter_test/flutter_test.dart';
import 'package:streamred_android/widgets/user_avatar.dart';

void main() {
  test('resolve handles relative, absolute and empty values', () {
    expect(UserAvatar.resolve('/avatars/a.png'), 'https://88streams.st/avatars/a.png');
    expect(UserAvatar.resolve('avatars/a.png'), 'https://88streams.st/avatars/a.png');
    expect(UserAvatar.resolve('https://x.test/a.png'), 'https://x.test/a.png');
    expect(UserAvatar.resolve('//x.test/a.png'), 'https://x.test/a.png');
    expect(UserAvatar.resolve(''), isNull);
    expect(UserAvatar.resolve(null), isNull);
  });

  test('urlFromMap reads any known avatar key', () {
    expect(UserAvatar.urlFromMap({'channelAvatar': '/avatars/b.png'}), 'https://88streams.st/avatars/b.png');
    expect(UserAvatar.urlFromMap({'avatar': null, 'avatarUrl': '/x.png'}), 'https://88streams.st/x.png');
    expect(UserAvatar.urlFromMap({'channel': {'avatar': '/c.png'}}), 'https://88streams.st/c.png');
    expect(UserAvatar.urlFromMap({'title': 'x'}), isNull);
  });
}
