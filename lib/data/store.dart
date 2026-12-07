import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:drift/drift.dart' show Value;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'local_db.dart';

// ---------------------------------------------------------------------------
// Species (loaded from the Supabase `species` table after sign-in)
// ---------------------------------------------------------------------------

class Species {
  const Species(this.id, this.name, this.latin, this.habitat);
  final int id;
  final String name;
  final String? latin;
  final String habitat; // freshwater, saltwater, brackish, unknown
}

// ---------------------------------------------------------------------------
// Date helpers (no extra packages)
// ---------------------------------------------------------------------------

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String fmtDate(DateTime d) => '${_months[d.month - 1]} ${d.day}';

String fmtTime(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  final ap = d.hour < 12 ? 'AM' : 'PM';
  return '$h:$m $ap';
}

String fmtDateTime(DateTime d) => '${fmtDate(d)}, ${fmtTime(d)}';

/// A new unique id, made on the phone before saving (see the plan, B.2).
String newCatchId() => const Uuid().v4();

// ---------------------------------------------------------------------------
// A catch (one real fish the angler caught)
// ---------------------------------------------------------------------------

class CatchItem {
  CatchItem({
    required this.id,
    required this.species,
    required this.caughtAt,
    this.place = '',
    this.length = '',
    this.weight = '',
    this.notes = '',
    this.photoPath,
    this.localPhoto,
    this.photoSynced = true,
    this.uploaded = false,
    this.fed = false,
    this.dirty = false,
    this.latitude,
    this.longitude,
    this.lastFed,
  });

  final String id;
  String species;
  DateTime caughtAt;
  String place;
  double? latitude;
  double? longitude;
  String length;
  String weight;
  String notes;

  /// Where the photo lives in Supabase Storage (null = no uploaded photo).
  String? photoPath;

  /// A photo file on this phone (picked but maybe not uploaded yet).
  String? localPhoto;

  /// false = the phone has a photo that still has to be uploaded.
  bool photoSynced;

  bool uploaded;
  bool fed; // true = this catch has a fish in the aquarium

  /// When the angler last fed this fish (null = never). Saved on the phone
  /// and sent to the `aquarium_fish` table when online.
  DateTime? lastFed;

  /// A fish gets hungry 6 hours after it was last fed.
  static const hungryAfter = Duration(hours: 6);

  /// Hungry = never fed, or last fed 6 hours ago or more.
  bool get hungry {
    final f = lastFed;
    return f == null || DateTime.now().difference(f) >= hungryAfter;
  }

  /// true = edited on the phone, the changes are not saved online yet.
  bool dirty;

  /// true = something about this catch still has to reach Supabase.
  bool get waiting => !uploaded || dirty || needsUpload;

  bool get hasPhoto => photoPath != null || localPhoto != null;
  bool get needsUpload => localPhoto != null && !photoSynced;

  String get subtitle =>
      place.isEmpty ? fmtDate(caughtAt) : '${fmtDate(caughtAt)} - $place';

  String get sizeText {
    final parts = <String>[];
    if (length.isNotEmpty) parts.add('$length cm');
    if (weight.isNotEmpty) parts.add('$weight kg');
    return parts.isEmpty ? 'Not given' : parts.join(', ');
  }
}

// ---------------------------------------------------------------------------
// The app's data, backed by Supabase
// ---------------------------------------------------------------------------

class AppStore extends ChangeNotifier {
  SupabaseClient get _db => Supabase.instance.client;

  static const _bucket = 'catch-photos';

  List<Species> species = [];
  List<CatchItem> catches = [];
  bool loading = false;
  String? error;

  // Who is signed in.
  String userName = '';
  String userEmail = '';

  // Privacy switches. A new account shares nothing.
  bool shareLocation = false;
  bool sharePhotos = false;

  // Signed links for private photos, kept for a while so we do not ask twice.
  final Map<String, (String, DateTime)> _urlCache = {};
  final Map<String, Future<void>> _syncInFlight = {};

  // Upload progress shown on each catch.
  final Set<String> uploadingIds = {};
  final Map<String, String> syncProblems = {}; // catch id -> why it failed

  /// Short status for a catch: null when everything is uploaded.
  String? syncLabel(CatchItem c) {
    if (uploadingIds.contains(c.id)) return 'Uploading...';
    if (!c.waiting) return null;
    return syncProblems.containsKey(c.id) ? 'Upload failed' : 'Waiting to upload';
  }

  void _noteSyncResult(CatchItem c) {
    if (!c.waiting) {
      syncProblems.remove(c.id);
    } else if (c.uploaded && !c.dirty && c.needsUpload) {
      syncProblems[c.id] = 'The photo could not be uploaded yet.';
    }
  }

  // --- feeding (stored on the phone with the catch) -------------------------

  Future<void> feed(CatchItem c) => _feedFish([c]);

  Future<void> feedAllHungry() =>
      _feedFish([for (final c in catches) if (c.fed && c.hungry) c]);

  DateTime? _laterOf(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.isAfter(b) ? a : b;
  }

  /// Feeding times live in the `aquarium_fish` table (made by the database
  /// when a catch is saved). Never throws: offline just means "not yet".
  Future<Map<String, DateTime>> _fetchFishFed() async {
    try {
      final rows = await _db
          .from('aquarium_fish')
          .select('catch_id, last_fed_at');
      return {
        for (final r in rows)
          if (r['last_fed_at'] != null)
            r['catch_id'] as String: DateTime.parse(
              r['last_fed_at'] as String,
            ).toLocal(),
      };
    } catch (e) {
      debugPrint('could not load feeding times: $e');
      return {};
    }
  }

  /// Tells the server when a fish was fed. A fish exists on the server only
  /// after its catch has uploaded. Never throws; loadAll retries later.
  Future<void> _pushFed(CatchItem c) async {
    final t = c.lastFed;
    if (t == null || !c.fed) return;
    try {
      await _db
          .from('aquarium_fish')
          .update({'last_fed_at': t.toUtc().toIso8601String()})
          .eq('catch_id', c.id);
    } catch (e) {
      debugPrint('could not send feeding: $e');
    }
  }

  Future<void> _feedFish(List<CatchItem> fish) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null || fish.isEmpty) return;
    final now = DateTime.now();
    for (final c in fish) {
      c.lastFed = now;
    }
    notifyListeners();
    try {
      await _saveCache(userId: uid);
    } catch (e) {
      debugPrint('could not save feeding: $e');
    }
    await Future.wait([for (final c in fish) _pushFed(c)]);
  }

  // --- local copy on the phone ---------------------------------------------

  // The database on the phone (SQLite through Drift). Opens on first use.
  final LocalDb _local = LocalDb();

  void _sortSpecies() {
    species.sort((a, b) {
      if (a.name == 'Unidentified / Other') return -1;
      if (b.name == 'Unidentified / Other') return 1;
      return a.name.compareTo(b.name);
    });
  }

  /// Writes the current account's data to the phone database.
  ///
  /// Use upserts instead of deleting and rebuilding the whole catch table.
  /// This preserves offline catches that are not currently present in memory
  /// (for example, while an account's remote data is still being paged in).
  /// Database errors deliberately propagate to the caller: an offline-first
  /// operation must not be reported as saved when SQLite rejected the write.
  Future<void> _saveCache({String? userId}) async {
    final uid = userId ?? _db.auth.currentUser?.id;
    if (uid == null) {
      throw StateError('Cannot save the local cache without a signed-in user.');
    }
    if (_db.auth.currentUser?.id != uid) {
      throw StateError(
        'The signed-in account changed before the cache was saved.',
      );
    }
    if (_cacheUid != null && _cacheUid != uid) {
      throw StateError('The in-memory cache belongs to a different account.');
    }

    // Build immutable Drift companions before the first await. A later account
    // switch or in-memory list change cannot change which rows this write uses.
    final speciesRows = [
      for (final s in species)
        LocalSpeciesCompanion.insert(
          id: Value(s.id),
          name: s.name,
          latin: Value(s.latin),
          habitat: s.habitat,
        ),
    ];
    final catchRows = [
      for (final c in catches)
        LocalCatchesCompanion.insert(
          id: c.id,
          userId: uid,
          species: c.species,
          caughtAt: c.caughtAt,
          place: c.place,
          length: c.length,
          weight: c.weight,
          notes: c.notes,
          latitude: Value(c.latitude),
          longitude: Value(c.longitude),
          photoPath: Value(c.photoPath),
          localPhoto: Value(c.localPhoto),
          photoSynced: c.photoSynced,
          uploaded: c.uploaded,
          fed: c.fed,
          dirty: c.dirty,
          lastFed: Value(c.lastFed),
        ),
    ];

    await _local.transaction(() async {
      await _local.batch((b) {
        if (speciesRows.isNotEmpty) {
          b.insertAllOnConflictUpdate(_local.localSpecies, speciesRows);
        }
        if (catchRows.isNotEmpty) {
          b.insertAllOnConflictUpdate(_local.localCatches, catchRows);
        }
      });
    });
  }

  /// Reads the phone database, so the app has data even with no internet.
  /// This public wrapper preserves the original non-throwing behavior for any
  /// screen that calls it directly. loadAll uses the throwing helper below.
  Future<void> loadCache() async {
    try {
      await _loadCacheOrThrow();
    } catch (e) {
      debugPrint('load cache error: $e');
    }
  }

  Future<void> _loadCacheOrThrow() async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;

    final sp = await _local.select(_local.localSpecies).get();
    final rows = await (_local.select(
      _local.localCatches,
    )..where((t) => t.userId.equals(uid))).get();

    // Do not let a slow read for the previous account replace the current
    // account's in-memory data after sign-out/account switching.
    if (_db.auth.currentUser?.id != uid) return;

    species = [for (final r in sp) Species(r.id, r.name, r.latin, r.habitat)];
    _sortSpecies();
    catches = [
      for (final r in rows)
        CatchItem(
          id: r.id,
          species: r.species,
          caughtAt: r.caughtAt,
          place: r.place,
          length: r.length,
          weight: r.weight,
          notes: r.notes,
          latitude: r.latitude,
          longitude: r.longitude,
          photoPath: r.photoPath,
          localPhoto: r.localPhoto,
          photoSynced: r.photoSynced,
          uploaded: r.uploaded,
          fed: r.fed,
          dirty: r.dirty,
          lastFed: r.lastFed,
        ),
    ]..sort((a, b) => b.caughtAt.compareTo(a.caughtAt));
    _cacheUid = uid;
    notifyListeners();
  }

  /// Removes a rejected new catch from SQLite as well as memory.
  /// `_saveCache` is intentionally an upsert, so it cannot remove this row.
  Future<void> _deleteCachedCatch(String catchId, String userId) async {
    // The catch id is the primary key, but verify its owner before deleting it.
    // Keeping the check and delete in one transaction prevents another write
    // from changing the row between those two operations.
    await _local.transaction(() async {
      final existing = await (_local.select(_local.localCatches)
            ..where((t) => t.id.equals(catchId)))
          .getSingleOrNull();
      if (existing == null || existing.userId != userId) return;

      await (_local.delete(_local.localCatches)
            ..where((t) => t.id.equals(catchId)))
          .go();
    });
  }

  String? _cacheUid; // whose saved copy is loaded in memory

  // When the phone gets internet back, sync by itself.
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;

  void _startAutoSync() {
    _connectivitySubscription ??= Connectivity()
        .onConnectivityChanged
        .listen((results) {
          final online = results.any((r) => r != ConnectivityResult.none);
          if (online && _db.auth.currentUser != null) loadAll();
        });
  }

  // --- loading and saving ---------------------------------------------------

  /// Shows the saved copy, synchronizes pending changes, then refreshes online.
  /// The signed-in user is captured at the start so an account switch cannot
  /// write one user's in-memory catches into another user's cache.
  Future<void> loadAll() async {
    if (loading) return;
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;

    _startAutoSync();
    loading = true;
    error = null;
    notifyListeners();

    var serverDataLoaded = false;
    try {
      if (_cacheUid != uid) {
        try {
          await _loadCacheOrThrow();
        } catch (cacheError) {
          debugPrint('local cache unavailable; trying the server: $cacheError');
          if (_db.auth.currentUser?.id != uid) return;
          // Never leave the previous account's catches visible if its cache
          // could not be replaced with the newly signed-in account's cache.
          catches = [];
          _cacheUid = null;
        }
        if (_db.auth.currentUser?.id != uid) return;
      }

      await _syncPending(userId: uid);
      if (_db.auth.currentUser?.id != uid) return;

      final cachedSpeciesIds = {for (final s in species) s.name: s.id};
      final sp = await _db
          .from('species')
          .select('id, common_name, scientific_name, habitat')
          .order('common_name')
          .range(0, 999); // Species catalog is expected to remain below 1,000.
      if (_db.auth.currentUser?.id != uid) return;

      species = [
        for (final r in sp)
          Species(
            r['id'] as int,
            r['common_name'] as String,
            r['scientific_name'] as String?,
            r['habitat'] as String,
          ),
      ];
      _sortSpecies();
      debugPrint('species loaded: ${species.length}');

      // If the refreshed catalog adds a species or changes an ID, retry any
      // pending catch that could not be matched against the previous cache.
      final speciesIdsChanged =
          cachedSpeciesIds.length != species.length ||
          species.any((s) => cachedSpeciesIds[s.name] != s.id);
      if (speciesIdsChanged) {
        await _syncPending(userId: uid);
        if (_db.auth.currentUser?.id != uid) return;
      }

      // Remember what was already in memory when the remote request started.
      // A new catch created during pagination may upload successfully after the
      // server snapshot was taken, so it must not be dropped from this refresh.
      final catchIdsAtFetchStart = {for (final c in catches) c.id};
      final rows = await _fetchAllCatchRows();
      final fishFed = await _fetchFishFed();
      if (_db.auth.currentUser?.id != uid) return;

      final old = {for (final c in catches) c.id: c};
      final fresh = <CatchItem>[];
      final feedToSend = <CatchItem>[]; // fed on the phone, server not told yet
      for (final r in rows) {
        final item = _fromRow(r);
        final o = old[item.id];
        // Keep the later of the phone's and the server's feeding time.
        final merged = _laterOf(o?.lastFed, fishFed[item.id]);
        item.lastFed = merged;
        final serverFed = fishFed[item.id];
        if (merged != null && (serverFed == null || merged.isAfter(serverFed))) {
          feedToSend.add(item);
        }
        if (o != null) {
          o.lastFed = merged;
          if (o.dirty) {
            fresh.add(o); // Keep local edits until they are accepted online.
            continue;
          }
          if (o.localPhoto != null) {
            item.localPhoto = o.localPhoto;
            item.photoSynced = o.photoSynced;
          }
        }
        fresh.add(item);
      }

      // Keep pending items missing from the server response, including edits
      // and photo uploads. Also keep catches created during the remote request;
      // their successful upload may have happened after the server snapshot.
      final serverIds = {for (final c in fresh) c.id};
      final pending = catches.where(
        (c) =>
            !serverIds.contains(c.id) &&
            (c.waiting || !catchIdsAtFetchStart.contains(c.id)),
      );
      catches = [...pending, ...fresh]
        ..sort((a, b) => b.caughtAt.compareTo(a.caughtAt));
      serverDataLoaded = true;

      await _saveCache(userId: uid);
      await Future.wait([for (final c in feedToSend) _pushFed(c)]);
    } catch (e) {
      debugPrint('loadAll error: $e');
      if (serverDataLoaded) {
        error = 'Your data loaded, but the offline copy could not be updated.';
      } else if (catches.isEmpty) {
        error = 'Could not load your data. Check your internet connection.';
      } else {
        error =
            'Could not refresh your data. Showing saved information '
            'where available.';
      }
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// Fetches catches in pages so accounts with more than the API's default
  /// response limit do not silently lose older entries from the in-memory list.
  Future<List<Map<String, dynamic>>> _fetchAllCatchRows() async {
    const pageSize = 500;
    final allRows = <Map<String, dynamic>>[];
    var start = 0;

    while (true) {
      final page = await _db
          .from('catches')
          .select('*, species(common_name)')
          .order('caught_at', ascending: false)
          .order('id')
          .range(start, start + pageSize - 1);
      allRows.addAll(page);
      if (page.length < pageSize) return allRows;
      start += pageSize;
    }
  }

  /// Saves a new catch ON THE PHONE first, then sends it to Supabase.
  /// If SQLite cannot persist the first copy, the catch is not sent online and
  /// the method reports the failure instead of silently losing offline data.
  Future<void> addCatch(CatchItem c) async {
    final uid = _requireUserId();
    if (_speciesId(c.species) == null) throw Exception('Unknown species');
    if (catches.any((existing) => existing.id == c.id)) {
      throw StateError('A catch with this ID is already in the store.');
    }

    c.uploaded = false;
    c.fed = false;
    c.dirty = false;
    catches.insert(0, c);
    error = null;
    notifyListeners();

    try {
      await _saveCache(userId: uid);
    } catch (e) {
      if (_db.auth.currentUser?.id == uid) {
        catches.removeWhere((item) => item.id == c.id);
        error =
            'The catch could not be saved on this device. Please try again.';
        notifyListeners();
      }
      rethrow;
    }

    try {
      await _syncOne(c, userId: uid);
    } on PostgrestException {
      // The server rejected the catch (for example, a database constraint).
      // Remove it only while the same account is still active.
      if (_db.auth.currentUser?.id == uid) {
        catches.removeWhere((item) => item.id == c.id);
        notifyListeners();
      }
      try {
        await _deleteCachedCatch(c.id, uid);
      } catch (cacheError) {
        debugPrint('could not delete rejected catch from cache: $cacheError');
        if (_db.auth.currentUser?.id == uid) {
          error =
              'The server rejected this catch, but its saved offline copy could not be removed.';
          notifyListeners();
        }
      }
      rethrow;
    } catch (e) {
      // A network/photo failure does not remove the locally saved catch.
      debugPrint('saved on the phone only: $e');
    }

    if (_db.auth.currentUser?.id != uid) return;
    try {
      await _saveCache(userId: uid);
    } catch (e) {
      // The first local write succeeded, so the catch remains recoverable.
      // A successful remote insert is still safe even if this status update
      // could not be cached; a later refresh can reconcile it.
      error = c.uploaded
          ? 'The catch was uploaded, but its sync status could not be saved.'
          : 'Catch saved locally; sync status could not be saved.';
      debugPrint('could not update catch cache after add: $e');
    }
    notifyListeners();
  }

  /// Saves changes to an existing catch (no duplicate is made).
  Future<void> updateCatch(CatchItem c) async {
    final uid = _requireUserId();
    if (_speciesId(c.species) == null) throw Exception('Unknown species');

    c.dirty = true;
    error = null;
    notifyListeners();
    try {
      // Persist the edited values and dirty flag before attempting the network.
      await _saveCache(userId: uid);
    } catch (e) {
      if (_db.auth.currentUser?.id == uid) {
        error =
            'The changes could not be saved on this device. Please try again.';
        notifyListeners();
      }
      rethrow;
    }

    try {
      await _syncOne(c, userId: uid);
    } on PostgrestException {
      // Keep the edit marked as pending. Clearing dirty here would make the
      // rejected edit appear synchronized and could hide it from a later retry.
      try {
        await _saveCache(userId: uid);
      } catch (cacheError) {
        debugPrint('could not persist rejected edit status: $cacheError');
      }
      rethrow;
    } catch (e) {
      debugPrint('edit kept on the phone only: $e');
    }

    if (_db.auth.currentUser?.id != uid) return;
    try {
      await _saveCache(userId: uid);
    } catch (e) {
      error =
          'The edit remains in memory, but its sync status could not be saved.';
      debugPrint('could not update catch cache after edit: $e');
    }
    notifyListeners();
  }

  /// Try again to send everything that is waiting. Returns true if done.
  Future<bool> retryPhoto(CatchItem c) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return false;
    try {
      await _syncOne(c, userId: uid);
    } catch (e) {
      debugPrint('retry error: $e');
    }
    if (_db.auth.currentUser?.id == uid) {
      try {
        await _saveCache(userId: uid);
      } catch (e) {
        debugPrint('retry cache error: $e');
      }
    }
    notifyListeners();
    return !c.waiting;
  }

  /// Sends one catch's waiting parts: the row/edits, then the photo.
  /// Concurrent requests for the same catch share one in-flight operation.
  Future<void> _syncOne(CatchItem c, {required String userId}) async {
    if (_db.auth.currentUser?.id != userId) return;
    final inFlight = _syncInFlight[c.id];
    if (inFlight != null) {
      await inFlight;
      if (!c.waiting) return;
    }

    final operation = _performSyncOne(c, userId);
    _syncInFlight[c.id] = operation;
    uploadingIds.add(c.id);
    notifyListeners();
    try {
      await operation;
      _noteSyncResult(c);
    } catch (e) {
      syncProblems[c.id] = e is PostgrestException
          ? 'The server refused it: ${e.message}'
          : 'Could not reach the server. It will retry when you are back online.';
      rethrow;
    } finally {
      if (identical(_syncInFlight[c.id], operation)) {
        _syncInFlight.remove(c.id);
      }
      uploadingIds.remove(c.id);
      notifyListeners();
    }
  }

  Future<void> _performSyncOne(CatchItem c, String userId) async {
    if (_db.auth.currentUser?.id != userId) return;
    final sid = _speciesId(c.species);
    if (sid == null) return;

    if (!c.uploaded) {
      var rowAlreadyExisted = false;
      final insertPayload = _toRow(c, sid);
      try {
        await _db.from('catches').insert({'id': c.id, ...insertPayload});
      } on PostgrestException catch (e) {
        if (e.code != '23505') rethrow;

        // A timeout can happen after the server committed the insert. Confirm
        // that this exact catch is visible to the current user before treating
        // the duplicate-key response as a successful previous upload.
        final existing = await _db
            .from('catches')
            .select('id')
            .eq('id', c.id)
            .maybeSingle();
        if (existing == null) rethrow;
        rowAlreadyExisted = true;
      }
      if (_db.auth.currentUser?.id != userId) return;
      c.uploaded = true;
      c.fed = true;
      // A duplicate can refer to an earlier insert whose values are now stale.
      // Also preserve edits made while the insert request was in flight.
      if (rowAlreadyExisted) {
        c.dirty = true;
      } else if (mapEquals(_toRow(c, sid), insertPayload)) {
        c.dirty = false;
      }
    }

    if (c.uploaded && c.dirty) {
      final updatePayload = _toRow(c, sid);
      final updated = await _db
          .from('catches')
          .update(updatePayload)
          .eq('id', c.id)
          .select('id')
          .maybeSingle();
      if (_db.auth.currentUser?.id != userId) return;
      if (updated == null) {
        throw StateError('The catch update was not confirmed by the server.');
      }
      // Do not clear a newer edit that arrived while this update was pending.
      if (mapEquals(_toRow(c, sid), updatePayload)) c.dirty = false;
    }

    // This runs both after a new insert and after confirming an earlier insert,
    // so a duplicate response cannot strand a photo that is still pending.
    if (c.needsUpload && _db.auth.currentUser?.id == userId) {
      await _uploadPhoto(c, userId);
    }
  }

  /// Sends everything that is waiting. Network failures stop the queue; server
  /// validation failures are logged and the remaining catches still get a try.
  Future<void> _syncPending({required String userId}) async {
    for (final c in List.of(catches)) {
      if (_db.auth.currentUser?.id != userId) break;
      if (!c.waiting) continue;
      try {
        await _syncOne(c, userId: userId);
      } on PostgrestException catch (e) {
        debugPrint('sync refused for catch ${c.id}: ${e.message}');
      } catch (e) {
        debugPrint('sync stopped (offline?): $e');
        break;
      }
    }
    // A local-cache write failure should not prevent loadAll from refreshing
    // the server copy. The final cache write in loadAll reports that failure.
    if (_db.auth.currentUser?.id == userId) {
      try {
        await _saveCache(userId: userId);
      } catch (e) {
        debugPrint('could not save sync status to local cache: $e');
      }
    }
  }

  /// Uploads the local photo to `catch-photos/<user id>/<catch id>.jpg` and
  /// writes that path into the catch row. Never throws; returns success.
  Future<bool> _uploadPhoto(CatchItem c, String userId) async {
    final local = c.localPhoto;
    if (local == null || _db.auth.currentUser?.id != userId) return false;
    try {
      final path = '$userId/${c.id}.jpg';
      await _db.storage
          .from(_bucket)
          .upload(
            path,
            File(local),
            fileOptions: const FileOptions(
              contentType: 'image/jpeg',
              upsert: true, // replacing a photo overwrites the same path
            ),
          );
      if (_db.auth.currentUser?.id != userId) return false;
      final updated = await _db
          .from('catches')
          .update({'photo_path': path})
          .eq('id', c.id)
          .select('id')
          .maybeSingle();
      if (_db.auth.currentUser?.id != userId || updated == null) return false;
      // The user may have selected a replacement while the upload was running.
      if (c.localPhoto != local) return false;
      c.photoPath = path;
      c.photoSynced = true;
      _urlCache.remove(path);
      return true;
    } catch (e) {
      debugPrint('photo upload error: $e');
      return false;
    }
  }

  /// A temporary link to a private photo (valid 1 hour; reused for 50 min).
  Future<String?> photoUrl(String path) async {
    final hit = _urlCache[path];
    if (hit != null && hit.$2.isAfter(DateTime.now())) return hit.$1;
    try {
      final url = await _db.storage.from(_bucket).createSignedUrl(path, 3600);
      _urlCache[path] = (url, DateTime.now().add(const Duration(minutes: 50)));
      return url;
    } catch (e) {
      debugPrint('signed url error: $e');
      return null;
    }
  }

  /// Forget everything (used on sign out so nobody sees the last user's data).
  void clear() {
    catches = [];
    userName = '';
    userEmail = '';
    shareLocation = false;
    sharePhotos = false;
    error = null;
    uploadingIds.clear();
    syncProblems.clear();
    _urlCache.clear();
    _cacheUid = null;
    notifyListeners();
  }

  void changed() => notifyListeners();

  void setShareLocation(bool v) {
    shareLocation = v;
    notifyListeners();
  }

  void setSharePhotos(bool v) {
    sharePhotos = v;
    notifyListeners();
  }

  // --- helpers: convert between the app's CatchItem and a database row -----

  String _requireUserId() {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) throw StateError('You must be signed in to save catches.');
    return uid;
  }

  int? _speciesId(String name) {
    for (final s in species) {
      if (s.name == name) return s.id;
    }
    return null;
  }

  Map<String, dynamic> _toRow(CatchItem c, int speciesId) => {
    'species_id': speciesId,
    'caught_at': c.caughtAt.toUtc().toIso8601String(),
    'location_text': c.place.isEmpty ? null : c.place,
    'latitude': c.latitude,
    'longitude': c.longitude,
    'length_cm': double.tryParse(c.length),
    'weight_kg': double.tryParse(c.weight),
    'notes': c.notes.isEmpty ? null : c.notes,
  };

  CatchItem _fromRow(Map<String, dynamic> r) {
    final sp = r['species'] as Map<String, dynamic>?;
    return CatchItem(
      id: r['id'] as String,
      species: (sp?['common_name'] as String?) ?? 'Unknown',
      caughtAt: DateTime.parse(r['caught_at'] as String).toLocal(),
      place: (r['location_text'] as String?) ?? '',
      latitude: (r['latitude'] as num?)?.toDouble(),
      longitude: (r['longitude'] as num?)?.toDouble(),
      length: _numText(r['length_cm']),
      weight: _numText(r['weight_kg']),
      notes: (r['notes'] as String?) ?? '',
      photoPath: r['photo_path'] as String?,
      uploaded: true,
      fed: true,
    );
  }

  String _numText(Object? v) {
    if (v == null) return '';
    final n = v as num;
    return n == n.roundToDouble() ? n.toInt().toString() : n.toString();
  }
}

final AppStore store = AppStore();

// Which bottom tab is showing on the main screen: 0 = Catches, 1 = Aquarium.
final ValueNotifier<int> homeTab = ValueNotifier<int>(0);
