/// 每轮对话真正需要的上下文，避免把工具、工作区和讲解层无差别注入。
enum ChatContextRoute { ordinary, knowledge, technical }

class ChatTaskRoute {
  const ChatTaskRoute._();

  static final RegExp _technical = RegExp(
    r'文件|文件夹|目录|代码|脚本|命令|终端|运行|执行|测试|构建|编译|安装|沙箱|'
    r'读取|写入|保存到|修改|删除|日志|报错|异常|接口|数据库|训练|部署|'
    r'\b(?:file|folder|directory|code|shell|command|run|exec|test|build|'
    r'install|read|write|edit|delete|log|error|train|deploy|api|git)\b',
    caseSensitive: false,
  );

  static final RegExp _decision = RegExp(
    r'还是|怎么选|如何选|选哪个|优先|建议.*(?:缓存|测试|模型|方案)|'
    r'\b(?:which|rather|choose|prefer)\b',
    caseSensitive: false,
  );

  static final RegExp _execution = RegExp(
    r'运行|执行|修复|修改|删除|安装|部署|保存|写入|读取|创建|导出|上传|下载|'
    r'\b(?:run|exec|fix|edit|delete|install|deploy|save|write|read|create)\b',
    caseSensitive: false,
  );

  static final RegExp _knowledge = RegExp(
    r'知识库|资料|文档|引用|来源|检索|查一下|搜索|论文|笔记|'
    r'\b(?:knowledge|document|citation|source|search|retrieve)\b',
    caseSensitive: false,
  );

  static ChatContextRoute classify(String text) {
    final bool recallingDecision = needsHistoryRecall(text) &&
        RegExp(r'对吧|是吗|上次|之前|决定|说过|还记得').hasMatch(text);
    // “上次决定训练……对吧”是回忆，不是让模型现在训练。
    if (recallingDecision && !_execution.hasMatch(text)) {
      return ChatContextRoute.ordinary;
    }
    // “先做缓存还是测试”常含“测试”，但它是取舍问答，不需要 shell 块。
    if (_decision.hasMatch(text) && !_execution.hasMatch(text)) {
      return ChatContextRoute.ordinary;
    }
    if (_technical.hasMatch(text)) return ChatContextRoute.technical;
    if (_knowledge.hasMatch(text)) return ChatContextRoute.knowledge;
    return ChatContextRoute.ordinary;
  }

  /// 只有明确要求检索资料时才加载知识库；普通 SQLite/代码问题不应把
  /// 所有文档块和解释层都带进 prompt。
  static bool needsKnowledgeBase(String text) {
    return RegExp(
      r'知识库|检索|引用|来源|论文|资料|笔记|文档里|根据.*文档|search|retrieve|citation',
      caseSensitive: false,
    ).hasMatch(text);
  }

  /// 技术问答保留解释偏好即可，不必每轮注入完整技能池和 Linux 能力块。
  static bool needsWorkspaceTools(String text) {
    return _execution.hasMatch(text) ||
        RegExp(r'报错|异常|日志|终端|命令|脚本|shell|git|api|部署|安装').hasMatch(text);
  }

  /// 只有跨轮指代、沿用决策或明确回溯时才注入旧片段；独立新话题即使
  /// 命中“模型/测试”等词，也不把旧账带进上下文。
  static bool needsHistoryRecall(String text) {
    return RegExp(
      r'那它|那个|这个|上面|刚才|之前|上次|前面|继续|沿用|按.*(?:方案|决定)|'
      r'我们.*(?:决定|说过)|对吧|还记得',
    ).hasMatch(text);
  }

  /// 给小模型一个很短的回答焦点，避免复述问题或套用客服追问。
  static String responseFocus(String text) {
    if (RegExp(r'累|难过|焦虑|烦|开心|崩溃|压力|睡不着').hasMatch(text)) {
      return '回应感受，一两句，不反问、不说教。';
    }
    if (RegExp(r'改得|改写|润色|正式一些|自然一点|只改语气').hasMatch(text)) {
      return '只输出改写句；必须调整措辞，不新增事实或解释。';
    }
    if (RegExp(r'还是|怎么选|如何选|选哪个|建议.*(?:先|选|怎么)|只能优先').hasMatch(text)) {
      return '先给选择，再给一句理由；不要复述问题。';
    }
    if (RegExp(r'怎么做|计划|两周|步骤|方案|安排').hasMatch(text) && text.length >= 18) {
      return '给三条具体下一步，各含可验证产物；不要空泛地说“确保功能存在”。';
    }
    if (RegExp(r'对吧|是吗|上次|之前|决定').hasMatch(text)) {
      return '只依据记忆确认；没有依据就直说记不清。';
    }
    return '直接回答，简短自然；不要复述问题或罗列流程。';
  }

  /// 实时信息不能靠模型记忆猜；即使没有显式“搜索”，也应提示先取证。
  static bool needsFreshFacts(String text) {
    return RegExp(
      r'天气|气温|下雨|带伞|空气质量|股价|汇率|油价|新闻|最新|今天日期|'
      r'现在几点|当前时间|日程|航班|快递|'
      r'\b(?:weather|forecast|stock|price|news|latest|today|time now)\b',
      caseSensitive: false,
    ).hasMatch(text);
  }
}
