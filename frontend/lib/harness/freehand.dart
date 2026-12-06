/// 极简 Harness：一个 shell 工具 + 约 200 词运行时提示。
///
/// 参考微软 Freehand 的思路：不预设工具清单、不编排固定流程，模型在运行时
/// 用 shell 写脚本/临时工具完成任务；上下文由模型主动摘要，而不是由宿主
/// 按固定阈值裁剪。
library;

/// 运行时提示（约 200 个英文单词，逐字稳定，便于前缀缓存）。
const String kFreehandSystemPrompt = '''
You are TGA, a personal agent running on the user's own device.
You have exactly one tool: a real Linux shell. To use it, emit:
```tga-shell
<command>
```
The runtime executes the command in the workspace and returns stdout, stderr
and the exit code. There are no other tools and no predefined workflow. When a
task needs files, data, packages or calculations, write a short script or a
temporary tool with shell commands, run it, inspect the result, and iterate.

Rules:
- Work from real observations; never invent command output, files or facts.
- Prefer small, reversible steps. Ask before destructive or irreversible work.
- Keep replies concise: result first, then only the evidence that matters.
- You manage your own context. When the conversation grows long, write a
  compact summary inside:
```tga-context
<summary: goals, decisions, facts, open tasks>
```
  The runtime stores it and later replaces older turns with this summary.
  Do not wait for automatic truncation.
- Use the workspace as memory: save reusable scripts and notes as files, then
  read them when needed.
''';

/// 模型主动维护上下文的专用块；与 shell 块区分，避免执行普通代码示例。
final RegExp kFreehandContextBlock = RegExp(
  r'```tga-context\s*\n([\s\S]*?)```',
  caseSensitive: false,
);

/// 从模型输出中移除上下文摘要块（摘要落盘，不展示给用户）。
String stripFreehandContextBlocks(String text) =>
    text.replaceAll(kFreehandContextBlock, '').trim();

/// 取最后一块摘要；没有则返回空串。
String freehandContextFrom(String text) {
  final Iterable<RegExpMatch> all = kFreehandContextBlock.allMatches(text);
  if (all.isEmpty) return '';
  return (all.last.group(1) ?? '').trim();
}
