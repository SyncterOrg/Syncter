import 'package:flutter/widgets.dart';

/// The app's root navigator. Long-running jobs report toasts through its
/// overlay so they appear on whatever screen is open.
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// A context under the root navigator's Overlay (on the app's home route),
/// used to insert toasts and find the root navigator from any provider.
final GlobalKey rootToastAnchorKey = GlobalKey();
