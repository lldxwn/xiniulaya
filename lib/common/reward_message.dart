// 听时手动领取的界面反馈文案。原始响应内容只进本地日志，不直接展示。
import '../api/xmly_rewards.dart';
import '../models/xmly_models.dart';

/// 单日最大可领取时长（秒）。余额达到这一水平即可视为已领满。
const rewardDailyMaxSeconds = 86400;

String rewardSuccessMessage(Quota? quota) {
  if (quota == null) return '已领取听时';
  final seconds = quota.remainingSeconds;
  return '已领取听时，当前可用 ${seconds ~/ 3600} 小时 ${(seconds % 3600) ~/ 60} 分';
}

String rewardFailureMessage(RewardOutcome outcome, {int? remainingSeconds}) {
  if (outcome.membershipMismatch) {
    return '该账号为会员，暂不支持领取听时';
  }
  if (outcome.dailyLimitReached) {
    if (remainingSeconds != null && remainingSeconds >= rewardDailyMaxSeconds) {
      return '已达今日最大领取时长，无需继续领取';
    }
    return '暂时无法领取，请稍后在官方 App 确认';
  }
  if (outcome.authFailed) {
    return '登录信息无效或已过期，请重新登录';
  }
  if (outcome.uncertain) {
    return '网络异常，领取结果未确认，请稍后核对听时';
  }
  return '领取未成功，请稍后重试';
}
