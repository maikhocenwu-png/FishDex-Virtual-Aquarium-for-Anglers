import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_location_marker/flutter_map_location_marker.dart';
import 'package:geolocator/geolocator.dart' show Geolocator;
import 'package:latlong2/latlong.dart';
import 'package:location/location.dart';

import 'catch_details_screen.dart';
import '../data/store.dart';
import '../ui/night.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> with WidgetsBindingObserver {
  final MapController mapControl = MapController();
  final Location _location = Location();
  final DraggableScrollableController _catchesSheetController =
      DraggableScrollableController();
  StreamSubscription<LocationData>? _locationSubscription;

  // Keep the camera within the zoom levels supported by the public
  // OpenStreetMap raster tiles.
  static const double _minimumMapZoom = 0.0;
  static const double _maximumMapZoom = 19.0;
  static const int _maximumNativeTileZoom = 19;

  bool isLoading = true;
  bool _mapReady = false;
  bool _didCenterOnLocation = false;
  bool _locationPermissionGranted = false;
  bool _isRequestingLocation = false;
  bool _returningFromSettings = false;
  LatLng? _currentLocation;
  String _searchQuery = '';
  bool _didCenterOnSavedCatch = false;
  String? _selectedCatchId;

  String _selectedCategory = 'All';

  bool _hasValidCoordinates(CatchItem catchItem) {
    final latitude = catchItem.latitude;
    final longitude = catchItem.longitude;

    return latitude != null &&
        longitude != null &&
        latitude.isFinite &&
        longitude.isFinite &&
        latitude >= -90 &&
        latitude <= 90 &&
        longitude >= -180 &&
        longitude <= 180;
  }

  CatchItem? _mostRecentCatchWithLocation(Iterable<CatchItem> catches) {
    CatchItem? mostRecent;

    for (final catchItem in catches) {
      if (!_hasValidCoordinates(catchItem)) continue;

      if (mostRecent == null ||
          catchItem.caughtAt.isAfter(mostRecent.caughtAt)) {
        mostRecent = catchItem;
      }
    }

    return mostRecent;
  }

  List<String> get _categories => [
    'All',
    ...{
      for (final c in store.catches)
        if (_hasValidCoordinates(c)) c.species,
    },
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    store.addListener(_handleStoreChanged);
    _initializeLocation();
  }

  void _handleStoreChanged() {
    // Catch data may load after the map has already opened (for example, from
    // the offline cache). Recheck the fallback center when the store changes.
    _centerOnSavedCatchIfNeeded();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _returningFromSettings) {
      _returningFromSettings = false;
      _initializeLocation();
    }
  }

  static const Duration _initialLocationTimeout = Duration(seconds: 10);

  Future<void> _initializeLocation({
    bool showLocationFailureMessage = false,
  }) async {
    if (_isRequestingLocation) return;
    _isRequestingLocation = true;

    try {
      // Do not put a timeout around the permission prompt itself: the user
      // may need more than a few seconds to respond to the system dialog.
      final permitted = await _checktheRequestPermissions();

      if (!mounted) return;

      if (!permitted) {
        await _locationSubscription?.cancel();
        _locationSubscription = null;
        _finishLocationLoading();
        return;
      }

      // Avoid having more than one listener after the user retries location
      // access or returns from the system Settings app.
      await _locationSubscription?.cancel();
      if (!mounted) return;

      // Listen for subsequent position updates, but do not rely on the stream
      // to provide the first position. Some devices take time to emit its
      // first event (or may not emit one at all).
      _locationSubscription = _location.onLocationChanged.listen(
        _handleLocationUpdate,
        onError: (Object error) {
          // A stream error should not leave the map's loading indicator up.
          _finishLocationLoading();
          if (showLocationFailureMessage) {
            _showLocationMessage(
              'Could not determine your current location. Please try again.',
            );
          }
        },
        onDone: _finishLocationLoading,
      );

      try {
        final initialLocation = await _location.getLocation().timeout(
          _initialLocationTimeout,
        );
        _handleLocationUpdate(initialLocation);
      } on TimeoutException {
        // Keep listening for a later stream update, but let the user use the
        // map while the device continues trying to establish its position.
        _finishLocationLoading();
        if (showLocationFailureMessage) {
          _showLocationMessage(
            'Could not determine your current location yet. Please try again.',
          );
        }
      } catch (_) {
        // A one-time location failure should not prevent later stream updates.
        _finishLocationLoading();
        if (showLocationFailureMessage) {
          _showLocationMessage(
            'Could not determine your current location. Please try again.',
          );
        }
      }
    } catch (_) {
      // Location is optional for viewing saved catches. Keep the map usable
      // even when the platform location service throws an exception.
      _finishLocationLoading();
      if (showLocationFailureMessage) {
        _showLocationMessage(
          'Location is currently unavailable. You can still view saved catches.',
        );
      }
    } finally {
      _isRequestingLocation = false;
    }
  }

  void _handleLocationUpdate(LocationData locationData) {
    if (!_locationPermissionGranted) return;

    final latitude = locationData.latitude;
    final longitude = locationData.longitude;

    if (!latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      _finishLocationLoading();
      return;
    }

    if (!mounted) return;

    setState(() {
      _currentLocation = LatLng(latitude, longitude);
      isLoading = false;
    });

    _centerOnCurrentLocation();
  }

  void _finishLocationLoading() {
    if (!mounted || !isLoading) return;
    setState(() => isLoading = false);
  }

  Future<bool> _checktheRequestPermissions() async {
    var serviceEnabled = await _location.serviceEnabled();

    if (!serviceEnabled) {
      serviceEnabled = await _location.requestService();
      if (!serviceEnabled) {
        if (mounted && _locationPermissionGranted) {
          setState(() {
            _locationPermissionGranted = false;
            _currentLocation = null;
          });
        }
        _showLocationServicesDisabledMessage();
        return false;
      }
    }

    var permissionGranted = await _location.hasPermission();

    if (permissionGranted == PermissionStatus.denied) {
      permissionGranted = await _location.requestPermission();
    }

    final allowed =
        permissionGranted == PermissionStatus.granted ||
        permissionGranted == PermissionStatus.grantedLimited;

    if (mounted && _locationPermissionGranted != allowed) {
      setState(() {
        if (allowed) _didCenterOnLocation = false;
        _locationPermissionGranted = allowed;
        if (!allowed) _currentLocation = null;
      });
    }

    if (!allowed) {
      _showLocationPermissionMessage(permissionGranted);
    }

    return allowed;
  }

  void _showLocationServicesDisabledMessage() {
    if (!mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text(
            'Location services are turned off. You can still view saved catches.',
          ),
          action: SnackBarAction(
            label: 'Settings',
            onPressed: () =>
                unawaited(_openSystemSettings(locationServices: true)),
          ),
        ),
      );
  }

  void _showLocationPermissionMessage(PermissionStatus permission) {
    if (!mounted) return;

    final permanentlyDenied = permission == PermissionStatus.deniedForever;
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            permanentlyDenied
                ? 'Location access is blocked for FishDex. Enable it in app Settings to show your current position.'
                : 'Location permission was not granted. Saved catch markers remain available.',
          ),
          action: permanentlyDenied
              ? SnackBarAction(
                  label: 'Settings',
                  onPressed: () =>
                      unawaited(_openSystemSettings(locationServices: false)),
                )
              : null,
        ),
      );
  }

  Future<void> _openSystemSettings({
    required bool locationServices,
  }) async {
    _returningFromSettings = true;

    try {
      final bool opened;
      if (locationServices) {
        opened = await Geolocator.openLocationSettings();
      } else {
        opened = await Geolocator.openAppSettings();
      }

      if (!opened) {
        _returningFromSettings = false;
        _showLocationMessage(
          locationServices
              ? 'Could not open Location Settings. Please enable device location manually.'
              : 'Could not open app Settings. Please open FishDex settings manually.',
        );
      }
    } catch (_) {
      _returningFromSettings = false;
      _showLocationMessage(
        locationServices
            ? 'Could not open Location Settings. Please enable device location manually.'
            : 'Could not open app Settings. Please open FishDex settings manually.',
      );
    }
  }

  void _showLocationMessage(String message) {
    if (!mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _userCurrentLocation() async {
    if (_isRequestingLocation) return;

    // Refresh the permission/service state instead of relying only on a
    // previously cached position. This also handles access changed outside
    // FishDex while the app was in the background.
    _didCenterOnLocation = false;
    await _initializeLocation(showLocationFailureMessage: true);

    final location = _currentLocation;
    if (location != null && _mapReady) {
      mapControl.move(location, 15);
    }
  }

  void _centerOnCurrentLocation() {
    final location = _currentLocation;

    if (!_mapReady || location == null || _didCenterOnLocation) return;

    _didCenterOnLocation = true;
    mapControl.move(location, 15);
  }

  void _centerOnSavedCatchIfNeeded() {
    if (!_mapReady ||
        _currentLocation != null ||
        _didCenterOnSavedCatch) {
      return;
    }

    final latestCatch = _mostRecentCatchWithLocation(store.catches);
    if (latestCatch == null) return;

    final fallbackLocation = LatLng(
      latestCatch.latitude!,
      latestCatch.longitude!,
    );
    _didCenterOnSavedCatch = true;

    // Move after the current frame. This method can be called from a store
    // notification while Flutter is rebuilding the map's catch markers.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_mapReady || _currentLocation != null) return;
      mapControl.move(fallbackLocation, 12);
    });
  }

  Future<void> _selectCatchOnMap(CatchItem catchItem) async {
    if (!_hasValidCoordinates(catchItem)) {
      _showLocationMessage(
        'This catch does not have saved coordinates, so it cannot be shown on the map.',
      );
      return;
    }

    if (!_mapReady) {
      _showLocationMessage('The map is still loading. Please try again.');
      return;
    }

    setState(() => _selectedCatchId = catchItem.id);

    // Collapse the catch panel so the selected marker is visible after the
    // map moves. The controller may not be attached during initial layout.
    if (_catchesSheetController.isAttached &&
        _catchesSheetController.size > 0.12) {
      await _catchesSheetController.animateTo(
        0.12,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }

    if (!mounted || !_mapReady) return;

    mapControl.move(
      LatLng(catchItem.latitude!, catchItem.longitude!),
      15,
    );
  }

  void _openCatchDetails(CatchItem catchItem) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CatchDetailsScreen(catchId: catchItem.id),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    store.removeListener(_handleStoreChanged);
    _locationSubscription?.cancel();
    _catchesSheetController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final query = _searchQuery.trim().toLowerCase();

        final visibleCatches = store.catches.where((c) {
          final matchesCategory =
              _selectedCategory == 'All' || c.species == _selectedCategory;
          final matchesSearch = query.isEmpty ||
              c.species.toLowerCase().contains(query) ||
              c.place.toLowerCase().contains(query);

          return matchesCategory && matchesSearch;
        }).toList();

        // Use the newest saved catch with valid coordinates when current
        // location is unavailable. This is based on all saved catches rather
        // than the active search/filter so the initial view remains useful.
        final latestCatchWithLocation =
            _mostRecentCatchWithLocation(store.catches);
        final savedCatchCenter = latestCatchWithLocation == null
            ? null
            : LatLng(
                latestCatchWithLocation.latitude!,
                latestCatchWithLocation.longitude!,
              );
        final double initialZoom;
        if (_currentLocation != null) {
          initialZoom = 15.0;
        } else if (savedCatchCenter != null) {
          initialZoom = 12.0;
        } else {
          initialZoom = 4.0;
        }

        final catchesWithLocation = visibleCatches.where(
          _hasValidCoordinates,
        );

        return Scaffold(
          appBar: AppBar(
            foregroundColor: const Color(0xFFEDEDED),
            title: const Text(
              'Map',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: Colors.black,
              ),
            ),
            leading: IconButton(
              icon: const Text(
                '<',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: () => Navigator.of(context).maybePop(),
              tooltip: 'Back',
            ),
          ),
          body: Stack(
            children: [
              NightExempt(
                child: FlutterMap(
                mapController: mapControl,
                options: MapOptions(
                  initialCenter: _currentLocation ??
                      savedCatchCenter ??
                      const LatLng(0, 0),
                  initialZoom: initialZoom,
                  minZoom: _minimumMapZoom,
                  maxZoom: _maximumMapZoom,
                  onMapReady: () {
                    _mapReady = true;
                    _centerOnCurrentLocation();
                    _centerOnSavedCatchIfNeeded();
                  },
                ),
                children: [
                  TileLayer(
                    urlTemplate:
                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    minZoom: _minimumMapZoom,
                    maxZoom: _maximumMapZoom,
                    maxNativeZoom: _maximumNativeTileZoom,
                    userAgentPackageName: 'com.fishdexteam.fishdex',
                  ),
                  MarkerLayer(
                    markers: catchesWithLocation.map((c) {
                      return Marker(
                        point: LatLng(c.latitude!, c.longitude!),
                        width: 110,
                        height: 55,
                        child: GestureDetector(
                          onTap: () => _openCatchDetails(c),
                          child: Column(
                            children: [
                              Icon(
                                Icons.location_pin,
                                color: c.id == _selectedCatchId
                                    ? Colors.blue
                                    : Colors.red,
                                size: c.id == _selectedCatchId ? 38 : 32,
                              ),
                              Text(
                                c.species,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  backgroundColor: Colors.white,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  if (_locationPermissionGranted)
                    CurrentLocationLayer(
                      style: const LocationMarkerStyle(
                        markerSize: Size(20, 20),
                        markerDirection: MarkerDirection.heading,
                      ),
                    ),
                  // Required by OpenStreetMap's tile policy. Top-left because the
                  // bottom of the map is covered by the Catches panel.
                  const Align(
                    alignment: Alignment.topLeft,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Color(0x99FFFFFF), // white, 60% opaque
                        borderRadius: BorderRadius.only(
                          bottomRight: Radius.circular(6),
                        ),
                      ),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 3,
                        ),
                        child: Text(
                          '© OpenStreetMap contributors',
                          style: TextStyle(fontSize: 11, color: Colors.black87),
                        ),
                      ),
                    ),
                  ),
                ],
                ),
              ),

              if (isLoading)
                const Center(child: CircularProgressIndicator()),

              // Bottom panel: drag upward to expand.
              DraggableScrollableSheet(
                controller: _catchesSheetController,
                initialChildSize: 0.12,
                minChildSize: 0.12,
                maxChildSize: 0.75,
                snap: true,
                snapSizes: const [0.12, 0.75],
                builder: (context, scrollController) {
                  return Material(
                    color: Colors.white,
                    elevation: 12,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(20),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListView(
                      controller: scrollController,
                      padding: EdgeInsets.zero,
                      children: [
                        const SizedBox(height: 10),
                        Center(
                          child: Container(
                            width: 40,
                            height: 5,
                            decoration: BoxDecoration(
                              color: Colors.grey,
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: Text(
                            'Catches',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                          child: TextField(
                            decoration: InputDecoration(
                              hintText: 'Search catches',
                              prefixIcon: const Icon(Icons.search),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              isDense: true,
                            ),
                            onChanged: (value) {
                              setState(() => _searchQuery = value);
                            },
                          ),
                        ),
                        SizedBox(
                          height: 52,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            children: _categories.map((category) {
                              return Padding(
                                padding:
                                const EdgeInsets.symmetric(horizontal: 4),
                                child: ChoiceChip(
                                  label: Text(category),
                                  selected: _selectedCategory == category,
                                  onSelected: (_) {
                                    setState(() {
                                      _selectedCategory = category;
                                    });
                                  },
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                        if (visibleCatches.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('No saved catches yet.'),
                          )
                        else
                          ...visibleCatches.map((c) {
                            final hasLocation = _hasValidCoordinates(c);

                            return ListTile(
                              leading: Icon(
                                hasLocation ? Icons.location_on : Icons.location_off,
                                color: hasLocation ? Colors.blue : Colors.grey,
                              ),
                              title: Text(c.species),
                              subtitle: Text(
                                c.place.isEmpty
                                    ? (hasLocation
                                        ? 'Place not provided'
                                        : 'No map location saved')
                                    : c.place,
                              ),
                              onTap: () => unawaited(_selectCatchOnMap(c)),
                              trailing: IconButton(
                                icon: const Icon(Icons.info_outline),
                                tooltip: 'View catch details',
                                onPressed: () => _openCatchDetails(c),
                              ),
                            );
                          }),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton(
            elevation: 0,
            onPressed: _userCurrentLocation,
            backgroundColor: Colors.blue,
            child: const Icon(
              Icons.my_location,
              size: 30,
              color: Colors.white,
            ),
          ),
        );
      },
    );
  }
}
