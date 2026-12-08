import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:image_picker/image_picker.dart' show ImageSource;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/photo_service.dart';
import 'night.dart';
import 'theme.dart';

// ---------------------------------------------------------------------------
// Tank looks: each has a day pair and a night pair of colors (top, bottom).
// ---------------------------------------------------------------------------

class TankLook {
  const TankLook(this.name, this.day, this.night);

  final String name;
  final List<Color> day;
  final List<Color> night;
}

const tankLooks = [
  TankLook(
    'Ocean',
    [Color(0xFFBFE6F5), Color(0xFF4AA3C7)],
    [Color(0xFF0B1E3A), Color(0xFF06101F)],
  ),
  TankLook(
    'Lake',
    [Color(0xFFCDE8D0), Color(0xFF5E9C8E)],
    [Color(0xFF10241F), Color(0xFF07120F)],
  ),
  TankLook(
    'Sunset',
    [Color(0xFFFFD3A5), Color(0xFFFD6585)],
    [Color(0xFF2B1B3F), Color(0xFF120A22)],
  ),
  TankLook(
    'Tropical',
    [Color(0xFFA8F0E0), Color(0xFF1CB5A8)],
    [Color(0xFF06302E), Color(0xFF021514)],
  ),
];

TankLook lookNamed(String name) {
  for (final l in tankLooks) {
    if (l.name == name) return l;
  }
  return tankLooks.first;
}

// ---------------------------------------------------------------------------
// Decorations placed in the tank
// ---------------------------------------------------------------------------

const decorTypes = ['Plant', 'Rock', 'Chest', 'Shell', 'Starfish'];

/// x and y are fractions (0 to 1) of the free space in the tank, so a
/// decoration stays in the same relative spot on any screen size.
class DecorItem {
  DecorItem(this.type, this.x, this.y);

  final String type;
  double x;
  double y;
}

/// Aquarium settings: tank look, decorations and the profile picture. They
/// are saved in a small file per account on this phone. The look and the
/// decorations are also copied to Supabase (table aquarium_settings) so every
/// phone signed in to the account shows the same tank. The profile picture
/// stays on this phone.
class AquariumPrefs extends ChangeNotifier {
  String look = 'Ocean';
  final List<DecorItem> decor = [];
  String? profilePhoto;
  String? _uid;

  /// When the tank style or decorations last changed (milliseconds). The
  /// newer copy, on this phone or in Supabase, wins when the two are compared.
  int modified = 0;
  bool _syncing = false;

  String? _currentUid() {
    try {
      return Supabase.instance.client.auth.currentUser?.id;
    } catch (_) {
      return null;
    }
  }

  Future<File> _file(String uid) async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/aquarium_$uid.json');
  }

  static List<DecorItem> _readDecor(Object? d) {
    final out = <DecorItem>[];
    if (d is List) {
      for (final e in d) {
        if (e is Map && e['type'] is String && e['x'] is num && e['y'] is num) {
          out.add(
            DecorItem(
              e['type'] as String,
              (e['x'] as num).toDouble(),
              (e['y'] as num).toDouble(),
            ),
          );
        }
      }
    }
    return out;
  }

  List<Map<String, Object>> _decorJson() => [
    for (final d in decor) {'type': d.type, 'x': d.x, 'y': d.y},
  ];

  /// Loads the signed-in account's settings from this phone (once per
  /// account). [sync] then compares them with the copy in Supabase.
  Future<void> ensureLoaded() async {
    final uid = _currentUid();
    if (uid == null || uid == _uid) return;
    _uid = uid;
    look = 'Ocean';
    decor.clear();
    profilePhoto = null;
    modified = 0;
    try {
      final f = await _file(uid);
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString());
        if (j is Map) {
          final l = j['look'];
          if (l is String) look = l;
          final p = j['profilePhoto'];
          if (p is String && File(p).existsSync()) profilePhoto = p;
          decor.addAll(_readDecor(j['decor']));
          final m = j['modified'];
          // Settings saved before syncing existed count as "older than now".
          modified = m is num ? m.toInt() : (decor.isNotEmpty ? 1 : 0);
        }
      }
    } catch (_) {
      // A missing or broken settings file just means default settings.
    }
    if (_uid != uid) return;
    notifyListeners();
  }

  /// Keeps the tank style and decorations the same on every phone signed in to
  /// this account. The newer copy wins. If the Supabase table does not exist
  /// yet, or there is no internet, nothing happens: the phone keeps its copy.
  Future<void> sync() async {
    final uid = _uid;
    if (uid == null || _syncing) return;
    _syncing = true;
    try {
      final row = await Supabase.instance.client
          .from('aquarium_settings')
          .select('look, decor, modified')
          .eq('user_id', uid)
          .maybeSingle();
      if (_uid != uid) return;
      final remote = row == null ? 0 : ((row['modified'] as num?)?.toInt() ?? 0);
      if (row != null && remote > modified) {
        final l = row['look'];
        if (l is String) look = l;
        decor
          ..clear()
          ..addAll(_readDecor(row['decor']));
        modified = remote;
        notifyListeners();
        await _writeLocal();
      } else if (modified > remote) {
        await _push();
      }
    } catch (_) {
      // Offline, or the table is not there: try again next time.
    } finally {
      _syncing = false;
    }
  }

  Future<void> _push() async {
    final uid = _uid;
    if (uid == null) return;
    try {
      await Supabase.instance.client.from('aquarium_settings').upsert({
        'user_id': uid,
        'look': look,
        'decor': _decorJson(),
        'modified': modified,
      });
    } catch (_) {
      // Not uploaded: sync() sends it the next time the aquarium opens.
    }
  }

  Future<void> _writeLocal() async {
    final uid = _uid;
    if (uid == null) return;
    try {
      final f = await _file(uid);
      await f.writeAsString(
        jsonEncode({
          'look': look,
          'profilePhoto': profilePhoto,
          'modified': modified,
          'decor': _decorJson(),
        }),
      );
    } catch (_) {
      // Settings are a nice extra: failing to save them is not worth an error.
    }
  }

  Future<void> _save() async {
    modified = DateTime.now().millisecondsSinceEpoch;
    await _writeLocal();
    await _push();
  }

  void _changed() {
    notifyListeners();
    _save();
  }

  void setLook(String name) {
    look = name;
    _changed();
  }

  void addDecor(String type) {
    if (decor.length >= 12) return;
    final i = decor.length;
    decor.add(DecorItem(type, 0.15 + (i % 5) * 0.17, 0.78 + (i % 3) * 0.07));
    _changed();
  }

  void moveDecor(DecorItem d, double dx, double dy) {
    d.x = (d.x + dx).clamp(0.0, 1.0).toDouble();
    d.y = (d.y + dy).clamp(0.0, 1.0).toDouble();
    notifyListeners();
  }

  void saveNow() => _save();

  void removeDecor(DecorItem d) {
    decor.remove(d);
    _changed();
  }

  void clearDecor() {
    decor.clear();
    _changed();
  }

  void setProfilePhoto(String path) {
    profilePhoto = path;
    notifyListeners();
    _writeLocal(); // the picture stays on this phone, so no upload
  }
}

final AquariumPrefs aquariumPrefs = AquariumPrefs();

// ---------------------------------------------------------------------------
// Drawing: decorations, the lamp and its glow
// ---------------------------------------------------------------------------

/// Draws one decoration. Give it the tank's [clock] (seconds) and it moves:
/// plants sway, the starfish wiggles, the shell rocks and the chest lets out
/// bubbles. Without a clock it stands still (used in the menu).
class DecorArt extends StatelessWidget {
  const DecorArt(this.type, {super.key, this.size = 56, this.clock, this.phase = 0});

  final String type;
  final double size;
  final ValueNotifier<double>? clock;

  /// Shifts the movement so two plants do not sway in step.
  final double phase;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(size, size),
      painter: _DecorPainter(type, clock, phase),
    );
  }
}

class _DecorPainter extends CustomPainter {
  _DecorPainter(this.type, this.clock, this.phase) : super(repaint: clock);

  final String type;
  final ValueNotifier<double>? clock;
  final double phase;

  @override
  void paint(Canvas canvas, Size s) {
    final t = clock?.value ?? 0;
    // Everything is drawn on a 56 x 56 grid, then scaled to fit.
    canvas.scale(s.width / 56, s.height / 56);
    final fill = Paint();
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    switch (type) {
      case 'Plant':
        line
          ..color = const Color(0xFF3E9B5A)
          ..strokeWidth = 4;
        // Each blade stays fixed at the bottom and swings at the top.
        final a = math.sin(t * 1.8 + phase) * 6;
        final b = math.sin(t * 1.5 + phase + 1.3) * 6;
        final c = math.sin(t * 2.1 + phase + 2.6) * 6;
        canvas.drawPath(
          Path()
            ..moveTo(28, 54)
            ..quadraticBezierTo(18 + a * 0.5, 32, 14 + a, 8),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(28, 54)
            ..quadraticBezierTo(32 + b * 0.5, 28, 28 + b, 4),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(28, 54)
            ..quadraticBezierTo(40 + c * 0.5, 32, 44 + c, 10),
          line,
        );
      case 'Rock':
        fill.color = const Color(0xFF8C8C8C);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTRB(6, 28, 50, 54),
            const Radius.circular(13),
          ),
          fill,
        );
        fill.color = const Color(0xFFA9A9A9);
        canvas.drawOval(const Rect.fromLTRB(14, 30, 34, 40), fill);
      case 'Chest':
        fill.color = const Color(0xFF8B5A2B);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTRB(8, 30, 48, 54),
            const Radius.circular(3),
          ),
          fill,
        );
        fill.color = const Color(0xFF6B4423);
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            const Rect.fromLTRB(8, 18, 48, 34),
            topLeft: const Radius.circular(12),
            topRight: const Radius.circular(12),
          ),
          fill,
        );
        fill.color = const Color(0xFFE0B040);
        canvas.drawRect(const Rect.fromLTRB(26, 30, 30, 54), fill);
        canvas.drawRect(const Rect.fromLTRB(24, 28, 32, 38), fill);
        // Two bubbles rising out of the chest.
        final bubble = Paint()
          ..color = const Color(0xB3FFFFFF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2;
        for (var i = 0; i < 2; i++) {
          final rise = (t * 14 + i * 14 + phase * 5) % 28;
          canvas.drawCircle(
            Offset(28 + math.sin(t * 2 + i + phase) * 4, 16 - rise),
            2.5 - rise / 20,
            bubble,
          );
        }
      case 'Shell':
        // Rocks gently around its bottom point.
        canvas.translate(28, 52);
        canvas.rotate(math.sin(t * 1.1 + phase) * 0.07);
        canvas.translate(-28, -52);
        fill.color = const Color(0xFFF3A6B8);
        canvas.drawPath(
          Path()
            ..moveTo(28, 52)
            ..lineTo(6, 30)
            ..quadraticBezierTo(28, 0, 50, 30)
            ..close(),
          fill,
        );
        line
          ..color = const Color(0xFFD97A93)
          ..strokeWidth = 1.5;
        for (final p in const [
          Offset(12, 28),
          Offset(19, 18),
          Offset(28, 14),
          Offset(37, 18),
          Offset(44, 28),
        ]) {
          canvas.drawLine(const Offset(28, 52), p, line);
        }
      case 'Starfish':
        // Wiggles and pulses a little.
        canvas.translate(28, 30);
        canvas.rotate(math.sin(t * 0.9 + phase) * 0.18);
        final pulse = 1 + math.sin(t * 1.6 + phase) * 0.05;
        canvas.scale(pulse, pulse);
        canvas.translate(-28, -30);
        fill.color = const Color(0xFFF08A3C);
        final star = Path();
        for (var i = 0; i < 10; i++) {
          final r = i.isEven ? 24.0 : 10.0;
          final a = -math.pi / 2 + i * math.pi / 5;
          final p = Offset(28 + r * math.cos(a), 30 + r * math.sin(a));
          if (i == 0) {
            star.moveTo(p.dx, p.dy);
          } else {
            star.lineTo(p.dx, p.dy);
          }
        }
        star.close();
        canvas.drawPath(star, fill);
    }
  }

  @override
  bool shouldRepaint(_DecorPainter old) =>
      old.type != type || old.phase != phase;
}

/// A soft yellow light spreading down from the lamp at the top of the tank.
class TankGlowPainter extends CustomPainter {
  const TankGlowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(
      center: Offset(size.width / 2, 0),
      radius: size.height * 0.8,
    );
    final paint = Paint()
      ..shader = const RadialGradient(
        colors: [Color(0x66FFE9A8), Color(0x00FFE9A8)],
      ).createShader(rect);
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// The lamp hanging at the top. [on] goes from 0 (off) to 1 (on) while the
/// night animation plays, so the bulb fades from grey to bright yellow.
class TankLampPainter extends CustomPainter {
  TankLampPainter(this.on);

  final double on;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    canvas.drawLine(
      Offset(cx, 0),
      Offset(cx, 14),
      Paint()
        ..color = const Color(0xFF7A8790)
        ..strokeWidth = 2,
    );
    canvas.drawPath(
      Path()
        ..moveTo(cx - 8, 14)
        ..lineTo(cx + 8, 14)
        ..lineTo(cx + 16, 30)
        ..lineTo(cx - 16, 30)
        ..close(),
      Paint()..color = const Color(0xFF5F6B73),
    );
    final bulb = Color.lerp(
      const Color(0xFFB8C2C8),
      const Color(0xFFFFE066),
      on,
    )!;
    canvas.drawCircle(Offset(cx, 36), 7, Paint()..color = bulb);
  }

  @override
  bool shouldRepaint(TankLampPainter old) => old.on != on;
}

// ---------------------------------------------------------------------------
// Profile picture (kept on this phone)
// ---------------------------------------------------------------------------

Future<void> changeProfilePhoto(BuildContext context) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Wrap(
        children: [
          ListTile(
            leading: const Icon(Icons.photo_camera),
            title: const Text('Take a photo'),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library),
            title: const Text('Choose from gallery'),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return;
  try {
    final path = await PhotoService.pick(source, 'profile');
    if (path != null) aquariumPrefs.setProfilePhoto(path);
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not open the camera or gallery')),
    );
  }
}

/// The round profile picture at the top of the Profile screen.
class ProfilePhoto extends StatelessWidget {
  const ProfilePhoto({super.key});

  @override
  Widget build(BuildContext context) {
    aquariumPrefs.ensureLoaded();
    return ListenableBuilder(
      listenable: aquariumPrefs,
      builder: (context, _) {
        final path = aquariumPrefs.profilePhoto;
        return Center(
          child: GestureDetector(
            onTap: () => changeProfilePhoto(context),
            child: Column(
              children: [
                NightExempt(
                  child: CircleAvatar(
                    radius: 44,
                    backgroundColor: kTag,
                    backgroundImage: path == null
                        ? null
                        : FileImage(File(path)),
                    child: path == null
                        ? const Icon(Icons.person, size: 44, color: kMuted)
                        : null,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Change photo',
                  style: TextStyle(fontSize: 12, color: kMuted),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
