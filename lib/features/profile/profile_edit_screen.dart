import 'package:material_ui/material_ui.dart';

import '../../core/backend_api.dart';
import 'profile_social_link.dart';

class ProfileEditScreen extends StatefulWidget {
  const ProfileEditScreen({
    super.key,
    required this.api,
    required this.profile,
  });

  final BackendApi api;
  final Map<String, dynamic> profile;

  @override
  State<ProfileEditScreen> createState() => _ProfileEditScreenState();
}

class _ProfileEditScreenState extends State<ProfileEditScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _username;
  late final TextEditingController _displayName;
  late final TextEditingController _bio;
  late final TextEditingController _website;
  late final TextEditingController _location;
  late final TextEditingController _headline;
  late final TextEditingController _pronouns;
  late final TextEditingController _category;
  late final TextEditingController _x;
  late final TextEditingController _mastodon;
  late final TextEditingController _bluesky;
  late final TextEditingController _instagram;
  late final TextEditingController _linkedin;
  late final TextEditingController _facebook;
  late final List<TextEditingController> _fieldLabels;
  late final List<TextEditingController> _fieldValues;

  String? _avatarMediaAssetId;
  String? _coverMediaAssetId;
  String? _selectedAvatarUrl;
  String? _selectedCoverUrl;
  bool _clearAvatar = false;
  bool _clearCover = false;
  bool _loadingMedia = false;
  List<Map<String, dynamic>>? _ownedImageAssets;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final links = widget.profile['social_links'] is Map
        ? Map<String, dynamic>.from(widget.profile['social_links'] as Map)
        : <String, dynamic>{};
    _displayName = TextEditingController(text: _value('display_name'));
    _username = TextEditingController(text: _value('username'));
    _bio = TextEditingController(text: _value('bio'));
    _website = TextEditingController(text: _value('website'));
    _location = TextEditingController(text: _value('location'));
    _headline = TextEditingController(text: _value('headline'));
    _pronouns = TextEditingController(text: _value('pronouns'));
    _category = TextEditingController(text: _value('profile_category'));
    _x = TextEditingController(text: (links['x'] ?? links['twitter'] ?? '').toString());
    _mastodon = TextEditingController(text: (links['mastodon'] ?? '').toString());
    _bluesky = TextEditingController(text: (links['bluesky'] ?? '').toString());
    _instagram = TextEditingController(text: (links['instagram'] ?? '').toString());
    _linkedin = TextEditingController(text: (links['linkedin'] ?? '').toString());
    _facebook = TextEditingController(text: (links['facebook'] ?? '').toString());
    final facts = widget.profile['profile_fields'] is Map
        ? Map<String, dynamic>.from(widget.profile['profile_fields'] as Map)
        : <String, dynamic>{};
    final entries = facts.entries.take(4).toList();
    _fieldLabels = List.generate(4, (index) => TextEditingController(
      text: index < entries.length ? entries[index].key : '',
    ));
    _fieldValues = List.generate(4, (index) => TextEditingController(
      text: index < entries.length ? entries[index].value.toString() : '',
    ));
  }

  String _value(String key) => (widget.profile[key] ?? '').toString();

  @override
  void dispose() {
    _displayName.dispose();
    _username.dispose();
    _bio.dispose();
    _website.dispose();
    _location.dispose();
    _headline.dispose();
    _pronouns.dispose();
    _category.dispose();
    _x.dispose();
    _mastodon.dispose();
    _bluesky.dispose();
    _instagram.dispose();
    _linkedin.dispose();
    _facebook.dispose();
    for (final controller in [..._fieldLabels, ..._fieldValues]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _selectBloggerImage({required bool cover}) async {
    if (_loadingMedia || _saving) return;
    setState(() => _loadingMedia = true);
    try {
      final cached = _ownedImageAssets;
      final images = cached ?? (() {
        return <Map<String, dynamic>>[];
      })();
      var available = images;
      if (cached == null) {
        final response = await widget.api.getOwnedBloggerMedia();
        final raw = response['media'];
        available = raw is List
            ? raw.whereType<Map>()
                .map((item) => Map<String, dynamic>.from(item))
                .where((item) =>
                    (item['mime_type'] ?? '').toString().toLowerCase().startsWith('image/') &&
                    (item['id'] ?? '').toString().isNotEmpty &&
                    (item['media_url'] ?? '').toString().startsWith('https://'))
                .toList()
            : <Map<String, dynamic>>[];
        _ownedImageAssets = available;
      }
      if (!mounted) return;
      if (available.isEmpty) {
        setState(() => _error = 'No verified Blogger images were found. Upload a photo to one of your connected Blogger blogs first, then retry.');
        return;
      }
      final selected = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(cover ? 'Choose Blogger cover image' : 'Choose Blogger profile photo'),
          content: SizedBox(
            width: 440,
            height: 420,
            child: ListView.separated(
              itemCount: available.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, index) {
                final asset = available[index];
                final url = (asset['media_url'] ?? '').toString();
                return ListTile(
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(
                      url,
                      width: 58,
                      height: 58,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const SizedBox(
                        width: 58,
                        height: 58,
                        child: Icon(Icons.broken_image_outlined),
                      ),
                    ),
                  ),
                  title: Text(
                    (asset['filename'] ?? asset['alt_text'] ?? 'Blogger image').toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${asset['blog_id'] ?? ''} · ${asset['mime_type'] ?? 'image'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.of(dialogContext).pop(asset),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
          ],
        ),
      );
      if (selected == null || !mounted) return;
      setState(() {
        if (cover) {
          _coverMediaAssetId = selected['id'].toString();
          _selectedCoverUrl = selected['media_url'].toString();
          _clearCover = false;
        } else {
          _avatarMediaAssetId = selected['id'].toString();
          _selectedAvatarUrl = selected['media_url'].toString();
          _clearAvatar = false;
        }
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loadingMedia = false);
    }
  }

  void _clearProfileImage({required bool cover}) {
    setState(() {
      if (cover) {
        _coverMediaAssetId = null;
        _selectedCoverUrl = null;
        _clearCover = true;
      } else {
        _avatarMediaAssetId = null;
        _selectedAvatarUrl = null;
        _clearAvatar = true;
      }
    });
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final rawLinks = <String, String>{
        'x': _x.text.trim(),
        'mastodon': _mastodon.text.trim(),
        'bluesky': _bluesky.text.trim(),
        'instagram': _instagram.text.trim(),
        'linkedin': _linkedin.text.trim(),
        'facebook': _facebook.text.trim(),
      };
      final socialLinks = <String, String>{};
      for (final entry in rawLinks.entries) {
        if (entry.value.isEmpty) continue;
        final uri = socialProfileUri(entry.key, entry.value);
        if (uri == null) {
          throw BackendApiException('Enter a valid HTTPS ${entry.key} profile URL or handle.');
        }
        socialLinks[entry.key] = uri.toString();
      }
      final profileFields = <String, String>{
        for (var i = 0; i < _fieldLabels.length; i++)
          if (_fieldLabels[i].text.trim().isNotEmpty &&
              _fieldValues[i].text.trim().isNotEmpty)
            _fieldLabels[i].text.trim(): _fieldValues[i].text.trim(),
      };
      final response = await widget.api.updateMemberProfile(
        username: _username.text.trim(),
        displayName: _displayName.text.trim(),
        bloggerProfileUrl: _value('profile_url'),
        bio: _bio.text.trim(),
        website: _website.text.trim(),
        location: _location.text.trim(),
        avatarMediaAssetId: _avatarMediaAssetId,
        coverMediaAssetId: _coverMediaAssetId,
        clearAvatar: _clearAvatar,
        clearCover: _clearCover,
        socialLinks: socialLinks,
        headline: _headline.text.trim(),
        pronouns: _pronouns.text.trim(),
        profileCategory: _category.text.trim(),
        profileFields: profileFields,
      );
      final data = Map<String, dynamic>.from(response)
        ..['display_name'] = response['displayName'] ?? _displayName.text.trim()
        ..['username'] = response['username'] ?? _username.text.trim()
        ..['profile_url'] = response['profileUrl'] ?? _value('profile_url')
        ..['avatar_url'] = response['avatarUrl'] ?? _selectedAvatarUrl ?? _value('avatar_url')
        ..['cover_url'] = response['coverUrl'] ?? _selectedCoverUrl ?? _value('cover_url')
        ..['profile_category'] = response['profileCategory'] ?? _category.text.trim()
        ..['profile_fields'] = response['profileFields'] ?? profileFields
        ..['social_links'] = response['socialLinks'] ?? socialLinks;
      if (mounted) Navigator.of(context).pop(data);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _imagePreview({
    required bool cover,
    required String url,
  }) {
    final fallback = cover
        ? Container(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: const Center(child: Icon(Icons.landscape_rounded, size: 36)),
          )
        : CircleAvatar(
            radius: 38,
            child: Text(
              _displayName.text.isEmpty ? '?' : _displayName.text[0].toUpperCase(),
            ),
          );
    if (url.startsWith('https://') || url.startsWith('http://')) {
      return Image.network(
        url,
        fit: BoxFit.cover,
        width: double.infinity,
        errorBuilder: (_, __, ___) => fallback,
      );
    }
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final coverUrl = _clearCover ? '' : (_selectedCoverUrl ?? _value('cover_url'));
    final avatarUrl = _clearAvatar ? '' : (_selectedAvatarUrl ?? _value('avatar_url'));
    return Scaffold(
      appBar: AppBar(title: const Text('Edit profile')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                height: 150,
                child: _imagePreview(cover: true, url: coverUrl),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _saving || _loadingMedia ? null : () => _selectBloggerImage(cover: true),
                icon: const Icon(Icons.photo_camera_back_outlined),
                label: const Text('Change cover'),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _saving || _loadingMedia ? null : () => _clearProfileImage(cover: true),
                child: const Text('Remove cover'),
              ),
            ),
            Row(
              children: [
                ClipOval(
                  child: SizedBox(
                    width: 80,
                    height: 80,
                    child: _imagePreview(cover: false, url: avatarUrl),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Profile photo', style: theme.textTheme.titleMedium),
                      Text('Use a clear square image.', style: theme.textTheme.bodySmall),
                      TextButton.icon(
                        onPressed: _saving || _loadingMedia ? null : () => _selectBloggerImage(cover: false),
                        icon: const Icon(Icons.photo_camera_outlined),
                        label: const Text('Change photo'),
                      ),
                      TextButton(
                        onPressed: _saving || _loadingMedia ? null : () => _clearProfileImage(cover: false),
                        child: const Text('Remove photo'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            TextFormField(
              controller: _displayName,
              maxLength: 80,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Display name'),
              validator: (value) => (value ?? '').trim().isEmpty ? 'Enter a display name.' : null,
            ),
            TextFormField(
              controller: _username,
              maxLength: 24,
              decoration: const InputDecoration(
                labelText: 'Testagram username',
                prefixText: '@',
              ),
              validator: (value) {
                final handle = (value ?? '').trim().replaceFirst(RegExp(r'^@'), '');
                return RegExp(r'^[A-Za-z0-9_]{3,24}            const SizedBox(height: 12),
            TextFormField(
              controller: _headline,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'Headline',
                hintText: 'What you do or what you are known for',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _pronouns,
              maxLength: 40,
              decoration: const InputDecoration(
                labelText: 'Pronouns (optional)',
                hintText: 'e.g. they/them',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _category,
              maxLength: 40,
              decoration: const InputDecoration(
                labelText: 'Profile category',
                hintText: 'e.g. Creator, Artist, Business',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _bio,
              maxLength: 500,
              minLines: 3,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: 'Bio',
                hintText: 'Tell people a little about yourself',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _location,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'Location',
                prefixIcon: Icon(Icons.location_on_outlined),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _website,
              maxLength: 2048,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Website',
                hintText: 'https://example.com',
                prefixIcon: Icon(Icons.link_rounded),
              ),
              validator: (value) {
                final text = (value ?? '').trim();
                if (text.isEmpty) return null;
                final uri = Uri.tryParse(text);
                if (uri == null || !uri.hasAuthority ||
                    (uri.scheme != 'https' && uri.scheme != 'http')) {
                  return 'Use a valid http:// or https:// address.';
                }
                return null;
              },
            ),
            const SizedBox(height: 20),
            Text('Profile details', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            for (var i = 0; i < 4; i++) ...[
              Row(
                children: [
                  Expanded(child: TextFormField(
                    controller: _fieldLabels[i],
                    maxLength: 32,
                    decoration: InputDecoration(labelText: 'Detail ${i + 1} label'),
                  )),
                  const SizedBox(width: 8),
                  Expanded(child: TextFormField(
                    controller: _fieldValues[i],
                    maxLength: 120,
                    decoration: InputDecoration(labelText: 'Detail ${i + 1} value'),
                  )),
                ],
              ),
            ],
            const SizedBox(height: 16),
            Text('Social links', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            TextFormField(
              controller: _x,
              maxLength: 256,
              decoration: const InputDecoration(
                labelText: 'X username or profile URL',
                prefixIcon: Icon(Icons.alternate_email_rounded),
              ),
            ),
            TextFormField(
              controller: _mastodon,
              maxLength: 256,
              decoration: const InputDecoration(
                labelText: 'Mastodon profile URL',
                hintText: '@user@mastodon.social',
                prefixIcon: Icon(Icons.alternate_email_rounded),
              ),
            ),
            TextFormField(
              controller: _bluesky,
              maxLength: 256,
              decoration: const InputDecoration(
                labelText: 'Bluesky handle or profile URL',
                prefixIcon: Icon(Icons.cloud_outlined),
              ),
            ),
            TextFormField(
              controller: _instagram,
              maxLength: 256,
              decoration: const InputDecoration(
                labelText: 'Instagram username or URL',
                prefixIcon: Icon(Icons.camera_alt_outlined),
              ),
            ),
            TextFormField(
              controller: _linkedin,
              maxLength: 256,
              decoration: const InputDecoration(
                labelText: 'LinkedIn profile URL',
                prefixIcon: Icon(Icons.work_outline_rounded),
              ),
            ),
            TextFormField(
              controller: _facebook,
              maxLength: 256,
              decoration: const InputDecoration(
                labelText: 'Facebook profile URL',
                prefixIcon: Icon(Icons.facebook),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.check_rounded),
              label: Text(_saving ? 'Saving profile…' : 'Save profile'),
            ),
          ],
        ),
      ),
    );
  }
}
).hasMatch(handle)
                    ? null
                    : 'Use 3–24 letters, numbers or underscores.';
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _headline,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'Headline',
                hintText: 'What you do or what you are known for',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _pronouns,
              maxLength: 40,
              decoration: const InputDecoration(
                labelText: 'Pronouns (optional)',
                hintText: 'e.g. they/them',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _category,
              maxLength: 40,
              decoration: const InputDecoration(
                labelText: 'Profile category',
                hintText: 'e.g. Creator, Artist, Business',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _bio,
              maxLength: 500,
              minLines: 3,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: 'Bio',
                hintText: 'Tell people a little about yourself',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _location,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'Location',
                prefixIcon: Icon(Icons.location_on_outlined),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _website,
              maxLength: 2048,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Website',
                hintText: 'https://example.com',
                prefixIcon: Icon(Icons.link_rounded),
              ),
              validator: (value) {
                final text = (value ?? '').trim();
                if (text.isEmpty) return null;
                final uri = Uri.tryParse(text);
                if (uri == null || !uri.hasAuthority ||
                    (uri.scheme != 'https' && uri.scheme != 'http')) {
                  return 'Use a valid http:// or https:// address.';
                }
                return null;
              },
            ),
            const SizedBox(height: 20),
            Text('Profile details', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            for (var i = 0; i < 4; i++) ...[
              Row(
                children: [
                  Expanded(child: TextFormField(
                    controller: _fieldLabels[i],
                    maxLength: 32,
                    decoration: InputDecoration(labelText: 'Detail ${i + 1} label'),
                  )),
                  const SizedBox(width: 8),
                  Expanded(child: TextFormField(
                    controller: _fieldValues[i],
                    maxLength: 120,
                    decoration: InputDecoration(labelText: 'Detail ${i + 1} value'),
                  )),
                ],
              ),
            ],
            const SizedBox(height: 16),
            Text('Social links', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            TextFormField(
              controller: _x,
              maxLength: 256,
              decoration: const InputDecoration(
                labelText: 'X username or profile URL',
                prefixIcon: Icon(Icons.alternate_email_rounded),
              ),
            ),
            TextFormField(
              controller: _mastodon,
              maxLength: 256,
              decoration: const InputDecoration(
                labelText: 'Mastodon profile URL',
                hintText: '@user@mastodon.social',
                prefixIcon: Icon(Icons.alternate_email_rounded),
              ),
            ),
            TextFormField(
              controller: _bluesky,
              maxLength: 256,
              decoration: const InputDecoration(
                labelText: 'Bluesky handle or profile URL',
                prefixIcon: Icon(Icons.cloud_outlined),
              ),
            ),
            TextFormField(
              controller: _instagram,
              maxLength: 256,
              decoration: const InputDecoration(
                labelText: 'Instagram username or URL',
                prefixIcon: Icon(Icons.camera_alt_outlined),
              ),
            ),
            TextFormField(
              controller: _linkedin,
              maxLength: 256,
              decoration: const InputDecoration(
                labelText: 'LinkedIn profile URL',
                prefixIcon: Icon(Icons.work_outline_rounded),
              ),
            ),
            TextFormField(
              controller: _facebook,
              maxLength: 256,
              decoration: const InputDecoration(
                labelText: 'Facebook profile URL',
                prefixIcon: Icon(Icons.facebook),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.check_rounded),
              label: Text(_saving ? 'Saving profile…' : 'Save profile'),
            ),
          ],
        ),
      ),
    );
  }
}
