import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testagram/core/testagram_theme.dart';

void main() {
  group('TestagramTheme', () {
    test('light theme exposes the canonical Testagram brand tokens', () {
      final theme = TestagramTheme.light();

      expect(theme.brightness, Brightness.light);
      expect(TestagramTheme.blue, const Color(0xFF4968ED));
      expect(TestagramTheme.ink, const Color(0xFF18243A));
      expect(theme.colorScheme.primary, TestagramTheme.blue);
      expect(theme.scaffoldBackgroundColor, TestagramTheme.lightBackground);
      expect(theme.cardTheme.shape, isA<RoundedRectangleBorder>());
    });

    test('dark theme preserves brand contrast and dark surfaces', () {
      final theme = TestagramTheme.dark();

      expect(theme.brightness, Brightness.dark);
      expect(TestagramTheme.darkBackground, const Color(0xFF0C1321));
      expect(TestagramTheme.darkSurface, const Color(0xFF141E30));
      expect(theme.textTheme.bodyMedium?.color, const Color(0xFFEDF2FF));
      expect(theme.textTheme.bodySmall?.color, const Color(0xFFA2AFC6));
      expect(TestagramTheme.blueDark, const Color(0xFF91A8FF));
      expect(theme.colorScheme.primary, TestagramTheme.blueDark);
      expect(theme.scaffoldBackgroundColor, TestagramTheme.darkBackground);
      expect(theme.colorScheme.surface, TestagramTheme.darkSurface);
    });

    test('shared design dimensions remain consistent', () {
      expect(TestagramTheme.contentMaxWidth, 1180);
      expect(TestagramTheme.cardRadius, 22);
      expect(TestagramTheme.controlRadius, 13);
    });
  });
}
