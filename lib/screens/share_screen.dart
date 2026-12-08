import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/store.dart';
import '../ui/night.dart';
import '../ui/share_card.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// A.9 Share. Shows the picture a friend would get, then hands it to the
/// phone's share sheet (WhatsApp, Photos, mail, ...).
///
/// Two things it can share:
///  * the whole aquarium, opened from the Aquarium tab;
///  * one catch, opened from Catch details ([catchId] is not null).
///
/// Everything on the card goes through the privacy switches in Profile and
/// privacy: a hidden place or a hidden photo is never drawn, and the text that
/// goes with the picture does not mention it either.
class ShareScreen extends StatefulWidget {
  const ShareScreen({super.key, this.catchId});

  /// null = share the whole aquarium; otherwise share just this catch.
  final String? catchId;

  @override
  State<ShareScreen> createState() => _ShareScreenState();
}

class _ShareScreenState extends State<ShareScreen> {
  final GlobalKey _cardKey = GlobalKey();
  final GlobalKey _buttonKey = GlobalKey();

  /// The photos the card is allowed to show, already loaded.
  List<SharePhoto> _photos = const [];

  /// Which set of photo sources [_photos] was made from.
  String _photoKey = '';

  bool _sharing = false;

  /// How many individual fish cards go along with the aquarium card.
  static const int _maxFishCards = 12;

  /// One key per fish card, so each can be drawn into its own picture.
  final Map<String, GlobalKey> _fishKeys = {};
  GlobalKey _fishKey(String id) => _fishKeys.putIfAbsent(id, GlobalKey.new);

  /// The photo (if allowed) for each fish card, already loaded.
  final Map<String, List<SharePhoto>> _fishPhotos = {};
  String _fishPhotoKey = '';

  /// The fish that get their own card when the aquarium is shared: newest first.
  List<CatchItem> _fishForCards() {
    final fish = [for (final c in store.catches) if (c.fed) c]
      ..sort((a, b) => b.caughtAt.compareTo(a.caughtAt));
    return fish.take(_maxFishCards).toList();
  }

  ShareCardData _fishData(CatchItem c) => catchShare(
    c,
    shareLocation: store.shareLocation,
    sharePhotos: store.sharePhotos,
  );

  /// Loads the photo of every fish card once per set of fish and privacy
  /// settings, after the frame is drawn.
  void _scheduleFishPhotos(List<CatchItem> fish) {
    final ids = [
      for (final c in fish) '${c.id}|${c.localPhoto}|${c.photoPath}',
    ].join(',');
    final key = '${store.sharePhotos}|$ids';
    if (key == _fishPhotoKey) return;
    _fishPhotoKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final loaded = await _resolveFishPhotos(fish);
      if (!mounted) return;
      setState(() {
        _fishPhotos
          ..clear()
          ..addAll(loaded);
      });
    });
  }

  Future<Map<String, List<SharePhoto>>> _resolveFishPhotos(
    List<CatchItem> fish,
  ) async {
    final out = <String, List<SharePhoto>>{};
    for (final c in fish) {
      out[c.id] = await _fishData(c).resolvePhotos(store.photoUrl);
    }
    return out;
  }

  /// Photos a fish card may show right now (none when photos are private).
  List<SharePhoto> _fishPhotosFor(String id) =>
      store.sharePhotos ? (_fishPhotos[id] ?? const []) : const [];

  /// The catch to share, or null when the whole aquarium is shared.
  CatchItem? get _oneCatch {
    final id = widget.catchId;
    if (id == null) return null;
    for (final c in store.catches) {
      if (c.id == id) return c;
    }
    return null;
  }

  ShareCardData _buildData() {
    final one = _oneCatch;
    if (one != null) {
      return catchShare(
        one,
        shareLocation: store.shareLocation,
        sharePhotos: store.sharePhotos,
      );
    }
    return aquariumShare(
      store.catches,
      shareLocation: store.shareLocation,
      sharePhotos: store.sharePhotos,
    );
  }

  /// Loads the photos once per set of visible photos, after the frame is drawn
  /// so the card does not get a new photo halfway through a build.
  void _schedulePhotos(ShareCardData data) {
    final key = [
      for (final c in data.photoSources) '${c.id}|${c.localPhoto}|${c.photoPath}',
    ].join(',');
    if (key == _photoKey) return;
    _photoKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final photos = await data.resolvePhotos(store.photoUrl);
      if (!mounted) return;
      setState(() => _photos = photos);
    });
  }

  /// Photos that may be shown right now. Anything else is dropped at once, so
  /// switching "Share photos" off takes the photos off the card immediately.
  List<SharePhoto> _visiblePhotos(ShareCardData data) {
    if (data.photoSources.isEmpty) return const [];
    final allowed = {for (final c in data.photoSources) c.id};
    return [
      for (final photo in _photos)
        if (allowed.contains(photo.catchId)) photo,
    ];
  }

  /// Draws the card into a PNG file, then opens the phone's share sheet.
  Future<void> _share(ShareCardData data) async {
    if (_sharing || data.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _sharing = true);
    try {
      final photos = await data.resolvePhotos(store.photoUrl);
      if (!mounted) return;
      await _precachePhotos(photos);
      if (!mounted) return;
      final fish = data.single ? <CatchItem>[] : _fishForCards();
      final fishPhotos = await _resolveFishPhotos(fish);
      for (final list in fishPhotos.values) {
        if (!mounted) return;
        await _precachePhotos(list);
      }
      if (!mounted) return;
      setState(() {
        _photos = photos;
        _fishPhotos
          ..clear()
          ..addAll(fishPhotos);
      });
      await _savePictureAndShare(data, fish);
    } catch (e) {
      debugPrint('share error: $e');
      if (!mounted) return;
      await _copyTextInstead(messenger, data);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  /// Draws one card into a PNG file in [dir].
  Future<XFile> _capture(GlobalKey key, String name, Directory dir) async {
    final boundary =
        key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) throw StateError('The card is not ready yet');
    await _waitForPaint(boundary);

    final image = await boundary.toImage(pixelRatio: 3);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (bytes == null) throw StateError('Could not draw the picture');

    final file = File(p.join(dir.path, name));
    await file.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
    return XFile(file.path, mimeType: 'image/png');
  }

  /// Saves the aquarium card and, when sharing the aquarium, a card for each
  /// fish, then opens the share sheet with all of the pictures together.
  Future<void> _savePictureAndShare(
    ShareCardData data,
    List<CatchItem> fish,
  ) async {
    final dir = await getTemporaryDirectory();
    final files = [await _capture(_cardKey, shareFileName(data), dir)];
    for (var i = 0; i < fish.length; i++) {
      final name = shareFileName(
        _fishData(fish[i]),
      ).replaceFirst('fishdex-', 'fishdex-fish${i + 1}-');
      files.add(await _capture(_fishKey(fish[i].id), name, dir));
    }

    await SharePlus.instance.share(
      ShareParams(
        files: files,
        text: data.caption,
        title: data.title,
        subject: data.title,
        sharePositionOrigin: _shareOrigin(),
      ),
    );
  }

  /// Waits until the card has really been painted, so the picture is not blank.
  ///
  /// [RenderRepaintBoundary.debugNeedsPaint] is always false in a release
  /// build, so the extra short wait is what gives the raster thread time there.
  Future<void> _waitForPaint(RenderRepaintBoundary boundary) async {
    await WidgetsBinding.instance.endOfFrame;
    for (var i = 0; i < 4 && boundary.debugNeedsPaint; i++) {
      await WidgetsBinding.instance.endOfFrame;
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  /// Loads the photos into the image cache, so drawing the card does not wait
  /// for the network. A photo that is too slow is simply left out.
  Future<void> _precachePhotos(List<SharePhoto> photos) async {
    for (final photo in photos) {
      try {
        final file = photo.file;
        final url = photo.url;
        if (file != null) {
          await precacheImage(
            FileImage(File(file)),
            context,
            onError: (_, _) {},
          ).timeout(const Duration(seconds: 3));
        } else if (url != null) {
          await precacheImage(
            NetworkImage(url),
            context,
            onError: (_, _) {},
          ).timeout(const Duration(seconds: 4));
        }
      } catch (e) {
        debugPrint('photo not ready: $e');
      }
    }
  }

  /// Where the share sheet should pop from on an iPad. Ignored elsewhere.
  Rect? _shareOrigin() {
    final box = _buttonKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// If the share sheet cannot open (for example on a device without one), the
  /// text is copied instead so the angler still gets something.
  Future<void> _copyTextInstead(
    ScaffoldMessengerState messenger,
    ShareCardData data,
  ) async {
    try {
      await Clipboard.setData(ClipboardData(text: data.caption));
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Could not open the share sheet. The text was copied.'),
        ),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not share. Please try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final missing = widget.catchId != null && _oneCatch == null;
        final data = _buildData();
        if (!missing) _schedulePhotos(data);
        final photos = _visiblePhotos(data);
        final fishCards = (missing || data.single)
            ? <CatchItem>[]
            : _fishForCards();
        if (fishCards.isNotEmpty) _scheduleFishPhotos(fishCards);
        final canShare = !missing && !data.isEmpty && !_sharing;

        return Scaffold(
          body: Column(
            children: [
              TopBar(
                title: data.single ? 'Share this catch' : 'Share preview',
                back: '<',
              ),
              Expanded(
                child: SafeArea(
                  top: false,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (missing)
                          const Text(
                            'Catch not found',
                            style: TextStyle(fontSize: 13, color: kMuted),
                          )
                        else ...[
                          Text(
                            data.single
                                ? 'This is what your friends will see when you '
                                      'share this catch'
                                : 'This is what your friends will see',
                            style: const TextStyle(
                              fontSize: 13,
                              color: kMuted,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Center(
                            // NightExempt is outside the RepaintBoundary, so
                            // the saved picture is the plain white card in
                            // night mode too.
                            child: NightExempt(
                              child: RepaintBoundary(
                                key: _cardKey,
                                child: MediaQuery.withNoTextScaling(
                                  child: ShareCard(data: data, photos: photos),
                                ),
                              ),
                            ),
                          ),
                        ],
                        if (fishCards.isNotEmpty) ...[
                          const SizedBox(height: 20),
                          Text(
                            fishCards.length == 1
                                ? 'Your fish also gets its own card, shared '
                                      'together with the aquarium'
                                : 'Each of your ${fishCards.length} newest '
                                      'fish also gets its own card, shared '
                                      'together with the aquarium',
                            style: const TextStyle(
                              fontSize: 13,
                              color: kMuted,
                            ),
                          ),
                          for (final c in fishCards) ...[
                            const SizedBox(height: 12),
                            Center(
                              child: NightExempt(
                                child: RepaintBoundary(
                                  key: _fishKey(c.id),
                                  child: MediaQuery.withNoTextScaling(
                                    child: ShareCard(
                                      data: _fishData(c),
                                      photos: _fishPhotosFor(c.id),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                        const SizedBox(height: 16),
                        // The same switches as Profile and privacy, right here,
                        // so the angler can check the card photo by photo
                        // without leaving the preview.
                        ShareSwitches(
                          shareLocation: store.shareLocation,
                          sharePhotos: store.sharePhotos,
                          onShareLocation: store.setShareLocation,
                          onSharePhotos: store.setSharePhotos,
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'These are the same switches as in Profile and '
                          'privacy.',
                          style: TextStyle(fontSize: 12, color: kMuted),
                        ),
                        const SizedBox(height: 20),
                        if (data.isEmpty && !missing) ...[
                          const Text(
                            'Add a catch first: your aquarium has no fish to '
                            'share yet.',
                            style: TextStyle(fontSize: 13, color: kMuted),
                          ),
                          const SizedBox(height: 10),
                        ],
                        DarkButton(
                          _sharing
                              ? 'Preparing the pictures...'
                              : fishCards.isEmpty
                              ? 'Share'
                              : 'Share ${fishCards.length + 1} cards',
                          key: _buttonKey,
                          enabled: canShare,
                          onTap: () => _share(data),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The two privacy switches under the preview. They change the same settings
/// as Profile and privacy, and the card redraws at once.
///
/// Kept as its own widget so it can be tested without the app's [AppStore].
class ShareSwitches extends StatelessWidget {
  const ShareSwitches({
    super.key,
    required this.shareLocation,
    required this.sharePhotos,
    required this.onShareLocation,
    required this.onSharePhotos,
  });

  final bool shareLocation;
  final bool sharePhotos;
  final ValueChanged<bool> onShareLocation;
  final ValueChanged<bool> onSharePhotos;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        InfoRow(
          title: 'Share location',
          subtitle: 'Friends see where you caught them',
          trailing: WireSwitch(
            on: shareLocation,
            onChanged: onShareLocation,
          ),
        ),
        const SizedBox(height: 8),
        InfoRow(
          title: 'Share photos',
          subtitle: 'Friends see your catch photos',
          trailing: WireSwitch(on: sharePhotos, onChanged: onSharePhotos),
        ),
      ],
    );
  }
}
