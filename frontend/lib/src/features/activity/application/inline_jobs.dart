import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'inline_jobs.g.dart';

/// Activity job ids that a visible screen is currently drawing inline .
///
/// The shell hides these jobs from the job pill and its count until the user
/// leaves the screen that started them.
@Riverpod(keepAlive: true)
class InlineActivityJobIds extends _$InlineActivityJobIds {
  final Map<Object, Set<String>> _byOwner = <Object, Set<String>>{};

  @override
  Set<String> build() => const <String>{};

  void register(Object owner, Iterable<String> ids) {
    final next = ids.where((id) => id.isNotEmpty).toSet();
    final previous = _byOwner[owner];
    if (previous != null && setEquals(previous, next)) return;
    if (next.isEmpty) {
      _byOwner.remove(owner);
    } else {
      _byOwner[owner] = next;
    }
    _publish();
  }

  void unregister(Object owner) {
    if (_byOwner.remove(owner) == null) return;
    _publish();
  }

  void _publish() {
    final union = <String>{for (final ids in _byOwner.values) ...ids};
    if (setEquals(state, union)) return;
    state = Set<String>.unmodifiable(union);
  }
}

/// Marks the tab body whose tab is currently selected in the shell.
class InlineJobVisibility extends InheritedWidget {
  const InlineJobVisibility({
    super.key,
    required this.visible,
    required super.child,
  });

  final bool visible;

  static bool of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<InlineJobVisibility>();
    return scope?.visible ?? true;
  }

  @override
  bool updateShouldNotify(InlineJobVisibility oldWidget) =>
      visible != oldWidget.visible;
}

/// Registers [jobIds] as inline jobs while this subtree is on screen: its tab
/// is selected and its route is current. Leaving the tab or pushing another
/// route unregisters them, so the pill appears after the user leaves.
class InlineJobRegistration extends ConsumerStatefulWidget {
  const InlineJobRegistration({
    super.key,
    required this.jobIds,
    required this.child,
  });

  final Iterable<String> jobIds;
  final Widget child;

  @override
  ConsumerState<InlineJobRegistration> createState() =>
      _InlineJobRegistrationState();
}

class _InlineJobRegistrationState extends ConsumerState<InlineJobRegistration> {
  final Object _token = Object();
  late final InlineActivityJobIds _notifier;
  Set<String> _desired = const <String>{};
  bool _disposed = false;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    _notifier = ref.read(inlineActivityJobIdsProvider.notifier);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant InlineJobRegistration oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final routeVisible = ModalRoute.of(context)?.isCurrent ?? true;
    final tabVisible = InlineJobVisibility.of(context);
    final next = routeVisible && tabVisible
        ? widget.jobIds.where((id) => id.isNotEmpty).toSet()
        : const <String>{};
    if (setEquals(_desired, next)) return;
    _desired = next;
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (_disposed) return;
      _apply();
    });
  }

  void _apply() {
    if (_desired.isEmpty) {
      _notifier.unregister(_token);
    } else {
      _notifier.register(_token, _desired);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    final notifier = _notifier;
    final token = _token;
    scheduleMicrotask(() {
      try {
        notifier.unregister(token);
      } on Object {
        // The provider container is already gone.
      }
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
