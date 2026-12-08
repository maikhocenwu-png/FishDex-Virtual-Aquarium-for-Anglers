import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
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
  StreamSubscription<LocationData>? _locationSubscription;

  bool isLoading = true;
  bool _mapReady = false;
  bool _didCenterOnLocation = false;
  bool _locationPermissionGranted = false;
  bool _isRequestingLocation = false;
  bool _returningFromSettings = false;
  LatLng? _currentLocation;
  String _searchQuery = '';

  String _selectedCategory = 'All';

  List<String> get _categories => [
    'All',
    ...{
      for (final c in store.catches)
        if (c.latitude != null && c.longitude != null) c.species,
    },
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeLocation();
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

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _locationSubscription?.cancel();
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

        final catchesWithLocation = visibleCatches.where(
              (c) => c.latitude != null && c.longitude != null,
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
                  initialCenter: _currentLocation ?? const LatLng(0, 0),
                  initialZoom: 4,
                  minZoom: 0,
                  maxZoom: 100,
                  onMapReady: () {
                    _mapReady = true;
                    _centerOnCurrentLocation();
                  },
                ),
                children: [
                  TileLayer(
                    urlTemplate:
                    'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'com.fishdexteam.fishdex',
                  ),
                  MarkerLayer(
                    markers: catchesWithLocation.map((c) {
                      return Marker(
                        point: LatLng(c.latitude!, c.longitude!),
                        width: 110,
                        height: 55,
                        child: GestureDetector(
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => CatchDetailsScreen(catchId: c.id),
                              ),
                            );
                          },
                          child: Column(
                            children: [
                              const Icon(Icons.location_pin, color: Colors.red, size: 32),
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
                            return ListTile(
                              leading: const Icon(Icons.location_on),
                              title: Text(c.species),
                              subtitle: Text(
                                c.place.isEmpty ? 'Place not provided' : c.place,
                              ),
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => CatchDetailsScreen(catchId: c.id),
                                  ),
                                );
                              },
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
