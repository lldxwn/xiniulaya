import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/api/xmly_rewards.dart';
import 'package:xmly_flutter/common/reward_message.dart';
import 'package:xmly_flutter/models/xmly_models.dart';

void main() {
  test('会员账号被拒绝时给出明确提示', () {
    const outcome = RewardOutcome(
      errorCode: 'reward_rejected',
      serverCode: '10054',
      serverMessage: '用户会员状态不匹配',
    );
    expect(
      rewardFailureMessage(outcome, remainingSeconds: 1800),
      '该账号为会员，暂不支持领取听时',
    );
  });

  test('余额达到每日最大时长后拒绝提示已达今日最大领取时长', () {
    const outcome = RewardOutcome(
      errorCode: 'reward_rejected',
      serverCode: '10003',
      serverMessage: '参数校验',
    );
    expect(
      rewardFailureMessage(outcome, remainingSeconds: 91500),
      '已达今日最大领取时长，无需继续领取',
    );
    expect(
      rewardFailureMessage(outcome, remainingSeconds: 86400),
      '已达今日最大领取时长，无需继续领取',
    );
  });

  test('余额未满时 10003 给中性提示，不误报已满', () {
    const outcome = RewardOutcome(
      errorCode: 'reward_rejected',
      serverCode: '10003',
    );
    expect(
      rewardFailureMessage(outcome, remainingSeconds: 1800),
      '暂时无法领取，请稍后在官方 App 确认',
    );
    expect(rewardFailureMessage(outcome), '暂时无法领取，请稍后在官方 App 确认');
  });

  test('登录失效与网络异常的提示', () {
    expect(
      rewardFailureMessage(
        const RewardOutcome(errorCode: 'login_expired', authFailed: true),
      ),
      '登录信息无效或已过期，请重新登录',
    );
    expect(
      rewardFailureMessage(
        const RewardOutcome(errorCode: 'uncertain', uncertain: true),
      ),
      '网络异常，领取结果未确认，请稍后核对听时',
    );
    expect(
      rewardFailureMessage(
        const RewardOutcome(errorCode: 'reward_rejected', serverCode: '99999'),
      ),
      '领取未成功，请稍后重试',
    );
  });

  test('成功提示带上最新余额', () {
    final quota = Quota(
      remainingSeconds: 91500,
      newDevice: false,
      checkedAt: DateTime(2026, 12, 31),
    );
    expect(rewardSuccessMessage(quota), '已领取听时，当前可用 25 小时 25 分');
    expect(rewardSuccessMessage(null), '已领取听时');
  });
}
