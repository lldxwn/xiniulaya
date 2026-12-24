import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/api/xmly_comments.dart';

void main() {
  test('首页评论条数多于 pageSize 时仍可解析', () {
    final list = [
      for (var i = 1; i <= 24; i++)
        {
          'commentId': i,
          'uid': 1000 + i,
          'nickname': '听友$i',
          'content': '评论 $i',
          'createdAt': 1612846647000,
          'replyCount': 0,
          'likes': i,
          'smallHeader': '',
          'region': null,
          'isHighQuality': i <= 4,
          'userTags': <Object>[],
          'replies': <Object>[],
        },
    ];
    final page = AlbumReviewPage.fromApi({
      'albumScore': 9.6,
      'allCommentsCount': 71846,
      'albumValidScoreNum': 65574,
      'recScoreSummary': {
        'diagram': {'1': 0.94, '2': 0.05, '3': 0.04},
        'score': 0.94,
        'totalNum': 16063,
        'label': '好评如潮',
      },
      'comments': {
        'list': list,
        'pageId': 1,
        'pageSize': 20,
        'maxPageId': 532,
        'totalCount': 10639,
      },
    }, page: 1);
    expect(page.comments.length, 24);
    expect(page.page, 1);
    expect(page.maxPageId, 532);
  });
}
