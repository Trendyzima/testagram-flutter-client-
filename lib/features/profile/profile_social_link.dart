import 'package:flutter/foundation.dart';

/// Converts supported social profile handles and URLs into safe HTTPS links.
/// Unknown hosts and non-HTTPS schemes are deliberately rejected.
Uri? socialProfileUri(String network, String rawValue) {
  final value = rawValue.trim();
  if (value.isEmpty || value.length > 256) return null;

  final parsed = Uri.tryParse(value);
  if (parsed != null && parsed.hasScheme) {
    if (parsed.scheme != 'https' ||
        !parsed.hasAuthority ||
        parsed.userInfo.isNotEmpty ||
        parsed.host.isEmpty) {
      return null;
    }
    final host = parsed.host.toLowerCase();
    final allowed = switch (network) {
      'x' || 'twitter' => host == 'x.com' || host.endsWith('.x.com') ||
          host == 'twitter.com' || host.endsWith('.twitter.com'),
      'mastodon' => true,
      'bluesky' => host == 'bsky.app',
      'instagram' => host == 'instagram.com' || host.endsWith('.instagram.com'),
      'linkedin' => host == 'linkedin.com' || host.endsWith('.linkedin.com'),
      'facebook' => host == 'facebook.com' || host.endsWith('.facebook.com') ||
          host == 'fb.com' || host.endsWith('.fb.com'),
      _ => false,
    };
    return allowed ? parsed : null;
  }

  final handle = value.replaceFirst(RegExp(r'^@'), '');
  if (!RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(handle)) return null;
  return switch (network) {
    'x' || 'twitter' => Uri.https('x.com', '/$handle'),
    'bluesky' => Uri.https('bsky.app', '/profile/$handle'),
    'instagram' => Uri.https('instagram.com', '/$handle'),
    'linkedin' => Uri.https('linkedin.com', '/in/$handle'),
    'facebook' => Uri.https('facebook.com', '/$handle'),
    _ => null,
  };
}

@visibleForTesting
bool isSafeSocialProfileUri(Uri? uri) =>
    uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
