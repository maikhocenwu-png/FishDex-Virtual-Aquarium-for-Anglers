import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/store.dart';
import '../ui/aquarium_extras.dart';
import '../ui/night.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'auth_screens.dart';

/// A.10 Profile and privacy
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        return Scaffold(
          body: Column(
            children: [
              const TopBar(title: 'Profile and privacy', back: '<'),
              Expanded(
                child: SafeArea(top: false, child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    const ProfilePhoto(),
                    const SizedBox(height: 16),
                    InfoRow(
                      title: store.userName,
                      subtitle: store.userEmail.isEmpty
                          ? null
                          : store.userEmail,
                    ),
                    const SizedBox(height: 24),
                    const Text(
                      'Share cards',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: kInk,
                      ),
                    ),
                    const SizedBox(height: 12),
                    InfoRow(
                      title: 'Show catch location',
                      subtitle: 'Include where you fished on shared cards',
                      trailing: WireSwitch(
                        on: store.shareLocation,
                        onChanged: store.setShareLocation,
                      ),
                    ),
                    const SizedBox(height: 8),
                    InfoRow(
                      title: 'Show photos',
                      subtitle: 'Include your catch photos on shared cards',
                      trailing: WireSwitch(
                        on: store.sharePhotos,
                        onChanged: store.setSharePhotos,
                      ),
                    ),
                    const SizedBox(height: 24),
                    const Text(
                      'Appearance',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: kInk,
                      ),
                    ),
                    const SizedBox(height: 12),
                    ListenableBuilder(
                      listenable: appLook,
                      builder: (context, _) => InfoRow(
                        title: 'Night mode',
                        subtitle: 'Dark colors for the whole app and the aquarium',
                        trailing: WireSwitch(
                          on: appLook.night,
                          onChanged: appLook.setNight,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    OutlinePill(
                      'Sign out',
                      onTap: () async {
                        final waiting = store.catches
                            .where((c) => c.waiting)
                            .length;
                        if (waiting > 0) {
                          final leave = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Catches not uploaded yet'),
                              content: Text(
                                '$waiting ${waiting == 1 ? 'catch is' : 'catches are'} '
                                'still waiting to upload. They stay saved on this '
                                'phone and upload the next time you sign in here '
                                'with the same account.',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Stay signed in'),
                                ),
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('Sign out anyway'),
                                ),
                              ],
                            ),
                          );
                          if (leave != true) return;
                        }
                        try {
                          store.clear();
                          await Supabase.instance.client.auth.signOut();
                        } catch (_) {}
                        if (context.mounted) {
                          Navigator.of(context).pushAndRemoveUntil(
                            MaterialPageRoute(
                              builder: (_) => const SignInScreen(),
                            ),
                            (_) => false,
                          );
                        }
                      },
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
