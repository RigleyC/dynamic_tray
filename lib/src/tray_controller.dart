import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'tray_page.dart';

class TrayController extends ChangeNotifier {
  TrayController({required TrayPage<dynamic> initialPage, this._pageRestorer}) {
    _validatePage(initialPage);
    _entries.add(_TrayEntry<dynamic>(initialPage));
    _visitedPages.add(initialPage);
  }

  /// Progress of a system back gesture from 0 to 1, or null when none is
  /// active. The surface listens to this directly, so each frame of the
  /// gesture does not rebuild the tray.
  @internal
  final ValueNotifier<double?> backGesture = ValueNotifier<double?>(null);

  final List<_TrayEntry<dynamic>> _entries = [];
  final List<TrayPage<dynamic>> _visitedPages = [];
  final List<TrayPage<dynamic>> _leavingPages = [];
  final TrayPageRestorer? _pageRestorer;
  NavigatorState? _navigator;
  TrayLifecycle _lifecycle = TrayLifecycle.opening;
  TrayPageTransition? _transition;
  int _nextTransitionId = 0;
  Route<dynamic>? _route;
  Object? _dismissResult;
  bool _routePopAuthorized = false;
  VoidCallback? _completePendingPop;

  TrayPage<dynamic> get currentPage => _entries.last.page;
  TrayLifecycle get lifecycle => _lifecycle;
  bool get canPop => _entries.length > 1;
  TrayPageTransition? get transition => _transition;
  bool get isRestorable => _pageRestorer != null;

  /// Whether this tray owns its navigator's current route, so a page requested
  /// from outside the tray can be pushed into it.
  @internal
  bool get isSurfaceReady =>
      _lifecycle == TrayLifecycle.open && _route?.isCurrent == true;

  @internal
  late final List<TrayPage<dynamic>> pages = UnmodifiableListView(
    _visitedPages,
  );

  /// The pages the tray shows: the visited pages, plus any pages that left
  /// the stack and are still fading out.
  @internal
  List<TrayPage<dynamic>> get displayedPages => [
    ..._visitedPages,
    for (final page in _leavingPages)
      if (!_visitedPages.contains(page)) page,
  ];

  Future<T?> push<T>(TrayPage<T> page) {
    _validatePage(page);
    if (identical(currentPage, page)) {
      return _entries.last.completer.future as Future<T?>;
    }
    _flushPendingPop();
    final outgoing = currentPage;
    final entry = _TrayEntry<T>(page);
    _entries.add(entry);
    _leavingPages.remove(page);
    if (!_visitedPages.contains(page)) {
      _visitedPages.add(page);
    }
    _transition = TrayPageTransition(
      id: _nextTransitionId++,
      outgoing: outgoing,
      incoming: page,
      isPush: true,
    );
    notifyListeners();
    return entry.completer.future;
  }

  /// Pushes a page requested from outside this tray, reusing the page already
  /// bound to [viewId] when this tray visited one.
  ///
  /// A page created here uses [footer] as its footer slot and hides the tray
  /// level footer when [footer] is null, so the content below keeps its own
  /// footer out of the new page.
  @internal
  Future<T?> pushRequestedPage<T>({
    required TrayPageBuilder builder,
    String? viewId,
    WidgetBuilder? footer,
    TrayPageLayout layout = TrayPageLayout.auto,
  }) {
    if (viewId != null) {
      final existing = _visitedPages
          .where((page) => page.viewId == viewId)
          .firstOrNull;
      if (existing != null) {
        return _navigateToExisting<dynamic>(
          existing,
        ).then<T?>((value) => value as T?);
      }
    }
    return push<T>(
      TrayPage<T>(
        builder: builder,
        layout: layout,
        viewId: viewId,
        footerBuilder: footer,
        hideFooter: footer == null,
      ),
    );
  }

  /// Replaces the active view by pushing another view in this tray session.
  ///
  /// It keeps the same modal surface and animates between the outgoing and
  /// incoming content. A non-null [viewId] identifies a stable page definition;
  /// revisiting it reuses that page's builder, footer, layout, and mounted
  /// state.
  void setView({
    required TrayPageBuilder builder,
    String? viewId,
    WidgetBuilder? footer,
    TrayPageLayout layout = TrayPageLayout.auto,
  }) {
    if (viewId != null && viewId.isEmpty) {
      throw ArgumentError.value(viewId, 'viewId', 'Must not be empty.');
    }
    final existingPage = viewId == null
        ? _visitedPages
              .where(
                (page) =>
                    page.builder == builder &&
                    page.footerBuilder == footer &&
                    page.layout == layout,
              )
              .firstOrNull
        : _visitedPages.where((page) => page.viewId == viewId).firstOrNull;
    if (viewId == null &&
        currentPage.builder == builder &&
        currentPage.footerBuilder == footer &&
        currentPage.layout == layout) {
      return;
    }
    if (existingPage != null) {
      _navigateToExisting<void>(existingPage);
      return;
    }
    push<void>(
      TrayPage<void>(
        builder: builder,
        footerBuilder: footer,
        layout: layout,
        viewId: viewId,
      ),
    );
  }

  Future<T?> _navigateToExisting<T>(TrayPage<T> existingPage) {
    final existingIndex = _entries.indexWhere(
      (entry) => identical(entry.page, existingPage),
    );
    if (existingIndex < 0) {
      return push<T>(existingPage);
    }
    if (existingIndex == _entries.length - 1) {
      return _entries.last.completer.future as Future<T?>;
    }
    return _popBackTo<T>(existingIndex);
  }

  Future<T?> _popBackTo<T>(int targetIndex) {
    _flushPendingPop();
    final outgoing = currentPage;
    final poppedEntries = <_TrayEntry<dynamic>>[];
    while (_entries.length - 1 > targetIndex) {
      final entry = _entries.removeLast();
      poppedEntries.add(entry);
      if (!_leavingPages.contains(entry.page)) {
        _leavingPages.add(entry.page);
      }
    }
    _completePendingPop = () {
      for (final entry in poppedEntries) {
        entry.complete(null);
      }
    };
    final targetEntry = _entries[targetIndex];
    _transition = TrayPageTransition(
      id: _nextTransitionId++,
      outgoing: outgoing,
      incoming: targetEntry.page,
      isPush: false,
    );
    notifyListeners();
    return targetEntry.completer.future as Future<T?>;
  }

  /// Returns to the previous view. At the root view this does nothing.
  void goBack() {
    if (canPop) {
      pop<void>();
    }
  }

  bool pop<T>([T? result]) {
    if (!canPop) {
      close(result);
      return true;
    }

    _flushPendingPop();
    final outgoing = _entries.last.page;
    final incoming = _entries[_entries.length - 2].page;
    final entry = _entries.removeLast();
    if (!_leavingPages.contains(outgoing)) {
      _leavingPages.add(outgoing);
    }
    // Like Navigator, the result is delivered only after the page has settled,
    // so callers can safely show dialogs or push routes right after awaiting.
    _completePendingPop = () => entry.complete(result);
    _transition = TrayPageTransition(
      id: _nextTransitionId++,
      outgoing: outgoing,
      incoming: incoming,
      isPush: false,
    );
    notifyListeners();
    return true;
  }

  /// Returns the current page stack in StandardMessageCodec-compatible data.
  @internal
  List<Object?> get restorationSnapshot => [
    for (var index = 0; index < _entries.length; index++)
      <String, Object?>{
        'id': _entries[index].page.restorationId,
        'arguments': _entries[index].page.restorationArguments,
      },
  ];

  /// Rebuilds the page stack from data previously returned by
  /// [restorationSnapshot].
  @internal
  void restoreFromSnapshot(List<Object?> snapshot, {bool notify = true}) {
    final pageRestorer = _pageRestorer;
    if (pageRestorer == null || snapshot.isEmpty) {
      return;
    }

    final restoredPages = <TrayPage<dynamic>>[];
    for (final item in snapshot) {
      if (item is! Map) {
        throw StateError('Invalid dynamic_tray restoration entry.');
      }
      final restorationId = item['id'];
      if (restorationId is! String || restorationId.isEmpty) {
        throw StateError('A restored tray page must have a non-empty ID.');
      }
      final page = pageRestorer(restorationId, item['arguments']);
      if (page.restorationId != restorationId) {
        throw StateError(
          'The restored TrayPage must keep restorationId "$restorationId".',
        );
      }
      restoredPages.add(page);
    }

    for (final entry in _entries) {
      entry.complete(null);
    }
    _entries
      ..clear()
      ..addAll([for (final page in restoredPages) _TrayEntry<dynamic>(page)]);
    _visitedPages
      ..clear()
      ..addAll(restoredPages);
    _leavingPages.clear();
    _transition = null;
    _flushPendingPop();
    if (notify) {
      notifyListeners();
    }
  }

  void _validatePage(TrayPage<dynamic> page) {
    final viewId = page.viewId;
    if (viewId != null && viewId.isEmpty) {
      throw ArgumentError.value(viewId, 'page.viewId', 'Must not be empty.');
    }
    if (viewId != null &&
        _visitedPages.any(
          (visited) => visited.viewId == viewId && !identical(visited, page),
        )) {
      throw ArgumentError.value(
        viewId,
        'page.viewId',
        'A viewId must identify one stable page definition. Use setView to '
            'reuse an existing page.',
      );
    }
    if (_pageRestorer == null) {
      return;
    }
    final restorationId = page.restorationId;
    if (restorationId == null || restorationId.isEmpty) {
      throw ArgumentError.value(
        page,
        'page',
        'A restorable tray page must define a non-empty restorationId.',
      );
    }
  }

  @internal
  void completePageTransition(int id) {
    if (_transition?.id != id) {
      return;
    }
    _transition = null;
    _leavingPages.clear();
    _pruneVisitedPages();
    notifyListeners();
    _flushPendingPop();
  }

  /// Drops pages that left the stack and have no stable [TrayPage.viewId].
  /// Pages with a viewId stay so that revisiting them reuses their state.
  void _pruneVisitedPages() {
    _visitedPages.removeWhere(
      (page) =>
          page.viewId == null &&
          !_entries.any((entry) => identical(entry.page, page)),
    );
  }

  void _flushPendingPop() {
    final complete = _completePendingPop;
    _completePendingPop = null;
    complete?.call();
  }

  /// Closes this tray session and completes the future returned by openTray
  /// with [result].
  ///
  /// Returns false when the tray cannot close now: it is already closing, or
  /// another route covers it.
  bool close<T>([T? result]) {
    if (_lifecycle == TrayLifecycle.closing ||
        _lifecycle == TrayLifecycle.closed) {
      return false;
    }
    final route = _route;
    if (route != null && !route.isCurrent) {
      return false;
    }
    _dismissResult = result;
    _setLifecycle(TrayLifecycle.closing);
    return true;
  }

  @internal
  void completeDismissAnimation() {
    if (_lifecycle != TrayLifecycle.closing || _route?.isCurrent != true) {
      return;
    }
    _routePopAuthorized = true;
    _navigator?.pop<Object?>(_dismissResult);
  }

  @internal
  bool consumeRoutePopAuthorization() {
    final authorized = _routePopAuthorized;
    _routePopAuthorized = false;
    return authorized;
  }

  void _setLifecycle(TrayLifecycle lifecycle) {
    if (_lifecycle == lifecycle) {
      return;
    }
    _lifecycle = lifecycle;
    notifyListeners();
  }

  @internal
  void markOpening() => _setLifecycle(TrayLifecycle.opening);

  @internal
  void markOpen() {
    if (_lifecycle == TrayLifecycle.opening) {
      _setLifecycle(TrayLifecycle.open);
    }
  }

  @internal
  void markClosed() => _setLifecycle(TrayLifecycle.closed);

  @override
  void dispose() {
    backGesture.dispose();
    super.dispose();
  }

  @internal
  void completeRoute([Object? result]) {
    _flushPendingPop();
    while (_entries.length > 1) {
      _entries.removeLast().complete(null);
    }
    _entries.single.complete(result);
  }

  @internal
  void attachNavigator(NavigatorState navigator, Route<dynamic> route) {
    _navigator = navigator;
    _route = route;
  }

  @internal
  void detachNavigator() {
    _navigator = null;
    _route = null;
  }
}

enum TrayLifecycle { opening, open, closing, closed }

class _TrayEntry<T> {
  _TrayEntry(this.page);

  final TrayPage<T> page;
  final Completer<T?> completer = Completer<T?>();

  void complete(Object? result) {
    if (!completer.isCompleted) {
      completer.complete(result as T?);
    }
  }
}

class TrayPageTransition {
  const TrayPageTransition({
    required this.id,
    required this.outgoing,
    required this.incoming,
    required this.isPush,
  });

  final int id;
  final TrayPage<dynamic> outgoing;
  final TrayPage<dynamic> incoming;
  final bool isPush;
}
