/// A policy document returned by Main's published legal-document API.
class AuthLegalDocument {
  const AuthLegalDocument({required this.slug, required this.title, required this.effectiveDate, required this.version, required this.contentHtml});
  final String slug;
  final String title;
  final String effectiveDate;
  final String version;
  final String contentHtml;

  factory AuthLegalDocument.fromJson(Map<String, dynamic> json) => AuthLegalDocument(
    slug: (json['slug'] ?? '').toString(),
    title: (json['title'] ?? '').toString(),
    effectiveDate: (json['effectiveDate'] ?? '').toString(),
    version: (json['version'] ?? '').toString(),
    contentHtml: (json['contentHtml'] ?? '').toString(),
  );

  /// Native reading view: strips server-published markup without executing it.
  String get readableText {
    var value = contentHtml
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<li\b[^>]*>', caseSensitive: false), '• ')
        .replaceAll(RegExp(r'</(p|h[1-6]|li|div|section|tr)>', caseSensitive: false), '\n\n')
        .replaceAll(RegExp(r'<[^>]*>'), '');
    const entities = <String, String>{'&nbsp;': ' ', '&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"', '&#39;': "'", '&apos;': "'"};
    for (final entry in entities.entries) { value = value.replaceAll(entry.key, entry.value); }
    return value.replaceAll(RegExp(r'[ \t]+\n'), '\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }
}

class AuthLegalDocuments {
  static const termsSlug = 'terms';
  static const privacySlug = 'privacy';
  static const termsUrl = 'https://blueski.top/terms/';
  static const privacyUrl = 'https://blueski.top/privacy/';
}
