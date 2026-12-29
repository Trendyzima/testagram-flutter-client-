import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testagram/core/testagram_theme.dart';

void main() {
  group('TestagramTheme', () {
    test('light theme exposes the canonical Blueski brand tokens', () {
      final theme = TestagramTheme.light();

      expect(theme.brightness, Brightness.light);
      expect(TestagramTheme.blue, const Color(0xFF176FB5));
      expect(TestagramTheme.ink, const Color(0xFF14243B));
      expect(theme.colorScheme.primary, TestagramTheme.blue);
      expect(theme.scaffoldBackgroundColor, TestagramTheme.lightBackground);
      expect(theme.cardTheme.shape, isA<RoundedRectangleBorder>());
      expect(TestagramTheme.lightBackground, const Color(0xFFF3F6FB));
      expect(TestagramTheme.lightBorder, const Color(0xFFE3EAF3));
    });

    test('dark theme preserves brand contrast and dark surfaces', () {
      final theme = TestagramTheme.dark();

      expect(theme.brightness, Brightness.dark);
      expect(theme.textTheme.bodyMedium?.color, const Color(0xFFEDF4FF));
      expect(theme.textTheme.bodySmall?.color, const Color(0xFFA8B9CF));
      expect(TestagramTheme.darkBackground, const Color(0xFF0B1422));
      expect(TestagramTheme.darkSurface, const Color(0xFF121F31));
      expect(TestagramTheme.blueDark, const Color(0xFF75BFFF));
      expect(theme.colorScheme.primary, TestagramTheme.blueDark);
      expect(theme.scaffoldBackgroundColor, TestagramTheme.darkBackground);
      expect(theme.colorScheme.surface, TestagramTheme.darkSurface);
      expect(TestagramTheme.darkRaised, const Color(0xFF192A40));
      expect(TestagramTheme.darkBorder, const Color(0xFF2A3D56));
      expect(TestagramTheme.aquaDark, const Color(0xFF69D3AD));
    });

    test('shared overlays, navigation and selection follow the active theme', () {
      final light = TestagramTheme.light();
      final dark = TestagramTheme.dark();

      expect(light.textSelectionTheme.cursorColor, TestagramTheme.blue);
      expect(dark.textSelectionTheme.cursorColor, TestagramTheme.blueDark);
      expect(light.dividerTheme.color, TestagramTheme.lightBorder);
      expect(dark.dividerTheme.color, TestagramTheme.darkBorder);
      expect(light.dialogTheme.backgroundColor, TestagramTheme.lightSurface);
      expect(dark.dialogTheme.backgroundColor, TestagramTheme.darkSurface);
      expect(light.popupMenuTheme.color, TestagramTheme.lightSurface);
      expect(dark.popupMenuTheme.color, TestagramTheme.darkSurface);
      expect(light.bottomNavigationBarTheme.backgroundColor, TestagramTheme.lightSurface);
      expect(dark.bottomNavigationBarTheme.backgroundColor, TestagramTheme.darkSurface);
    });

    test('shared design dimensions remain consistent', () {
      expect(TestagramTheme.contentMaxWidth, 1180);
      expect(TestagramTheme.cardRadius, 20);
      expect(TestagramTheme.controlRadius, 13);
    });
  });
}
