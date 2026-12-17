/// Validates direct public media URLs served by Blogger's canonical CDN.
///
/// Testagram does not operate a media byte proxy or custom CDN. Member-owned
/// Blogger publications retain their original Blogger media URLs in every feed.
class FeedMediaUrl {
  const FeedMediaUrl._();

  static bool _isBloggerCdnHost(String host) {
    final normalized = host.toLowerCase();
    return normalized == 'blogger.googleusercontent.com' ||
        normalized.endsWith('.blogger.googleusercontent.com') ||
        normalized == 'bp.blogspot.com' ||
        normalized.endsWith('.bp.blogspot.com');
  }

  static String? normalize(dynamic value) {
    if (value is! String) return null;
    final raw = value.trim();
    if (raw.isEmpty) return null;

    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.scheme != 'https' ||
        !_isBloggerCdnHost(uri.host) ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        (uri.hasPort && uri.port != 443)) {
      return null;
    }
    return uri.toString();
  }
}
