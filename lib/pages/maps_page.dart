import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_marker_popup/flutter_map_marker_popup.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import '../models/room_model.dart';
import '../services/location_service.dart';
import '../services/supabase_service.dart';
import '../widgets/fake_gps_dialog.dart';

class MapsPage extends StatefulWidget {
  const MapsPage({super.key});

  @override
  MapsPageState createState() => MapsPageState();
}

class MapsPageState extends State<MapsPage> with TickerProviderStateMixin {
  final MapController _mapController = MapController();
  final PopupController _popupLayerController = PopupController();
  StreamSubscription<Position>? _positionStream;

  List<RoomModel> _nearbyRooms = [];
  Position? _currentPosition;
  bool _isLoading = true;

  late final AnimationController _animationController;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat();
    _initializeMap();
  }

  Future<void> _initializeMap({bool isRefresh = false}) async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final supabaseService = context.read<SupabaseService>();
      final locationService = context.read<LocationService>();

      final position = await locationService.getCurrentLocation();
      final allRooms = await supabaseService.getRooms();

      final roomsWithDistance = allRooms.map((room) {
        final distance = Geolocator.distanceBetween(
          position.latitude,
          position.longitude,
          room.latitude,
          room.longitude,
        );
        return MapEntry(room, distance);
      }).toList();

      roomsWithDistance.sort((a, b) => a.value.compareTo(b.value));
      final nearbyRooms = roomsWithDistance.take(5).map((e) => e.key).toList();

      if (mounted) {
        setState(() {
          _nearbyRooms = nearbyRooms;
          _currentPosition = position;
          _isLoading = false;
        });

        _fitBounds();

        if (!isRefresh) _startLocationStream();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        _handleLocationError(e);
      }
    }
  }

  void _fitBounds() {
    if (_currentPosition == null && _nearbyRooms.isEmpty) return;

    // ambil titik minimal dan maksimal untuk bounds
    final allPoints = [
      if (_currentPosition != null)
        LatLng(_currentPosition!.latitude, _currentPosition!.longitude),
      ..._nearbyRooms.map((r) => LatLng(r.latitude, r.longitude)),
    ];

    final latitudes = allPoints.map((p) => p.latitude).toList();
    final longitudes = allPoints.map((p) => p.longitude).toList();

    final southWest =
        LatLng(latitudes.reduce((a, b) => a < b ? a : b), longitudes.reduce((a, b) => a < b ? a : b));
    final northEast =
        LatLng(latitudes.reduce((a, b) => a > b ? a : b), longitudes.reduce((a, b) => a > b ? a : b));

    final bounds = LatLngBounds(southWest, northEast);

    _mapController.fitCamera(
      CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(50.0)),
    );
  }

  void _handleLocationError(dynamic e) {
    if (e.toString().contains('Fake GPS')) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => const FakeGpsDialog(),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal memuat data peta: ${e.toString().replaceAll("Exception: ", "")}'),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    }
  }

  void _startLocationStream() {
    const locationSettings = LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 10,
    );

    _positionStream = Geolocator.getPositionStream(locationSettings: locationSettings).listen((Position position) {
      if (mounted) {
        setState(() => _currentPosition = position);
        _mapController.move(LatLng(position.latitude, position.longitude), _mapController.camera.zoom);
      }
    });
  }

  @override
  void dispose() {
    _positionStream?.cancel();
    _animationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Peta Ruangan Terdekat'),
        backgroundColor: Colors.transparent,
        elevation: 0,
        flexibleSpace: ClipRRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
            child: Container(color: Colors.transparent),
          ),
        ),
      ),
      extendBodyBehindAppBar: true,
      floatingActionButton: FloatingActionButton(
        onPressed: () => _initializeMap(isRefresh: true),
        child: const Icon(Icons.refresh),
      ),
      body: Stack(
        children: [
          _buildMap(),
          if (_isLoading) _buildLoadingOverlay(),
        ],
      ),
    );
  }

  Widget _buildMap() {
    if (_currentPosition == null && !_isLoading) {
      return const Center(child: Text('Tidak dapat menemukan lokasi Anda.'));
    }

    return FlutterMap(
      mapController: _mapController,
      options: MapOptions(
        initialCenter: _currentPosition != null
            ? LatLng(_currentPosition!.latitude, _currentPosition!.longitude)
            : const LatLng(-6.20, 106.845),
        initialZoom: 17.0,
        maxZoom: 19.0,
        onTap: (_, __) => _popupLayerController.hideAllPopups(),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',
          subdomains: const ['a', 'b', 'c'],
        ),
        CircleLayer(
          circles: _nearbyRooms.map((room) {
            return CircleMarker(
              point: LatLng(room.latitude, room.longitude),
              radius: room.radiusMeters.toDouble(),
              useRadiusInMeter: true,
              color: Theme.of(context).primaryColor.withValues(alpha: 0.1),
              borderColor: Theme.of(context).primaryColor,
              borderStrokeWidth: 2,
            );
          }).toList(),
        ),
        PopupMarkerLayer(
          options: PopupMarkerLayerOptions(
            popupController: _popupLayerController,
            markers: _buildRoomMarkers(),
            popupDisplayOptions: PopupDisplayOptions(
              builder: (context, marker) {
                final room = _nearbyRooms.firstWhere(
                  (r) =>
                      r.latitude == marker.point.latitude &&
                      r.longitude == marker.point.longitude,
                );
                final distance = _currentPosition != null
                    ? Geolocator.distanceBetween(
                        _currentPosition!.latitude,
                        _currentPosition!.longitude,
                        room.latitude,
                        room.longitude,
                      )
                    : null;

                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(room.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                        if (distance != null) ...[
                          const SizedBox(height: 4),
                          Text('Jarak: ${distance.toStringAsFixed(1)} m'),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (_currentPosition != null) MarkerLayer(markers: [_buildUserMarker()]),
      ],
    );
  }

  List<Marker> _buildRoomMarkers() {
    return _nearbyRooms.map((room) {
      return Marker(
        width: 40.0,
        height: 40.0,
        point: LatLng(room.latitude, room.longitude),
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.3),
                blurRadius: 5,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Icon(Icons.location_pin, color: Theme.of(context).primaryColor, size: 30),
        ),
      );
    }).toList();
  }

  Marker _buildUserMarker() {
    return Marker(
      width: 80.0,
      height: 80.0,
      point: LatLng(_currentPosition!.latitude, _currentPosition!.longitude),
      child: FadeTransition(
        opacity: _animationController.drive(Tween(begin: 1.0, end: 0.5)),
        child: ScaleTransition(
          scale: _animationController.drive(Tween(begin: 1.0, end: 1.5)),
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.blue.withValues(alpha: 0.5),
              border: Border.all(color: Colors.white, width: 2),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLoadingOverlay() {
    return Container(
      color: Colors.black.withValues(alpha: 0.5),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
        child: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: Colors.white),
              SizedBox(height: 16),
              Text('Memuat Peta...', style: TextStyle(color: Colors.white, fontSize: 16)),
            ],
          ),
        ),
      ),
    );
  }
}
