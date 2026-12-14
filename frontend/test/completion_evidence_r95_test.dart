import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/completion_evidence.dart';

void main() {
  test('识别无凭据的完成声明，但不误伤建议和计划', () {
    expect(CompletionEvidence.claimsCompleted('是的，我已经帮你整理好了照片。'), isTrue);
    expect(CompletionEvidence.claimsCompleted('已经删除文件并发送邮件。'), isTrue);
    expect(CompletionEvidence.claimsCompleted('训练已完成，模型已导出。'), isTrue);
    expect(CompletionEvidence.claimsCompleted('我可以帮你整理照片，需要授权目录。'), isFalse);
    expect(CompletionEvidence.claimsCompleted('接下来先检查照片目录，再决定分类。'), isFalse);
    expect(CompletionEvidence.claimsCompleted('你已经整理好照片了吗？'), isFalse);
    expect(CompletionEvidence.claimsCompleted('如果安装成功，我会告诉你。'), isFalse);
  });

  test('纠正文案明确没有执行记录，不承诺未发生的结果', () {
    final String reply = CompletionEvidence.honestCorrection('你整理好我手机里的照片了吗？');
    expect(reply, contains('没有'));
    expect(reply, contains('执行回执'));
    expect(reply, isNot(contains('已经帮你整理好')));
  });
}
