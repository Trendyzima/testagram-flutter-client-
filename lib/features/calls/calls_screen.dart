import 'package:material_ui/material_ui.dart';

import '../../core/backend_api.dart';

class CallsScreen extends StatelessWidget {
  const CallsScreen({super.key, required BackendApi api});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Audio & video calls')),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.call_end_outlined, size: 44),
            const SizedBox(height: 16),
            Text(
              'Calling is not available yet',
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            const Text(
              'The current Main API does not expose call signaling, call history or TURN-session routes. '
              'The legacy generic capability backend is not a production dependency. '
              'Voice, video and Audio Spaces will be enabled after their native Main API and device-security contracts are implemented.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    ),
  );
}
