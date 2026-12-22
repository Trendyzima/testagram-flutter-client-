import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;

import '../../core/app_config.dart';
import '../auth/auth_legal_documents.dart';

typedef LegalPolicyLoader = Future<Map<String, dynamic>> Function(String slug);

class LegalDocumentScreen extends StatefulWidget {
  const LegalDocumentScreen({
    super.key,
    required this.slug,
    this.loader,
  });

  final String slug;
  final LegalPolicyLoader? loader;

  @override
  State<LegalDocumentScreen> createState() => _LegalDocumentScreenState();
}

class _LegalDocumentScreenState extends State<LegalDocumentScreen> {
  late Future<AuthLegalDocument> _document;

  @override
  void initState() {
    super.initState();
    _document = _load();
  }

  Future<AuthLegalDocument> _load() async {
    final Map<String, dynamic> payload;
    if (widget.loader != null) {
      payload = await widget.loader!(widget.slug);
    } else {
      final response = await http.get(
        AppConfig.backendOrigin.resolve('/api/legal-documents/${widget.slug}'),
        headers: const {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) {
        throw StateError('The current policy could not be loaded (HTTP ${response.statusCode}).');
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) throw const FormatException('Invalid policy response.');
      payload = Map<String, dynamic>.from(decoded);
    }

    final document = AuthLegalDocument.fromJson(payload);
    if (document.slug != widget.slug || document.version.trim().isEmpty ||
        document.title.trim().isEmpty || document.contentHtml.trim().isEmpty) {
      throw StateError('The published policy response is incomplete.');
    }
    return document;
  }

  void _retry() => setState(() => _document = _load());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Policies & transparency')),
      body: FutureBuilder<AuthLegalDocument>(
        future: _document,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError || !snapshot.hasData) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.policy_outlined, size: 40),
                    const SizedBox(height: 12),
                    const Text('This policy is temporarily unavailable.'),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _retry,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            );
          }
          final document = snapshot.data!;
          return SelectionArea(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(document.title, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text('Version ${document.version} · Effective ${document.effectiveDate}',
                    style: Theme.of(context).textTheme.bodySmall),
                const Divider(height: 28),
                Text(document.readableText, style: Theme.of(context).textTheme.bodyMedium),
              ],
            ),
          );
        },
      ),
    );
  }
}
