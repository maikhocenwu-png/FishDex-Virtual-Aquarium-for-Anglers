import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

/// The app-wide night mode switch. It belongs to the phone (not to an
/// account), so it is also right on the Sign in screen. Saved in a small file.
class AppLook extends ChangeNotifier {
  bool night = false;

  Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/app_look.json');
  }

  Future<void> load() async {
    try {
      final f = await _file();
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString());
        if (j is Map) night = j['night'] == true;
      }
    } catch (_) {
      // No saved setting (or a broken file) just means day mode.
    }
  }

  void setNight(bool value) {
    if (night == value) return;
    night = value;
    notifyListeners();
    _save();
  }

  Future<void> _save() async {
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode({'night': night}));
    } catch (_) {
      // Not worth an error: the setting just will not be remembered.
    }
  }
}

final AppLook appLook = AppLook();

// Night mode inverts every color in the app: white becomes black and dark text
// becomes light. Inverting twice gives the original colors back exactly, which
// is how photos, the map, the aquarium and the share card keep their real
// colors (see NightExempt).
const _flip = ColorFilter.matrix(<double>[
  -1, 0, 0, 0, 255, //
  0, -1, 0, 0, 255,
  0, 0, -1, 0, 255,
  0, 0, 0, 1, 0,
]);
const _unflip = _flip;
const _same = ColorFilter.mode(Color(0x00000000), BlendMode.dst);

/// Wraps the whole app (see app.dart). The widget tree under it stays the same
/// in day and night mode, only the filter changes, so nothing is rebuilt from
/// scratch and no screen loses its place.
class NightFilter extends StatelessWidget {
  const NightFilter({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appLook,
      builder: (context, _) => ColorFiltered(
        colorFilter: appLook.night ? _flip : _same,
        child: child,
      ),
    );
  }
}

class _ExemptScope extends InheritedWidget {
  const _ExemptScope({required super.child});

  @override
  bool updateShouldNotify(_ExemptScope oldWidget) => false;
}

/// Keeps the real colors of its child in night mode: photos, the map, fish
/// and the tank. Inside another NightExempt it does nothing, because undoing
/// the flip twice would flip the colors again.
class NightExempt extends StatelessWidget {
  const NightExempt({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (context.getInheritedWidgetOfExactType<_ExemptScope>() != null) {
      return child;
    }
    return ListenableBuilder(
      listenable: appLook,
      builder: (context, _) => ColorFiltered(
        colorFilter: appLook.night ? _unflip : _same,
        child: _ExemptScope(child: child),
      ),
    );
  }
}
