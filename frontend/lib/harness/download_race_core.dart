/// 多通道竞速下载的纯逻辑核心。
///
/// 本文件刻意不依赖 dart:io / Flutter / 项目其它模块，
/// 以便在没有 native assets（llamadart 等）环境下独立单元测试。
library;

/// 从主 URL 推导同构镜像。只做确定性域名替换，不改变路径与查询参数，
/// 保证各通道返回同一份内容（最终由 SHA-256 校验兜底）。
///
/// - HuggingFace 官方 ↔ hf-mirror.com 互为候选；
/// - ModelScope 的 www 变体与裸域互为候选；
/// - 其它域名不推导镜像。
List<String> deriveMirrors(String url) {
  final Uri? uri = Uri.tryParse(url);
  if (uri == null) return const <String>[];
  final String host = uri.host.toLowerCase();
  final List<String> out = <String>[];
  if (host == 'huggingface.co' || host == 'hf-mirror.com') {
    final String target =
        host == 'huggingface.co' ? 'hf-mirror.com' : 'huggingface.co';
    out.add(uri.replace(host: target).toString());
  } else if (host == 'www.modelscope.cn' || host == 'modelscope.cn') {
    final String target =
        host == 'www.modelscope.cn' ? 'modelscope.cn' : 'www.modelscope.cn';
    out.add(uri.replace(host: target).toString());
  }
  return out;
}

/// 按实测速度把 n 个分片索引分配到通道索引。
///
/// 返回长度为 n 的列表，元素为 [speeds] 中的通道下标：
/// - 快通道保底 1 片，其余按速度占比加权；
/// - speed <= 0 的通道视为不可达，不参与分配；
/// - 单通道 / 全部不可达时退回第 0 通道，行为兼容旧版。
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
  // 补齐（round 取整误差）与截断（超过 n）。
  while (weighted.length < n) weighted.add(alive.first);
  for (int i = 0; i < n; i++) {
    out[i] = weighted[i % weighted.length];
  }
  return out;
}
