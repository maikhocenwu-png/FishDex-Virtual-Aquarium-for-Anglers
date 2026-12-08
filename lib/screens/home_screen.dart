import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../data/store.dart';
import '../ui/aquarium_extras.dart';
import '../ui/catch_photo.dart';
import '../ui/night.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'add_catch_screen.dart';
import 'catch_details_screen.dart';
import 'compare_screen.dart';
import 'map_screen.dart';
import 'profile_screen.dart';
import 'share_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  void _open(BuildContext context, Widget screen) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: homeTab,
      builder: (context, tab, _) {
        return Scaffold(
          body: Column(
            children: [
              TopBar(
                title: tab == 0 ? 'My catches' : 'My aquarium',
                trailing: GestureDetector(
                  onTap: () => _open(context, const ProfileScreen()),
                  child: const Text(
                    'Profile',
                    style: TextStyle(fontSize: 16, color: kInk),
                  ),
                ),
              ),
              Expanded(
                child: tab == 0
                    ? _CatchesTab(open: (s) => _open(context, s))
                    : _AquariumTab(open: (s) => _open(context, s)),
              ),
            ],
          ),
          bottomNavigationBar: BottomTabs(
            index: tab,
            onChanged: (i) => homeTab.value = i,
          ),
        );
      },
    );
  }
}

class _CatchesTab extends StatefulWidget {
  const _CatchesTab({required this.open});

  final void Function(Widget screen) open;

  @override
  State<_CatchesTab> createState() => _CatchesTabState();
}

class _CatchesTabState extends State<_CatchesTab> {
  String _query = '';
  String _species = 'All';
  String _range = 'Any time';

  static const _ranges = ['Any time', 'Last 7 days', 'Last 30 days', 'This year'];

  bool _inRange(DateTime d) {
    final now = DateTime.now();
    if (_range == 'Last 7 days') {
      return now.difference(d) <= const Duration(days: 7);
    }
    if (_range == 'Last 30 days') {
      return now.difference(d) <= const Duration(days: 30);
    }
    if (_range == 'This year') return d.year == now.year;
    return true;
  }

  void Function(Widget screen) get open => widget.open;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final all = store.catches;
        // Filter chips: only species the user has actually caught.
        final speciesList = <String>{for (final c in all) c.species}.toList()
          ..sort();
        final selected = speciesList.contains(_species) ? _species : 'All';
        final q = _query.trim().toLowerCase();
        final items = [
          for (final c in all)
            if ((selected == 'All' || c.species == selected) &&
                _inRange(c.caughtAt) &&
                (q.isEmpty ||
                    '${c.species} ${c.place} ${c.notes}'
                        .toLowerCase()
                        .contains(q)))
              c,
        ];
        return RefreshIndicator(
          onRefresh: store.loadAll,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              if (store.loading) const LinearProgressIndicator(),
              if (store.error != null) ...[
                Text(
                  store.error!,
                  style: const TextStyle(color: Color(0xFFB00020)),
                ),
                const SizedBox(height: 8),
                OutlinePill(
                  'Reload',
                  height: 40,
                  fontSize: 14,
                  onTap: store.loadAll,
                ),
                const SizedBox(height: 12),
              ],
              DarkButton(
                '+ Add a catch',
                onTap: () => open(const AddCatchScreen()),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinePill(
                      'Map',
                      height: 40,
                      fontSize: 14,
                      onTap: () => open(const MapScreen()),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinePill(
                      'Compare',
                      height: 40,
                      fontSize: 14,
                      onTap: () => open(const CompareScreen()),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              AppField(
                hint: 'Search species, place or notes',
                onChanged: (v) => setState(() => _query = v),
              ),
              if (speciesList.length > 1) ...[
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final name in ['All', ...speciesList])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(name),
                            selected: selected == name,
                            onSelected: (_) => setState(() => _species = name),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final r in _ranges)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(r),
                          selected: _range == r,
                          onSelected: (_) => setState(() => _range = r),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                items.length == all.length
                    ? '${all.length} catches'
                    : '${items.length} of ${all.length} catches',
                style: const TextStyle(fontSize: 12, color: kMuted),
              ),
              const SizedBox(height: 8),
              if (items.isEmpty && all.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(
                      'No catches match your search.',
                      style: TextStyle(fontSize: 14, color: kMuted),
                    ),
                  ),
                ),
              for (final c in items) ...[
                CatchCard(
                  title: c.species,
                  subtitle: c.subtitle,
                  tag: store.syncLabel(c),
                  species: c.species,
                  leading: c.hasPhoto
                      ? CatchPhoto(c, height: 60, width: 60)
                      : null,
                  onTap: () => open(CatchDetailsScreen(catchId: c.id)),
                ),
                const SizedBox(height: 10),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _AquariumTab extends StatefulWidget {
  const _AquariumTab({required this.open});

  final void Function(Widget screen) open;

  @override
  State<_AquariumTab> createState() => _AquariumTabState();
}

/// One swimming fish: its top-left corner in pixels, which way it faces
/// (1 = right, -1 = left) and how fast it swims (pixels per second).
class _Swimmer {
  _Swimmer(this.x, this.y, this.dir, this.speed) : targetY = y;

  double x;
  double y;
  double dir;
  double speed;
  double targetY;
  double untilNewTarget = 0;
}

/// One pellet of fish food sinking through the tank.
class _Food {
  _Food(this.x, this.y);

  double x;
  double y;
  double resting = 0; // seconds spent lying on the sand
}

class _AquariumTabState extends State<_AquariumTab>
    with SingleTickerProviderStateMixin {
  static const _fishWidth = 96.0;
  static const _fishHeight = 78.0; // the fish plus its name under it
  static const _decorSize = 56.0;
  static const _sand = 26.0;

  final _random = math.Random();
  final _swimmers = <String, _Swimmer>{};
  final _food = <_Food>[];

  // Seconds since the tab opened. Everything that moves repaints from this.
  final _clock = ValueNotifier<double>(0);
  late final AnimationController _ticker;
  double _last = 0;
  double _w = 0;
  double _h = 0;
  List<CatchItem> _fish = const [];
  bool _decorating = false;
  DecorItem? _selected; // the decoration picked in decoration mode

  void Function(Widget screen) get open => widget.open;

  @override
  void initState() {
    super.initState();
    aquariumPrefs.ensureLoaded().then((_) => aquariumPrefs.sync());
    // The controller is only used as a steady "every frame" clock.
    _ticker = AnimationController(vsync: this, duration: const Duration(hours: 1))
      ..addListener(_tick)
      ..repeat();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  void _tick() {
    final now = (_ticker.lastElapsedDuration?.inMicroseconds ?? 0) / 1000000;
    final dt = (now - _last).clamp(0.0, 0.05).toDouble();
    _last = now;
    if (_w > 0 && _h > 0 && dt > 0) _step(dt);
    _clock.value = now;
  }

  _Swimmer _newSwimmer(double maxX, double maxY) {
    return _Swimmer(
      _random.nextDouble() * maxX,
      4 + _random.nextDouble() * (maxY - 4),
      _random.nextBool() ? 1 : -1,
      18 + _random.nextDouble() * 22,
    );
  }

  // Moves the food and the fish forward by dt seconds.
  void _step(double dt) {
    final floor = _h - _sand - 4;
    for (final f in _food) {
      if (f.y < floor) {
        f.y += 55 * dt;
        f.x += math.sin(f.y / 18) * 6 * dt;
      } else {
        f.resting += dt;
      }
    }
    _food.removeWhere((f) => f.resting > 6);

    final maxX = _w - _fishWidth;
    final maxY = _h - _sand - _fishHeight;
    if (maxX <= 0 || maxY <= 8) return;

    for (final c in _fish) {
      final s = _swimmers.putIfAbsent(c.id, () => _newSwimmer(maxX, maxY));

      // The pellet closest to this fish's mouth, if there is any.
      final mouthX = s.x + (s.dir > 0 ? _fishWidth * 0.92 : _fishWidth * 0.08);
      final mouthY = s.y + _fishWidth * 0.25;
      _Food? goal;
      var best = double.infinity;
      for (final f in _food) {
        if (f.y < 0) continue; // still above the water
        final d = (f.x - mouthX).abs() + (f.y - mouthY).abs();
        if (d < best) {
          best = d;
          goal = f;
        }
      }

      if (goal != null) {
        final dx = goal.x - mouthX;
        final dy = goal.y - mouthY;
        if (dx.abs() + dy.abs() < 14) {
          // Eaten. A hungry fish that eats is fed (and that syncs).
          _food.remove(goal);
          if (c.hungry) store.feed(c);
          continue;
        }
        if (dx.abs() > 8) s.dir = dx > 0 ? 1 : -1;
        s.x += dx.clamp(-90 * dt, 90 * dt).toDouble();
        s.y += dy.clamp(-70 * dt, 70 * dt).toDouble();
      } else {
        // Nothing to eat: cruise, turn at the glass, drift to a new depth.
        s.x += s.dir * s.speed * dt;
        if (s.x <= 0) {
          s.x = 0;
          s.dir = 1;
        }
        if (s.x >= maxX) {
          s.x = maxX;
          s.dir = -1;
        }
        s.untilNewTarget -= dt;
        if (s.untilNewTarget <= 0) {
          s.targetY = 4 + _random.nextDouble() * (maxY - 4);
          s.untilNewTarget = 2 + _random.nextDouble() * 4;
          if (_random.nextDouble() < 0.2) s.dir = -s.dir;
        }
        s.y += (s.targetY - s.y) * math.min(1.0, dt * 0.8);
      }
      s.x = s.x.clamp(0.0, maxX).toDouble();
      s.y = s.y.clamp(4.0, maxY).toDouble();
    }
  }

  // Tapping the water drops a few pellets from the top, where you tapped.
  void _dropFood(TapUpDetails d) {
    if (_decorating || _fish.isEmpty || _w < 40) return;
    final x = d.localPosition.dx;
    for (var i = 0; i < 6 && _food.length < 40; i++) {
      final spread = (x + (_random.nextDouble() - 0.5) * 44);
      _food.add(
        _Food(spread.clamp(6.0, _w - 6).toDouble(), -_random.nextDouble() * 36),
      );
    }
  }

  Widget _fishAt(CatchItem c, bool night) {
    final s = _swimmers[c.id];
    if (s == null) return const SizedBox.shrink();
    return Positioned(
      left: s.x,
      top: s.y,
      child: GestureDetector(
        onTap: () => open(CatchDetailsScreen(catchId: c.id)),
        child: SizedBox(
          width: _fishWidth,
          child: Column(
            children: [
              // Unflipped fish face right.
              Transform.flip(
                flipX: s.dir < 0,
                child: FishShape(species: c.species, width: _fishWidth),
              ),
              const SizedBox(height: 2),
              Text(
                c.species,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  color: night ? const Color(0xFFE6EEF2) : kInk,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (c.hungry)
                Text(
                  'Hungry',
                  style: TextStyle(
                    fontSize: 10,
                    color: night
                        ? const Color(0xFFFDBA74)
                        : const Color(0xFF9A3412),
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // A decoration. It only reacts to touch in decoration mode: drag to move
  // it, long-press to remove it. Outside decoration mode it is locked.
  Widget _decorAt(DecorItem d, double w, double h) {
    final freeW = w - _decorSize;
    final freeH = h - _decorSize;
    return Positioned(
      left: d.x * freeW,
      top: d.y * freeH,
      child: IgnorePointer(
        ignoring: !_decorating,
        child: GestureDetector(
          onTap: () => setState(() => _selected = d),
          onPanStart: (_) => setState(() => _selected = d),
          onPanUpdate: (u) => aquariumPrefs.moveDecor(
            d,
            u.delta.dx / freeW,
            u.delta.dy / freeH,
          ),
          onPanEnd: (_) => aquariumPrefs.saveNow(),
          onLongPress: () {
            if (_selected == d) _selected = null;
            aquariumPrefs.removeDecor(d);
          },
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: !_decorating
                  ? null
                  : _selected == d
                  ? Border.all(color: Colors.white, width: 2.5)
                  : Border.all(color: Colors.white54),
              borderRadius: BorderRadius.circular(8),
            ),
            child: DecorArt(
              d.type,
              size: _decorSize,
              clock: _clock,
              phase: (d.hashCode % 628) / 100,
            ),
          ),
        ),
      ),
    );
  }

  void _finishDecorating() {
    aquariumPrefs.saveNow();
    setState(() {
      _decorating = false;
      _selected = null;
    });
  }

  void _removeSelected() {
    final d = _selected;
    if (d == null) return;
    _selected = null;
    aquariumPrefs.removeDecor(d);
  }

  void _removeAll() {
    _selected = null;
    aquariumPrefs.clearDecor();
  }

  void _chooseLook() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListenableBuilder(
          listenable: aquariumPrefs,
          builder: (context, _) => Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Tank style',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final l in tankLooks)
                      ChoiceChip(
                        label: Text(l.name),
                        selected: aquariumPrefs.look == l.name,
                        onSelected: (_) => aquariumPrefs.setLook(l.name),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // The tank itself. t goes from 0 (day) to 1 (night) while it fades.
  Widget _tank(List<CatchItem> fish, TankLook look, bool night, double t) {
    return NightExempt(
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.lerp(look.day[0], look.night[0], t)!,
              Color.lerp(look.day[1], look.night[1], t)!,
            ],
          ),
          border: Border.all(color: kLine),
          borderRadius: BorderRadius.circular(16),
        ),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth;
            final h = box.maxHeight;
            _w = w;
            _h = h;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: _decorating ? null : _dropFood,
              child: Stack(
                children: [
                  // Moving background: light rays, bubbles, swaying seaweed.
                  Positioned.fill(
                    child: CustomPaint(painter: _WaterPainter(_clock, t)),
                  ),
                  for (final d in aquariumPrefs.decor) _decorAt(d, w, h),
                  // Darkens the scenery at night.
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: Color.fromRGBO(0, 0, 25, 0.5 * t),
                      ),
                    ),
                  ),
                  // The fish swim: this part repaints on every frame.
                  Positioned.fill(
                    child: IgnorePointer(
                      ignoring: _decorating,
                      child: ValueListenableBuilder<double>(
                        valueListenable: _clock,
                        builder: (context, _, _) => Stack(
                          children: [for (final c in fish) _fishAt(c, night)],
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(painter: _FoodPainter(_clock, _food)),
                    ),
                  ),
                  if (fish.isEmpty)
                    Center(
                      child: Text(
                        'No fish yet.\nAdd a catch to fill your aquarium.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: night ? const Color(0xFFE6EEF2) : kInk,
                        ),
                      ),
                    ),
                  // The lamp's light, fading in with t.
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Opacity(
                        opacity: t,
                        child: const CustomPaint(painter: TankGlowPainter()),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Center(
                        child: CustomPaint(
                          size: const Size(44, 52),
                          painter: TankLampPainter(t),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _decorBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        children: [
          // Tap an item to add it to the tank.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final type in decorTypes)
                  InkWell(
                    onTap: () => aquariumPrefs.addDecor(type),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      child: Column(
                        children: [
                          DecorArt(type, size: 36),
                          Text(type, style: const TextStyle(fontSize: 10)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: OutlinePill(
                  'Remove',
                  height: 40,
                  fontSize: 14,
                  onTap: _selected == null ? null : _removeSelected,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinePill(
                  'Remove all',
                  height: 40,
                  fontSize: 14,
                  onTap: aquariumPrefs.decor.isEmpty ? null : _removeAll,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinePill(
                  'Done',
                  height: 40,
                  fontSize: 14,
                  onTap: _finishDecorating,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([store, aquariumPrefs, appLook]),
      builder: (context, _) {
        final fish = store.catches.where((c) => c.fed).toList();
        _fish = fish;
        final hungryCount = fish.where((c) => c.hungry).length;
        final look = lookNamed(aquariumPrefs.look);
        // Night mode is the app-wide switch in Profile.
        final night = appLook.night;
        return Column(
          children: [
            Expanded(
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(end: night ? 1 : 0),
                duration: const Duration(milliseconds: 700),
                builder: (context, t, _) => _tank(fish, look, night, t),
              ),
            ),
            if (_decorating)
              _decorBar()
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinePill(
                        'Style',
                        height: 40,
                        fontSize: 14,
                        onTap: _chooseLook,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinePill(
                        'Decorate',
                        height: 40,
                        fontSize: 14,
                        onTap: () => setState(() => _decorating = true),
                      ),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: _decorating
                  ? const Text(
                      'Decoration mode: tap an item to add it, tap one in the tank to '
                      'select it, drag to move it, then Remove. Press Done to '
                      'lock everything in place.',
                      style: TextStyle(fontSize: 12, color: kMuted),
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                hungryCount == 0
                                    ? '${fish.length} fish, all fed'
                                    : '${fish.length} fish, $hungryCount hungry',
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: kMuted,
                                ),
                              ),
                              const Text(
                                'Tap the water to drop food',
                                style: TextStyle(fontSize: 11, color: kMuted),
                              ),
                            ],
                          ),
                        ),
                        OutlinePill(
                          'Feed all',
                          width: 96,
                          height: 40,
                          fontSize: 14,
                          onTap: hungryCount == 0 ? null : store.feedAllHungry,
                        ),
                        const SizedBox(width: 8),
                        OutlinePill(
                          'Share',
                          width: 96,
                          height: 40,
                          fontSize: 14,
                          onTap: () => open(const ShareScreen()),
                        ),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}

/// The moving scenery: light rays from the surface, rising bubbles, and sand
/// with seaweed that sways. [night] is 0 (day) to 1 (night); the rays fade out.
class _WaterPainter extends CustomPainter {
  _WaterPainter(this.clock, this.night) : super(repaint: clock);

  final ValueNotifier<double> clock;
  final double night;

  @override
  void paint(Canvas canvas, Size size) {
    final t = clock.value;
    final w = size.width;
    final h = size.height;

    if (night < 1) {
      for (var i = 0; i < 3; i++) {
        final x = w * (0.15 + 0.33 * i) + math.sin(t * 0.25 + i * 2) * 24;
        final alpha = (0.07 + 0.04 * math.sin(t * 0.7 + i * 1.7)) * (1 - night);
        canvas.drawPath(
          Path()
            ..moveTo(x, 0)
            ..lineTo(x + 46, 0)
            ..lineTo(x - 34, h)
            ..lineTo(x - 80, h)
            ..close(),
          Paint()..color = Color.fromRGBO(255, 255, 255, alpha),
        );
      }
    }

    final bubble = Paint()
      ..color = const Color(0x59FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (var i = 0; i < 14; i++) {
      final speed = 16 + (i * 7 % 11) * 3.0;
      final y = h - ((t * speed + (i * 53 % 97) / 97 * h) % h);
      final x = ((i * 0.173 + i * i * 0.011) % 1) * w + math.sin(t * 1.3 + i) * 6;
      canvas.drawCircle(Offset(x, y), 2.0 + i % 3, bubble);
    }

    canvas.drawRect(
      Rect.fromLTWH(0, h - 26, w, 26),
      Paint()..color = const Color(0xFFE9D9A6),
    );
    final weed = Paint()
      ..color = const Color(0xFF3E9B5A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    for (final fx in const [0.1, 0.45, 0.8]) {
      final x = w * fx;
      final sway = math.sin(t * 1.6 + fx * 10) * 7;
      canvas.drawPath(
        Path()
          ..moveTo(x, h - 24)
          ..quadraticBezierTo(x + 8 + sway, h - 44, x + sway * 1.6, h - 62),
        weed,
      );
    }
  }

  @override
  bool shouldRepaint(_WaterPainter old) => old.night != night;
}

/// The pellets of fish food. It repaints with the clock, like the fish.
class _FoodPainter extends CustomPainter {
  _FoodPainter(this.clock, this.food) : super(repaint: clock);

  final ValueNotifier<double> clock;
  final List<_Food> food;

  @override
  void paint(Canvas canvas, Size size) {
    for (final f in food) {
      if (f.y < -4) continue;
      final alpha = (1 - f.resting / 6).clamp(0.0, 1.0).toDouble();
      canvas.drawCircle(
        Offset(f.x, f.y),
        3.5,
        Paint()..color = Color.fromRGBO(200, 120, 43, alpha),
      );
    }
  }

  @override
  bool shouldRepaint(_FoodPainter old) => true;
}
