import 'package:material_ui/material_ui.dart';

import '../../core/backend_api.dart';
import '../../core/widgets/testagram_app_bar.dart';
import '../../core/widgets/testagram_brand_mark.dart';
import '../profile/profile_screen.dart';
import '../federation/federation_settings_screen.dart';
import 'email_notification_settings_screen.dart';
import 'legal_document_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.api,
    required this.themeMode,
    required this.onThemeModeChanged,
    required this.onSignOut,
  });

  final BackendApi api;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final Future<void> Function() onSignOut;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const TestagramAppBar(title: 'Settings'),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: Theme.of(context).colorScheme.primaryContainer.withValues(
                  alpha: Theme.of(context).brightness == Brightness.dark ? 0.34 : 0.62,
                ),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const TestagramBrandMark(size: 52, radius: 14),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Make Testagram yours',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'A social space shaped around your voice, your people and your preferences.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),
          Text('Appearance', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Card(
            child: RadioGroup<ThemeMode>(
              groupValue: themeMode,
              onChanged: (next) {
                if (next != null) onThemeModeChanged(next);
              },
              child: const Column(
                children: [
                  _ThemeChoice(title: 'Use device settings', value: ThemeMode.system),
                  Divider(height: 1),
                  _ThemeChoice(title: 'Light', value: ThemeMode.light),
                  Divider(height: 1),
                  _ThemeChoice(title: 'Dark', value: ThemeMode.dark),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text('Your account', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.person_outline_rounded),
              title: const Text('My profile'),
              subtitle: const Text('View your public profile, posts and connections.'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ProfileScreen.currentUser(api: api),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.hub_rounded),
              title: const Text('Fediverse'),
              subtitle: const Text('Manage discovery on Mastodon and compatible social servers.'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => FederationSettingsScreen(api: api),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.mark_email_unread_outlined),
              title: const Text('Email notifications'),
              subtitle: const Text('Choose whether Testagram can email you about follows and new posts.'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => EmailNotificationSettingsScreen(api: api),
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text('Policies & transparency', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.description_outlined),
                  title: const Text('Terms of Service'),
                  subtitle: const Text('Read the currently published Testagram terms.'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => const LegalDocumentScreen(slug: 'terms'),
                  )),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.privacy_tip_outlined),
                  title: const Text('Privacy Policy'),
                  subtitle: const Text('Read the current privacy and data-handling policy.'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => const LegalDocumentScreen(slug: 'privacy'),
                  )),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.perm_media_outlined),
                  title: const Text('Blogger Media Policy'),
                  subtitle: const Text('Read the rules for Blogger-connected content and media.'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => const LegalDocumentScreen(slug: 'blogger-media-policy'),
                  )),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.logout_rounded),
              title: const Text('Sign out'),
              subtitle: const Text('End this Testagram session on this device.'),
              onTap: () async {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: const Text('Sign out?'),
                    content: const Text('You can sign in again at any time.'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialogContext, false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(dialogContext, true),
                        child: const Text('Sign out'),
                      ),
                    ],
                  ),
                );
                if (confirmed == true) await onSignOut();
              },
            ),
          ),

        ],
      ),
    );
  }
}

class _ThemeChoice extends StatelessWidget {
  const _ThemeChoice({required this.title, required this.value});

  final String title;
  final ThemeMode value;

  @override
  Widget build(BuildContext context) {
    return RadioListTile<ThemeMode>(
      title: Text(title),
      value: value,
    );
  }
}
