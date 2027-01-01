import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/common/widgets/markdown_notes.dart';

void main() {
  test('版本说明解析出标题、列表、引用与代码块', () {
    final blocks = parseMarkdownNotes('''
## 更新内容

- 新增 **AI 文稿** 与 `点按跳转`
- 修复 `##` 原样显示的问题
  continued line

1. 第一步
2. 第二步

> 提示文字

```dart
final value = 1;
```
---
''');
    expect(blocks, const [
      MarkdownBlock(MarkdownBlockKind.heading, '更新内容', level: 2),
      MarkdownBlock(MarkdownBlockKind.bullet, '新增 **AI 文稿** 与 `点按跳转`'),
      MarkdownBlock(MarkdownBlockKind.bullet, '修复 `##` 原样显示的问题'),
      MarkdownBlock(MarkdownBlockKind.paragraph, 'continued line'),
      MarkdownBlock(MarkdownBlockKind.ordered, '第一步', marker: '1.'),
      MarkdownBlock(MarkdownBlockKind.ordered, '第二步', marker: '2.'),
      MarkdownBlock(MarkdownBlockKind.quote, '提示文字'),
      MarkdownBlock(MarkdownBlockKind.code, 'final value = 1;'),
      MarkdownBlock(MarkdownBlockKind.divider, ''),
    ]);
  });

  test('版本说明忽略空行与注释', () {
    final blocks = parseMarkdownNotes('<!-- hidden -->\n\n普通说明\n\n\n第二段');
    expect(blocks, const [
      MarkdownBlock(MarkdownBlockKind.paragraph, '普通说明'),
      MarkdownBlock(MarkdownBlockKind.paragraph, '第二段'),
    ]);
  });
}
