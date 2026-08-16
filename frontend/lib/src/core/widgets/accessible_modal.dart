import 'package:flutter/material.dart';

/// Removes an inactive page from pointer, focus, and semantics traversal while
/// a custom full-screen modal is visible.
class ModalBackground extends StatelessWidget {
  const ModalBackground({
    super.key,
    required this.modalActive,
    required this.child,
  });

  final bool modalActive;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: modalActive,
      child: ExcludeFocus(
        excluding: modalActive,
        child: ExcludeSemantics(excluding: modalActive, child: child),
      ),
    );
  }
}

/// Gives a custom overlay the same route, focus, and safe-area semantics as a
/// dialog route. Pair it with [ModalBackground] for a complete modal boundary.
class AccessibleModal extends StatelessWidget {
  const AccessibleModal({super.key, required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return BlockSemantics(
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: label,
        namesRoute: true,
        scopesRoute: true,
        child: FocusTraversalGroup(
          child: FocusScope(autofocus: true, child: SafeArea(child: child)),
        ),
      ),
    );
  }
}

/// Announces meaningful progress changes without causing visible duplication.
class AccessibleStatus extends StatelessWidget {
  const AccessibleStatus({
    super.key,
    required this.message,
    required this.child,
  });

  final String message;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      explicitChildNodes: true,
      liveRegion: true,
      label: message,
      child: child,
    );
  }
}
