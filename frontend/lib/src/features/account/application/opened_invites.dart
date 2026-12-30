import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/platform_detection.dart';

part 'opened_invites.g.dart';

/// The invite token of a `<server>/invite/<token>` page address, or null.
String? inviteTokenOf(Uri uri) {
  final segments = uri.pathSegments;
  if (segments.length != 2 || segments.first != 'invite') return null;
  final token = segments.last.trim();
  return token.isEmpty ? null : token;
}

/// The tokens of the invite links that open the app: the page address on the
/// web, a link that Android or iOS hands over on a phone. A raw stream, because
/// the same link can be opened twice.
@riverpod
Raw<Stream<String>> openedInvites(Ref ref) {
  final Stream<Uri> links;
  if (kIsWeb) {
    links = Stream.value(Uri.base);
  } else if (isPhonePlatform()) {
    // `syncter://` links are the answers of sign-ins.
    links = AppLinks().uriLinkStream.where((link) => link.isScheme('https'));
  } else {
    links = const Stream.empty();
  }
  return links.map(inviteTokenOf).where((token) => token != null).cast();
}
