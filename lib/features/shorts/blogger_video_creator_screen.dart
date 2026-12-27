import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/backend_api.dart';
import 'blogger_video_creator_policy.dart';

class BloggerVideoCreatorScreen extends StatefulWidget {
  const BloggerVideoCreatorScreen({super.key, required this.api});

  final BackendApi api;

  @override
  State<BloggerVideoCreatorScreen> createState() => _BloggerVideoCreatorScreenState();
}

class _BloggerVideoCreatorScreenState extends State<BloggerVideoCreatorScreen> {
  List<Map<String, dynamic>> _blogs = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadBlogs();
  }

  Future<void> _loadBlogs() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final blogs = await widget.api.getConnectedBloggerBlogs();
      if (!mounted) return;
      setState(() {
        _blogs = blogs;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load your connected Blogger blogs.';
        _loading = false;
      });
    }
  }

  Future<void> _openBlog(Map<String, dynamic> blog) async {
    final blogId = (blog['blog_id'] ?? blog['blogId'] ?? '').toString();
    try {
      final uri = BloggerVideoCreatorPolicy.editorUri(blogId);
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(opened
              ? 'Blogger opened. Publish your video there, then return to refresh Shorts.'
              : 'Blogger could not be opened on this device.'),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This connected Blogger blog could not be opened.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF101114),
      appBar: AppBar(
        backgroundColor: const Color(0xFF101114),
        foregroundColor: Colors.white,
        title: const Text('Create a video'),
        actions: [
          IconButton(
            tooltip: 'Refresh connected blogs',
            onPressed: _loading ? null : _loadBlogs,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!, style: const TextStyle(color: Colors.white70)),
                      const SizedBox(height: 12),
                      FilledButton(onPressed: _loadBlogs, child: const Text('Retry')),
                    ],
                  ),
                )
              : _blogs.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(28),
                        child: Text(
                          'Connect a Blogger blog where you have Admin or Author access to create videos. Your videos will be published on your own blog.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white70, height: 1.4),
                        ),
                      ),
                    )
                  : Column(
                      children: [
                        const Padding(
                          padding: EdgeInsets.fromLTRB(20, 14, 20, 10),
                          child: Text(
                            'Choose your own Blogger blog. Use Blogger’s native Insert video option, then publish there. Blueski discovers the resulting post in your Shorts feed; it does not upload your video to a shared media account.',
                            style: TextStyle(color: Colors.white70, height: 1.4),
                          ),
                        ),
                        Expanded(
                          child: ListView.separated(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            itemCount: _blogs.length,
                            separatorBuilder: (_, __) => const Divider(color: Colors.white12),
                            itemBuilder: (context, index) {
                              final blog = _blogs[index];
                              final id = (blog['blog_id'] ?? blog['blogId'] ?? '').toString();
                              final title = (blog['name'] ?? blog['title'] ?? 'Your Blogger blog').toString();
                              final role = (blog['role'] ?? 'AUTHOR').toString().toUpperCase();
                              return ListTile(
                                leading: const CircleAvatar(
                                  backgroundColor: Colors.white12,
                                  child: Icon(Icons.article_outlined, color: Colors.white),
                                ),
                                title: Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                                subtitle: Text('$role · Blogger blog $id', style: const TextStyle(color: Colors.white60)),
                                trailing: const Icon(Icons.open_in_new_rounded, color: Colors.white70),
                                onTap: () => _openBlog(blog),
                              );
                            },
                          ),
                        ),
                        SafeArea(
                          top: false,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: () => Navigator.of(context).pop(true),
                                icon: const Icon(Icons.check_circle_outline),
                                label: const Text('Done — refresh Shorts'),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
    );
  }
}
