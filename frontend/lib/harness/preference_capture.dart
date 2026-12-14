/// 只捕获用户明确表达的长期偏好，不把普通愿望、疑问或情绪当成事实。
class PreferenceCapture {
  const PreferenceCapture._();

  static final List<RegExp> _patterns = <RegExp>[
    RegExp(r'^(?:请)?记住(?:一下)?(?:[：:，,\s]+|以后|我喜欢|我偏好)(.+)$'),
    RegExp(r'^(?:以后|今后)(?:都|请|我希望|我想要)?(.+)$'),
    RegExp(r'^我偏好(?:于)?(.+)$'),
    RegExp(r'^我的习惯是(.+)$'),
    RegExp(r'^我(?:一直|平时|通常)喜欢(.+)$'),
  ];

  static String? extract(String input) {
    final String text = input.trim();
    if (text.length < 4 || text.length > 400) return null;
    if (text.endsWith('?') || text.endsWith('？')) return null;
    if (text.contains(RegExp(r'会不会|能不能|可以吗|行吗|还记得|记住了吗|忘了吗'))) {
      return null;
    }
    for (final RegExp pattern in _patterns) {
      final RegExpMatch? match = pattern.firstMatch(text);
      if (match == null) continue;
      String value = (match.group(1) ?? '').trim();
      value = value.replaceFirst(RegExp(r'^[：:，,\s]+'), '');
      value = value.replaceFirst(RegExp(r'[。！!\s]+$'), '');
      if (value.length < 2) return null;
      if (value.startsWith(RegExp(r'吗|呢|什么|怎么|为什么|多少|谁'))) {
        return null;
      }
      return value;
    }
    return null;
  }
}
