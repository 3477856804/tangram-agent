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

  test('识别无凭据的实时天气断言，但放过未知与推测', () {
    expect(
      CompletionEvidence.claimsFreshFact('明天有中到大雨，出门一定要带伞。'),
      isTrue,
    );
    expect(CompletionEvidence.claimsFreshFact('现在气温 26 度。'), isTrue);
    expect(
      CompletionEvidence.claimsFreshFact('我还没查到实时天气，不能确定要不要带伞。'),
      isFalse,
    );
    expect(
      CompletionEvidence.claimsFreshFact('明天可能下雨，最好带伞。'),
      isFalse,
      reason: '可能/也许属于推测，不应当作实时断言拦截',
    );
    expect(
      CompletionEvidence.claimsFreshFact('请告诉我城市，我查到后再判断是否带伞。'),
      isFalse,
    );
  });

  test('纠正文案明确没有执行记录，不承诺未发生的结果', () {
    final String reply = CompletionEvidence.honestCorrection('你整理好我手机里的照片了吗？');
    expect(reply, contains('没有'));
    expect(reply, contains('执行回执'));
    expect(reply, isNot(contains('已经帮你整理好')));
  });
}
