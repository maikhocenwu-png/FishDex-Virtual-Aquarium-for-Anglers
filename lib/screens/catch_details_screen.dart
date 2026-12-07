import 'package:material_ui/material_ui.dart';

import '../data/store.dart';
import '../ui/catch_photo.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'add_catch_screen.dart';
import 'share_screen.dart';

/// A.5 Catch details
class CatchDetailsScreen extends StatelessWidget {
  const CatchDetailsScreen({super.key, required this.catchId});

  final String catchId;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final matches = store.catches.where((c) => c.id == catchId);
        if (matches.isEmpty) {
          return const Scaffold(body: Center(child: Text('Catch not found')));
        }
        final c = matches.first;
        return Scaffold(
          body: Column(
            children: [
              const TopBar(title: 'Catch details', back: '<'),
              Expanded(
                child: SafeArea(top: false, child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    CatchPhoto(
                      c,
                      height: 320,
                      fit: BoxFit.contain,
                      tapToZoom: true,
                    ),
                    const SizedBox(height: 14),
                    Text(
                      c.species,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: kInk,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        if (c.fed) Tag(c.hungry ? 'Hungry' : 'Fed'),
                        Tag(store.syncLabel(c) ?? 'Uploaded'),
                      ],
                    ),
                    if (store.syncProblems[c.id] != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        store.syncProblems[c.id]!,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFFB00020),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    InfoRow(title: 'Caught', subtitle: fmtDateTime(c.caughtAt)),
                    const SizedBox(height: 8),
                    InfoRow(
                      title: 'Place',
                      subtitle: c.place.isEmpty ? 'Not given' : c.place,
                    ),
                    const SizedBox(height: 8),
                    InfoRow(title: 'Size', subtitle: c.sizeText),
                    const SizedBox(height: 8),
                    InfoRow(
                      title: 'Notes',
                      subtitle: c.notes.isEmpty ? 'None' : c.notes,
                    ),
                    const SizedBox(height: 20),
                    if (c.fed && c.hungry) ...[
                      DarkButton('Feed fish', onTap: () => store.feed(c)),
                      const SizedBox(height: 10),
                    ],
                    DarkButton(
                      'Edit catch',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => AddCatchScreen(editing: c),
                        ),
                      ),
                    ),
                    if (c.waiting) ...[
                      const SizedBox(height: 10),
                      OutlinePill(
                        'Retry upload',
                        onTap: () async {
                          final messenger = ScaffoldMessenger.of(context);
                          final ok = await store.retryPhoto(c);
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(
                                ok
                                    ? 'Uploaded'
                                    : 'Still offline. It will upload when you are back online.',
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                    const SizedBox(height: 10),
                    OutlinePill(
                      'Share this catch',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ShareScreen(catchId: c.id),
                        ),
                      ),
                    ),
                  ],
                )),
              ),
            ],
          ),
        );
      },
    );
  }
}
