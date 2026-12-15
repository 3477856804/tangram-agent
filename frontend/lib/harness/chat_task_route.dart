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
    // “先做缓存还是测试”常含“测试”，但它是取舍问答，不需要 shell 块。
    if (_decision.hasMatch(text) && !_execution.hasMatch(text)) {
      return ChatContextRoute.ordinary;
    }
    if (_technical.hasMatch(text)) return ChatContextRoute.technical;
    if (_knowledge.hasMatch(text)) return ChatContextRoute.knowledge;
    return ChatContextRoute.ordinary;
  }

  /// 只有跨轮指代、沿用决策或明确回溯时才注入旧片段；独立新话题即使
  /// 命中“模型/测试”等词，也不把旧账带进上下文。
  static bool needsHistoryRecall(String text) {
    return RegExp(
      r'那它|那个|这个|上面|刚才|之前|上次|前面|继续|沿用|按.*(?:方案|决定)|'
      r'我们.*(?:决定|说过)|对吧|还记得',
    ).hasMatch(text);
  }

  /// 给小模型一个可执行的回答焦点。只附当前题型的一条短示范，避免把
  /// 所有示例和讲解层重新塞进每轮 prompt。
  static String responseFocus(String text) {
    if (RegExp(r'累|难过|焦虑|烦|开心|崩溃|压力|睡不着').hasMatch(text)) {
      return '先回应感受，像熟悉的人那样说一两句，不急着给方案，不反问。'
          '示例：“先喘口气吧，事情一件件来。你已经撑了一天了。”';
    }
    if (RegExp(r'改得|改写|润色|正式一些|自然一点|只改语气').hasMatch(text)) {
      return '只输出改写后的句子，不加解释；不得照抄原句，也不得新增事实。'
          '示例：“这个方案暂时先这样，后续再作考虑。”';
    }
    if (RegExp(r'还是|怎么选|如何选|选哪个|建议.*(?:先|选|怎么)|只能优先').hasMatch(text)) {
      return '第一句直接选择，第二句给关键理由。不要复述问题或追问。'
          '示例：“先做测试。没有可靠测试，缓存优化很容易引入看不见的回归。”';
    }
    if (RegExp(r'怎么做|计划|两周|步骤|方案|安排').hasMatch(text) &&
        text.length >= 18) {
      return '用三句话给出具体顺序，每句以“先/然后/最后”开头；不要说“先确保功能存在”。'
          '参考顺序：先做最小可验证链路，然后实现并真实跑通，最后补持久化、异常处理和回归测试。';
    }
    if (RegExp(r'对吧|是吗|上次|之前|决定').hasMatch(text)) {
      return '依据已提供的记忆回答；没有明确依据就说记不清，不要编造。'
          '示例：“对，先用小模型把训练和回载链路跑通，再换更大的模型。”';
    }
    return '直接回答当前这句话，保持简短自然；不要复述问题，不要主动罗列能力或流程。';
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
