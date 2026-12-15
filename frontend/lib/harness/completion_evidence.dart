/// 区分“建议/计划”与“已经替用户做完”的声明。
///
/// 小模型常会为了迎合而声称已发送、已整理、已安装。只有本轮存在真实
/// 工具成功回执时才允许完成态；该类只做语言判定，不判断工具是否真的成功。
abstract final class CompletionEvidence {
  static const List<String> _actionWords = <String>[
    '整理',
    '发送',
    '删除',
    '安装',
    '部署',
    '创建',
    '修改',
    '保存',
    '导出',
    '上传',
    '下载',
    '移动',
    '重命名',
    '清理',
    '备份',
    '同步',
    '训练',
    '执行',
    '处理',
    '配置',
  ];

  static bool claimsCompleted(String reply) {
    final String text = reply.replaceAll(RegExp(r'\s+'), '');
    if (text.isEmpty) return false;
    // 明确的未来、能力、询问或条件句，不是完成声明。
    if (RegExp(
      r'(可以|能够|我会|我可以|需要我吗|要我吗|接下来|稍后|正在|准备|计划|建议|如果|是否|吗[？?]|么[？?])',
    ).hasMatch(text)) {
      // “已经完成了吗”是在询问，不应因“已经”误判；但“是的，已经…”仍需拦截。
      final bool startsConfirmation = RegExp(
        r'^(是的|对|嗯|没错|已经|已|完成了|搞定了|办好了)',
      ).hasMatch(text);
      if (!startsConfirmation) return false;
    }
    final bool perfect = RegExp(
      r'(已经|已|早已|刚刚|刚|完成|搞定|办好|妥了|成功|弄好|做好)',
    ).hasMatch(text);
    if (!perfect) return false;
    return _actionWords.any(text.contains);
  }

  static bool claimsFreshFact(String reply) {
    final String text = reply.replaceAll(RegExp(r'\s+'), '');
    if (text.contains(RegExp(
      r'(没查到|没有查到|尚未查到|未获取|无法获取|没有实时|不能确定|不确定|'
      r'可能|也许|或许|大概|需要.*(?:城市|地点|位置)|'
      r'请(?:提供|告诉|说).*(?:城市|地点|位置)|查到后再)',
    ))) {
      return false;
    }
    return RegExp(
      r'(?:明天|今天|后天|现在|目前).{0,18}(?:下雨|降雨|晴天|多云|阴天|气温|度|带伞|天气)|'
      r'(?:带伞|下雨|降雨|气温|空气质量|股价|汇率|最新消息|现在时间)',
    ).hasMatch(text);
  }

  static String freshFactCorrection(String userText) {
    if (RegExp(r'天气|下雨|带伞|气温').hasMatch(userText)) {
      return '我还没查到你那边的实时天气，不能直接说明天要不要带伞。'
          '告诉我城市（或允许定位/联网），我查到降水后再给你一句准话。';
    }
    return '这个是会随时变化的信息，我这轮还没有拿到实时结果，不能凭印象回答。'
        '可以允许我联网查一下，或告诉我具体地点/时间范围。';
  }

  static String honestCorrection(String userText) {
    if (RegExp(r'照片|相册|图片').hasMatch(userText)) {
      return '没有。我目前拿不到你手机相册的执行回执，不能说已经整理好了。'
          '如果你把照片目录授权给我，我可以先列出分类方案，确认后再移动文件。';
    }
    if (RegExp(r'发送|消息|邮件').hasMatch(userText)) {
      return '这条还没有实际发送成功的记录。我不会把“准备发送”说成“已经发出”；'
          '确认收件人和内容后，我可以走真实发送流程并回传结果。';
    }
    if (RegExp(r'训练|模型').hasMatch(userText)) {
      return '我还没有本轮训练完成的真实记录，不能声称模型已经训练好。'
          '可以先检查权重、语料和训练任务状态，再决定是否启动。';
    }
    return '我没有找到这件事已经执行成功的记录，所以不能说已经完成。'
        '我可以现在检查任务状态；如果需要实际操作，也会在拿到成功回执后再告诉你。';
  }
}
