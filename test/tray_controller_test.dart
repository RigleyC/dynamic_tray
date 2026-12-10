import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:dynamic_tray/dynamic_tray.dart';

void main() {
  TrayPage<T> page<T>(String label) {
    return TrayPage<T>(builder: (_) => Text(label));
  }

  test('push returns a future completed by pop', () async {
    final controller = TrayController(initialPage: page('root'));

    final resultFuture = controller.push<String>(page('child'));
    controller.completePageTransition(controller.transition!.id);

    expect(controller.canPop, isTrue);

    controller.pop('selected');
    // The result is delivered once the page has settled, like Navigator.
    controller.completePageTransition(controller.transition!.id);

    expect(await resultFuture, 'selected');
    expect(controller.canPop, isFalse);
  });

  test('pop on the root dismisses the tray without a navigator', () {
    final controller = TrayController(initialPage: page('root'));

    expect(controller.pop(), isTrue);
    expect(controller.canPop, isFalse);
  });

  test('push and pop expose an outgoing/incoming page transition', () {
    final root = page<void>('root');
    final child = page<void>('child');
    final controller = TrayController(initialPage: root);

    controller.push<void>(child);

    final pushTransition = controller.transition;
    expect(pushTransition, isNotNull);
    expect(pushTransition!.outgoing, same(root));
    expect(pushTransition.incoming, same(child));
    expect(pushTransition.isPush, isTrue);

    controller.completePageTransition(pushTransition.id);
    expect(controller.transition, isNull);

    controller.pop<void>();

    final popTransition = controller.transition;
    expect(popTransition, isNotNull);
    expect(popTransition!.outgoing, same(child));
    expect(popTransition.incoming, same(root));
    expect(popTransition.isPush, isFalse);
  });

  test('interrupts an active transition immediately', () async {
    final root = page<void>('root');
    final first = page<String>('first');
    final second = page<void>('second');
    final controller = TrayController(initialPage: root);

    final firstResult = controller.push<String>(first);
    expect(controller.currentPage, same(first));

    // Popping before the push settles immediately starts the back transition.
    controller.pop('early');
    expect(controller.currentPage, same(root));
    expect(controller.transition?.outgoing, same(first));
    expect(controller.transition?.incoming, same(root));
    expect(controller.transition?.isPush, isFalse);

    // Pushing another page before the pop settles completes the pop result
    // and starts the new forward transition right away.
    controller.push<void>(second);
    expect(await firstResult, 'early');
    expect(controller.currentPage, same(second));
    expect(controller.transition?.outgoing, same(root));
    expect(controller.transition?.incoming, same(second));
    expect(controller.transition?.isPush, isTrue);
  });

  test('serializes and restores a page stack through stable IDs', () {
    TrayPage<dynamic> restorePage(String id, Object? arguments) {
      return TrayPage<dynamic>(
        restorationId: id,
        restorationArguments: arguments,
        builder: (_) => Text('$id:$arguments'),
      );
    }

    final controller = TrayController(
      initialPage: restorePage('root', 1),
      pageRestorer: restorePage,
    );
    controller.push<void>(restorePage('child', <String, Object?>{'id': 2}));

    expect(controller.restorationSnapshot, [
      {'id': 'root', 'arguments': 1},
      {
        'id': 'child',
        'arguments': <String, Object?>{'id': 2},
      },
    ]);

    controller.restoreFromSnapshot([
      {'id': 'root', 'arguments': 10, 'presentation': 'content'},
      {'id': 'details', 'arguments': 'wallet', 'presentation': 'fullscreen'},
    ]);

    expect(controller.pages, hasLength(2));
    expect(controller.currentPage.restorationId, 'details');
    expect(controller.currentPage.restorationArguments, 'wallet');
  });

  test('requires restoration IDs when a page restorer is configured', () {
    final root = TrayPage<void>(builder: (_) => const SizedBox.shrink());

    expect(
      () => TrayController(initialPage: root, pageRestorer: (_, _) => root),
      throwsArgumentError,
    );
  });
}
