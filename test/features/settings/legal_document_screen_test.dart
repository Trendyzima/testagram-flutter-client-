import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testagram/features/settings/legal_document_screen.dart';

void main() {
  testWidgets('settings policy screen renders the current Main document version and body', (tester) async {
    var requestedSlug = '';
    await tester.pumpWidget(MaterialApp(
      home: LegalDocumentScreen(
        slug: 'blogger-media-policy',
        loader: (slug) async {
          requestedSlug = slug;
          return {
            'slug': slug,
            'title': 'Blogger Media Policy',
            'effectiveDate': '22 December 2026',
            'version': '2026-12-22.1',
            'contentHtml': '<h1>Blogger Media Policy</h1><p>Live Main document content.</p>',
          };
        },
      ),
    ));
    await tester.pumpAndSettle();

    expect(requestedSlug, 'blogger-media-policy');
    expect(find.text('Blogger Media Policy'), findsOneWidget);
    expect(find.textContaining('Version 2026-12-22.1'), findsOneWidget);
    expect(find.textContaining('Live Main document content.'), findsOneWidget);
  });
}
