import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../common/widgets/app_scrollbar.dart';
import '../common/widgets/logged_network_image.dart';
import '../api/xmly_experience.dart';
import '../api/xmly_client.dart';
import '../api/xmly_history.dart';
import '../common/account_label.dart';
import '../common/theme.dart';
import '../common/widgets/adaptive_text.dart';
import '../common/widgets/app_empty_state.dart';
import '../common/widgets/app_icon.dart';
import '../common/widgets/app_top_bar.dart';
import '../common/widgets/confirmation_dialog.dart';
import '../models/xmly_models.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import 'account_page.dart';
import 'catalogue_page.dart';
import 'download_page.dart' show requestDownloads;
import 'anchor_following_page.dart';
import 'player_panel.dart';

void _recordListeningError(
  String operation,
  Object error,
  StackTrace stack, {
  bool recoverable = false,
}) {
  AppLog.instance.trace("lib/pages/listening_page.dart::_recordListeningError");

  final log = AppLog.instance;
  if (log.errorWasRecorded(error)) return;
  final expected =
      error is XmlyException &&
      const {
        'client_closed',
        'request_cancelled',
        'cancelled',
        'download_stopped',
        'stopped',
        'closed',
        'login_required',
        'login_expired',
        'auth_required',
        'account_changed',
        'account_mismatch',
        'missing_account',
        'confirmation_required',
        'confirmation_changed',
        'insufficient_quota',
        'usage_uncertain',
        'rate_limited',
        'queue_full',
        'catalogue_limit',
        'feed_limit',
        'subscription_limit',
        'favorite_limit',
        'stale_bookmark',
      }.contains(error.code);
  log.write(
    recoverable || expected ? AppLogLevel.warning : AppLogLevel.error,
    'listening_page',
    operation,
    error: error,
    stackTrace: stack,
    promptUser: !recoverable && !expected,
  );
}

class _BookmarkNoteDialog extends StatefulWidget {
  const _BookmarkNoteDialog({
    required this.title,
    required this.position,
    required this.note,
    required this.save,
  });
  final String title, note;
  final double position;
  final Future<void> Function(String) save;

  @override
  State<_BookmarkNoteDialog> createState() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_BookmarkNoteDialog.createState",
    );
    return _BookmarkNoteDialogState();
  }
}

class _BookmarkNoteDialogState extends State<_BookmarkNoteDialog> {
  late final _note = TextEditingController(text: widget.note);
  final _form = GlobalKey<FormState>();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_BookmarkNoteDialogState.dispose",
    );

    _note.dispose();
    super.dispose();
  }

  Future<void> _save() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_BookmarkNoteDialogState._save",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_BookmarkNoteDialogState._save.closure#1",
      );

      if (_saving || !_form.currentState!.validate()) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_BookmarkNoteDialogState._save.closure#1.closure#1",
        );

        _saving = true;
        _error = null;
      });
      try {
        await widget.save(_note.text.trim());
        if (mounted) Navigator.pop(context);
      } catch (error, stack) {
        _recordListeningError('Bookmark save failed', error, stack);
        if (mounted) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/listening_page.dart::_BookmarkNoteDialogState._save.closure#1.closure#2",
            );

            _saving = false;
            _error = error is XmlyException ? error.message : '备注保存失败，请重试';
          });
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_BookmarkNoteDialogState.build",
    );
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: const Text('书签备注'),
        scrollable: true,
        content: SizedBox(
          width: 440,
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                Text('书签位置 ${playbackTime(widget.position)}'),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('bookmarkNote'),
                  controller: _note,
                  enabled: !_saving,
                  autofocus: true,
                  minLines: 2,
                  maxLines: 5,
                  maxLength: 1000,
                  decoration: const InputDecoration(
                    labelText: '备注（可选）',
                    hintText: '例如：重点概念、例题；清空可移除备注',
                  ),
                  validator: (text) {
                    AppLog.instance.trace(
                      "lib/pages/listening_page.dart::_BookmarkNoteDialogState.build.closure#1",
                    );
                    return (text ?? '').characters.length > 1000
                        ? '备注不能超过 1000 字'
                        : null;
                  },
                ),
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: _saving
                ? null
                : () {
                    AppLog.instance.trace(
                      "lib/pages/listening_page.dart::_BookmarkNoteDialogState.build.closure#2",
                    );
                    Navigator.pop(context);
                  },
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? '正在保存…' : '保存备注'),
          ),
        ],
      ),
    );
  }
}

class ListeningPage extends StatefulWidget {
  const ListeningPage({
    required this.runtime,
    required this.onDownload,
    required this.onPlayAlbum,
    this.onOpenDownloads,
    this.onOpenSettings,
    this.onOpenDiscover,
    super.key,
  });
  final AppRuntime runtime;
  final Future<void> Function(List<Track>) onDownload;
  final AlbumPlayback onPlayAlbum;
  final VoidCallback? onOpenDownloads;
  final VoidCallback? onOpenSettings;

  /// Only used by the signed-out empty state to jump back to discovery.
  final VoidCallback? onOpenDiscover;

  @override
  State<ListeningPage> createState() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::ListeningPage.createState",
    );
    return _ListeningPageState();
  }
}

class _ListeningPageState extends State<ListeningPage>
    with SingleTickerProviderStateMixin {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  late final TabController _tabs;
  final _tabPager = PageController(initialPage: 2);
  // 每个 Tab 独立滚动控制器：多个垂直列表同处一个路由时，共用路由的
  // PrimaryScrollController 会让滚动条拿到多个 ScrollPosition 而报错。
  final _scrolls = List.generate(5, (_) => ScrollController());
  int _selectedTab = 2;
  String? _lastHistoryTrackId;
  Timer? _historyRefreshTimer;
  Timer? _favoriteSearchTimer;
  bool _favoriteSearchPaused = false;
  final _busy = [false, false, false, false];
  final List<String?> _errors = [null, null, null, null];
  final _requests = [0, 0, 0, 0];
  late int _libraryRevision;
  int _historyRevision = 0;
  late bool _accountAvailable;
  bool _acting = false;
  bool _searchVisible = false;
  int _accountEpoch = 0;
  late String _accountKey;
  final _sources = <String, _ListeningAccount>{};
  final List<Completer<void>?> _cancelled = [null, null, null, null];

  List<T> _merge<T>(
    Iterable<T> items,
    String Function(T) id, {
    int Function(T)? timestamp,
  }) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._merge",
    );

    final found = <String, T>{};
    for (final item in items) {
      final previous = found[id(item)];
      if (previous == null ||
          (timestamp != null && timestamp(item) > timestamp(previous))) {
        found[id(item)] = item;
      }
    }
    final result = found.values.toList();
    if (timestamp != null)
      result.sort((a, b) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._merge.closure#1",
        );

        final order = timestamp(b).compareTo(timestamp(a));
        return order == 0 ? id(a).compareTo(id(b)) : order;
      });
    return result;
  }

  List<UpdateItem> get _updates {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._updates.get",
    );

    return _merge(
      _sources.values.expand((source) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._updates.get.closure#1",
        );

        return source.updates;
      }),
      (item) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._updates.get.closure#2",
        );

        return item.track.id;
      },
      timestamp: (item) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._updates.get.closure#3",
        );

        return item.publishedAt;
      },
    );
  }

  List<SubscriptionItem> get _subscriptions {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._subscriptions.get",
    );

    return _merge(
      _sources.values.expand((source) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._subscriptions.get.closure#1",
        );

        return source.subscriptions;
      }),
      (item) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._subscriptions.get.closure#2",
        );

        return item.album.id;
      },
      timestamp: (item) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._subscriptions.get.closure#3",
        );

        return item.updatedAt;
      },
    );
  }

  List<Track> get _favorites {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._favorites.get",
    );

    return _merge(
      _sources.values.expand((source) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._favorites.get.closure#1",
        );

        return source.favorites;
      }),
      (item) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._favorites.get.closure#2",
        );

        return item.id;
      },
    );
  }

  List<Map<String, dynamic>> get _cloudHistory {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._cloudHistory.get",
    );

    return [
      for (final source in _sources.values)
        for (final record in source.history)
          {...record, 'accountIdentity': source.identity},
    ];
  }

  bool get _moreUpdates {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._moreUpdates.get",
    );

    return _sources.values.any((source) {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._moreUpdates.get.closure#1",
      );

      return source.more[0];
    });
  }

  bool get _moreSubscriptions {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._moreSubscriptions.get",
    );

    return _sources.values.any((source) {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._moreSubscriptions.get.closure#1",
      );

      return source.more[1];
    });
  }

  bool get _moreFavorites {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._moreFavorites.get",
    );

    return _sources.values.any((source) {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._moreFavorites.get.closure#1",
      );

      return source.more[3];
    });
  }

  int get _favoritePage {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._favoritePage.get",
    );

    return _sources.isEmpty ||
            _sources.values.any((source) {
              AppLog.instance.trace(
                "lib/pages/listening_page.dart::_ListeningPageState._favoritePage.get.closure#1",
              );

              return source.pages[3] == 0;
            })
        ? 0
        : 1;
  }

  void _syncSources() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._syncSources",
    );

    _sources.clear();
    final accounts = _runtime.accounts;
    final identities = accounts.accountIds.toList();
    identities.sort((a, b) {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._syncSources.closure#1",
      );

      if (a == b) return 0;
      if (a == accounts.primaryAccountId) return -1;
      if (b == accounts.primaryAccountId) return 1;
      return a.compareTo(b);
    });
    for (final identity in identities) {
      _sources[identity] = _ListeningAccount(accounts.clientFor(identity));
    }
  }

  String _accountLabel(String identity) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._accountLabel",
    );

    return accountLabel(_runtime.storage, identity);
  }

  List<_ListeningAccount> _owners(int section, String id) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._owners",
    );

    return _sources.values.where((source) {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._owners.closure#1",
      );

      return switch (section) {
        0 => source.updates.any((item) {
          AppLog.instance.trace(
            "lib/pages/listening_page.dart::_ListeningPageState._owners.closure#1.closure#1",
          );

          return item.track.id == id;
        }),
        1 => source.subscriptions.any((item) {
          AppLog.instance.trace(
            "lib/pages/listening_page.dart::_ListeningPageState._owners.closure#1.closure#2",
          );

          return item.album.id == id;
        }),
        3 => source.favorites.any((item) {
          AppLog.instance.trace(
            "lib/pages/listening_page.dart::_ListeningPageState._owners.closure#1.closure#3",
          );

          return item.id == id;
        }),
        _ => false,
      };
    }).toList();
  }

  String _ownerLabel(List<_ListeningAccount> owners) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._ownerLabel",
    );

    return _sources.length < 2
        ? ''
        : owners
              .map((source) {
                AppLog.instance.trace(
                  "lib/pages/listening_page.dart::_ListeningPageState._ownerLabel.closure#1",
                );

                return _accountLabel(source.identity);
              })
              .join(' · ');
  }

  AppRuntime get _runtime {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._runtime.get",
    );
    return widget.runtime;
  }

  String get _currentKey {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._currentKey.get",
    );
    final identities = _runtime.accounts.accountIds.toList()..sort();
    return identities
        .map((id) {
          AppLog.instance.trace(
            "lib/pages/listening_page.dart::_ListeningPageState._currentKey.get.closure#1",
          );

          return '$id:${_runtime.accounts.clientFor(id).cacheIdentity}';
        })
        .join('|');
  }

  bool get _signedIn {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._signedIn.get",
    );
    return _runtime.accounts.accountIds.isNotEmpty;
  }

  String get _query {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._query.get",
    );
    return _search.text.trim().toLowerCase();
  }

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState.initState",
    );

    super.initState();
    _tabs = TabController(length: 5, vsync: this, initialIndex: 2)
      ..addListener(_searchTabChanged);
    _lastHistoryTrackId = widget.runtime.player.current?.id;
    _syncSources();
    _accountKey = _currentKey;
    _libraryRevision = _runtime.libraryRevision;
    _accountAvailable = _signedIn;
    _runtime.addListener(_runtimeChanged);
    _historyRevision = _runtime.player.historyRevision;
    _refresh();
  }

  @override
  void didUpdateWidget(covariant ListeningPage oldWidget) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState.didUpdateWidget",
    );

    super.didUpdateWidget(oldWidget);
    if (oldWidget.runtime != widget.runtime) {
      oldWidget.runtime.removeListener(_runtimeChanged);
      _runtime.addListener(_runtimeChanged);
      _resetAccount();
    }
  }

  void _runtimeChanged() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._runtimeChanged",
    );

    _watchPlaybackChange();
    if (_accountKey != _currentKey || _accountAvailable != _signedIn) {
      _resetAccount();
    } else if (mounted) {
      if (_libraryRevision != _runtime.libraryRevision) {
        _libraryRevision = _runtime.libraryRevision;
        _refreshLibrary();
      }
      final historyRevision = _runtime.player.historyRevision;
      if (historyRevision != _historyRevision) {
        _historyRevision = historyRevision;
        if (_signedIn) unawaited(_loadHistory());
      }
      setState(() {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._runtimeChanged.closure#1",
        );
      });
    }
  }

  /// 曲目切换后先把本次播放进度同步到云端，再刷新历史列表。
  void _watchPlaybackChange() {
    final trackId = widget.runtime.player.current?.id;
    if (trackId == _lastHistoryTrackId) return;
    _lastHistoryTrackId = trackId;
    _historyRefreshTimer?.cancel();
    if (!_signedIn) return;
    _historyRefreshTimer = Timer(const Duration(milliseconds: 300), () {
      if (mounted) unawaited(_syncAndReloadHistory());
    });
  }

  Future<void> _syncAndReloadHistory() async {
    if (!mounted || !_signedIn) return;
    try {
      await widget.runtime.player.syncHistory();
    } catch (error, stack) {
      _recordListeningError(
        'History sync after track switch failed',
        error,
        stack,
        recoverable: true,
      );
    }
    if (!mounted || !_signedIn) return;
    await _loadHistory();
  }

  void _resetAccount() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._resetAccount",
    );

    _favoriteSearchTimer?.cancel();
    _favoriteSearchPaused = false;
    _syncSources();
    _accountKey = _currentKey;
    _libraryRevision = _runtime.libraryRevision;
    _historyRevision = _runtime.player.historyRevision;
    _accountAvailable = _signedIn;
    ++_accountEpoch;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._resetAccount.closure#1",
      );

      for (var i = 0; i < _busy.length; i++) {
        _busy[i] = false;
        _errors[i] = null;
        ++_requests[i];
        _cancelled[i]?.complete();
        _cancelled[i] = null;
      }
    });
    _refresh();
  }

  void _refreshLibrary() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._refreshLibrary",
    );

    if (!_signedIn) return;
    unawaited(_loadUpdates(reset: true));
    unawaited(_loadSubscriptions(reset: true));
    unawaited(_loadFavorites(reset: true));
  }

  void _refresh() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._refresh",
    );

    _refreshLibrary();
    unawaited(_loadHistory());
  }

  bool _valid(int section, int request, int epoch, String key) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._valid",
    );
    return mounted &&
        _signedIn &&
        epoch == _accountEpoch &&
        request == _requests[section] &&
        key == _currentKey;
  }

  Future<void> _loadUpdates({bool reset = false}) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._loadUpdates",
    );

    return _loadSection(0, reset: reset);
  }

  Future<void> _loadSubscriptions({bool reset = false}) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._loadSubscriptions",
    );

    return _loadSection(1, reset: reset);
  }

  Future<void> _loadHistory() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._loadHistory",
    );

    return _loadSection(2, reset: true);
  }

  Future<void> _loadFavorites({bool reset = false}) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._loadFavorites",
    );

    return _loadSection(3, reset: reset);
  }

  Future<void> _loadSection(int section, {required bool reset}) async {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._loadSection",
    );

    if (!_signedIn || (!reset && _busy[section])) return;
    final epoch = _accountEpoch,
        request = ++_requests[section],
        key = _currentKey;
    _cancelled[section]?.complete();
    final cancelled = _cancelled[section] = Completer<void>();
    final sources = _sources.values.where((source) {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._loadSection.closure#1",
      );

      return reset || source.more[section];
    }).toList();
    setState(() {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._loadSection.closure#2",
      );

      _busy[section] = true;
      _errors[section] = null;
      for (final source in sources) {
        source.errors[section] = null;
      }
    });
    bool current() {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._loadSection.current",
      );

      return _valid(section, request, epoch, key);
    }

    Future<void> load(_ListeningAccount source) async {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._loadSection.load",
      );

      if (!current()) return;
      try {
        await source.client.withReadPolicy(
          () async {
            AppLog.instance.trace(
              "lib/pages/listening_page.dart::_ListeningPageState._loadSection.load.closure#1",
            );

            switch (section) {
              case 0:
                final before = reset ? null : source.before;
                final result = await XmlyExperience(source.client)
                    .updates(before: before, pageSize: 50);
                if (!current()) return;
                final known = {
                  if (!reset)
                    for (final item in source.updates) item.track.id,
                };
                final added = result.items.where((item) {
                  AppLog.instance.trace(
                    "lib/pages/listening_page.dart::_ListeningPageState._loadSection.load.closure#1.closure#1",
                  );

                  return known.add(item.track.id);
                }).toList();
                if (result.hasMore &&
                    ((!reset && added.isEmpty) ||
                        result.nextTimeline == null ||
                        result.nextTimeline == before)) {
                  throw const XmlyException('repeated_page', '更多更新暂不可用，请刷新重试');
                }
                if ((reset ? 0 : source.updates.length) + added.length > 5000) {
                  throw const XmlyException('feed_limit', '已加载 5000 条更新');
                }
                source.updates = [if (!reset) ...source.updates, ...added];
                source.before = result.nextTimeline;
                source.more[0] = result.hasMore;
              case 1:
                final page = reset ? 1 : source.pages[1] + 1;
                final result = await XmlyExperience(source.client)
                    .subscriptions(page: page);
                if (!current()) return;
                final known = {
                  if (!reset)
                    for (final item in source.subscriptions) item.album.id,
                };
                final added = result.items.where((item) {
                  AppLog.instance.trace(
                    "lib/pages/listening_page.dart::_ListeningPageState._loadSection.load.closure#1.closure#2",
                  );

                  return known.add(item.album.id);
                }).toList();
                if (!reset && result.hasMore && added.isEmpty) {
                  throw const XmlyException('repeated_page', '更多订阅暂不可用，请刷新重试');
                }
                if ((reset ? 0 : source.subscriptions.length) + added.length >
                    5000) {
                  throw const XmlyException(
                    'subscription_limit',
                    '已加载 5000 个订阅',
                  );
                }
                source.subscriptions = [
                  if (!reset) ...source.subscriptions,
                  ...added,
                ];
                source.pages[1] = page;
                source.more[1] = result.hasMore;
              case 2:
                final result = await XmlyHistory(source.client).records();
                if (!current()) return;
                source.history = result;
                source.more[2] = false;
              case 3:
                final page = reset ? 1 : source.pages[3] + 1;
                final result = await XmlyExperience(source.client)
                    .favorites(page: page);
                if (!current()) return;
                final known = {
                  if (!reset)
                    for (final item in source.favorites) item.id,
                };
                final added = result.items.where((item) {
                  AppLog.instance.trace(
                    "lib/pages/listening_page.dart::_ListeningPageState._loadSection.load.closure#1.closure#3",
                  );

                  return known.add(item.id);
                }).toList();
                if (!reset && result.hasMore && added.isEmpty) {
                  throw const XmlyException('repeated_page', '更多收藏暂不可用，请刷新重试');
                }
                if ((reset ? 0 : source.favorites.length) + added.length >
                    5000) {
                  throw const XmlyException('favorite_limit', '已加载 5000 条收藏');
                }
                source.favorites = [if (!reset) ...source.favorites, ...added];
                source.pages[3] = page;
                source.more[3] = result.hasMore;
            }
          },
          rateLimitRetries: 0,
          cancelled: cancelled.future,
        );
      } catch (error, stack) {
        if (!current()) return;
        _recordListeningError(
          'Account library load failed',
          error,
          stack,
          recoverable: true,
        );
        source.errors[section] = _message(error);
        if (error is XmlyException &&
            const {
              'repeated_page',
              'feed_limit',
              'subscription_limit',
              'favorite_limit',
            }.contains(error.code)) {
          source.more[section] = false;
        }
      }
      if (current())
        setState(() {
          AppLog.instance.trace(
            "lib/pages/listening_page.dart::_ListeningPageState._loadSection.load.closure#2",
          );
        });
    }

    try {
      // Bound work per section; account failures are retained independently.
      for (var offset = 0; offset < sources.length && current(); offset += 3) {
        await Future.wait(sources.skip(offset).take(3).map(load));
      }
    } finally {
      if (current()) {
        _cancelled[section] = null;
        setState(() {
          AppLog.instance.trace(
            "lib/pages/listening_page.dart::_ListeningPageState._loadSection.closure#3",
          );

          _busy[section] = false;
          final errors = [
            for (final source in _sources.values)
              if (source.errors[section] != null)
                '${_accountLabel(source.identity)}：${source.errors[section]}',
          ];
          _errors[section] = errors.isEmpty ? null : errors.join('\n');
        });
        if (section == 3) _scheduleFavoriteSearch();
      }
    }
  }

  void _switchTab(int index) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._switchTab",
    );
    final target = index.clamp(0, 4);
    if (target != _selectedTab) _closeSearch();
    if (_tabs.index != target) _tabs.index = target;
    if (mounted && _selectedTab != target) {
      setState(() {
        _selectedTab = target;
      });
    }
    if (!_tabPager.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _tabPager.jumpToPage(target);
    } else {
      _tabPager.animateToPage(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _onTabPageChanged(int index) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._onTabPageChanged",
    );
    if (index != _selectedTab) _closeSearch();
    if (_tabs.index != index) _tabs.index = index;
    if (mounted && _selectedTab != index) {
      setState(() {
        _selectedTab = index;
      });
    }
  }

  void _searchTabChanged() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._searchTabChanged",
    );

    if (mounted && _selectedTab != _tabs.index) {
      setState(() {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._searchTabChanged.closure#1",
        );
        _selectedTab = _tabs.index;
      });
    }
    _scheduleFavoriteSearch();
  }

  void _searchChanged() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._searchChanged",
    );

    setState(() {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._searchChanged.closure#1",
      );
      _favoriteSearchPaused = false;
    });
    _scheduleFavoriteSearch();
  }

  void _scheduleFavoriteSearch() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._scheduleFavoriteSearch",
    );

    _favoriteSearchTimer?.cancel();
    if (!mounted ||
        !_signedIn ||
        _tabs.index != 3 ||
        _query.isEmpty ||
        _favoriteSearchPaused ||
        _busy[3] ||
        !_moreFavorites ||
        _errors[3] != null)
      return;
    _favoriteSearchTimer = Timer(const Duration(milliseconds: 300), () {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._scheduleFavoriteSearch.closure#1",
      );

      if (mounted &&
          _tabs.index == 3 &&
          _query.isNotEmpty &&
          !_favoriteSearchPaused) {
        unawaited(_loadFavorites());
      }
    });
  }

  Widget _favoriteSearchStatus(int matches) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._favoriteSearchStatus",
    );

    final complete =
        _favoritePage > 0 && !_moreFavorites && !_busy[3] && _errors[3] == null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(
            complete
                ? '已搜索全部 ${_favorites.length} 条收藏，匹配 $matches 条'
                : '${_favoriteSearchPaused || _errors[3] != null ? '搜索已暂停' : '正在搜索'}：已检索 ${_favorites.length} 条收藏，匹配 $matches 条，尚未检索完整列表',
          ),
          if (!complete)
            TextButton(
              onPressed: () {
                AppLog.instance.trace(
                  "lib/pages/listening_page.dart::_ListeningPageState._favoriteSearchStatus.closure#1",
                );

                final failed = _errors[3] != null;
                setState(() {
                  AppLog.instance.trace(
                    "lib/pages/listening_page.dart::_ListeningPageState._favoriteSearchStatus.closure#1.closure#1",
                  );

                  _favoriteSearchPaused =
                      !_favoriteSearchPaused && _errors[3] == null;
                  if (!_favoriteSearchPaused) _errors[3] = null;
                });
                if (!_favoriteSearchPaused && failed && !_busy[3]) {
                  unawaited(
                    _loadFavorites(
                      reset: !_moreFavorites || _favoritePage == 0,
                    ),
                  );
                } else {
                  _scheduleFavoriteSearch();
                }
              },
              child: Text(
                _favoriteSearchPaused || _errors[3] != null ? '继续搜索' : '暂停搜索',
              ),
            ),
        ],
      ),
    );
  }

  bool _active(int epoch, String key, String identity) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._active",
    );

    return mounted &&
        epoch == _accountEpoch &&
        key == _currentKey &&
        (identity == 'anonymous' ||
            _sources.containsKey(identity) ||
            (_runtime.storage.state['library'] as Map).containsKey(identity));
  }

  Future<void> _changeLibrary(
    String identity,
    Future<void> Function(XmlyExperience api) change,
  ) async {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._changeLibrary",
    );

    final source = _sources[identity];
    if (source == null) throw const XmlyException('missing_account', '请先登录原账号');
    final client = source.client, epoch = _accountEpoch, key = _currentKey;
    var attempted = false;
    try {
      await _runtime.accounts.runWithAccount(identity, (admitted) async {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._changeLibrary.closure#1",
        );

        if (!_active(epoch, key, identity) ||
            !identical(admitted, client) ||
            client.cacheIdentity != source.key ||
            !client.accountAvailable) {
          throw const XmlyException('account_changed', '原账号已变更，请刷新后重试');
        }
        attempted = true;
        await change(XmlyExperience(client));
      });
    } catch (error) {
      if (attempted &&
          _active(epoch, key, identity) &&
          (error is! XmlyException || !error.definitive))
        _runtime.libraryChanged();
      rethrow;
    }
    if (_active(epoch, key, identity)) _runtime.libraryChanged();
  }

  Future<void> _removeFavorite(
    Track track,
    List<_ListeningAccount> owners,
  ) async {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._removeFavorite",
    );

    if (owners.isEmpty) return;
    final epoch = _accountEpoch, key = _currentKey;
    String? identity;
    if (owners.length == 1) {
      identity = owners.single.identity;
      if (!await showConfirmationDialog(
        context,
        Text('从${_accountLabel(identity)}取消收藏此声音？'),
      ))
        return;
    } else {
      identity = await showDialog<String>(
        context: context,
        builder: (context) {
          AppLog.instance.trace(
            "lib/pages/listening_page.dart::_ListeningPageState._removeFavorite.closure#1",
          );

          return SimpleDialog(
            title: const Text('从哪个账号取消收藏'),
            children: [
              for (final owner in owners)
                SimpleDialogOption(
                  onPressed: () {
                    AppLog.instance.trace(
                      "lib/pages/listening_page.dart::_ListeningPageState._removeFavorite.closure#1.closure#1",
                    );

                    Navigator.pop(context, owner.identity);
                  },
                  child: Text(_accountLabel(owner.identity)),
                ),
            ],
          );
        },
      );
    }
    if (identity == null || !_active(epoch, key, identity)) return;
    final selected = identity;
    await _act(() {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._removeFavorite.closure#2",
      );

      return _changeLibrary(selected, (api) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._removeFavorite.closure#2.closure#1",
        );

        return api.setFavorite(track, favorite: false);
      });
    });
  }

  Future<void> _removeBookmark(
    int index,
    Map record,
    int epoch,
    String key,
    String identity,
  ) async {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._removeBookmark",
    );

    if (!_active(epoch, key, identity) ||
        !await showConfirmationDialog(context, const Text('删除此书签？')) ||
        !_active(epoch, key, identity))
      return;
    await _act(() {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._removeBookmark.closure#1",
      );
      return _runtime.storage.transaction((state) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._removeBookmark.closure#1.closure#1",
        );

        if (!_active(epoch, key, identity)) return;
        final library = (state['library'] as Map)[identity] as Map?;
        final bookmarks = library?['bookmarks'] as List? ?? const [];
        if (index >= bookmarks.length ||
            jsonEncode(bookmarks[index]) != jsonEncode(record)) {
          throw const XmlyException('stale_bookmark', '书签列表已变化，请重新选择');
        }
        bookmarks.removeAt(index);
      });
    });
  }

  Future<void> _editBookmarkNote(
    int index,
    Map record,
    int epoch,
    String key,
    String identity,
  ) async {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._editBookmarkNote",
    );

    if (_acting || !_active(epoch, key, identity)) return;
    final track = Track.fromJson(xmlyMap(record['track']));
    await showDialog<void>(
      context: context,
      builder: (_) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._editBookmarkNote.closure#1",
        );
        return _BookmarkNoteDialog(
          title: track.title.isEmpty ? track.id : track.title,
          position: record['position'] is num
              ? (record['position'] as num).toDouble()
              : 0,
          note: record['note'] is String ? record['note'] as String : '',
          save: (note) async {
            AppLog.instance.trace(
              "lib/pages/listening_page.dart::_ListeningPageState._editBookmarkNote.closure#1.closure#1",
            );

            await _runtime.storage.transaction((state) {
              AppLog.instance.trace(
                "lib/pages/listening_page.dart::_ListeningPageState._editBookmarkNote.closure#1.closure#1.closure#1",
              );

              if (!_active(epoch, key, identity)) {
                throw const XmlyException('account_changed', '账号已变化，请重新打开书签');
              }
              final library = (state['library'] as Map)[identity] as Map?;
              final bookmarks = library?['bookmarks'] as List? ?? const [];
              if (index >= bookmarks.length ||
                  jsonEncode(bookmarks[index]) != jsonEncode(record)) {
                throw const XmlyException('stale_bookmark', '书签列表已变化，请重新选择');
              }
              final updated = Map<String, dynamic>.from(
                bookmarks[index] as Map,
              );
              if (note.isEmpty) {
                updated.remove('note');
              } else {
                updated['note'] = note;
              }
              bookmarks[index] = updated;
            });
            _runtime.changed();
          },
        );
      },
    );
  }

  static String _message(Object error) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._message",
    );
    return error is XmlyException ? error.message : '加载失败，请重试';
  }

  Future<void> _act(Future<void> Function() action) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._act",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._act.closure#1",
      );

      if (_acting) return;
      final epoch = _accountEpoch;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._act.closure#1.closure#1",
        );
        _acting = true;
      });
      try {
        await action();
      } catch (error, stack) {
        _recordListeningError('Listening action failed', error, stack);
        if (mounted && epoch == _accountEpoch)
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(_message(error))));
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/listening_page.dart::_ListeningPageState._act.closure#1.closure#2",
            );
            _acting = false;
          });
      }
    });
  }

  void _openAlbum(String id, {String? accountIdentity}) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._openAlbum",
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) {
          AppLog.instance.trace(
            "lib/pages/listening_page.dart::_ListeningPageState._openAlbum.closure#1",
          );
          return AlbumPageView(
            runtime: _runtime,
            albumId: id,
            accountIdentity: accountIdentity,
            onDownload: widget.onDownload,
            onPlayAlbum: widget.onPlayAlbum,
          );
        },
      ),
    );
  }

  bool _matches(Track track, {String extra = ''}) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._matches",
    );
    return _query.isEmpty ||
        '${track.title} ${track.album} ${track.artist} ${track.id} $extra'
            .toLowerCase()
            .contains(_query);
  }

  List<_ListeningRecord> _history() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._history",
    );

    final records = <String, _ListeningRecord>{};
    for (final raw in _cloudHistory) {
      final track = Track.fromApi({
        'trackId': raw['track_id'],
        'albumId': raw['album_id'],
        'title': raw['title'],
        'albumTitle': raw['album_title'],
        'duration': raw['duration'],
        'cover_url': raw['cover_url'],
      });
      final record = _ListeningRecord(
        track,
        (raw['position'] as num).toDouble(),
        ((raw['updated_at'] as num) * 1000).toInt(),
        raw['accountIdentity'] as String,
      );
      if (records[track.id] == null ||
          record.updatedAt > records[track.id]!.updatedAt) {
        records[track.id] = record;
      }
    }
    return records.values.where((row) {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._history.closure#1",
      );
      return _matches(row.track);
    }).toList()..sort((a, b) {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._history.closure#2",
      );
      return b.updatedAt.compareTo(a.updatedAt);
    });
  }

  String _day(int timestamp) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._day",
    );

    if (timestamp <= 0) return '更早';
    final date = DateTime.fromMillisecondsSinceEpoch(timestamp).toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    if (day == today) return '今天';
    if (day == DateTime(today.year, today.month, today.day - 1)) return '昨天';
    return '${date.year}年${date.month}月${date.day}日';
  }

  Widget _empty(String message, {bool scrollable = true}) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._empty",
    );
    if (!_signedIn) return _signedOutState();
    return AppEmptyState(
      scrollable: scrollable,
      icon: _query.isEmpty
          ? Icons.library_music_outlined
          : Icons.search_off_rounded,
      title: message,
    );
  }

  Widget _sectionState(int section, VoidCallback refresh) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._sectionState",
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_busy[section]) const LinearProgressIndicator(),
        if (_errors[section] != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_errors[section]!),
                TextButton(
                  onPressed: _busy[section] ? null : refresh,
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
      ],
    );
  }

  final Set<String> _coverAttempted = <String>{};

  void _requestAlbumCover(String albumId) {
    if (albumId.isEmpty || !_coverAttempted.add(albumId)) return;
    unawaited(
      AppLog.instance.runWithErrorScope(() async {
        try {
          await _runtime.albumCache.refresh(albumId, _runtime.anonymous);
          if (mounted) setState(() {});
        } catch (_) {
          // Fall back to the track cover already on screen.
        }
      }),
    );
  }

  Widget _trackTile(
    Track track, {
    required VoidCallback? play,
    double position = 0,
    String? removeLabel,
    VoidCallback? remove,
    String? accountIdentity,
    String accountText = '',
    String positionLabel = '已听',
    String note = '',
    VoidCallback? editNote,
    Widget? badge,
    List<Widget>? actions,
    Widget? trailing,
    double coverSize = 42,
    String? metaOverride,
  }) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._trackTile",
    );

    final palette = AppPalette.of(context);
    final epoch = _accountEpoch, key = _currentKey;
    final identity = accountIdentity ?? _runtime.player.libraryIdentity;
    final duration = track.duration;
    final progress = duration > 0
        ? (position / duration).clamp(0.0, 1.0).toDouble()
        : null;
    // 设计稿只有一行副行：专辑 · 时长（或「更新至 第 N 集」）。
    final meta =
        metaOverride ??
        [
          if (track.album.isNotEmpty) track.album,
          if (duration > 0) playbackTime(duration),
        ].join(' · ');
    final hasStatus = position > 0 && progress != null;
    return InkWell(
      onTap: _acting || play == null
          ? null
          : () {
              AppLog.instance.trace(
                "lib/pages/listening_page.dart::_ListeningPageState._trackTile.closure#1",
              );
              if (_active(epoch, key, identity)) play();
            },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 9, 8, 9),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Builder(
              builder: (context) {
                final cached = track.albumId.isEmpty
                    ? null
                    : _runtime.albumCache[track.albumId];
                if (track.albumId.isNotEmpty &&
                    (cached == null || cached.album.coverUrl == null)) {
                  _requestAlbumCover(track.albumId);
                }
                final cover = cached?.album.coverUrl ?? track.displayCoverUrl;
                return AppCoverImage(
                  uri: cover,
                  localPath: cached?.coverPath,
                  size: coverSize,
                  borderRadius: BorderRadius.circular(8),
                  fallback: Icon(
                    Icons.graphic_eq_rounded,
                    size: 18,
                    color: palette.textFaint,
                  ),
                );
              },
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (badge != null) ...[badge, const SizedBox(height: 4)],
                  Text(
                    track.title.isEmpty ? track.id : track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      accountText.isEmpty ? meta : '$meta · $accountText',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 9.5,
                        height: 1.35,
                        color: palette.textFaint,
                      ),
                    ),
                  ],
                  if (note.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.fromLTRB(9, 6, 9, 6),
                      decoration: BoxDecoration(
                        color: palette.sunken,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        note,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.6,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                  if (actions != null && actions.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Row(children: actions),
                  ],
                ],
              ),
            ),
            if (hasStatus)
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 1),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      positionLabel == '已听'
                          ? playbackTime(position)
                          : '${playbackTime(position)}',
                      style: TextStyle(
                        fontSize: 9.5,
                        height: 1.3,
                        color: palette.accent,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${positionLabel} ${(progress * 100).round()}%',
                      style: TextStyle(
                        fontSize: 9,
                        height: 1.3,
                        color: palette.textFaint,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            if (trailing != null)
              Padding(padding: const EdgeInsets.only(left: 8), child: trailing)
            else
              PopupMenuButton<String>(
                tooltip: '声音操作',
                padding: EdgeInsets.zero,
                enabled: !_acting,
                icon: SizedBox.square(
                  dimension: 26,
                  child: Center(
                    child: AppIcon(
                      'i-more',
                      size: 16,
                      color: palette.textFaint,
                    ),
                  ),
                ),
                onSelected: (value) {
                  AppLog.instance.trace(
                    "lib/pages/listening_page.dart::_ListeningPageState._trackTile.closure#2",
                  );
                  if (!_active(epoch, key, identity)) return;
                  switch (value) {
                    case 'play':
                      play?.call();
                      break;
                    case 'queue':
                      _act(() {
                        return _runtime.player.addToQueue(
                          track,
                          accountIdentity: accountIdentity,
                        );
                      });
                      break;
                    case 'next':
                      _act(() {
                        return _runtime.player.playNext(
                          track,
                          accountIdentity: accountIdentity,
                        );
                      });
                      break;
                    case 'download':
                      _act(() {
                        return requestDownloads(context, _runtime, [
                          track,
                        ], accountIdentity: accountIdentity);
                      });
                      break;
                    case 'album':
                      _openAlbum(
                        track.albumId,
                        accountIdentity: accountIdentity,
                      );
                      break;
                    case 'remove':
                      remove?.call();
                      break;
                    case 'note':
                      editNote?.call();
                      break;
                  }
                },
                itemBuilder: (_) {
                  AppLog.instance.trace(
                    "lib/pages/listening_page.dart::_ListeningPageState._trackTile.closure#3",
                  );
                  return [
                    if (play != null)
                      const PopupMenuItem(value: 'play', child: Text('播放')),
                    const PopupMenuItem(value: 'queue', child: Text('加入播放队列')),
                    const PopupMenuItem(value: 'next', child: Text('下一集播放')),
                    const PopupMenuItem(value: 'download', child: Text('下载')),
                    if (track.albumId.isNotEmpty)
                      const PopupMenuItem(value: 'album', child: Text('查看专辑')),
                    if (editNote != null)
                      PopupMenuItem(
                        value: 'note',
                        child: Text(note.isEmpty ? '添加备注' : '编辑备注'),
                      ),
                    if (remove != null)
                      PopupMenuItem(
                        value: 'remove',
                        child: Text(removeLabel ?? '移除'),
                      ),
                  ];
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _dated<T>(
    List<T> items,
    int Function(T) timestamp,
    Widget Function(T) tile, {
    Widget? footer,
    List<Widget> headers = const [],
    String emptyMessage = '暂无记录',
    int scrollIndex = 0,
  }) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._dated",
    );

    final rows = <Object>[];
    String? previous;
    for (final item in items) {
      final day = _day(timestamp(item));
      if (day != previous) {
        rows.add(day);
        previous = day;
      }
      rows.add(item as Object);
    }
    final scroll = _scrolls[scrollIndex];
    return RefreshIndicator(
      onRefresh: _refreshTab,
      child: AppScrollbar(
        controller: scroll,
        child: CustomScrollView(
          controller: scroll,
          primary: false,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            for (final header in headers) SliverToBoxAdapter(child: header),
            if (items.isEmpty && footer == null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _empty(emptyMessage, scrollable: false),
              ),
            SliverList.builder(
              itemCount: rows.length + (footer == null ? 0 : 1),
              itemBuilder: (_, index) {
                AppLog.instance.trace(
                  "lib/pages/listening_page.dart::_ListeningPageState._dated.closure#1",
                );

                if (index == rows.length) return footer!;
                final row = rows[index];
                final palette = AppPalette.of(context);
                return row is String
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
                        child: Row(
                          children: [
                            Container(
                              width: 3,
                              height: 12,
                              decoration: BoxDecoration(
                                color: palette.accent.withValues(alpha: .75),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                row,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.25,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: .1,
                                  color: palette.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    : tile(row as T);
              },
            ),
            // Lets the last row scroll under the floating dock.
            const SliverToBoxAdapter(
              child: SizedBox(height: AppMetric.dockClearance),
            ),
          ],
        ),
      ),
    );
  }

  Widget _subscriptionStrip() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._subscriptionStrip",
    );

    final compact = MediaQuery.sizeOf(context).width < 320;
    final epoch = _accountEpoch, key = _currentKey;
    return SizedBox(
      height: compact
          ? (MediaQuery.textScalerOf(context).scale(16) * 1.5 + 8).clamp(
              48.0,
              double.infinity,
            )
          : 68 + MediaQuery.textScalerOf(context).scale(16) * 1.5,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 8 : 12,
          vertical: compact ? 0 : 4,
        ),
        itemCount: _subscriptions.length,
        separatorBuilder: (_, _) {
          AppLog.instance.trace(
            "lib/pages/listening_page.dart::_ListeningPageState._subscriptionStrip.closure#1",
          );
          return const SizedBox(width: 8);
        },
        itemBuilder: (_, index) {
          AppLog.instance.trace(
            "lib/pages/listening_page.dart::_ListeningPageState._subscriptionStrip.closure#2",
          );

          final item = _subscriptions[index];
          final identity = _owners(1, item.album.id).first.identity;
          return SizedBox(
            width: 72,
            child: InkWell(
              onTap: () {
                AppLog.instance.trace(
                  "lib/pages/listening_page.dart::_ListeningPageState._subscriptionStrip.closure#2.closure#1",
                );

                if (_active(epoch, key, identity))
                  _openAlbum(item.album.id, accountIdentity: identity);
              },
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (!compact) CoverImage(uri: item.album.coverUrl, size: 56),
                  if (!compact) const SizedBox(height: 4),
                  AdaptiveText(item.album.title),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _updatesTab() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._updatesTab",
    );

    final visible = _updates.where((row) {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._updatesTab.closure#1",
      );

      return _matches(row.track);
    }).toList();
    return _dated<UpdateItem>(
      visible,
      (row) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._updatesTab.closure#2",
        );

        return row.publishedAt;
      },
      (row) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._updatesTab.closure#3",
        );

        final owners = _owners(0, row.track.id);
        final identity = owners.firstOrNull?.identity;
        return _trackTile(
          row.track,
          accountIdentity: identity,
          coverSize: 52,
          badge: _Tagx(text: '有新更新', accent: true),
          metaOverride: row.track.album.isEmpty
              ? null
              : '更新至 ${row.track.album}',
          actions: [
            _SoftPill(
              label: '继续听',
              onTap: () {
                _act(() {
                  return _runtime.player.playUpdates(
                    visible.map((item) => item.track).toList(),
                    row.track.id,
                    accountIdentities: {
                      for (final item in visible)
                        item.track.id: _owners(0, item.track.id).first.identity,
                    },
                  );
                });
              },
            ),
            const SizedBox(width: 6),
            _SoftPill(
              label: '下载',
              onTap: () {
                _act(() {
                  return requestDownloads(context, _runtime, [
                    row.track,
                  ], accountIdentity: identity);
                });
              },
            ),
          ],
          play: () {
            AppLog.instance.trace(
              "lib/pages/listening_page.dart::_ListeningPageState._updatesTab.closure#3.closure#1",
            );

            _act(() {
              AppLog.instance.trace(
                "lib/pages/listening_page.dart::_ListeningPageState._updatesTab.closure#3.closure#1.closure#1",
              );

              return _runtime.player.playUpdates(
                visible.map((item) {
                  AppLog.instance.trace(
                    "lib/pages/listening_page.dart::_ListeningPageState._updatesTab.closure#3.closure#1.closure#1.closure#1",
                  );

                  return item.track;
                }).toList(),
                row.track.id,
                accountIdentities: {
                  for (final item in visible)
                    item.track.id: _owners(0, item.track.id).first.identity,
                },
              );
            });
          },
        );
      },
      headers: [
        if (_subscriptions.isNotEmpty) _subscriptionStrip(),
        _sectionState(0, () {
          AppLog.instance.trace(
            "lib/pages/listening_page.dart::_ListeningPageState._updatesTab.closure#4",
          );

          _loadUpdates(reset: true);
        }),
        if (_subscriptions.isEmpty)
          _sectionState(1, () {
            AppLog.instance.trace(
              "lib/pages/listening_page.dart::_ListeningPageState._updatesTab.closure#5",
            );

            _loadSubscriptions(reset: true);
          }),
      ],
      emptyMessage: _signedIn ? '暂无更新' : '登录后查看订阅更新',
      footer: _moreUpdates ? _moreButton(0, '加载更多更新', _loadUpdates) : null,
      scrollIndex: 0,
    );
  }

  Widget _moreButton(int section, String label, Future<void> Function() load) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._moreButton",
    );

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: OutlinedButton(
          onPressed: _busy[section] ? null : load,
          child: Text(label),
        ),
      ),
    );
  }

  Widget _subscriptionsTab() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._subscriptionsTab",
    );

    final epoch = _accountEpoch, key = _currentKey;
    final items = _subscriptions.where((row) {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._subscriptionsTab.closure#1",
      );

      return _query.isEmpty ||
          '${row.album.title} ${row.latestTitle} ${row.album.artist}'
              .toLowerCase()
              .contains(_query);
    }).toList();
    return _dated<SubscriptionItem>(
      items,
      (row) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._subscriptionsTab.closure#2",
        );

        return row.updatedAt;
      },
      (row) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._subscriptionsTab.closure#3",
        );

        final owners = _owners(1, row.album.id);
        final identity = owners.first.identity;
        return InkWell(
          key: ValueKey('subscription-${row.album.id}'),
          onTap: () {
            AppLog.instance.trace(
              "lib/pages/listening_page.dart::_ListeningPageState._subscriptionsTab.closure#3.closure#3",
            );

            if (_active(epoch, key, identity))
              _openAlbum(row.album.id, accountIdentity: identity);
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: CoverImage(uri: row.album.coverUrl, size: 46),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        row.album.title.isEmpty
                            ? row.album.id
                            : row.album.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.3,
                          fontWeight: FontWeight.w600,
                          color: AppPalette.of(context).textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [
                          if (row.album.artist.isNotEmpty) row.album.artist,
                          if (row.unreadCount > 0)
                            '已更新 ${row.unreadCount} 集'
                          else if (row.latestTitle.isNotEmpty)
                            row.latestTitle
                          else
                            '已完结',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          height: 1.35,
                          color: AppPalette.of(context).textFaint,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                PopupMenuButton<String>(
                  tooltip: '订阅操作',
                  enabled: !_acting,
                  padding: EdgeInsets.zero,
                  position: PopupMenuPosition.under,
                  child: _SoftPill(label: '已订阅'),
                  onSelected: (value) async {
                    AppLog.instance.trace(
                      "lib/pages/listening_page.dart::_ListeningPageState._subscriptionsTab.closure#3.closure#1",
                    );

                    if (!_active(epoch, key, identity)) return;
                    if (value == 'album') {
                      _openAlbum(row.album.id, accountIdentity: identity);
                      return;
                    }
                    final owner = value.substring('unsubscribe:'.length);
                    if (await showConfirmationDialog(
                          context,
                          Text('从${_accountLabel(owner)}取消订阅此专辑？'),
                        ) &&
                        _active(epoch, key, owner)) {
                      await _act(() {
                        return _changeLibrary(owner, (api) {
                          return api.setSubscribed(
                            row.album.id,
                            subscribed: false,
                          );
                        });
                      });
                    }
                  },
                  itemBuilder: (_) {
                    return [
                      const PopupMenuItem(value: 'album', child: Text('查看专辑')),
                      for (final owner in owners)
                        PopupMenuItem(
                          value: 'unsubscribe:${owner.identity}',
                          child: Text(
                            owners.length == 1
                                ? '取消订阅'
                                : '取消订阅 · ${_accountLabel(owner.identity)}',
                          ),
                        ),
                    ];
                  },
                ),
              ],
            ),
          ),
        );
      },
      headers: [
        _sectionState(1, () {
          AppLog.instance.trace(
            "lib/pages/listening_page.dart::_ListeningPageState._subscriptionsTab.closure#4",
          );

          _loadSubscriptions(reset: true);
        }),
        _followedAnchorsRow(),
      ],
      emptyMessage: _signedIn ? '暂无订阅' : '登录后查看订阅',
      footer: _moreSubscriptions
          ? _moreButton(1, '加载更多订阅', _loadSubscriptions)
          : null,
      scrollIndex: 1,
    );
  }

  Widget _historyTab() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._historyTab",
    );

    return _dated<_ListeningRecord>(
      _history(),
      (row) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._historyTab.closure#1",
        );

        return row.updatedAt;
      },
      (row) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._historyTab.closure#2",
        );

        return _trackTile(
          row.track,
          position: row.position,
          accountIdentity: row.identity,
          accountText: _sources.length > 1 ? _accountLabel(row.identity) : '',
          play: () {
            AppLog.instance.trace(
              "lib/pages/listening_page.dart::_ListeningPageState._historyTab.closure#2.closure#1",
            );

            _act(() {
              AppLog.instance.trace(
                "lib/pages/listening_page.dart::_ListeningPageState._historyTab.closure#2.closure#1.closure#1",
              );

              // 只有当前播放账号自己的历史进度才能作为续播位置；其他账号的
              // 历史记录只用于展示，不能把它们的进度带到当前账号。
              final owner = _runtime.player.libraryIdentity;
              final historyProgress = row.identity == owner
                  ? (
                      position: row.position,
                      updatedAt: row.updatedAt,
                      fromCloud: true,
                    )
                  : null;
              return row.track.albumId.isEmpty
                  ? _runtime.player.playTrack(
                      row.track,
                      historyProgress: historyProgress,
                      accountIdentity: owner,
                    )
                  : _runtime.player.playAlbum(
                      row.track.albumId,
                      row.track.id,
                      track: row.track,
                      historyProgress: historyProgress,
                      accountIdentity: owner,
                    );
            });
          },
        );
      },
      headers: [_sectionState(2, _loadHistory)],
      emptyMessage: !_signedIn
          ? '登录后查看云历史记录'
          : _query.isEmpty
          ? '暂无云历史记录'
          : '没有匹配的历史记录',
      scrollIndex: 2,
    );
  }

  Widget _favoritesTab() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._favoritesTab",
    );

    final items = _favorites.where(_matches).toList();
    return AppScrollbar(
      controller: _scrolls[3],
      child: ListView.builder(
        controller: _scrolls[3],
        primary: false,
        itemCount: items.length + 2 + (_moreFavorites ? 1 : 0),
        itemBuilder: (_, index) {
          AppLog.instance.trace(
            "lib/pages/listening_page.dart::_ListeningPageState._favoritesTab.closure#1",
          );

          if (index == 0)
            return Column(
              children: [
                _sectionState(3, () {
                  AppLog.instance.trace(
                    "lib/pages/listening_page.dart::_ListeningPageState._favoritesTab.closure#1.closure#1",
                  );

                  _loadFavorites(reset: true);
                }),
                _favoritesHeader(items),
                if (_signedIn && _query.isNotEmpty)
                  _favoriteSearchStatus(items.length),
              ],
            );
          if (index == 1)
            return items.isEmpty
                ? _empty(
                    !_signedIn
                        ? '登录后查看收藏'
                        : _query.isEmpty
                        ? '暂无收藏'
                        : _moreFavorites ||
                              _busy[3] ||
                              _errors[3] != null ||
                              _favoritePage == 0
                        ? '已加载收藏中没有匹配项'
                        : '全部收藏中没有匹配项',
                    scrollable: false,
                  )
                : const SizedBox.shrink();
          if (index == items.length + 2)
            return _moreButton(3, '加载更多收藏', _loadFavorites);
          final track = items[index - 2];
          final owners = _owners(3, track.id), identity = owners.first.identity;
          return _trackTile(
            track,
            accountIdentity: identity,
            accountText: _ownerLabel(owners),
            trailing: SizedBox(
              width: 30,
              height: 30,
              child: IconButton(
                tooltip: '取消收藏',
                padding: EdgeInsets.zero,
                onPressed: _acting
                    ? null
                    : () => _removeFavorite(track, owners),
                icon: AppIcon(
                  'i-heart',
                  size: 18,
                  color: AppPalette.of(context).accent,
                ),
              ),
            ),
            play: () {
              AppLog.instance.trace(
                "lib/pages/listening_page.dart::_ListeningPageState._favoritesTab.closure#1.closure#2",
              );

              _act(() {
                AppLog.instance.trace(
                  "lib/pages/listening_page.dart::_ListeningPageState._favoritesTab.closure#1.closure#2.closure#1",
                );

                return track.albumId.isEmpty
                    ? _runtime.player.playTrack(
                        track,
                        accountIdentity: identity,
                      )
                    : _runtime.player.playAlbum(
                        track.albumId,
                        track.id,
                        track: track,
                        accountIdentity: identity,
                      );
              });
            },
            removeLabel: '取消收藏',
            remove: () {
              AppLog.instance.trace(
                "lib/pages/listening_page.dart::_ListeningPageState._favoritesTab.closure#1.closure#3",
              );

              _removeFavorite(track, owners);
            },
          );
        },
      ),
    );
  }

  /// 收藏顶部先说明「这是谁的收藏」，多账号下不能省。
  Widget _favoritesHeader(List<Track> items) {
    final palette = AppPalette.of(context);
    final albums = items
        .map((track) => track.albumId)
        .where((id) => id.isNotEmpty)
        .toSet()
        .length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
      child: Row(
        children: [
          _Tagx(text: '声音 ${items.length}'),
          const SizedBox(width: 6),
          _Tagx(text: '专辑 $albums'),
          const Spacer(),
          if (_signedIn && _runtime.accounts.primaryAccountId != null)
            Row(
              children: [
                Text(
                  '主账号 ${_accountLabel(_runtime.accounts.primaryAccountId!)}',
                  style: TextStyle(
                    fontSize: 9.5,
                    height: 1.2,
                    color: palette.textFaint,
                  ),
                ),
                const SizedBox(width: 4),
                AppIcon('i-user', size: 14, color: palette.textFaint),
              ],
            ),
        ],
      ),
    );
  }

  Widget _bookmarksTab() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._bookmarksTab",
    );

    final epoch = _accountEpoch, key = _currentKey;
    final rows =
        <
          ({int index, Map record, Track track, String note, String identity})
        >[];
    final libraries = _runtime.storage.state['library'] as Map;
    for (final entry in libraries.entries) {
      if (entry.key is! String || entry.value is! Map) continue;
      final identity = entry.key as String;
      final bookmarks = (entry.value as Map)['bookmarks'] as List? ?? const [];
      for (var i = 0; i < bookmarks.length; i++) {
        final record = bookmarks[i];
        if (record is! Map || record['track'] is! Map) continue;
        try {
          final track = Track.fromJson(xmlyMap(record['track']));
          final note = record['note'] is String ? record['note'] as String : '';
          if (_matches(track, extra: note)) {
            rows.add((
              index: i,
              record: record,
              track: track,
              note: note,
              identity: identity,
            ));
          }
        } on XmlyException {
          continue;
        } on FormatException {
          continue;
        }
      }
    }
    rows.sort((a, b) {
      AppLog.instance.trace(
        "lib/pages/listening_page.dart::_ListeningPageState._bookmarksTab.closure#1",
      );

      final first = a.record['createdAt'], second = b.record['createdAt'];
      return (second is int ? second : 0).compareTo(first is int ? first : 0);
    });
    return _dated(
      rows,
      (row) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._bookmarksTab.closure#2",
        );
        return row.record['createdAt'] is int
            ? row.record['createdAt'] as int
            : 0;
      },
      (row) {
        AppLog.instance.trace(
          "lib/pages/listening_page.dart::_ListeningPageState._bookmarksTab.closure#3",
        );

        final (:index, :record, :track, :note, :identity) = row;
        final saved = record['position'];
        final position = saved is num && saved.isFinite && saved >= 0
            ? saved.toDouble()
            : 0.0;
        return _trackTile(
          track,
          position: position,
          positionLabel: '书签位置',
          accountIdentity: identity,
          accountText: libraries.length > 1 ? _accountLabel(identity) : '',
          note: note,
          editNote: () {
            AppLog.instance.trace(
              "lib/pages/listening_page.dart::_ListeningPageState._bookmarksTab.closure#3.closure#1",
            );

            _editBookmarkNote(index, record, epoch, key, identity);
          },
          play: () {
            AppLog.instance.trace(
              "lib/pages/listening_page.dart::_ListeningPageState._bookmarksTab.closure#3.closure#2",
            );
            _act(() {
              AppLog.instance.trace(
                "lib/pages/listening_page.dart::_ListeningPageState._bookmarksTab.closure#3.closure#2.closure#1",
              );
              return _runtime.player.playTrack(
                track,
                resumePosition: position,
                manualPosition: true,
                accountIdentity: identity,
              );
            });
          },
          removeLabel: '删除书签',
          remove: () {
            AppLog.instance.trace(
              "lib/pages/listening_page.dart::_ListeningPageState._bookmarksTab.closure#3.closure#3",
            );
            _removeBookmark(index, record, epoch, key, identity);
          },
        );
      },
      emptyMessage: _query.isEmpty ? '暂无书签' : '没有匹配的书签',
      scrollIndex: 4,
    );
  }

  void _openFollowedAnchors() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._openFollowedAnchors",
    );

    final accountIdentities = <String, String>{};
    for (final source in _sources.entries) {
      final uid = source.value.client.credentials?.uid;
      if (uid != null && !accountIdentities.containsKey(uid)) {
        accountIdentities[uid] = source.key;
      }
    }
    final uids = accountIdentities.keys.toList();
    if (uids.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('登录后查看关注的主播')));
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) {
          AppLog.instance.trace(
            "lib/pages/listening_page.dart::_ListeningPageState._openFollowedAnchors.closure#1",
          );
          return AnchorFollowingPage(
            runtime: _runtime,
            uid: uids.first,
            additionalUids: uids.skip(1).toList(),
            accountIdentities: accountIdentities,
            onDownload: widget.onDownload,
            onPlayAlbum: widget.onPlayAlbum,
          );
        },
      ),
    );
  }

  Widget _libraryHeader() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._libraryHeader",
    );
    final palette = AppPalette.of(context);
    // v7 第05屏：nav 无标题，右侧 iconbtn（下载/搜索/设置）。
    return AppTopBar(
      title: '书架',
      automaticallyImplyLeading: false,
      actions: [
        if (widget.onOpenDownloads != null)
          IconButton(
            key: const ValueKey('bookshelfDownloads'),
            tooltip: '下载',
            onPressed: widget.onOpenDownloads,
            icon: AppIcon('i-dl', size: 20, color: palette.textPrimary),
          ),
        IconButton(
          key: const ValueKey('bookshelfSearch'),
          tooltip: '搜索',
          onPressed: _toggleSearch,
          icon: _searchVisible
              ? Icon(
                  Icons.search_off_rounded,
                  size: 20,
                  color: palette.textPrimary,
                )
              : AppIcon('i-search', size: 20, color: palette.textPrimary),
        ),
        if (widget.onOpenSettings != null)
          IconButton(
            key: const ValueKey('bookshelfSettings'),
            tooltip: '设置',
            onPressed: widget.onOpenSettings,
            icon: AppIcon('i-settings', size: 20, color: palette.textPrimary),
          ),
      ],
    );
  }

  void _toggleSearch() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._toggleSearch",
    );
    if (_searchVisible) {
      _closeSearch();
      return;
    }
    setState(() {
      _searchVisible = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _searchVisible) _searchFocus.requestFocus();
    });
  }

  /// 收起搜索框时同时清空关键字并取消焦点，避免出现“搜索框已关闭但列表仍在筛选”。
  void _closeSearch() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._closeSearch",
    );
    final hadQuery = _search.text.isNotEmpty;
    _searchFocus.unfocus();
    if (_search.text.isNotEmpty) _search.clear();
    if (_searchVisible) {
      setState(() {
        _searchVisible = false;
      });
    }
    if (hadQuery) _searchChanged();
  }

  Widget _searchBar() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._searchBar",
    );
    final palette = AppPalette.of(context);
    // v7 第05屏：34 高、浅灰底、10 圆角，五个 Tab 下都在。
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppMetric.pageHorizontal,
        0,
        AppMetric.pageHorizontal,
        8,
      ),
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: palette.sunken,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            AppIcon('i-search', size: 16, color: palette.textFaint),
            const SizedBox(width: 7),
            Expanded(
              child: TextField(
                controller: _search,
                focusNode: _searchFocus,
                textAlignVertical: TextAlignVertical.center,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.3,
                  color: palette.textPrimary,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  isCollapsed: true,
                  filled: false,
                  constraints: const BoxConstraints(),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  hintText: _searchHint(),
                  hintStyle: TextStyle(
                    fontSize: 11.5,
                    height: 1.3,
                    color: palette.textFaint,
                  ),
                ),
                onChanged: (_) => _searchChanged(),
              ),
            ),
            if (_search.text.isNotEmpty)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  _search.clear();
                  _searchChanged();
                },
                child: Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Icon(
                    Icons.close_rounded,
                    size: 15,
                    color: palette.textFaint,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _searchHint() {
    switch (_tabs.index) {
      case 1:
        return '搜索订阅';
      case 2:
        return '搜索听过的声音';
      case 3:
        return '搜索收藏';
      case 4:
        return '搜索书签';
      default:
        return '搜索更新';
    }
  }

  void _openAccount() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._openAccount",
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) {
          AppLog.instance.trace(
            "lib/pages/listening_page.dart::_ListeningPageState._openAccount.closure#1",
          );
          return Scaffold(
            appBar: AppTopBar(title: '账号'),
            body: SafeArea(
              child: AccountPage(
                storage: _runtime.storage,
                accounts: _runtime.accounts,
                onChanged: _runtime.changed,
                updates: _runtime,
                queryQuota: _runtime.ledger.queryQuota,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _followedAnchorsRow() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._followedAnchorsRow",
    );

    final palette = AppPalette.of(context);
    return InkWell(
      key: const ValueKey('followedAnchorsLink'),
      onTap: _openFollowedAnchors,
      borderRadius: BorderRadius.circular(AppMetric.radiusRow),
      child: SizedBox(
        height: AppMetric.rowHeight,
        child: Row(
          children: [
            Icon(
              Icons.people_outline_rounded,
              size: 18,
              color: palette.textSecondary,
            ),
            const SizedBox(width: 12),
            Expanded(child: Text('关注的主播', style: AppType.listTitle(palette))),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: palette.textFaint,
            ),
          ],
        ),
      ),
    );
  }

  /// v7 第05屏登录态：白卡 + 44 图标 + 一句能做什么，下面三行「不登录也能用」。
  Widget _signedOutState() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._signedOutState",
    );

    final palette = AppPalette.of(context);
    final discover = widget.onOpenDiscover;
    Widget capability(String icon, String label, String value) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: palette.sunken,
                borderRadius: BorderRadius.circular(7),
              ),
              child: AppIcon(icon, size: 15, color: palette.textSecondary),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.4,
                  color: palette.textPrimary,
                ),
              ),
            ),
            Text(
              value,
              style: TextStyle(
                fontSize: 9.5,
                height: 1.2,
                color: value == '需登录'
                    ? palette.textFaint
                    : palette.textSecondary,
              ),
            ),
          ],
        ),
      );
    }

    // 不能返回 ListView：外层 SliverFillRemaining(hasScrollBody: false) 会
    // 请求子项固有高度，嵌套 Viewport 会直接抛异常导致启动崩溃。
    return Padding(
      key: const ValueKey('signedOutShelf'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 14),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: palette.hairline),
            ),
            child: Column(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.sunken,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: AppIcon(
                    'i-shelf',
                    size: 20,
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '登录后同步听单',
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '支持多个账号分别保存听单\n登录后还能拉取云端收听历史',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.85,
                    color: palette.textFaint,
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: FilledButton(
                    onPressed: _openAccount,
                    style: FilledButton.styleFrom(
                      backgroundColor: palette.accent,
                      foregroundColor: palette.onAccent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: const Text('登录 / 注册'),
                  ),
                ),
                const SizedBox(height: 4),
                TextButton(
                  onPressed: discover,
                  style: TextButton.styleFrom(
                    foregroundColor: palette.textSecondary,
                    textStyle: const TextStyle(fontSize: 11),
                  ),
                  child: const Text('先随便听听 ›'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          Text(
            '不登录也能用',
            style: TextStyle(
              fontSize: 10.5,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: palette.textFaint,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: palette.hairline),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                capability('i-search', '搜索与浏览全部内容', '可用'),
                Divider(height: 1, color: palette.hairline, indent: 48),
                capability('i-dl', '免费内容不需要账号', '可用'),
                Divider(height: 1, color: palette.hairline, indent: 48),
                capability('i-heart', '收藏、订阅与跨设备同步', '需登录'),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(
            '账号只影响同步与收藏；本地播放、下载、书签都不需要登录。',
            style: TextStyle(
              fontSize: 10,
              height: 1.8,
              color: palette.textFaint,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _refreshTab() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState._refreshTab",
    );

    _refresh();
    return _loadHistory();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState.build",
    );

    return PopScope(
      canPop: !_searchVisible,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _searchVisible) _closeSearch();
      },
      child: Column(
        children: [
          _libraryHeader(),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _searchVisible
                ? _searchBar()
                : const SizedBox(width: double.infinity, height: 0),
          ),
          AnimatedBuilder(
            animation: _tabs.animation ?? _tabs,
            builder: (context, _) {
              AppLog.instance.trace(
                "lib/pages/listening_page.dart::_ListeningPageState.build.closure#1",
              );
              final palette = AppPalette.of(context);
              final selected = _selectedTab;
              const labels = ['听更新', '订阅', '历史', '收藏', '书签'];
              // v7 第05屏：五等分文字 Tab，12.5/当前 600 墨、其余 ink3，底边 1px。
              return Container(
                key: const ValueKey('listeningContentTabs'),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: palette.hairline)),
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < labels.length; i++)
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            AppLog.instance.trace(
                              "lib/pages/listening_page.dart::_ListeningPageState.build.closure#1.closure#1",
                            );
                            _switchTab(i);
                          },
                          child: Padding(
                            padding: const EdgeInsets.only(top: 9, bottom: 10),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  labels[i],
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.25,
                                    fontWeight: selected == i
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: selected == i
                                        ? palette.textPrimary
                                        : palette.textFaint,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                // 当前 Tab 的 20×2 朱砂下划线，压在 1px 分隔线上。
                                Container(
                                  width: 20,
                                  height: 2,
                                  decoration: BoxDecoration(
                                    color: selected == i
                                        ? palette.accent
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(1),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          if (_acting) const LinearProgressIndicator(),
          Expanded(
            child: PageView(
              controller: _tabPager,
              onPageChanged: _onTabPageChanged,
              children: [
                _updatesTab(),
                _subscriptionsTab(),
                _historyTab(),
                _favoritesTab(),
                _bookmarksTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningPageState.dispose",
    );

    ++_accountEpoch;
    _favoriteSearchTimer?.cancel();
    _historyRefreshTimer?.cancel();
    for (final cancelled in _cancelled) {
      cancelled?.complete();
    }
    _tabs.removeListener(_searchTabChanged);
    _tabs.dispose();
    _tabPager.dispose();
    for (final scroll in _scrolls) {
      scroll.dispose();
    }
    _runtime.removeListener(_runtimeChanged);
    _search.dispose();
    super.dispose();
  }
}

class _ListeningRecord {
  const _ListeningRecord(
    this.track,
    this.position,
    this.updatedAt,
    this.identity,
  );
  final String identity;
  final Track track;
  final double position;
  final int updatedAt;
}

class _ListeningAccount {
  _ListeningAccount(this.client) : key = client.cacheIdentity {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningAccount.new",
    );
  }
  final XmlyClient client;
  final String key;
  String get identity {
    AppLog.instance.trace(
      "lib/pages/listening_page.dart::_ListeningAccount.identity.get",
    );

    return client.identity;
  }

  final pages = [0, 0, 0, 0];
  final more = [true, true, false, true];
  final List<String?> errors = [null, null, null, null];
  int? before;
  List<UpdateItem> updates = [];
  List<SubscriptionItem> subscriptions = [];
  List<Map<String, dynamic>> history = [];
  List<Track> favorites = [];
}

/// v7 `.pill.soft`：26dp、全圆角、浅灰底，只做状态与就地动作。
class _SoftPill extends StatelessWidget {
  const _SoftPill({required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Material(
      color: palette.sunken,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10,
              height: 1.2,
              fontWeight: FontWeight.w500,
              color: palette.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

/// v7 `.tagx`：8.5 号、4dp 圆角小标签，只用于「N 集更新 / 已完结」这类事实。
class _Tagx extends StatelessWidget {
  const _Tagx({required this.text, this.accent = false});

  final String text;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: accent ? palette.accentSoft : palette.sunken,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 8.5,
          height: 1.2,
          fontWeight: FontWeight.w500,
          color: accent ? palette.accent : palette.textSecondary,
        ),
      ),
    );
  }
}
