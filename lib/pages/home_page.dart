import 'dart:async';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:lottie/lottie.dart';

import '../models/user_model.dart';
import '../models/room_model.dart';
import '../models/attendance_model.dart';
import '../services/supabase_service.dart';
import '../services/location_service.dart';
import '../services/image_service.dart';
import '../services/auth_service.dart';
import 'izin_page.dart';
import 'register_name_page.dart';
import '../widgets/fake_gps_dialog.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  String _currentTime = '';
  UserModel? _userProfile;
  List<(RoomModel, double)> _nearbyRooms = [];
  RoomModel? _selectedRoom;
  bool _isLoading = false;
  String _statusMessage = 'Ketuk untuk mencari lokasi';

  @override
  void initState() {
    super.initState();
    _initializePage();
    _startTimer();
  }

  void _startTimer() {
    Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _currentTime = DateFormat('HH:mm:ss').format(DateTime.now());
      });
    });
  }

  Future<void> _initializePage() async {
    await _loadUserProfile();
    // Don't check location automatically, let user trigger it.
  }

  Future<void> _loadUserProfile() async {
    try {
      final authService = context.read<AuthService>();
      final supabaseService = context.read<SupabaseService>();
      final user = authService.currentUser;

      if (user != null) {
        final profile = await supabaseService.getUserProfile(user.id);
        if (!mounted) return;
        if (profile == null || profile.name == null || profile.name!.isEmpty) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (context) => const RegisterNamePage()),
          );
        } else {
          setState(() => _userProfile = profile);
        }
      }
    } catch (e) {
      if (kDebugMode) print('Error loading profile: $e');
    }
  }

  Future<void> _findNearbyRooms() async {
    setState(() {
      _isLoading = true;
      _statusMessage = 'Mencari lokasi Anda...';
      _selectedRoom = null;
      _nearbyRooms = [];
    });

    try {
      final locationService = context.read<LocationService>();
      final supabaseService = context.read<SupabaseService>();

      final position = await locationService.getCurrentLocation();
      setState(() => _statusMessage = 'Menghitung jarak ke ruangan...');

      final allRooms = await supabaseService.getRooms();
      if (!mounted) return;

      List<(RoomModel, double)> distances = [];
      for (final room in allRooms) {
        final distance = Geolocator.distanceBetween(
          position.latitude,
          position.longitude,
          room.latitude,
          room.longitude,
        );
        // We can filter here if rooms are too far, e.g., > 100m
        if (distance < 100) {
          distances.add((room, distance));
        }
      }

      distances.sort((a, b) => a.$2.compareTo(b.$2));

      setState(() {
        _nearbyRooms = distances.take(3).toList();
        if (_nearbyRooms.isEmpty) {
          _statusMessage = 'Anda tidak berada di dekat ruangan manapun.';
        } else {
          _statusMessage = 'Silakan pilih salah satu ruangan terdekat.';
          _showRoomSelectionModal();
        }
      });

    } catch (e) {
      if (!mounted) return;
      _handleLocationError(e);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _showRoomSelectionModal() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Pilih Ruangan Terdekat',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text('Sistem mendeteksi Anda berada di sekitar area ini. Pilih ruangan yang paling sesuai.'),
              const SizedBox(height: 16),
              ..._nearbyRooms.map((roomData) {
                final room = roomData.$1;
                final distance = roomData.$2;
                return ListTile(
                  leading: const Icon(Icons.meeting_room_outlined),
                  title: Text(room.name),
                  subtitle: Text('Estimasi jarak: ${distance.toStringAsFixed(1)} meter'),
                  onTap: () {
                    setState(() {
                      _selectedRoom = room;
                      _statusMessage = 'Terpilih: ${room.name}';
                    });
                    Navigator.pop(context);
                  },
                );
              }),
              const SizedBox(height: 16),
            ],
          ),
        );
      },
    );
  }

  Future<void> _handleAbsen() async {
    if (_selectedRoom == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Silakan pilih ruangan terlebih dahulu dengan mencari lokasi.')),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final locationService = context.read<LocationService>();
      final supabaseService = context.read<SupabaseService>();
      final imageService = context.read<ImageService>();
      final authService = context.read<AuthService>();
      final user = authService.currentUser!;

      // Re-verify location to ensure user hasn't moved away
      final position = await locationService.getCurrentLocation();
      final distance = Geolocator.distanceBetween(
        position.latitude,
        position.longitude,
        _selectedRoom!.latitude,
        _selectedRoom!.longitude,
      );

      if (distance > _selectedRoom!.radiusMeters) {
        throw Exception('Anda terlalu jauh dari ruangan "${_selectedRoom!.name}". Jarak terdeteksi: ${distance.toStringAsFixed(1)}m.');
      }

      final XFile? photo = await imageService.takePicture();
      if (photo == null) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final fileName = imageService.generateFileName(user.id);
      final photoUrl = await supabaseService.uploadPhoto('attendance_photos', photo.path, fileName);

      final attendance = AttendanceModel(
        id: 0,
        userId: user.id,
        roomId: _selectedRoom!.id,
        photoUrl: photoUrl,
        latitude: position.latitude,
        longitude: position.longitude,
        timestamp: DateTime.now(),
        status: 'present',
      );

      await supabaseService.submitAttendance(attendance);

      if (!mounted) return;
      _showSuccessDialog(_selectedRoom!.name);
      setState(() {
        _selectedRoom = null;
        _statusMessage = 'Absensi berhasil! Cari lokasi lagi untuk absen kembali.';
      });

    } catch (e) {
      if (!mounted) return;
      _handleLocationError(e);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _handleLocationError(dynamic e) {
    if (kDebugMode) print('Location Error: $e');
    if (e.toString().contains('Fake GPS')) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => const FakeGpsDialog(),
      );
    } else {
      _showErrorDialog(e.toString());
    }
    setState(() => _statusMessage = 'Gagal mendapatkan lokasi.');
  }

  void _showSuccessDialog(String roomName) {
    showDialog(
      context: context,
      builder: (context) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Lottie.asset(
                'assets/lottie/success.json',
                width: 120,
                height: 120,
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) {
                  return const Icon(Icons.check_circle, color: Colors.green, size: 80);
                },
              ),
              const SizedBox(height: 16),
              Text(
                'Absensi Berhasil!',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                'Anda berhasil absen di $roomName pada pukul ${DateFormat('HH:mm').format(DateTime.now())}.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Tutup'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showErrorDialog(String message) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Row(children: [Icon(Icons.error, color: Colors.red), SizedBox(width: 8), Text('Terjadi Kesalahan')]),
        content: Text(message.replaceAll("Exception: ", "")),
        actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('OK'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: const Text('Home'),
        actions: [
          IconButton(onPressed: () => context.read<AuthService>().signOut(), icon: const Icon(Icons.logout))
        ],
        backgroundColor: Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 0.8),
        elevation: 0,
        flexibleSpace: ClipRRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
            child: Container(color: Colors.transparent),
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _initializePage,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16.0),
            children: [
              _buildProfileCard(),
              const SizedBox(height: 20),
              _buildTimeCard(),
              const SizedBox(height: 20),
              _buildLocationStatusCard(),
              const SizedBox(height: 30),
              _buildActionButtons(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProfileCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Row(
          children: [
            CircleAvatar(
              radius: 28,
              backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
              backgroundImage: _userProfile?.avatarUrl != null ? NetworkImage(_userProfile!.avatarUrl!) : null,
              child: _userProfile?.avatarUrl == null
                  ? Text(
                      _userProfile?.name?.substring(0, 1).toUpperCase() ?? 'A',
                      style: TextStyle(fontSize: 24, color: Theme.of(context).colorScheme.primary),
                    )
                  : null,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _userProfile?.name ?? 'Memuat nama...',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _userProfile?.email ?? '',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.grey.shade600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTimeCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Row(
          children: [
            Icon(Icons.access_time_filled_rounded, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    DateFormat('EEEE, dd MMMM yyyy', 'id_ID').format(DateTime.now()),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _currentTime,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocationStatusCard() {
    return Card(
      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.05),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Status Lokasi',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  _selectedRoom != null ? Icons.check_circle : Icons.location_on,
                  color: _selectedRoom != null ? Colors.green : Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    transitionBuilder: (child, animation) {
                      return FadeTransition(opacity: animation, child: child);
                    },
                    child: Text(
                      _statusMessage,
                      key: ValueKey<String>(_statusMessage),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _isLoading ? null : _findNearbyRooms,
                icon: const Icon(Icons.my_location),
                label: const Text('Cari Lokasi & Ruangan Terdekat'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButtons() {
    return Column(
      children: [
        SizedBox(
          width: double.infinity,
          height: 50,
          child: ElevatedButton.icon(
            onPressed: (_isLoading || _selectedRoom == null) ? null : _handleAbsen,
            icon: _isLoading ? Container() : const Icon(Icons.camera_alt),
            label: _isLoading
                ? const SizedBox(
                    height: 24,
                    width: 24,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 3),
                  )
                : const Text('Lakukan Absensi Sekarang'),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: TextButton.icon(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (context) => const IzinPage())),
            icon: const Icon(Icons.edit_document),
            label: const Text('Ajukan Izin Sakit'),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).textTheme.bodyLarge?.color,
            ),
          ),
        ),
      ],
    );
  }
}