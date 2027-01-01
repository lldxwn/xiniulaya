import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/api/xmly_rewards.dart';
import 'package:xmly_flutter/models/xmly_models.dart';
import 'package:xmly_flutter/services/auto_reward_service.dart';
import 'package:xmly_flutter/storage/app_storage.dart';

class _Clock {
  _Clock(this.now);
  DateTime now;
  DateTime call() => now;
  Future<void> sleep(Duration duration) async {
    now = now.add(duration);
  }
}

class _FakeRewardAccount {
  _FakeRewardAccount(this.clock, {required this.balance});
  final _Clock clock;
  int balance;
  int queries = 0;
  int claims = 0;
  Future<RewardOutcome> Function(int? before)? onClaim;

  RewardAccount build() {
    return RewardAccount(
      query: () async {
        queries++;
        return Quota(
          remainingSeconds: balance,
          newDevice: false,
          checkedAt: clock.now,
        );
      },
      claim: ({int? beforeSeconds}) async {
        claims++;
        if (onClaim != null) return onClaim!(beforeSeconds);
        final gained = 3600;
        balance += gained;
        return RewardOutcome(
          quota: Quota(
            remainingSeconds: balance,
            newDevice: false,
            checkedAt: clock.now,
          ),
          grantedSeconds: gained,
        );
      },
    );
  }
}

void main() {
  late Directory directory;
  late AppStorage storage;
  late _Clock clock;
  late _FakeRewardAccount fake;
  late AutoRewardService service;

  const identity = 'account-1';

  Future<void> setUpService() async {
    directory = await Directory.systemTemp.createTemp('xmly-reward-');
    storage = await AppStorage.open(directory.path);
    await storage.transaction((state) {
      (state['settings'] as Map)['autoClaim'] = true;
      (state['accounts'] as Map)[identity] = <String, dynamic>{};
    });
    service = AutoRewardService(
      storage: storage,
      accountFor: (id) => id == identity ? fake.build() : null,
      clock: clock.call,
      sleep: clock.sleep,
      random: Random(7),
    );
  }

  Future<void> tearDownService() async {
    service.close();
    await storage.close();
    await directory.delete(recursive: true);
  }

  Map<String, dynamic> state() {
    final accounts = storage.state['accounts'] as Map;
    final record = accounts[identity] as Map;
    return Map<String, dynamic>.from(record['autoClaim'] as Map? ?? const {});
  }

  test('余额已覆盖当天剩余时长时不领取，之后也不再查询', () async {
    clock = _Clock(DateTime(2026, 12, 24, 13));
    fake = _FakeRewardAccount(clock, balance: 11 * 3600);
    await setUpService();
    try {
      await service.refresh();
      expect(fake.queries, 1);
      expect(fake.claims, 0);
      expect(state()['done'], true);
      final covered = DateTime.fromMillisecondsSinceEpoch(
        state()['coveredUntil'] as int,
      );
      expect(covered.isAfter(clock.now), true);
      expect(covered.hour, 23);
      expect(covered.minute, 55);

      await service.refresh();
      expect(fake.queries, 1, reason: '当天已覆盖，重启或回前台都不应再请求');
    } finally {
      await tearDownService();
    }
  });

  test('不足当天剩余时长的部分逐次领取直到满足', () async {
    clock = _Clock(DateTime(2026, 12, 24, 13));
    fake = _FakeRewardAccount(clock, balance: 0);
    fake.onClaim = (before) {
      final gained = 4 * 3600;
      fake.balance += gained;
      return Future.value(
        RewardOutcome(
          quota: Quota(
            remainingSeconds: fake.balance,
            newDevice: false,
            checkedAt: clock.now,
          ),
          grantedSeconds: gained,
        ),
      );
    };
    await setUpService();
    try {
      await service.refresh();
      // 13:00 距次日 0 点为 11 小时：4h + 4h + 4h = 12h 足够。
      expect(fake.queries, 1);
      expect(fake.claims, 3);
      expect(state()['done'], true);
      expect(state()['rounds'], 1);
    } finally {
      await tearDownService();
    }
  });

  test('领取接口未返回余额时补查一次，按增加后的余额继续', () async {
    clock = _Clock(DateTime(2026, 12, 24, 13));
    fake = _FakeRewardAccount(clock, balance: 0);
    fake.onClaim = (before) {
      fake.balance += 4 * 3600;
      return Future.value(const RewardOutcome(grantedSeconds: 4 * 3600));
    };
    await setUpService();
    try {
      await service.refresh();
      expect(fake.claims, 3);
      expect(fake.queries, 1 + fake.claims, reason: '每轮领取后需要一次查询确认余额');
      expect(fake.queries + fake.claims, lessThanOrEqualTo(8));
      expect(state()['done'], true);
    } finally {
      await tearDownService();
    }
  });

  test('成功但余额未增加按失败处理，连续两次后停止本轮并退避', () async {
    clock = _Clock(DateTime(2026, 12, 24, 13));
    fake = _FakeRewardAccount(clock, balance: 0);
    fake.onClaim = (before) {
      return Future.value(
        RewardOutcome(
          quota: Quota(
            remainingSeconds: before ?? 0,
            newDevice: false,
            checkedAt: clock.now,
          ),
        ),
      );
    };
    await setUpService();
    try {
      await service.refresh();
      expect(fake.queries, 1);
      expect(fake.claims, 2, reason: '失败后只重试一次');
      expect(state()['done'], false);
      expect(state()['failures'], 1);
      final next = DateTime.fromMillisecondsSinceEpoch(
        state()['nextAttemptAt'] as int,
      );
      expect(next.isAfter(clock.now), true);

      final before = fake.claims;
      await service.refresh();
      expect(fake.claims, before, reason: '退避期间不再尝试');
    } finally {
      await tearDownService();
    }
  });

  test('超时等不确定失败先核对余额，未到账才重发', () async {
    clock = _Clock(DateTime(2026, 12, 24, 13));
    fake = _FakeRewardAccount(clock, balance: 0);
    fake.onClaim = (before) {
      return Future.value(
        const RewardOutcome(errorCode: 'uncertain', uncertain: true),
      );
    };
    await setUpService();
    try {
      await service.refresh();
      // 初始 1 次 + 两次领取 + 每次核对 1 次。
      expect(fake.claims, 2);
      expect(fake.queries, 3);
      expect(state()['done'], false);
      expect(state()['failures'], 1);
    } finally {
      await tearDownService();
    }
  });

  test('失败后即使余额仍覆盖一段时间，退避到期仍会重试', () async {
    clock = _Clock(DateTime(2026, 12, 24, 13));
    fake = _FakeRewardAccount(clock, balance: 2 * 3600);
    var fail = true;
    fake.onClaim = (before) {
      if (fail) {
        return Future.value(
          const RewardOutcome(errorCode: 'network', uncertain: true),
        );
      }
      final gained = 9 * 3600;
      fake.balance += gained;
      return Future.value(
        RewardOutcome(
          quota: Quota(
            remainingSeconds: fake.balance,
            newDevice: false,
            checkedAt: clock.now,
          ),
          grantedSeconds: gained,
        ),
      );
    };
    await setUpService();
    try {
      await service.refresh();
      expect(state()['failures'], 1);
      final next = DateTime.fromMillisecondsSinceEpoch(
        state()['nextAttemptAt'] as int,
      );
      expect(next.isAfter(clock.now), true);

      // 退避未到：不请求。
      clock.now = clock.now.add(const Duration(minutes: 1));
      var queries = fake.queries;
      await service.refresh();
      expect(fake.queries, queries);

      // 退避到期：即使原余额仍能覆盖，也要重试补足。
      fail = false;
      clock.now = next.add(const Duration(seconds: 1));
      await service.refresh();
      expect(fake.claims, greaterThan(2));
      expect(state()['done'], true);
    } finally {
      await tearDownService();
    }
  });

  test('登录失效不重试，直接停止并按较长间隔退避', () async {
    clock = _Clock(DateTime(2026, 12, 24, 13));
    fake = _FakeRewardAccount(clock, balance: 0);
    fake.onClaim = (before) {
      return Future.value(
        const RewardOutcome(errorCode: 'login_expired', authFailed: true),
      );
    };
    await setUpService();
    try {
      await service.refresh();
      expect(fake.queries, 1);
      expect(fake.claims, 1);
      final next = DateTime.fromMillisecondsSinceEpoch(
        state()['nextAttemptAt'] as int,
      );
      expect(next.difference(clock.now).inMinutes, greaterThanOrEqualTo(50));
    } finally {
      await tearDownService();
    }
  });

  test('会员账号被明确拒绝（10054）时当天结束且不再重试', () async {
    clock = _Clock(DateTime(2026, 12, 24, 13));
    fake = _FakeRewardAccount(clock, balance: 1800);
    fake.onClaim = (before) {
      return Future.value(
        const RewardOutcome(
          errorCode: 'reward_rejected',
          serverCode: '10054',
          serverMessage: '用户会员状态不匹配',
        ),
      );
    };
    await setUpService();
    try {
      await service.refresh();
      expect(fake.queries, 1);
      expect(fake.claims, 1, reason: '明确拒绝不重试');
      expect(state()['done'], true);
      expect(state()['failures'], 0);

      // 当天后续触发都不再发请求。
      await service.refresh();
      clock.now = clock.now.add(const Duration(minutes: 30));
      await service.refresh();
      expect(fake.queries, 1);
      expect(fake.claims, 1);

      // 跨天后重新评估。
      clock.now = DateTime(2026, 12, 25, 8);
      await service.refresh();
      expect(fake.queries, 2);
    } finally {
      await tearDownService();
    }
  });

  test('当日档位已领完被拒绝（10003）时当天结束且不再重试', () async {
    clock = _Clock(DateTime(2026, 12, 24, 13));
    fake = _FakeRewardAccount(clock, balance: 3600);
    fake.onClaim = (before) {
      return Future.value(
        const RewardOutcome(
          errorCode: 'reward_rejected',
          serverCode: '10003',
          serverMessage: '参数校验',
        ),
      );
    };
    await setUpService();
    try {
      await service.refresh();
      expect(fake.queries, 1);
      expect(fake.claims, 1);
      expect(state()['done'], true);
      expect(state()['failures'], 0);
      await service.refresh();
      expect(fake.queries, 1);
      expect(fake.claims, 1);
    } finally {
      await tearDownService();
    }
  });

  test('单轮成功领取最多 6 次，总请求不超过 8 次', () async {
    clock = _Clock(DateTime(2026, 12, 24, 13));
    fake = _FakeRewardAccount(clock, balance: 0);
    fake.onClaim = (before) {
      // 每次只发 10 分钟，永远达不到当天目标。
      fake.balance += 600;
      return Future.value(
        RewardOutcome(
          quota: Quota(
            remainingSeconds: fake.balance,
            newDevice: false,
            checkedAt: clock.now,
          ),
          grantedSeconds: 600,
        ),
      );
    };
    await setUpService();
    try {
      await service.refresh();
      expect(fake.claims, 6);
      expect(fake.queries + fake.claims, lessThanOrEqualTo(8));
      expect(state()['done'], false);
      final covered = DateTime.fromMillisecondsSinceEpoch(
        state()['coveredUntil'] as int,
      );
      expect(covered.isAfter(clock.now), true);
    } finally {
      await tearDownService();
    }
  });

  test('跨天后重新确认，不沿用昨天的完成状态', () async {
    clock = _Clock(DateTime(2026, 12, 24, 13));
    fake = _FakeRewardAccount(clock, balance: 11 * 3600);
    await setUpService();
    try {
      await service.refresh();
      expect(fake.queries, 1);
      clock.now = DateTime(2026, 12, 25, 0, 30);
      fake.balance = 0;
      await service.refresh();
      expect(fake.queries, 2);
      expect(fake.claims, greaterThan(0));
    } finally {
      await tearDownService();
    }
  });

  test('开关关闭时完全不请求', () async {
    clock = _Clock(DateTime(2026, 12, 24, 13));
    fake = _FakeRewardAccount(clock, balance: 0);
    await setUpService();
    try {
      await storage.transaction((state) {
        (state['settings'] as Map)['autoClaim'] = false;
      });
      await service.refresh();
      expect(fake.queries, 0);
      expect(fake.claims, 0);
    } finally {
      await tearDownService();
    }
  });
}
