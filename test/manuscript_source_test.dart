import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/api/xmly_client.dart';
import 'package:xmly_flutter/models/manuscript.dart';

void main() {
  test('文稿 Cookie 使用普通版 App 形态', () {
    final signedIn = XmlyClient.buildManuscriptCookie(
      token: 'abc123',
      deviceId: 'device-1',
    );
    expect(signedIn, contains('1&_token=abc123'));
    expect(signedIn, contains('1&_device=android&device-1&9.5.1'));
    expect(signedIn, contains('impl=com.ximalaya.ting.android'));
    expect(signedIn, contains('appid=1463'));
    expect(signedIn, isNot(contains('ting.lite')));

    final anonymous = XmlyClient.buildManuscriptCookie();
    expect(anonymous, isNot(contains('_token')));
    expect(anonymous, contains('impl=com.ximalaya.ting.android'));
    expect(anonymous, contains('appid=1463'));
  });

  test('定时文稿兼容包裹对象与词语文本回退', () {
    final manuscript = Manuscript.fromTimedJson({
      'segments': [
        {
          'start': 0,
          'end': 1000,
          'wordPieces': [
            {'word': '你好', 'start': 0, 'end': 500},
            {'word': '世界', 'start': 500, 'end': 1000},
          ],
        },
        {
          'start': 1000,
          'end': 2000,
          'text': '第二段',
          'wordPieces': [
            {'word': '坏词'},
            {'word': '第二段', 'start': 1000, 'end': 2000},
          ],
        },
      ],
    });
    expect(manuscript, isNotNull);
    expect(manuscript!.segments.first.text, '你好世界');
    expect(manuscript.segments.last.text, '第二段');
    expect(manuscript.segments.last.words.single.text, '第二段');
  });
}
