import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/main_blogger_api.dart';

class ProfileAvatarStudio extends StatefulWidget {
  const ProfileAvatarStudio({
    super.key,
    required this.api,
    required this.user,
    required this.blogs,
    required this.onSaved,
  });

  final MainBloggerApi api;
  final Map<String, dynamic> user;
  final List<Map<String, dynamic>> blogs;
  final Future<void> Function() onSaved;

  @override
  State<ProfileAvatarStudio> createState() => _ProfileAvatarStudioState();
}

class _ProfileAvatarStudioState extends State<ProfileAvatarStudio> {
  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  final ImagePicker _picker = ImagePicker();
  String? _blogId;
  XFile? _file;
  Uint8List? _previewBytes;
  Map<String, dynamic>? _draft;
  Map<String, dynamic>? _verifiedAsset;
  String? _sessionKey;
  bool _busy = false;
  String? _error;
  String? _notice;
  bool _restoreAttempted = false;

  String get _storageKey =>
      'testagram_profile_avatar_draft_${(widget.user['id'] ?? 'unknown').toString()}';

  @override
  void initState() {
    super.initState();
    _blogId = widget.blogs.isEmpty ? null : widget.blogs.first['blog_id']?.toString();
    unawaited(_restorePendingDraft());
  }

  Future<void> _persistDraftState() async {
    final key = _sessionKey;
    if (key == null || key.isEmpty || _blogId == null) return;
    try {
      await _storage.write(
        key: _storageKey,
        value: jsonEncode({
          'blogId': _blogId,
          'postId': (_draft?['postId'] ?? '').toString(),
          'uploadId': (_draft?['uploadId'] ?? '').toString(),
          'provider': (_draft?['provider'] ?? '').toString(),
          'idempotencyKey': key,
        }),
      );
    } catch (_) {
      // Upload remains available if secure storage is temporarily unavailable.
    }
  }

  Future<void> _clearDraftStorage() async {
    try {
      await _storage.delete(key: _storageKey);
    } catch (_) {
      // A stale recovery record is harmless after a confirmed profile save.
    }
  }

  Future<void> _restorePendingDraft() async {
    if (_restoreAttempted || widget.blogs.isEmpty) return;
    _restoreAttempted = true;
    try {
      final raw = await _storage.read(key: _storageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final blogId = (decoded['blogId'] ?? '').toString();
      final key = (decoded['idempotencyKey'] ?? '').toString();
      final postId = (decoded['postId'] ?? '').toString();
      if (blogId.isEmpty || key.isEmpty) return;
      if (widget.blogs.isNotEmpty &&
          !widget.blogs.any((blog) => blog['blog_id']?.toString() == blogId)) {
        return;
      }
      if (!mounted) return;
      setState(() {
        _blogId = blogId;
        _sessionKey = key;
        _draft = {
          'blogId': blogId,
          'postId': postId,
          'uploadId': (decoded['uploadId'] ?? '').toString(),
          'provider': (decoded['provider'] ?? '').toString(),
          'idempotencyKey': key,
          'binaryUploaded': false,
        };
        _notice = postId.isEmpty
            ? 'Recovered a pending Blogger photo draft. Check its status before creating another.'
            : 'Recovered your Blogger photo draft. Reopen it, save the photo if needed, then verify it here.';
      });
    } catch (_) {
      // Secure storage can be temporarily unavailable on first install or during
      // platform restore. The user can still start a fresh verified upload.
    }
  }

  @override
  void didUpdateWidget(covariant ProfileAvatarStudio oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_blogId == null && widget.blogs.isNotEmpty) {
      _blogId = widget.blogs.first['blog_id']?.toString();
    }
    if (oldWidget.blogs.isEmpty && widget.blogs.isNotEmpty && !_restoreAttempted) {
      unawaited(_restorePendingDraft());
    }
  }

  String _mime(XFile file) {
    final supplied = (file.mimeType ?? '').toLowerCase();
    if (supplied.startsWith('image/')) return supplied;
    final name = file.name.toLowerCase();
    if (name.endsWith('.jpg') || name.endsWith('.jpeg')) return 'image/jpeg';
    if (name.endsWith('.png')) return 'image/png';
    if (name.endsWith('.gif')) return 'image/gif';
    if (name.endsWith('.webp')) return 'image/webp';
    if (name.endsWith('.avif')) return 'image/avif';
    return 'application/octet-stream';
  }

  String get _currentAvatar {
    final custom = (widget.user['customAvatarUrl'] ?? '').toString().trim();
    return custom.isNotEmpty
        ? custom
        : (widget.user['avatarUrl'] ?? '').toString();
  }

  bool _validPostId(String value) => value.length >= 5 &&
      value.length <= 30 &&
      value.runes.every((character) => character >= 48 && character <= 57);

  Future<void> _pickPhoto() async {
    try {
      final file = await _picker.pickImage(source: ImageSource.gallery);
      if (file == null) return;
      final mime = _mime(file);
      if (!const {
        'image/jpeg', 'image/png', 'image/gif', 'image/webp', 'image/avif',
      }.contains(mime)) {
        throw const BloggerPublishingException('Choose a JPEG, PNG, GIF, WebP or AVIF photo.');
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || bytes.length > 15 * 1024 * 1024) {
        throw const BloggerPublishingException('Choose a photo smaller than 15 MB.');
      }
      if (!mounted) return;
      await _clearDraftStorage();
      setState(() {
        _file = file;
        _previewBytes = bytes;
        _draft = null;
        _verifiedAsset = null;
        _sessionKey = null;
        _error = null;
        _notice = 'Local preview only. Upload this photo to your own Blogger blog before saving it as your avatar.';
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _prepareDraft() async {
    final file = _file;
    final blogId = _blogId;
    if (file == null || blogId == null || blogId.isEmpty) {
      setState(() => _error = 'Choose a photo and a connected Blogger blog first.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      final key = _sessionKey ??= widget.api.newIdempotencyKey();
      await _persistDraftState();
      final mime = _mime(file);
      final directMail2Blogger = await file.length() <= 3 * 1024 * 1024 &&
          const {'image/jpeg', 'image/png', 'image/gif'}.contains(mime);
      final result = directMail2Blogger
          ? await widget.api.uploadImage(
              blogId: blogId,
              file: file,
              altText: 'Profile photo',
              idempotencyKey: key,
            )
          : await widget.api.prepareBloggerEditorUpload(
              blogId: blogId,
              file: file,
              mediaType: 'image',
              idempotencyKey: key,
            );
      if (!mounted) return;
      final mail2Blogger = result['provider'] == 'blogger-mail2blogger';
      setState(() {
        _draft = {...result, 'idempotencyKey': key};
        _notice = mail2Blogger
            ? 'Image sent through your Gmail-authorized Blogger email route. Blogger storage is not complete until Testagram verifies the exact hosted image; check status before retrying.'
            : (result['postId'] ?? '').toString().isEmpty
                ? 'Blogger is confirming the exact draft. Check its status before retrying.'
                : 'Draft created in your own Blogger blog. Add the selected photo with Insert image, save the draft, then return here to verify it.';
      });
      await _persistDraftState();
      final postId = (result['postId'] ?? '').toString();
      if (!mail2Blogger && _validPostId(postId)) {
        await _openExactDraft(blogId, postId);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openExactDraft(String blogId, String postId) async {
    final uri = Uri.https('www.blogger.com', '/blog/post/edit/$blogId/$postId');
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      setState(() => _error = 'Blogger could not be opened. Open the exact draft in Blogger, then return to verify it.');
    }
  }

  Future<void> _checkDraftStatus() async {
    final key = (_draft?['idempotencyKey'] ?? _sessionKey ?? '').toString();
    if (key.isEmpty) {
      setState(() => _error = 'This Blogger draft has no recovery key. Choose the photo again.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final status = await widget.api.getUploadStatus(key);
      if (!mounted) return;
      final rawMedia = status['media'];
      final media = rawMedia is Map ? Map<String, dynamic>.from(rawMedia) : null;
      final verified = media != null &&
          (media['id'] ?? '').toString().isNotEmpty &&
          (media['blog_id'] ?? '').toString() == _blogId &&
          (media['media_url'] ?? '').toString().startsWith('https://') &&
          (media['mime_type'] ?? '').toString().toLowerCase().startsWith('image/');
      final mail2Blogger = _draft?['provider'] == 'blogger-mail2blogger' || verified;
      setState(() {
        _draft = {...?_draft, ...status, 'provider': mail2Blogger ? 'blogger-mail2blogger' : (_draft?['provider'] ?? 'blogger'), 'idempotencyKey': key};
        if (verified) _verifiedAsset = media;
        _notice = verified
            ? 'Blogger has verified and registered the hosted image. You can now save it as your Testagram profile photo.'
            : mail2Blogger
                ? 'Gmail delivery is not proof of Blogger storage yet. Testagram is still reconciling the exact draft and image; check again later.'
                : (status['postId'] ?? '').toString().isEmpty
                    ? 'Blogger has not confirmed the draft yet. Wait briefly and check again; do not create another draft.'
                    : 'Draft confirmed. Open it in Blogger, insert the photo, save, then verify it here.';
      });
      await _persistDraftState();
      final postId = (status['postId'] ?? '').toString();
      if (!mail2Blogger && _validPostId(postId) && _blogId != null) {
        await _openExactDraft(_blogId!, postId);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyPhoto() async {
    final blogId = _blogId;
    final postId = (_draft?['postId'] ?? '').toString();
    if (blogId == null || !_validPostId(postId)) {
      setState(() => _error = 'The exact Blogger draft is not ready to synchronize yet.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final isMail2Blogger = _draft?['provider'] == 'blogger-mail2blogger';
      final response = isMail2Blogger
          ? await widget.api.getUploadStatus((_draft?['idempotencyKey'] ?? _sessionKey ?? '').toString())
          : await widget.api.syncBloggerDraft(
              blogId: blogId,
              postId: postId,
              status: 'DRAFT',
            );
      final media = response['media'];
      final raw = isMail2Blogger
          ? (media is Map ? [media] : const <dynamic>[])
          : (media is Map ? media['registeredImages'] : null);
      final images = raw is List
          ? raw.whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .where((item) =>
                  (item['mime_type'] ?? '').toString().toLowerCase().startsWith('image/') &&
                  (item['id'] ?? '').toString().isNotEmpty &&
                  (item['media_url'] ?? '').toString().startsWith('https://') &&
                  (item['blog_id'] ?? blogId).toString() == blogId)
              .toList()
          : <Map<String, dynamic>>[];
      if (images.isEmpty) {
        throw const BloggerPublishingException(
          'Blogger has not returned a verified image from this draft. Insert the photo, save the draft and try again.',
        );
      }
      if (!mounted) return;
      setState(() {
        _verifiedAsset = images.first;
        _notice = 'Blogger verified your photo and confirmed it belongs to this connected blog. You can now save it as your Testagram avatar.';
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveAvatar() async {
    final assetId = (_verifiedAsset?['id'] ?? '').toString();
    if (assetId.isEmpty) {
      setState(() => _error = 'Verify the Blogger-hosted photo before saving your avatar.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      await widget.api.updateProfileLink(
        bloggerProfileUrl: (widget.user['profileUrl'] ?? '').toString(),
        username: (widget.user['username'] ?? widget.user['handle'] ?? 'member').toString(),
        bio: (widget.user['bio'] ?? '').toString(),
        website: (widget.user['website'] ?? '').toString(),
        location: (widget.user['location'] ?? '').toString(),
        avatarMediaAssetId: assetId,
      );
      await _clearDraftStorage();
      await widget.onSaved();
      if (!mounted) return;
      setState(() {
        _file = null;
        _previewBytes = null;
        _draft = null;
        _verifiedAsset = null;
        _sessionKey = null;
        _notice = 'Your Blogger-hosted profile photo is now active across Testagram.';
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreConnectedPhoto() async {
    setState(() { _busy = true; _error = null; });
    try {
      await widget.api.updateProfileLink(
        bloggerProfileUrl: (widget.user['profileUrl'] ?? '').toString(),
        username: (widget.user['username'] ?? widget.user['handle'] ?? 'member').toString(),
        bio: (widget.user['bio'] ?? '').toString(),
        website: (widget.user['website'] ?? '').toString(),
        location: (widget.user['location'] ?? '').toString(),
        clearAvatar: true,
      );
      await _clearDraftStorage();
      await widget.onSaved();
      if (!mounted) return;
      setState(() {
        _file = null;
        _previewBytes = null;
        _draft = null;
        _verifiedAsset = null;
        _sessionKey = null;
        _notice = 'Your connected Google profile photo is active again.';
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = _currentAvatar;
    final pendingPostId = (_draft?['postId'] ?? '').toString();
    final initial = (widget.user['displayName'] ?? 'T').toString();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Profile photograph', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            const Text(
              'Use a photo from your phone. Blogger stores the original media; Testagram activates it only after ownership and provider verification.',
            ),
            const SizedBox(height: 14),
            Center(
              child: CircleAvatar(
                radius: 44,
                backgroundImage: _previewBytes != null
                    ? MemoryImage(_previewBytes!)
                    : current.startsWith('https://')
                        ? NetworkImage(current)
                        : null,
                child: _previewBytes == null && !current.startsWith('https://')
                    ? Text(initial.isEmpty ? 'T' : initial.characters.first.toUpperCase())
                    : null,
              ),
            ),
            const SizedBox(height: 10),
            if (_file != null)
              Text(_file!.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (widget.blogs.isNotEmpty)
              DropdownButtonFormField<String>(
                key: ValueKey(_blogId),
                initialValue: _blogId,
                decoration: const InputDecoration(labelText: 'Blogger destination'),
                items: widget.blogs.map((blog) => DropdownMenuItem<String>(
                  value: blog['blog_id']?.toString(),
                  child: Text(
                    (blog['name'] ?? 'Blogger blog').toString(),
                    overflow: TextOverflow.ellipsis,
                  ),
                )).toList(),
                onChanged: _busy || _draft != null
                    ? null
                    : (value) {
                        unawaited(_clearDraftStorage());
                        setState(() {
                          _blogId = value;
                          _verifiedAsset = null;
                          _sessionKey = null;
                        });
                      },
              )
            else
              const Text('Connect a writable Blogger blog before uploading a profile photo.'),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy || _draft != null ? null : _pickPhoto,
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Choose photo'),
                ),
                if (_file != null && _draft == null)
                  FilledButton.tonalIcon(
                    onPressed: _busy || _blogId == null ? null : _prepareDraft,
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: const Text('Upload to Blogger'),
                  ),
                if (_draft != null && pendingPostId.isEmpty)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _checkDraftStatus,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Check draft status'),
                  ),
                if (_draft != null && pendingPostId.isNotEmpty) ...[
                  OutlinedButton.icon(
                    onPressed: _busy || _blogId == null
                        ? null
                        : () => _openExactDraft(_blogId!, pendingPostId),
                    icon: const Icon(Icons.open_in_new_rounded),
                    label: const Text('Open Blogger draft'),
                  ),
                  if (_verifiedAsset == null)
                    FilledButton.tonalIcon(
                      onPressed: _busy ? null : _verifyPhoto,
                      icon: const Icon(Icons.sync_rounded),
                      label: const Text('I saved it in Blogger — verify'),
                    ),
                ],
                if (_verifiedAsset != null)
                  FilledButton.icon(
                    onPressed: _busy ? null : _saveAvatar,
                    icon: const Icon(Icons.verified_user_outlined),
                    label: const Text('Save as profile photo'),
                  ),
                if (widget.user['customAvatarUrl'] != null &&
                    widget.user['customAvatarUrl'].toString().isNotEmpty)
                  TextButton.icon(
                    onPressed: _busy || _draft != null ? null : _restoreConnectedPhoto,
                    icon: const Icon(Icons.restore_rounded),
                    label: const Text('Restore Google photo'),
                  ),
              ],
            ),
            if (_busy) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            if (_notice != null) ...[
              const SizedBox(height: 10),
              Text(_notice!),
            ],
            if (_verifiedAsset != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.verified_rounded, color: Colors.green),
                  const SizedBox(width: 8),
                  Expanded(child: Text('Verified Blogger image · ${(_verifiedAsset!['filename'] ?? 'Profile photo').toString()}')),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
