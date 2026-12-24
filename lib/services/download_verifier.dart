import 'dart:async';

import 'app_log.dart';
import 'download_service.dart';

/// Decides when downloaded files on disk are re-checked.
///
/// Pages register the set of tracks they are currently showing. The verifier
/// only checks those scopes when a page opens (throttled per page) and when the
/// app returns to the foreground; it never walks the whole library at startup.
class DownloadVerifier {
  DownloadVerifier(this.downloads);

  final DownloadService downloads;
  final Map<Object, Set<String>> _scopes = {};
  final Map<Object, DateTime> _entryChecked = {};
  final Set<String> _pendingIds = {};
  bool _checking = false;
  bool _disposed = false;

  void registerScope(Object owner, Iterable<String> trackIds) {
    if (_disposed) return;
    final ids = trackIds.where((id) => id.isNotEmpty).toSet();
    if (ids.isEmpty) {
      _scopes.remove(owner);
      _entryChecked.remove(owner);
      return;
    }
    _scopes[owner] = ids;
  }

  void unregisterScope(Object owner) {
    _scopes.remove(owner);
    _entryChecked.remove(owner);
  }

  /// Verifies the given tracks for [owner]. Repeated calls within five
  /// seconds reuse the previous result unless [force] is set.
  Future<void> verifyScope(
    Object owner,
    Iterable<String> trackIds, {
    bool force = false,
  }) async {
    if (_disposed) return;
    final ids = trackIds.where((id) => id.isNotEmpty).toSet();
    if (ids.isEmpty) return;
    _scopes[owner] = ids;
    final now = DateTime.now();
    final last = _entryChecked[owner];
    if (!force &&
        last != null &&
        now.difference(last) < const Duration(seconds: 5)) {
      return;
    }
    _entryChecked[owner] = now;
    await _run(ids);
  }

  /// Called when the app returns to the foreground. Re-checks every mounted
  /// page scope and lets the next page entry check its scope again.
  Future<void> onAppResumed() async {
    if (_disposed) return;
    _entryChecked.clear();
    final ids = <String>{for (final scope in _scopes.values) ...scope};
    if (ids.isEmpty) return;
    await _run(ids);
  }

  Future<void> _run(Set<String> ids) async {
    _pendingIds.addAll(ids);
    if (_checking) return;
    _checking = true;
    try {
      while (_pendingIds.isNotEmpty) {
        final batch = _pendingIds.toList();
        _pendingIds.clear();
        try {
          await downloads.verifyOutputs(batch);
        } catch (error, stack) {
          AppLog.instance.write(
            AppLogLevel.warning,
            'download',
            'Checking downloaded files failed',
            error: error,
            stackTrace: stack,
          );
        }
      }
    } finally {
      _checking = false;
    }
  }

  void dispose() {
    _disposed = true;
    _scopes.clear();
    _entryChecked.clear();
    _pendingIds.clear();
  }
}
