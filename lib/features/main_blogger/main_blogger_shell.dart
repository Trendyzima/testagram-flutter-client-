import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/main_blogger_api.dart';
import '../video/blogger_video_feed_screen.dart';
import 'profile_avatar_studio.dart';

class MainBloggerShell extends StatefulWidget {
  const MainBloggerShell({
    super.key,
    required this.api,
    required this.onSignOut,
  });

  final MainBloggerApi api;
  final Future<void> Function() onSignOut;

  @override
  State<MainBloggerShell> createState() => _MainBloggerShellState();
}

class _MainBloggerShellState extends State<MainBloggerShell> {
  int _tab = 0;
  Map<String, dynamic> _me = const {};
  List<Map<String, dynamic>> _blogs = const [];
  List<Map<String, dynamic>> _entries = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final values = await Future.wait([
        widget.api.getMe(),
        widget.api.getPublicFeed(maxResults: 40),
      ]);
      final meResponse = values[0];
      final user = meResponse['user'];
      final rawBlogs = meResponse['blogs'];
      final feed = values[1]['feed'];
      final rawEntries = feed is Map ? feed['entry'] : null;
      if (user is! Map || rawBlogs is! List || rawEntries is! List) {
        throw const MainBloggerApiException('Main returned an incomplete account or feed response.');
      }
      if (!mounted) return;
      setState(() {
        _me = Map<String, dynamic>.from(user);
        _blogs = rawBlogs.whereType<Map>()
            .where((value) => const {'ADMIN', 'AUTHOR'}.contains((value['role'] ?? '').toString().toUpperCase()))
            .map((value) => Map<String, dynamic>.from(value)).toList();
        _entries = rawEntries.whereType<Map>().map((value) => Map<String, dynamic>.from(value)).toList();
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _feedPage(),
      BloggerVideoFeedScreen(mainWorkerBaseUri: widget.api.baseUri, isActive: _tab == 1),
      _composePage(),
      _accountPage(),
    ];
    return Scaffold(
      appBar: _tab == 1 ? null : AppBar(
        title: const Text('testagram'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: IndexedStack(index: _tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (value) => setState(() => _tab = value),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Feed'),
          NavigationDestination(icon: Icon(Icons.play_circle_outline_rounded), selectedIcon: Icon(Icons.play_circle_rounded), label: 'Watch'),
          NavigationDestination(icon: Icon(Icons.add_box_outlined), selectedIcon: Icon(Icons.add_box), label: 'Publish'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Account'),
        ],
      ),
    );
  }

  Widget _feedPage() {
    if (_loading && _entries.isEmpty) return const Center(child: CircularProgressIndicator());
    if (_error != null && _entries.isEmpty) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.cloud_off_outlined, size: 42),
          const SizedBox(height: 12),
          Text(_error!, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton(onPressed: _load, child: const Text('Retry')),
        ]),
      ));
    }
    if (_entries.isEmpty) return const Center(child: Text('No public posts yet.'));
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        itemCount: _entries.length,
        itemBuilder: (context, index) => _postCard(_entries[index]),
      ),
    );
  }

  Widget _postCard(Map<String, dynamic> entry) {
    String atom(Map? value) => (value?['\$t'] ?? '').toString();
    final title = atom(entry['title'] is Map ? entry['title'] as Map : null);
    final content = atom(entry['content'] is Map ? entry['content'] as Map : null);
    final authorRows = entry['author'];
    final author = authorRows is List && authorRows.isNotEmpty && authorRows.first is Map
        ? atom((authorRows.first as Map)['name'] is Map ? (authorRows.first as Map)['name'] as Map : null)
        : 'Testagram member';
    final published = atom(entry['published'] is Map ? entry['published'] as Map : null);
    final linkRows = entry['link'];
    final postUrl = linkRows is List
        ? linkRows.whereType<Map>().where((item) => item['rel'] == 'alternate').map((item) => item['href']?.toString() ?? '').firstWhere((value) => value.isNotEmpty, orElse: () => '')
        : '';
    final iframe = RegExp(r"""<iframe\b[^>]*src=["']([^"']+)["']""", caseSensitive: false).firstMatch(content)?.group(1);
    final image = RegExp(r"""<img\b[^>]*src=["']([^"']+)["']""", caseSensitive: false).firstMatch(content)?.group(1);
    final video = RegExp(r"""<video\b[^>]*src=["']([^"']+)["']""", caseSensitive: false).firstMatch(content)?.group(1);
    final plain = content.replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    final postUri = postUrl.isEmpty ? null : Uri.tryParse(postUrl);
    final safePostUrl = postUri != null && postUri.scheme == 'https' ? postUrl : '';
    final iframeUri = iframe == null ? null : Uri.tryParse(iframe);
    final safeIframeUrl = iframeUri != null && iframeUri.scheme == 'https' &&
        (iframeUri.host == 'www.blogger.com' || iframeUri.host == 'www.youtube-nocookie.com') ? iframe : null;
    final isBloggerNativeVideo = iframeUri != null && iframeUri.scheme == 'https' &&
        iframeUri.host == 'www.blogger.com' && iframeUri.path == '/video.g' &&
        (iframeUri.queryParameters['token'] ?? '').length >= 8;
    final videoUri = video == null ? null : Uri.tryParse(video);
    final safeVideo = videoUri != null && videoUri.scheme == 'https' &&
        (videoUri.host == 'blogger.googleusercontent.com' ||
         videoUri.host.endsWith('.blogger.googleusercontent.com') ||
         videoUri.host == 'googlevideo.com' ||
         videoUri.host.endsWith('.googlevideo.com')) ? video : null;
    final imageUri = image == null ? null : Uri.tryParse(image);
    final safeImage = imageUri != null && imageUri.scheme == 'https' &&
        (imageUri.host == 'blogger.googleusercontent.com' ||
         imageUri.host.endsWith('.blogger.googleusercontent.com') ||
         imageUri.host == 'bp.blogspot.com' ||
         imageUri.host.endsWith('.bp.blogspot.com')) ? image : null;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const CircleAvatar(radius: 17, child: Icon(Icons.person, size: 18)),
            const SizedBox(width: 9),
            Expanded(child: Text(author, style: const TextStyle(fontWeight: FontWeight.w700))),
            Text(published.length >= 10 ? published.substring(0, 10) : published,
                style: Theme.of(context).textTheme.labelSmall),
          ]),
          const SizedBox(height: 12),
          if (title.isNotEmpty) Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          if (iframe != null && isBloggerNativeVideo && !kIsWeb) ...[
            const SizedBox(height: 10),
            BloggerNativeVideoPlayer(key: ValueKey(iframe), url: iframe),
          ] else if (safeIframeUrl != null) ...[
            const SizedBox(height: 10),
            _mediaLink(safeIframeUrl, 'Open video'),
          ] else if (safeVideo != null) ...[
            const SizedBox(height: 10),
            _mediaLink(safeVideo, 'Open Blogger video'),
          ] else if (safeImage != null) ...[
            const SizedBox(height: 10),
            ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(safeImage, width: double.infinity, fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox(height: 100, child: Center(child: Icon(Icons.broken_image_outlined))))),
          ],
          if (plain.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(plain.length > 500 ? '${plain.substring(0, 500)}…' : plain),
          ],
          if (safePostUrl.isNotEmpty) Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => launchUrl(Uri.parse(safePostUrl), mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.open_in_new, size: 16),
              label: const Text('Open post'),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _mediaLink(String url, String label) => OutlinedButton.icon(
    onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
    icon: const Icon(Icons.play_circle_outline),
    label: Text(label),
  );

  Widget _composePage() => _MainBloggerComposer(
    blogs: _blogs,
    onRefreshBlogs: _refreshBlogs,
    onPublished: _load,
    api: widget.api,
  );

  Future<void> _refreshBlogs() async {
    await widget.api.refreshConnectedBlogs();
    final response = await widget.api.getMe();
    final raw = response['blogs'];
    if (raw is List && mounted) {
      setState(() => _blogs = raw.whereType<Map>()
          .where((value) => const {'ADMIN', 'AUTHOR'}.contains((value['role'] ?? '').toString().toUpperCase()))
          .map((value) => Map<String, dynamic>.from(value)).toList());
    }
  }

  Future<void> _refreshAccount() async {
    final response = await widget.api.getMe();
    final user = response['user'];
    final rawBlogs = response['blogs'];
    if (!mounted || user is! Map || rawBlogs is! List) return;
    setState(() {
      _me = Map<String, dynamic>.from(user);
      _blogs = rawBlogs.whereType<Map>()
          .where((value) => const {'ADMIN', 'AUTHOR'}.contains((value['role'] ?? '').toString().toUpperCase()))
          .map((value) => Map<String, dynamic>.from(value)).toList();
    });
  }

  Widget _accountPage() {
    final email = (_me['email'] ?? '').toString();
    final name = (_me['displayName'] ?? _me['display_name'] ?? '').toString();
    final customAvatar = (_me['customAvatarUrl'] ?? '').toString().trim();
    final avatar = customAvatar.isNotEmpty
        ? customAvatar
        : (_me['avatarUrl'] ?? '').toString();
    return ListView(padding: const EdgeInsets.all(18), children: [
      Center(child: CircleAvatar(
        radius: 38,
        backgroundImage: avatar.startsWith('https://') ? NetworkImage(avatar) : null,
        child: avatar.startsWith('https://') ? null : Text(name.isNotEmpty ? name.characters.first.toUpperCase() : 'T', style: const TextStyle(fontSize: 24)),
      )),
      const SizedBox(height: 12),
      Text(name.isEmpty ? 'Testagram account' : name, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
      Text(email, textAlign: TextAlign.center),
      const SizedBox(height: 20),
      ProfileAvatarStudio(
        api: widget.api,
        user: _me,
        blogs: _blogs,
        onSaved: _refreshAccount,
      ),
      const SizedBox(height: 20),
      Text('Your connected Blogger blogs', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      if (_blogs.isEmpty) const Text('No writable Blogger blog is connected to this Google account. Connect one on testagram.site, then refresh here.'),
      ..._blogs.map((blog) => ListTile(
        leading: const Icon(Icons.article_outlined),
        title: Text((blog['name'] ?? 'Blogger blog').toString()),
        subtitle: Text((blog['url'] ?? '').toString()),
        trailing: const Icon(Icons.verified_user_outlined),
      )),
      OutlinedButton.icon(
        onPressed: () => launchUrl(Uri.parse('https://testagram.site'), mode: LaunchMode.externalApplication),
        icon: const Icon(Icons.link),
        label: const Text('Connect Blogger on Testagram website'),
      ),
      OutlinedButton.icon(onPressed: _refreshBlogs, icon: const Icon(Icons.sync), label: const Text('Refresh connected blogs')),
      const SizedBox(height: 20),
      FilledButton.tonalIcon(onPressed: widget.onSignOut, icon: const Icon(Icons.logout), label: const Text('Sign out')),
    ]);
  }
}

class _MainBloggerComposer extends StatefulWidget {
  const _MainBloggerComposer({
    required this.blogs,
    required this.api,
    required this.onRefreshBlogs,
    required this.onPublished,
  });
  final List<Map<String, dynamic>> blogs;
  final MainBloggerApi api;
  final Future<void> Function() onRefreshBlogs;
  final Future<void> Function() onPublished;

  @override
  State<_MainBloggerComposer> createState() => _MainBloggerComposerState();
}

class _MainBloggerComposerState extends State<_MainBloggerComposer> {
  final _title = TextEditingController();
  final _caption = TextEditingController();
  String? _blogId;
  final List<XFile> _selectedImages = <XFile>[];
  XFile? _selectedVideo;
  Map<String, dynamic>? _pendingDraft;
  List<Map<String, dynamic>>? _verifiedMedia;
  bool get _hasSelectedMedia => _selectedImages.isNotEmpty || _selectedVideo != null;
  XFile? get _draftSeedFile => _selectedImages.isNotEmpty ? _selectedImages.first : _selectedVideo;
  String get _draftMediaType => _selectedImages.isNotEmpty ? 'image' : 'video';
  bool _busy = false;
  bool _publishInDoubt = false;
  String? _publishIdempotencyKey;
  String? _draftSessionIdempotencyKey;
  String? _error;
  String? _notice;

  @override
  void didUpdateWidget(covariant _MainBloggerComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_blogId == null && widget.blogs.isNotEmpty) _blogId = widget.blogs.first['blog_id']?.toString();
  }

  @override
  void initState() {
    super.initState();
    if (widget.blogs.isNotEmpty) _blogId = widget.blogs.first['blog_id']?.toString();
  }

  @override
  void dispose() {
    _title.dispose();
    _caption.dispose();
    super.dispose();
  }

  Future<void> _pickMedia(bool video) async {
    final picker=ImagePicker();
    if(video){
      final file=await picker.pickVideo(source:ImageSource.gallery);
      if(file==null||!mounted)return;
      setState(()=>_selectedVideo=file);
    }else{
      final files=await picker.pickMultiImage();
      if(files.isEmpty||!mounted)return;
      final combined=<XFile>[..._selectedImages];
      for(final file in files){if(!combined.any((item)=>item.path==file.path&&item.name==file.name))combined.add(file);}
      if(combined.length>10){setState(()=>_error='A Testagram post can contain up to 10 photos and one video.');return;}
      setState((){_selectedImages..clear()..addAll(combined);});
    }
    setState((){
      _pendingDraft=null;_verifiedMedia=null;_publishIdempotencyKey=null;_draftSessionIdempotencyKey=null;_publishInDoubt=false;_error=null;
      _notice='Media selected. Add every selected item in the same Blogger draft before synchronizing.';
    });
  }
  void _removeSelectedPhoto(XFile file){setState((){_selectedImages.remove(file);_pendingDraft=null;_verifiedMedia=null;_publishIdempotencyKey=null;_draftSessionIdempotencyKey=null;});}
  void _removeSelectedVideo(){setState((){_selectedVideo=null;_pendingDraft=null;_verifiedMedia=null;_publishIdempotencyKey=null;_draftSessionIdempotencyKey=null;});}

  bool _validBloggerId(String value) =>
      value.length >= 5 &&
      value.length <= 30 &&
      value.runes.every((character) => character >= 48 && character <= 57);

  Future<void> _openBloggerDraft(String blogId, String postId) async {
    if (!_validBloggerId(blogId) || !_validBloggerId(postId)) {
      if (mounted) {
        setState(() => _error = 'Blogger returned an invalid draft address.');
      }
      return;
    }
    final uri = Uri.https('www.blogger.com', '/blog/post/edit/$blogId/$postId');
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      setState(() => _error = 'Blogger could not be opened. Open the exact draft in Blogger, then return to synchronize.');
    }
  }

  Future<void> _prepareBloggerDraft() async {
    final blogId = _blogId;
    final file = _draftSeedFile;
    final type = _hasSelectedMedia ? _draftMediaType : null;
    if (blogId == null || file == null || type == null) {
      setState(() => _error = 'Choose a connected Blogger blog and at least one photo or video.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      // Blogger's documented Insert image / Insert video editor is the
      // canonical binary upload path. Blogger API v3 creates and manages
      // posts; it is not a general binary video-upload endpoint. Keep the
      // legacy Mail2Blogger route optional rather than silently relying on it.
      final result = await widget.api.prepareBloggerEditorUpload(
        blogId: blogId,
        file: file,
        mediaType: type,
        idempotencyKey: _draftSessionIdempotencyKey ??= widget.api.newIdempotencyKey(),
      );
      if (!mounted) return;
      final editorUpload = result['binaryUploaded'] == false;
      setState(() {
        _pendingDraft = result;
        _notice = editorUpload
          ? 'Blogger created a draft in your own blog. In Blogger, choose Insert image or Insert video, add the selected file, save the draft, then return here to synchronize and verify the Blogger-hosted media.'
          : (result['postId'] ?? '').toString().isNotEmpty
            ? 'Main delivered the image through your authorized Blogger email-to-post connection. Blogger is retaining the original. Synchronize it here once the draft is ready.'
            : 'Main is reconciling the Blogger upload. Check its status before retrying so duplicate media posts are not created.';
      });
      final postId = (result['postId'] ?? '').toString();
      if (postId.isNotEmpty && (type == 'video' || editorUpload)) {
        await _openBloggerDraft(blogId, postId);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkUploadStatus() async {
    final key = (_pendingDraft?['idempotencyKey'] ?? '').toString();
    if (key.isEmpty) {
      setState(() => _error = 'The Blogger upload has no reconciliation key. Start a new media draft.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final status = await widget.api.getUploadStatus(key);
      if (!mounted) return;
      setState(() {
        _pendingDraft = {...?_pendingDraft, ...status, 'idempotencyKey': key};
        final editorUpload = _pendingDraft?['binaryUploaded'] == false;
        _notice = (status['postId'] ?? '').toString().isNotEmpty
            ? (editorUpload
                ? 'Blogger draft found. Add the selected media in Blogger’s editor, save as a draft, then synchronize it here.'
                : 'Blogger has received the image. Synchronize it to verify the canonical media.')
            : 'Blogger is still reconciling the draft. Wait a moment and check again.';
      });
      final postId = (status['postId'] ?? '').toString();
      if (postId.isNotEmpty && _blogId != null) {
        await _openBloggerDraft(_blogId!, postId);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _syncDraft() async {
    final draft = _pendingDraft;
    final blogId = _blogId;
    final postId = (draft?['postId'] ?? '').toString();
    if (draft == null || blogId == null || postId.isEmpty) {
      setState(() => _error = 'Create a Blogger media draft first.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final response = await widget.api.syncBloggerDraft(blogId: blogId, postId: postId, status: 'DRAFT');
      final media = response['media'];
      final images = media is Map && media['registeredImages'] is List
          ? (media['registeredImages'] as List).whereType<Map>().toList()
          : <Map>[];
      final videos = media is Map && media['registeredVideos'] is List
          ? (media['registeredVideos'] as List).whereType<Map>().toList()
          : <Map>[];
      final all = [...images, ...videos];
      if (all.isEmpty) throw const MainBloggerApiException('Blogger has not returned a verified photo or video yet. Check that you saved the media in the correct draft.');
      if (!mounted) return;
      final verified=all.map((item)=>Map<String,dynamic>.from(item)).toList();
      final expectedCount=_selectedImages.length+(_selectedVideo==null?0:1);
      if (verified.length < expectedCount) {
        throw MainBloggerApiException(
          'Blogger verified ${verified.length} of $expectedCount selected media items. '
          'Add every selected photo/video to this same draft, save it, then synchronize again.',
        );
      }
      setState(() {
        _verifiedMedia=verified;
        _notice='Blogger verified ${verified.length} media item(s). Your photo carousel and video are ready to publish.';
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _escapeHtml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');

  Future<void> _publish() async {
    final blogId = _blogId;
    final title = _title.text.trim();
    final caption = _caption.text.trim();
    if (_hasSelectedMedia && _verifiedMedia == null) {
      setState(() => _error = 'Complete the Blogger editor upload and synchronize every selected photo/video before publishing.');
      return;
    }
    if (blogId == null || title.isEmpty || caption.isEmpty) {
      setState(() => _error = 'Choose a Blogger blog and enter both a title and caption.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      final assets=_verifiedMedia??const <Map<String,dynamic>>[];
      var html="<p>${_escapeHtml(caption).replaceAll('\n','<br>')}</p>";
      String? sourceAssetId;
      for(final asset in assets){
        final url=(asset['media_url']??'').toString(),mime=(asset['mime_type']??'').toString().toLowerCase(),assetId=(asset['id']??'').toString();
        if(url.isEmpty||assetId.isEmpty)throw const MainBloggerApiException('A verified Blogger media record is incomplete.');
        sourceAssetId??=assetId;
        final safeUrl=_escapeHtml(url);
        if (mime.startsWith('image/')) {
          html += '<p><img src="$safeUrl" alt="" loading="lazy" /></p>';
        } else if (mime.contains('google-apps') || url.contains('/video.g?')) {
          html += '<iframe src="$safeUrl" allow="autoplay; encrypted-media; picture-in-picture" allowfullscreen></iframe>';
        } else if (mime.startsWith('video/')) {
          html += '<video controls playsinline src="$safeUrl"></video>';
        } else {
          throw const MainBloggerApiException('Blogger returned an unsupported media type.');
        }
      }
      _publishIdempotencyKey ??= widget.api.newIdempotencyKey();
      final result = await widget.api.publishBloggerPost(
        blogId: blogId,
        title: title,
        content: html,
        sourceMediaAssetId: sourceAssetId,
        idempotencyKey: _publishIdempotencyKey,
      );
      if (!mounted) return;
      final publishedPost = result['post'] is Map
          ? Map<String, dynamic>.from(result['post'] as Map)
          : <String, dynamic>{};
      final publishStatus = (publishedPost['publishStatus'] ?? result['publishStatus'] ?? '').toString();
      final succeeded = publishStatus == 'succeeded' || publishedPost['published'] == true;
      setState(() {
        _notice = succeeded
            ? 'Published and reconciled with your Blogger blog.'
            : 'Blogger is still reconciling this publication. Retry without changing the title or caption.';
        _publishInDoubt = !succeeded;
        if (succeeded) {
          _pendingDraft = null;
          _verifiedMedia = null;
          _selectedImages.clear();
          _selectedVideo = null;
          _draftSessionIdempotencyKey = null;
          _publishIdempotencyKey = null;
          _title.clear();
          _caption.clear();
        }
      });
      if (succeeded) await widget.onPublished();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          if (error is MainBloggerApiException && const [409, 429, 502].contains(error.statusCode)) {
            _publishInDoubt = true;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final blogs = widget.blogs;
    return ListView(padding: const EdgeInsets.all(18), children: [
      Text('Publish to Blogger', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      const Text('Every post is stored in the Blogger blog owned by the signed-in Google account. Blogger remains the canonical post and media store.'),
      const SizedBox(height: 8),
      const Text('Photos and videos are uploaded through your selected member-owned Blogger blog. Testagram prepares the draft; use Blogger’s Insert image or Insert video tool to upload the original file, save the draft, then synchronize it here. This uses Blogger’s documented upload path for both photos and videos.'),
      const SizedBox(height: 18),
      if (blogs.isEmpty) ...[
        const Text('Connect a writable Blogger blog before publishing.'),
        OutlinedButton(onPressed: widget.onRefreshBlogs, child: const Text('Refresh Blogger blogs')),
      ] else DropdownButtonFormField<String>(
        initialValue: _blogId,
        decoration: const InputDecoration(labelText: 'Publishing blog', border: OutlineInputBorder()),
        items: blogs.map((blog) => DropdownMenuItem(
          value: blog['blog_id']?.toString(),
          child: Text((blog['name'] ?? 'Blogger blog').toString(), overflow: TextOverflow.ellipsis),
        )).toList(),
        onChanged: _busy || _publishInDoubt ? null : (value) => setState(() { _blogId = value; _pendingDraft = null; _verifiedMedia = null; _selectedImages.clear(); _selectedVideo = null; _draftSessionIdempotencyKey = null; _publishIdempotencyKey = null; }),
      ),
      const SizedBox(height: 14),
      TextField(controller: _title, enabled: !_busy && !_publishInDoubt, decoration: const InputDecoration(labelText: 'Post title', border: OutlineInputBorder())),
      const SizedBox(height: 12),
      TextField(controller: _caption, enabled: !_busy && !_publishInDoubt, minLines: 4, maxLines: 8, decoration: const InputDecoration(labelText: 'Caption / text', border: OutlineInputBorder())),
      const SizedBox(height: 12),
      Wrap(spacing:8,runSpacing:8,children:[
        OutlinedButton.icon(onPressed:_busy||_publishInDoubt?null:()=>_pickMedia(false),icon:const Icon(Icons.photo_library_outlined),label:const Text('Add photos')),
        OutlinedButton.icon(onPressed:_busy||_publishInDoubt?null:()=>_pickMedia(true),icon:const Icon(Icons.video_library_outlined),label:const Text('Add video')),
      ]),
      if(_selectedImages.isNotEmpty||_selectedVideo!=null)...[
        Text('${_selectedImages.length} photos · ${_selectedVideo==null?0:1} video selected',style:Theme.of(context).textTheme.labelLarge),
        for (final photo in _selectedImages)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.image_outlined),
            title: Text(photo.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
              tooltip: 'Remove photo',
              onPressed: _busy || _publishInDoubt ? null : () => _removeSelectedPhoto(photo),
              icon: const Icon(Icons.close),
            ),
          ),
        if (_selectedVideo != null)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.movie_outlined),
            title: Text(_selectedVideo!.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
              tooltip: 'Remove video',
              onPressed: _busy || _publishInDoubt ? null : _removeSelectedVideo,
              icon: const Icon(Icons.close),
            ),
          ),
        const Text('In the one Blogger draft, insert every selected photo and the selected video. Save once, return to Testagram and synchronize all media before publishing.'),
      ],
      if (_pendingDraft != null) ...[
        const SizedBox(height: 8),
        if ((_pendingDraft?['postId'] ?? '').toString().isEmpty)
          OutlinedButton.icon(onPressed: _busy ? null : _checkUploadStatus, icon: const Icon(Icons.refresh), label: const Text('Check Blogger draft status'))
        else ...[
          OutlinedButton.icon(
            onPressed: _busy || _blogId == null
                ? null
                : () => _openBloggerDraft(_blogId!, (_pendingDraft?['postId'] ?? '').toString()),
            icon: const Icon(Icons.open_in_new_rounded),
            label: const Text('Open Blogger draft'),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : _syncDraft,
            icon: const Icon(Icons.sync),
            label: const Text('Synchronize Blogger media'),
          ),
        ],
      ] else if (_hasSelectedMedia) ...[
        const SizedBox(height: 8),
        FilledButton.tonalIcon(onPressed: _busy ? null : _prepareBloggerDraft, icon: const Icon(Icons.cloud_upload_outlined), label: const Text('Prepare Blogger media draft')),
      ],
      if (_verifiedMedia != null) ...[
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.verified, color: Colors.green),
          title: Text('${_verifiedMedia!.length} Blogger media item(s) verified'),
          subtitle: Text(_verifiedMedia!.map((item) => (item['mime_type'] ?? 'unknown').toString()).join(' · ')),
        ),
        SizedBox(
          height: 96,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _verifiedMedia!.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final item = _verifiedMedia![index];
              final url = (item['media_url'] ?? '').toString();
              final mime = (item['mime_type'] ?? '').toString().toLowerCase();
              return SizedBox(
                width: 96,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: mime.startsWith('image/') && url.isNotEmpty
                      ? Image.network(
                          url,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(
                            color: Color(0xFFE5E7EB),
                            child: Icon(Icons.broken_image_outlined),
                          ),
                        )
                      : const ColoredBox(
                          color: Color(0xFF171923),
                          child: Icon(Icons.play_circle_outline, color: Colors.white, size: 34),
                        ),
                ),
              );
            },
          ),
        ),
      ],
      const SizedBox(height: 18),
      FilledButton(
        onPressed: _busy || blogs.isEmpty ? null : _publish,
        child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Publish to Blogger'),
      ),
      if (_error != null) ...[const SizedBox(height: 12), Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))],
      if (_notice != null) ...[const SizedBox(height: 12), Text(_notice!)],
    ]);
  }
}

class BloggerNativeVideoPlayer extends StatefulWidget {
  const BloggerNativeVideoPlayer({super.key, required this.url});
  final String url;

  @override
  State<BloggerNativeVideoPlayer> createState() => _BloggerNativeVideoPlayerState();
}

class _BloggerNativeVideoPlayerState extends State<BloggerNativeVideoPlayer> {
  late final WebViewController _controller;
  String? _error;

  bool _allowed(Uri uri) {
    if (uri.scheme != 'https' || uri.userInfo.isNotEmpty || uri.port != 0) return false;
    final host = uri.host.toLowerCase();
    return host == 'www.blogger.com' ||
        host == 'blogger.googleusercontent.com' ||
        host.endsWith('.blogger.googleusercontent.com') ||
        host == 'googlevideo.com' ||
        host.endsWith('.googlevideo.com') ||
        host == 'googleusercontent.com' ||
        host.endsWith('.googleusercontent.com');
  }

  @override
  void initState() {
    super.initState();
    final uri = Uri.tryParse(widget.url);
    if (uri == null || !_allowed(uri) || uri.host != 'www.blogger.com' || uri.path != '/video.g' || (uri.queryParameters['token'] ?? '').length < 8) {
      _error = 'This is not a verified Blogger native video embed.';
      return;
    }
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          final target = Uri.tryParse(request.url);
          return target != null && _allowed(target)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent;
        },
      ))
      ..loadRequest(uri);
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return Container(height: 190, alignment: Alignment.center, child: Text(_error!));
    return SizedBox(height: 230, child: ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: WebViewWidget(controller: _controller),
    ));
  }
}
).hasMatch(blogId) ||
        !RegExp(r'^\\d{5,30}  Future<void> _prepareBloggerDraft() async {
    final blogId = _blogId;
    final file = _draftSeedFile;
    final type = _hasSelectedMedia ? _draftMediaType : null;
    if (blogId == null || file == null || type == null) {
      setState(() => _error = 'Choose a connected Blogger blog and at least one photo or video.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      // Blogger's documented Insert image / Insert video editor is the
      // canonical binary upload path. Blogger API v3 creates and manages
      // posts; it is not a general binary video-upload endpoint. Keep the
      // legacy Mail2Blogger route optional rather than silently relying on it.
      final result = await widget.api.prepareBloggerEditorUpload(
        blogId: blogId,
        file: file,
        mediaType: type,
        idempotencyKey: _draftSessionIdempotencyKey ??= widget.api.newIdempotencyKey(),
      );
      if (!mounted) return;
      final editorUpload = result['binaryUploaded'] == false;
      setState(() {
        _pendingDraft = result;
        _notice = editorUpload
          ? 'Blogger created a draft in your own blog. In Blogger, choose Insert image or Insert video, add the selected file, save the draft, then return here to synchronize and verify the Blogger-hosted media.'
          : (result['postId'] ?? '').toString().isNotEmpty
            ? 'Main delivered the image through your authorized Blogger email-to-post connection. Blogger is retaining the original. Synchronize it here once the draft is ready.'
            : 'Main is reconciling the Blogger upload. Check its status before retrying so duplicate media posts are not created.';
      });
      final dashboard = Uri.tryParse((result['dashboardUrl'] ?? '').toString());
      if ((result['postId'] ?? '').toString().isNotEmpty &&
          (type == 'video' || editorUpload) && dashboard != null &&
          dashboard.scheme == 'https' && dashboard.host == 'draft.blogger.com') {
        await launchUrl(dashboard, mode: LaunchMode.externalApplication);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkUploadStatus() async {
    final key = (_pendingDraft?['idempotencyKey'] ?? '').toString();
    if (key.isEmpty) {
      setState(() => _error = 'The Blogger upload has no reconciliation key. Start a new media draft.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final status = await widget.api.getUploadStatus(key);
      if (!mounted) return;
      setState(() {
        _pendingDraft = {...?_pendingDraft, ...status, 'idempotencyKey': key};
        final editorUpload = _pendingDraft?['binaryUploaded'] == false;
        _notice = (status['postId'] ?? '').toString().isNotEmpty
            ? (editorUpload
                ? 'Blogger draft found. Add the selected media in Blogger’s editor, save as a draft, then synchronize it here.'
                : 'Blogger has received the image. Synchronize it to verify the canonical media.')
            : 'Blogger is still reconciling the draft. Wait a moment and check again.';
      });
      final dashboard = Uri.tryParse((status['dashboardUrl'] ?? '').toString());
      if ((status['postId'] ?? '').toString().isNotEmpty && dashboard != null &&
          dashboard.scheme == 'https' && dashboard.host == 'draft.blogger.com') {
        await launchUrl(dashboard, mode: LaunchMode.externalApplication);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _syncDraft() async {
    final draft = _pendingDraft;
    final blogId = _blogId;
    final postId = (draft?['postId'] ?? '').toString();
    if (draft == null || blogId == null || postId.isEmpty) {
      setState(() => _error = 'Create a Blogger media draft first.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final response = await widget.api.syncBloggerDraft(blogId: blogId, postId: postId, status: 'DRAFT');
      final media = response['media'];
      final images = media is Map && media['registeredImages'] is List
          ? (media['registeredImages'] as List).whereType<Map>().toList()
          : <Map>[];
      final videos = media is Map && media['registeredVideos'] is List
          ? (media['registeredVideos'] as List).whereType<Map>().toList()
          : <Map>[];
      final all = [...images, ...videos];
      if (all.isEmpty) throw const MainBloggerApiException('Blogger has not returned a verified photo or video yet. Check that you saved the media in the correct draft.');
      if (!mounted) return;
      final verified=all.map((item)=>Map<String,dynamic>.from(item)).toList();
      final expectedCount=_selectedImages.length+(_selectedVideo==null?0:1);
      if (verified.length < expectedCount) {
        throw MainBloggerApiException(
          'Blogger verified ${verified.length} of $expectedCount selected media items. '
          'Add every selected photo/video to this same draft, save it, then synchronize again.',
        );
      }
      setState(() {
        _verifiedMedia=verified;
        _notice='Blogger verified ${verified.length} media item(s). Your photo carousel and video are ready to publish.';
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _escapeHtml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');

  Future<void> _publish() async {
    final blogId = _blogId;
    final title = _title.text.trim();
    final caption = _caption.text.trim();
    if (_hasSelectedMedia && _verifiedMedia == null) {
      setState(() => _error = 'Complete the Blogger editor upload and synchronize every selected photo/video before publishing.');
      return;
    }
    if (blogId == null || title.isEmpty || caption.isEmpty) {
      setState(() => _error = 'Choose a Blogger blog and enter both a title and caption.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      final assets=_verifiedMedia??const <Map<String,dynamic>>[];
      var html="<p>${_escapeHtml(caption).replaceAll('\n','<br>')}</p>";
      String? sourceAssetId;
      for(final asset in assets){
        final url=(asset['media_url']??'').toString(),mime=(asset['mime_type']??'').toString().toLowerCase(),assetId=(asset['id']??'').toString();
        if(url.isEmpty||assetId.isEmpty)throw const MainBloggerApiException('A verified Blogger media record is incomplete.');
        sourceAssetId??=assetId;
        final safeUrl=_escapeHtml(url);
        if (mime.startsWith('image/')) {
          html += '<p><img src="$safeUrl" alt="" loading="lazy" /></p>';
        } else if (mime.contains('google-apps') || url.contains('/video.g?')) {
          html += '<iframe src="$safeUrl" allow="autoplay; encrypted-media; picture-in-picture" allowfullscreen></iframe>';
        } else if (mime.startsWith('video/')) {
          html += '<video controls playsinline src="$safeUrl"></video>';
        } else {
          throw const MainBloggerApiException('Blogger returned an unsupported media type.');
        }
      }
      _publishIdempotencyKey ??= widget.api.newIdempotencyKey();
      final result = await widget.api.publishBloggerPost(
        blogId: blogId,
        title: title,
        content: html,
        sourceMediaAssetId: sourceAssetId,
        idempotencyKey: _publishIdempotencyKey,
      );
      if (!mounted) return;
      final publishedPost = result['post'] is Map
          ? Map<String, dynamic>.from(result['post'] as Map)
          : <String, dynamic>{};
      final publishStatus = (publishedPost['publishStatus'] ?? result['publishStatus'] ?? '').toString();
      final succeeded = publishStatus == 'succeeded' || publishedPost['published'] == true;
      setState(() {
        _notice = succeeded
            ? 'Published and reconciled with your Blogger blog.'
            : 'Blogger is still reconciling this publication. Retry without changing the title or caption.';
        _publishInDoubt = !succeeded;
        if (succeeded) {
          _pendingDraft = null;
          _verifiedMedia = null;
          _selectedImages.clear();
          _selectedVideo = null;
          _draftSessionIdempotencyKey = null;
          _publishIdempotencyKey = null;
          _title.clear();
          _caption.clear();
        }
      });
      if (succeeded) await widget.onPublished();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          if (error is MainBloggerApiException && const [409, 429, 502].contains(error.statusCode)) {
            _publishInDoubt = true;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final blogs = widget.blogs;
    return ListView(padding: const EdgeInsets.all(18), children: [
      Text('Publish to Blogger', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      const Text('Every post is stored in the Blogger blog owned by the signed-in Google account. Blogger remains the canonical post and media store.'),
      const SizedBox(height: 8),
      const Text('Photos and videos are uploaded through your selected member-owned Blogger blog. Testagram prepares the draft; use Blogger’s Insert image or Insert video tool to upload the original file, save the draft, then synchronize it here. This uses Blogger’s documented upload path for both photos and videos.'),
      const SizedBox(height: 18),
      if (blogs.isEmpty) ...[
        const Text('Connect a writable Blogger blog before publishing.'),
        OutlinedButton(onPressed: widget.onRefreshBlogs, child: const Text('Refresh Blogger blogs')),
      ] else DropdownButtonFormField<String>(
        initialValue: _blogId,
        decoration: const InputDecoration(labelText: 'Publishing blog', border: OutlineInputBorder()),
        items: blogs.map((blog) => DropdownMenuItem(
          value: blog['blog_id']?.toString(),
          child: Text((blog['name'] ?? 'Blogger blog').toString(), overflow: TextOverflow.ellipsis),
        )).toList(),
        onChanged: _busy || _publishInDoubt ? null : (value) => setState(() { _blogId = value; _pendingDraft = null; _verifiedMedia = null; _selectedImages.clear(); _selectedVideo = null; _draftSessionIdempotencyKey = null; _publishIdempotencyKey = null; }),
      ),
      const SizedBox(height: 14),
      TextField(controller: _title, enabled: !_busy && !_publishInDoubt, decoration: const InputDecoration(labelText: 'Post title', border: OutlineInputBorder())),
      const SizedBox(height: 12),
      TextField(controller: _caption, enabled: !_busy && !_publishInDoubt, minLines: 4, maxLines: 8, decoration: const InputDecoration(labelText: 'Caption / text', border: OutlineInputBorder())),
      const SizedBox(height: 12),
      Wrap(spacing:8,runSpacing:8,children:[
        OutlinedButton.icon(onPressed:_busy||_publishInDoubt?null:()=>_pickMedia(false),icon:const Icon(Icons.photo_library_outlined),label:const Text('Add photos')),
        OutlinedButton.icon(onPressed:_busy||_publishInDoubt?null:()=>_pickMedia(true),icon:const Icon(Icons.video_library_outlined),label:const Text('Add video')),
      ]),
      if(_selectedImages.isNotEmpty||_selectedVideo!=null)...[
        Text('${_selectedImages.length} photos · ${_selectedVideo==null?0:1} video selected',style:Theme.of(context).textTheme.labelLarge),
        for (final photo in _selectedImages)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.image_outlined),
            title: Text(photo.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
              tooltip: 'Remove photo',
              onPressed: _busy || _publishInDoubt ? null : () => _removeSelectedPhoto(photo),
              icon: const Icon(Icons.close),
            ),
          ),
        if (_selectedVideo != null)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.movie_outlined),
            title: Text(_selectedVideo!.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
              tooltip: 'Remove video',
              onPressed: _busy || _publishInDoubt ? null : _removeSelectedVideo,
              icon: const Icon(Icons.close),
            ),
          ),
        const Text('In the one Blogger draft, insert every selected photo and the selected video. Save once, return to Testagram and synchronize all media before publishing.'),
      ],
      if (_pendingDraft != null) ...[
        const SizedBox(height: 8),
        if ((_pendingDraft?['postId'] ?? '').toString().isEmpty)
          OutlinedButton.icon(onPressed: _busy ? null : _checkUploadStatus, icon: const Icon(Icons.refresh), label: const Text('Check Blogger draft status'))
        else
          OutlinedButton.icon(onPressed: _busy ? null : _syncDraft, icon: const Icon(Icons.sync), label: const Text('Synchronize Blogger media')),
      ] else if (_hasSelectedMedia) ...[
        const SizedBox(height: 8),
        FilledButton.tonalIcon(onPressed: _busy ? null : _prepareBloggerDraft, icon: const Icon(Icons.cloud_upload_outlined), label: const Text('Prepare Blogger media draft')),
      ],
      if (_verifiedMedia != null) ...[
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.verified, color: Colors.green),
          title: Text('${_verifiedMedia!.length} Blogger media item(s) verified'),
          subtitle: Text(_verifiedMedia!.map((item) => (item['mime_type'] ?? 'unknown').toString()).join(' · ')),
        ),
        SizedBox(
          height: 96,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _verifiedMedia!.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final item = _verifiedMedia![index];
              final url = (item['media_url'] ?? '').toString();
              final mime = (item['mime_type'] ?? '').toString().toLowerCase();
              return SizedBox(
                width: 96,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: mime.startsWith('image/') && url.isNotEmpty
                      ? Image.network(
                          url,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(
                            color: Color(0xFFE5E7EB),
                            child: Icon(Icons.broken_image_outlined),
                          ),
                        )
                      : const ColoredBox(
                          color: Color(0xFF171923),
                          child: Icon(Icons.play_circle_outline, color: Colors.white, size: 34),
                        ),
                ),
              );
            },
          ),
        ),
      ],
      const SizedBox(height: 18),
      FilledButton(
        onPressed: _busy || blogs.isEmpty ? null : _publish,
        child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Publish to Blogger'),
      ),
      if (_error != null) ...[const SizedBox(height: 12), Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))],
      if (_notice != null) ...[const SizedBox(height: 12), Text(_notice!)],
    ]);
  }
}

class BloggerNativeVideoPlayer extends StatefulWidget {
  const BloggerNativeVideoPlayer({super.key, required this.url});
  final String url;

  @override
  State<BloggerNativeVideoPlayer> createState() => _BloggerNativeVideoPlayerState();
}

class _BloggerNativeVideoPlayerState extends State<BloggerNativeVideoPlayer> {
  late final WebViewController _controller;
  String? _error;

  bool _allowed(Uri uri) {
    if (uri.scheme != 'https' || uri.userInfo.isNotEmpty || uri.port != 0) return false;
    final host = uri.host.toLowerCase();
    return host == 'www.blogger.com' ||
        host == 'blogger.googleusercontent.com' ||
        host.endsWith('.blogger.googleusercontent.com') ||
        host == 'googlevideo.com' ||
        host.endsWith('.googlevideo.com') ||
        host == 'googleusercontent.com' ||
        host.endsWith('.googleusercontent.com');
  }

  @override
  void initState() {
    super.initState();
    final uri = Uri.tryParse(widget.url);
    if (uri == null || !_allowed(uri) || uri.host != 'www.blogger.com' || uri.path != '/video.g' || (uri.queryParameters['token'] ?? '').length < 8) {
      _error = 'This is not a verified Blogger native video embed.';
      return;
    }
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          final target = Uri.tryParse(request.url);
          return target != null && _allowed(target)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent;
        },
      ))
      ..loadRequest(uri);
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return Container(height: 190, alignment: Alignment.center, child: Text(_error!));
    return SizedBox(height: 230, child: ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: WebViewWidget(controller: _controller),
    ));
  }
}
).hasMatch(postId)) {
      if (mounted) setState(() => _error = 'Blogger returned an invalid draft address.');
      return;
    }
    final uri = Uri.https('www.blogger.com', '/blog/post/edit/$blogId/$postId');
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      setState(() => _error = 'Blogger could not be opened. Open the exact draft in Blogger, then return to synchronize.');
    }
  }

  Future<void> _prepareBloggerDraft() async {
    final blogId = _blogId;
    final file = _draftSeedFile;
    final type = _hasSelectedMedia ? _draftMediaType : null;
    if (blogId == null || file == null || type == null) {
      setState(() => _error = 'Choose a connected Blogger blog and at least one photo or video.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      // Blogger's documented Insert image / Insert video editor is the
      // canonical binary upload path. Blogger API v3 creates and manages
      // posts; it is not a general binary video-upload endpoint. Keep the
      // legacy Mail2Blogger route optional rather than silently relying on it.
      final result = await widget.api.prepareBloggerEditorUpload(
        blogId: blogId,
        file: file,
        mediaType: type,
        idempotencyKey: _draftSessionIdempotencyKey ??= widget.api.newIdempotencyKey(),
      );
      if (!mounted) return;
      final editorUpload = result['binaryUploaded'] == false;
      setState(() {
        _pendingDraft = result;
        _notice = editorUpload
          ? 'Blogger created a draft in your own blog. In Blogger, choose Insert image or Insert video, add the selected file, save the draft, then return here to synchronize and verify the Blogger-hosted media.'
          : (result['postId'] ?? '').toString().isNotEmpty
            ? 'Main delivered the image through your authorized Blogger email-to-post connection. Blogger is retaining the original. Synchronize it here once the draft is ready.'
            : 'Main is reconciling the Blogger upload. Check its status before retrying so duplicate media posts are not created.';
      });
      final dashboard = Uri.tryParse((result['dashboardUrl'] ?? '').toString());
      if ((result['postId'] ?? '').toString().isNotEmpty &&
          (type == 'video' || editorUpload) && dashboard != null &&
          dashboard.scheme == 'https' && dashboard.host == 'draft.blogger.com') {
        await launchUrl(dashboard, mode: LaunchMode.externalApplication);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkUploadStatus() async {
    final key = (_pendingDraft?['idempotencyKey'] ?? '').toString();
    if (key.isEmpty) {
      setState(() => _error = 'The Blogger upload has no reconciliation key. Start a new media draft.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final status = await widget.api.getUploadStatus(key);
      if (!mounted) return;
      setState(() {
        _pendingDraft = {...?_pendingDraft, ...status, 'idempotencyKey': key};
        final editorUpload = _pendingDraft?['binaryUploaded'] == false;
        _notice = (status['postId'] ?? '').toString().isNotEmpty
            ? (editorUpload
                ? 'Blogger draft found. Add the selected media in Blogger’s editor, save as a draft, then synchronize it here.'
                : 'Blogger has received the image. Synchronize it to verify the canonical media.')
            : 'Blogger is still reconciling the draft. Wait a moment and check again.';
      });
      final dashboard = Uri.tryParse((status['dashboardUrl'] ?? '').toString());
      if ((status['postId'] ?? '').toString().isNotEmpty && dashboard != null &&
          dashboard.scheme == 'https' && dashboard.host == 'draft.blogger.com') {
        await launchUrl(dashboard, mode: LaunchMode.externalApplication);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _syncDraft() async {
    final draft = _pendingDraft;
    final blogId = _blogId;
    final postId = (draft?['postId'] ?? '').toString();
    if (draft == null || blogId == null || postId.isEmpty) {
      setState(() => _error = 'Create a Blogger media draft first.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final response = await widget.api.syncBloggerDraft(blogId: blogId, postId: postId, status: 'DRAFT');
      final media = response['media'];
      final images = media is Map && media['registeredImages'] is List
          ? (media['registeredImages'] as List).whereType<Map>().toList()
          : <Map>[];
      final videos = media is Map && media['registeredVideos'] is List
          ? (media['registeredVideos'] as List).whereType<Map>().toList()
          : <Map>[];
      final all = [...images, ...videos];
      if (all.isEmpty) throw const MainBloggerApiException('Blogger has not returned a verified photo or video yet. Check that you saved the media in the correct draft.');
      if (!mounted) return;
      final verified=all.map((item)=>Map<String,dynamic>.from(item)).toList();
      final expectedCount=_selectedImages.length+(_selectedVideo==null?0:1);
      if (verified.length < expectedCount) {
        throw MainBloggerApiException(
          'Blogger verified ${verified.length} of $expectedCount selected media items. '
          'Add every selected photo/video to this same draft, save it, then synchronize again.',
        );
      }
      setState(() {
        _verifiedMedia=verified;
        _notice='Blogger verified ${verified.length} media item(s). Your photo carousel and video are ready to publish.';
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _escapeHtml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');

  Future<void> _publish() async {
    final blogId = _blogId;
    final title = _title.text.trim();
    final caption = _caption.text.trim();
    if (_hasSelectedMedia && _verifiedMedia == null) {
      setState(() => _error = 'Complete the Blogger editor upload and synchronize every selected photo/video before publishing.');
      return;
    }
    if (blogId == null || title.isEmpty || caption.isEmpty) {
      setState(() => _error = 'Choose a Blogger blog and enter both a title and caption.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      final assets=_verifiedMedia??const <Map<String,dynamic>>[];
      var html="<p>${_escapeHtml(caption).replaceAll('\n','<br>')}</p>";
      String? sourceAssetId;
      for(final asset in assets){
        final url=(asset['media_url']??'').toString(),mime=(asset['mime_type']??'').toString().toLowerCase(),assetId=(asset['id']??'').toString();
        if(url.isEmpty||assetId.isEmpty)throw const MainBloggerApiException('A verified Blogger media record is incomplete.');
        sourceAssetId??=assetId;
        final safeUrl=_escapeHtml(url);
        if (mime.startsWith('image/')) {
          html += '<p><img src="$safeUrl" alt="" loading="lazy" /></p>';
        } else if (mime.contains('google-apps') || url.contains('/video.g?')) {
          html += '<iframe src="$safeUrl" allow="autoplay; encrypted-media; picture-in-picture" allowfullscreen></iframe>';
        } else if (mime.startsWith('video/')) {
          html += '<video controls playsinline src="$safeUrl"></video>';
        } else {
          throw const MainBloggerApiException('Blogger returned an unsupported media type.');
        }
      }
      _publishIdempotencyKey ??= widget.api.newIdempotencyKey();
      final result = await widget.api.publishBloggerPost(
        blogId: blogId,
        title: title,
        content: html,
        sourceMediaAssetId: sourceAssetId,
        idempotencyKey: _publishIdempotencyKey,
      );
      if (!mounted) return;
      final publishedPost = result['post'] is Map
          ? Map<String, dynamic>.from(result['post'] as Map)
          : <String, dynamic>{};
      final publishStatus = (publishedPost['publishStatus'] ?? result['publishStatus'] ?? '').toString();
      final succeeded = publishStatus == 'succeeded' || publishedPost['published'] == true;
      setState(() {
        _notice = succeeded
            ? 'Published and reconciled with your Blogger blog.'
            : 'Blogger is still reconciling this publication. Retry without changing the title or caption.';
        _publishInDoubt = !succeeded;
        if (succeeded) {
          _pendingDraft = null;
          _verifiedMedia = null;
          _selectedImages.clear();
          _selectedVideo = null;
          _draftSessionIdempotencyKey = null;
          _publishIdempotencyKey = null;
          _title.clear();
          _caption.clear();
        }
      });
      if (succeeded) await widget.onPublished();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          if (error is MainBloggerApiException && const [409, 429, 502].contains(error.statusCode)) {
            _publishInDoubt = true;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final blogs = widget.blogs;
    return ListView(padding: const EdgeInsets.all(18), children: [
      Text('Publish to Blogger', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      const Text('Every post is stored in the Blogger blog owned by the signed-in Google account. Blogger remains the canonical post and media store.'),
      const SizedBox(height: 8),
      const Text('Photos and videos are uploaded through your selected member-owned Blogger blog. Testagram prepares the draft; use Blogger’s Insert image or Insert video tool to upload the original file, save the draft, then synchronize it here. This uses Blogger’s documented upload path for both photos and videos.'),
      const SizedBox(height: 18),
      if (blogs.isEmpty) ...[
        const Text('Connect a writable Blogger blog before publishing.'),
        OutlinedButton(onPressed: widget.onRefreshBlogs, child: const Text('Refresh Blogger blogs')),
      ] else DropdownButtonFormField<String>(
        initialValue: _blogId,
        decoration: const InputDecoration(labelText: 'Publishing blog', border: OutlineInputBorder()),
        items: blogs.map((blog) => DropdownMenuItem(
          value: blog['blog_id']?.toString(),
          child: Text((blog['name'] ?? 'Blogger blog').toString(), overflow: TextOverflow.ellipsis),
        )).toList(),
        onChanged: _busy || _publishInDoubt ? null : (value) => setState(() { _blogId = value; _pendingDraft = null; _verifiedMedia = null; _selectedImages.clear(); _selectedVideo = null; _draftSessionIdempotencyKey = null; _publishIdempotencyKey = null; }),
      ),
      const SizedBox(height: 14),
      TextField(controller: _title, enabled: !_busy && !_publishInDoubt, decoration: const InputDecoration(labelText: 'Post title', border: OutlineInputBorder())),
      const SizedBox(height: 12),
      TextField(controller: _caption, enabled: !_busy && !_publishInDoubt, minLines: 4, maxLines: 8, decoration: const InputDecoration(labelText: 'Caption / text', border: OutlineInputBorder())),
      const SizedBox(height: 12),
      Wrap(spacing:8,runSpacing:8,children:[
        OutlinedButton.icon(onPressed:_busy||_publishInDoubt?null:()=>_pickMedia(false),icon:const Icon(Icons.photo_library_outlined),label:const Text('Add photos')),
        OutlinedButton.icon(onPressed:_busy||_publishInDoubt?null:()=>_pickMedia(true),icon:const Icon(Icons.video_library_outlined),label:const Text('Add video')),
      ]),
      if(_selectedImages.isNotEmpty||_selectedVideo!=null)...[
        Text('${_selectedImages.length} photos · ${_selectedVideo==null?0:1} video selected',style:Theme.of(context).textTheme.labelLarge),
        for (final photo in _selectedImages)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.image_outlined),
            title: Text(photo.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
              tooltip: 'Remove photo',
              onPressed: _busy || _publishInDoubt ? null : () => _removeSelectedPhoto(photo),
              icon: const Icon(Icons.close),
            ),
          ),
        if (_selectedVideo != null)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.movie_outlined),
            title: Text(_selectedVideo!.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
              tooltip: 'Remove video',
              onPressed: _busy || _publishInDoubt ? null : _removeSelectedVideo,
              icon: const Icon(Icons.close),
            ),
          ),
        const Text('In the one Blogger draft, insert every selected photo and the selected video. Save once, return to Testagram and synchronize all media before publishing.'),
      ],
      if (_pendingDraft != null) ...[
        const SizedBox(height: 8),
        if ((_pendingDraft?['postId'] ?? '').toString().isEmpty)
          OutlinedButton.icon(onPressed: _busy ? null : _checkUploadStatus, icon: const Icon(Icons.refresh), label: const Text('Check Blogger draft status'))
        else
          OutlinedButton.icon(onPressed: _busy ? null : _syncDraft, icon: const Icon(Icons.sync), label: const Text('Synchronize Blogger media')),
      ] else if (_hasSelectedMedia) ...[
        const SizedBox(height: 8),
        FilledButton.tonalIcon(onPressed: _busy ? null : _prepareBloggerDraft, icon: const Icon(Icons.cloud_upload_outlined), label: const Text('Prepare Blogger media draft')),
      ],
      if (_verifiedMedia != null) ...[
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.verified, color: Colors.green),
          title: Text('${_verifiedMedia!.length} Blogger media item(s) verified'),
          subtitle: Text(_verifiedMedia!.map((item) => (item['mime_type'] ?? 'unknown').toString()).join(' · ')),
        ),
        SizedBox(
          height: 96,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _verifiedMedia!.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final item = _verifiedMedia![index];
              final url = (item['media_url'] ?? '').toString();
              final mime = (item['mime_type'] ?? '').toString().toLowerCase();
              return SizedBox(
                width: 96,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: mime.startsWith('image/') && url.isNotEmpty
                      ? Image.network(
                          url,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(
                            color: Color(0xFFE5E7EB),
                            child: Icon(Icons.broken_image_outlined),
                          ),
                        )
                      : const ColoredBox(
                          color: Color(0xFF171923),
                          child: Icon(Icons.play_circle_outline, color: Colors.white, size: 34),
                        ),
                ),
              );
            },
          ),
        ),
      ],
      const SizedBox(height: 18),
      FilledButton(
        onPressed: _busy || blogs.isEmpty ? null : _publish,
        child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Publish to Blogger'),
      ),
      if (_error != null) ...[const SizedBox(height: 12), Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))],
      if (_notice != null) ...[const SizedBox(height: 12), Text(_notice!)],
    ]);
  }
}

class BloggerNativeVideoPlayer extends StatefulWidget {
  const BloggerNativeVideoPlayer({super.key, required this.url});
  final String url;

  @override
  State<BloggerNativeVideoPlayer> createState() => _BloggerNativeVideoPlayerState();
}

class _BloggerNativeVideoPlayerState extends State<BloggerNativeVideoPlayer> {
  late final WebViewController _controller;
  String? _error;

  bool _allowed(Uri uri) {
    if (uri.scheme != 'https' || uri.userInfo.isNotEmpty || uri.port != 0) return false;
    final host = uri.host.toLowerCase();
    return host == 'www.blogger.com' ||
        host == 'blogger.googleusercontent.com' ||
        host.endsWith('.blogger.googleusercontent.com') ||
        host == 'googlevideo.com' ||
        host.endsWith('.googlevideo.com') ||
        host == 'googleusercontent.com' ||
        host.endsWith('.googleusercontent.com');
  }

  @override
  void initState() {
    super.initState();
    final uri = Uri.tryParse(widget.url);
    if (uri == null || !_allowed(uri) || uri.host != 'www.blogger.com' || uri.path != '/video.g' || (uri.queryParameters['token'] ?? '').length < 8) {
      _error = 'This is not a verified Blogger native video embed.';
      return;
    }
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          final target = Uri.tryParse(request.url);
          return target != null && _allowed(target)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent;
        },
      ))
      ..loadRequest(uri);
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return Container(height: 190, alignment: Alignment.center, child: Text(_error!));
    return SizedBox(height: 230, child: ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: WebViewWidget(controller: _controller),
    ));
  }
}
