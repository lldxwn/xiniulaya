import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/api/xmly_crypto.dart';
import 'package:xmly_flutter/models/manuscript.dart';
import 'package:xmly_flutter/models/xmly_models.dart';

void main() {
  test('定时文稿按时间排序并保留逐字时间轴', () {
    final manuscript = Manuscript.fromTimedJson([
      {
        'start': 3000,
        'end': 6000,
        'text': '第二段',
        'wordPieces': [
          {'word': '第二', 'start': 3000, 'end': 4500},
          {'word': '段', 'start': 4500, 'end': 6000},
        ],
      },
      {
        'start': 0,
        'end': 3000,
        'text': '第一段',
        'wordPieces': [
          {'word': '第一', 'start': 0, 'end': 1500},
          {'word': '段', 'start': 1500, 'end': 3000},
        ],
      },
    ]);
    expect(manuscript, isNotNull);
    expect(manuscript!.content, '第一段\n\n第二段');
    expect(manuscript.segments.length, 2);
    expect(manuscript.segments.first.text, '第一段');
    expect(manuscript.segments.first.words.first.text, '第一');
    expect(manuscript.segments.last.start, 3000);
  });

  test('空文稿返回空并拒绝无效时间', () {
    expect(Manuscript.fromTimedJson([]), isNull);
    expect(
      () => Manuscript.fromTimedJson([
        {'start': -1, 'end': 10, 'text': '错误'},
      ]),
      throwsA(isA<XmlyException>()),
    );
  });

  test('AI 文稿正文解码失败抛出协议错误', () {
    expect(
      () => XmlyCrypto.manuscriptText('not-hex'),
      throwsA(isA<XmlyException>()),
    );
  });
}
