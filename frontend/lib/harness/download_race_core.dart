library;

List<String> deriveMirrors(String url) {
  final Uri? uri = Uri.tryParse(url);
  if (uri == null) return const <String>[];
  final String host = uri.host.toLowerCase();
  final List<String> out = <String>[];
  if (host == 'huggingface.co' || host == 'hf-mirror.com') {
    final String target = host == 'huggingface.co'
        ? 'hf-mirror.com'
        : 'huggingface.co';
    out.add(uri.replace(host: target).toString());
  } else if (host == 'www.modelscope.cn' || host == 'modelscope.cn') {
    final String target = host == 'www.modelscope.cn'
        ? 'modelscope.cn'
        : 'www.modelscope.cn';
    out.add(uri.replace(host: target).toString());
  }
  return out;
}

List<int> assignSpeedIndices(List<double> speeds, int n) {
  if (n <= 0 || speeds.isEmpty) return const <int>[];
  final List<int> out = List<int>.filled(n, 0);
  if (n == 1 || speeds.length == 1) return out;

  final List<int> alive = <int>[];
  for (int i = 0; i < speeds.length; i++) {
    if (speeds[i] > 0) alive.add(i);
  }
  if (alive.isEmpty) return out;
  final double sum = alive.fold<double>(0, (double s, int i) => s + speeds[i]);
  if (sum <= 0) return out;

  final List<int> weighted = <int>[];
  for (final int i in alive) {
    final int share = (speeds[i] / sum * n).round().clamp(1, n);
    for (int k = 0; k < share && weighted.length < n; k++) {
      weighted.add(i);
    }
  }
  while (weighted.length < n) weighted.add(alive.first);
  for (int i = 0; i < n; i++) {
    out[i] = weighted[i % weighted.length];
  }
  return out;
}
