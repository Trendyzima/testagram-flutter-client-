import 'package:flutter_test/flutter_test.dart';
import 'package:testagram/features/main_blogger/main_blogger_shell.dart';

void main() {
  test('native Blogger onboarding explains actionable Google provider failures', () {
    expect(bloggerAuthorizationDiagnosticCopy('blogger_api_not_enabled'), contains('enable Blogger API v3'));
    expect(bloggerAuthorizationDiagnosticCopy('google_redirect_uri_mismatch'), contains('redirect URI'));
    expect(bloggerAuthorizationDiagnosticCopy('google_oauth_client_configuration'), contains('OAuth client'));
    expect(bloggerAuthorizationDiagnosticCopy('google_oauth_scope_invalid'), contains('Blogger access'));
    expect(bloggerAuthorizationDiagnosticCopy('google_invalid_grant'), contains('Reconnect'));
    expect(bloggerAuthorizationDiagnosticCopy('blogger_scope_or_permission_denied'), contains('Google denied Blogger access'));
    expect(bloggerAuthorizationDiagnosticCopy('blogger_api_quota_exceeded'), contains('temporarily limited'));
    expect(bloggerAuthorizationDiagnosticCopy('provider_network_error'), contains('reach Google or Blogger'));
    expect(bloggerAuthorizationDiagnosticCopy('persistence_error'), contains('preserved'));
    expect(bloggerAuthorizationDiagnosticCopy('crypto_configuration_error'), contains('secure session configuration'));
  });

  test('Blogger setup state does not tell members to recreate an existing blog', () {
    expect(bloggerSetupRequiredTitle(), 'Check your existing Blogger blogs');
    expect(bloggerSetupRequiredDescription(), contains('If you already own a blog'));
    expect(bloggerSetupRequiredDescription(), contains('Only create a blog if you confirm'));
  });

  test('unknown Blogger diagnostics remain safe and actionable', () {
    expect(
      bloggerAuthorizationDiagnosticCopy('unrecognized_provider_detail'),
      'Blogger authorization needs attention. Reconnect Blogger on the Testagram website.',
    );
  });
}
