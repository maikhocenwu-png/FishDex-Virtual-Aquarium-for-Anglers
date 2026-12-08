import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart' show ImageSource;
import 'package:geolocator/geolocator.dart' show Geolocator;
import 'package:location/location.dart';

import '../data/photo_service.dart';
import '../data/place_service.dart';
import '../data/store.dart';
import '../ui/catch_photo.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'species_picker_screen.dart';

// this screen is used to add a new catch or edit an existing one.
class AddCatchScreen extends StatefulWidget {
  const AddCatchScreen({super.key, this.editing});

  final CatchItem? editing;

  @override
  State<AddCatchScreen> createState() => _AddCatchScreenState();
}

class _AddCatchScreenState extends State<AddCatchScreen> {
  late String? _species;
  late DateTime _when;
  late final String _id; // made now so the photo file can be named after it
  String? _localPhoto; // a photo picked on this screen
  double? _latitude;
  double? _longitude;
  bool _saving = false;
  bool _gettingLocation = false;
  Timer? _debounce; // waits until the user pauses typing
  int _searchId = 0; // lets us ignore out-of-date search results
  bool _searching = false;
  bool _noResults = false;
  bool _searchFailed = false; // the search itself could not run
  List<PlaceSuggestion> _suggestions = const [];
  String? _pickedLabel; // place text that came from a suggestion or GPS
  late final TextEditingController _place;
  late final TextEditingController _length;
  late final TextEditingController _weight;
  late final TextEditingController _notes;

  bool get _isEdit => widget.editing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.editing;
    _species = e?.species;
    _when = e?.caughtAt ?? DateTime.now();
    _id = e?.id ?? newCatchId();
    _latitude = e?.latitude;
    _longitude = e?.longitude;
    _place = TextEditingController(text: e?.place ?? '');
    // An existing location counts as "picked": editing the text clears it.
    if (e?.latitude != null) _pickedLabel = e?.place;
    _length = TextEditingController(text: e?.length ?? '');
    _weight = TextEditingController(text: e?.weight ?? '');
    _notes = TextEditingController(text: e?.notes ?? '');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _place.dispose();
    _length.dispose();
    _weight.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickSpecies() async {
    final picked = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const SpeciesPickerScreen()),
    );
    if (picked != null) setState(() => _species = picked);
  }

  Future<void> _choosePhoto() async {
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
    if (source == null) return;
    try {
      final path = await PhotoService.pick(source, _id);
      if (path != null && mounted) setState(() => _localPhoto = path);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the camera or gallery')),
      );
    }
  }

  Widget _photoPreview() {
    if (_localPhoto != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(
          File(_localPhoto!),
          height: 150,
          width: double.infinity,
          fit: BoxFit.cover,
        ),
      );
    }
    final e = widget.editing;
    if (e != null && e.hasPhoto) return CatchPhoto(e, height: 150);
    return PhotoBox(height: 150, label: 'TAP TO ADD PHOTO');
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _when,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (d != null) {
      setState(() {
        _when = DateTime(d.year, d.month, d.day, _when.hour, _when.minute);
      });
    }
  }

  Future<void> _useCurrentLocation() async {
    if (_gettingLocation) return;
    setState(() => _gettingLocation = true);

    final location = Location();

    try {
      var serviceEnabled = await location.serviceEnabled();
      if (!serviceEnabled) {
        serviceEnabled = await location.requestService();
        if (!serviceEnabled) return;
      }

      var permission = await location.hasPermission();
      if (permission == PermissionStatus.denied) {
        permission = await location.requestPermission();
      }

      final allowed =
          permission == PermissionStatus.granted ||
          permission == PermissionStatus.grantedLimited;
      if (!allowed) {
        if (mounted) {
          // After "Don't ask again" Android never shows the pop-up again,
          // so the only way back is the app's Settings page.
          final blocked = permission == PermissionStatus.deniedForever;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                blocked
                    ? 'Location is blocked for FishDex. Turn it on in Settings.'
                    : 'Location not shared. You can enter a place name instead.',
              ),
              action: blocked
                  ? SnackBarAction(
                      label: 'Settings',
                      onPressed: Geolocator.openAppSettings,
                    )
                  : null,
            ),
          );
        }
        return;
      }

      final result = await location.getLocation();

      final lat = result.latitude;
      final lng = result.longitude;

      // Turn the GPS point into a readable name (needs internet).
      String? name;
      try {
        name = await PlaceService.reverse(lat, lng);
      } catch (_) {
        // offline: we fall back to showing the coordinates
      }

      if (mounted) {
        setState(() {
          _latitude = lat;
          _longitude = lng;
          // Fill the Place box, but never overwrite a name the user typed.
          if (_place.text.trim().isEmpty || _place.text == _pickedLabel) {
            final text =
                name ?? '${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)}';
            _place.text = text;
            _pickedLabel = text;
          }
          _suggestions = const [];
          _noResults = false;
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not get location. You can enter a place instead.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _gettingLocation = false);
    }
  }

  // Called on every keystroke in the Place box.
  void _onPlaceChanged(String text) {
    _debounce?.cancel();
    _searchId++;
    final q = text.trim();
    final fromSuggestion = text == _pickedLabel;
    setState(() {
      // The user edited a picked place, so its coordinates no longer fit
      // (and the "use current location" button comes back).
      if (_latitude != null && !fromSuggestion) {
        _pickedLabel = null;
        _latitude = null;
        _longitude = null;
      }
      _noResults = false;
      _searchFailed = false;
      _suggestions = const [];
      _searching = q.length >= 3 && !fromSuggestion;
    });
    if (_searching) {
      _debounce = Timer(const Duration(milliseconds: 500), () => _search(q));
    }
  }

  Future<void> _search(String q) async {
    final id = _searchId;
    var found = const <PlaceSuggestion>[];
    var failed = false;
    try {
      found = await PlaceService.search(
        q,
        nearLat: _latitude,
        nearLng: _longitude,
      ).timeout(const Duration(seconds: 14)); // never stay on "Searching...".
    } catch (_) {
      failed = true; // offline, or both search services refused us
    }
    if (!mounted || id != _searchId) return;
    setState(() {
      _suggestions = found;
      _searchFailed = failed;
      _noResults = !failed && found.isEmpty;
      _searching = false;
    });
  }

  void _pickSuggestion(PlaceSuggestion s) {
    _debounce?.cancel();
    _searchId++;
    _place.value = TextEditingValue(
      text: s.label,
      selection: TextSelection.collapsed(offset: s.label.length),
    );
    setState(() {
      _pickedLabel = s.label;
      _latitude = s.latitude;
      _longitude = s.longitude;
      _suggestions = const [];
      _searching = false;
      _noResults = false;
      _searchFailed = false;
    });
    FocusScope.of(context).unfocus();
  }

  Widget _placeSuggestions() {
    const style = TextStyle(fontSize: 14, color: kInk);
    return Container(
      margin: const EdgeInsets.only(top: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: kLine),
      ),
      child: Column(
        children: [
          if (_searching)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Row(
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 10),
                  Text(
                    'Searching places...',
                    style: TextStyle(fontSize: 13, color: kMuted),
                  ),
                ],
              ),
            ),
          if (_searchFailed)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Place search is not available right now (it needs an '
                'internet connection). You can still type the place.',
                style: TextStyle(fontSize: 13, color: kMuted),
              ),
            ),
          if (_noResults)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'No matching places. You can still keep what you typed.',
                style: TextStyle(fontSize: 13, color: kMuted),
              ),
            ),
          for (final s in _suggestions)
            InkWell(
              onTap: () => _pickSuggestion(s),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    const Icon(Icons.place_outlined, size: 20, color: kMuted),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        s.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: style,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (_suggestions.isNotEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 2, 12, 8),
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  '© OpenStreetMap contributors',
                  style: TextStyle(fontSize: 10, color: kMuted),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    if (_species == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please choose a species first')),
      );
      return;
    }
    setState(() => _saving = true);
    final e = widget.editing;
    late final CatchItem saved;
    try {
      if (e != null) {
        e.species = _species!; //
        e.caughtAt = _when;
        e.place = _place.text.trim();
        e.latitude = _latitude;
        e.longitude = _longitude;
        e.length = _length.text.trim();
        e.weight = _weight.text.trim();
        e.notes = _notes.text.trim();
        if (_localPhoto != null) {
          e.localPhoto = _localPhoto;
          e.photoSynced = false; // needs uploading
        }
        await store.updateCatch(e);//
        saved = e;
      } else {
        saved = CatchItem(
          id: _id,
          species: _species!,
          caughtAt: _when,
          place: _place.text.trim(),
          latitude: _latitude,
          longitude: _longitude,
          length: _length.text.trim(),
          weight: _weight.text.trim(),
          notes: _notes.text.trim(),
          localPhoto: _localPhoto,
          photoSynced: _localPhoto == null,
        );
        await store.addCatch(saved);
        homeTab.value = 0;
      }
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      final photoWaiting = saved.waiting;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            photoWaiting
                ? 'Saved on your phone. It will upload when you are back online.'
                : (_isEdit
                      ? 'Changes saved'
                      : 'Saved. A new fish joined your aquarium!'),
          ),
        ),
      );
    } catch (_) {
      store.loadAll(); // put the screen back to what is really saved
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not save. Check your internet. Length and weight must be above 0.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          TopBar(title: _isEdit ? 'Edit catch' : 'Add a catch', back: 'Cancel'),
          Expanded(
            child: SafeArea(top: false, child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GestureDetector(onTap: _choosePhoto, child: _photoPreview()),
                  const FieldLabel('Species'),
                  PickField(
                    _species ?? 'Choose a species',
                    placeholder: _species == null,
                    onTap: _pickSpecies,
                  ),
                  const FieldLabel('Date and time'),
                  PickField(fmtDateTime(_when), onTap: _pickDate),
                  const FieldLabel('Place'),
                  AppField(
                    controller: _place,
                    hint: 'Where did you catch it?',
                    onChanged: _onPlaceChanged,
                  ),
                  if (_searching ||
                      _noResults ||
                      _searchFailed ||
                      _suggestions.isNotEmpty)
                    _placeSuggestions(),
                  // Only offered while there is no location yet.
                  if (_latitude == null || _gettingLocation)
                    TextButton.icon(
                    onPressed: _gettingLocation ? null : _useCurrentLocation,
                    icon: _gettingLocation
                        ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                        : const Icon(Icons.my_location),
                    label: Text(
                      _gettingLocation
                          ? 'Getting location...'
                          : 'Use current location',
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const FieldLabel('Length (cm)'),
                            AppField(
                              controller: _length,
                              hint: 'e.g. 38',
                              keyboardType: TextInputType.number,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const FieldLabel('Weight (kg)'),
                            AppField(
                              controller: _weight,
                              hint: 'e.g. 0.9',
                              keyboardType: TextInputType.number,
                            ),
                          ],
                        ),
                      ),

                    ],
                  ),
                  const FieldLabel('Notes'),
                  AppField(
                    controller: _notes,
                    hint: 'Bait, weather, anything you want to remember',
                    maxLines: 3,
                  ),
                  const SizedBox(height: 24),
                  DarkButton(
                    _saving
                        ? 'Saving...'
                        : (_isEdit ? 'Save changes' : 'Confirm and save'),
                    onTap: _saving ? null : _save,
                  ),
                ],
              ),
            )),
          ),
        ],
      ),
    );
  }
}
