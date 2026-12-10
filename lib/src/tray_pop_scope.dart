import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Marks whether the enclosing tray page is currently the top-most active page.
@internal
class TrayEntryScope extends InheritedWidget {
  const TrayEntryScope({
    super.key,
    required this.isCurrent,
    required super.child,
  });

  final bool isCurrent;

  static bool isCurrentOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<TrayEntryScope>();
    return scope?.isCurrent ?? true;
  }

  @override
  bool updateShouldNotify(covariant TrayEntryScope oldWidget) {
    return isCurrent != oldWidget.isCurrent;
  }
}

/// Blocks the system back gesture and back button while [canPop] is false.
///
/// Place it inside the page it protects, for example around a form with unsaved
/// changes. Only the current page blocks back: pages behind or leaving the
/// stack do not stop the stack from popping.
///
/// [onPopBlocked] runs each time a back press is refused, so the page can ask
/// the user to confirm the discard.
class TrayPopScope extends StatelessWidget {
  const TrayPopScope({
    super.key,
    required this.canPop,
    this.onPopBlocked,
    required this.child,
  });

  final bool canPop;
  final VoidCallback? onPopBlocked;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isCurrent = TrayEntryScope.isCurrentOf(context);
    return PopScope(
      canPop: canPop || !isCurrent,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onPopBlocked?.call();
      },
      child: child,
    );
  }
}
