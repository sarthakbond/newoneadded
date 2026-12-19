import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:latlong2/latlong.dart';
import '../../../../core/theme/app_theme.dart';

class DriverDashboardView extends StatefulWidget {
  final bool isOnline;
  final bool isLoading;
  final VoidCallback onToggleOnline;
  final Position? currentPosition;

  const DriverDashboardView({
    super.key,
    required this.isOnline,
    required this.isLoading,
    required this.onToggleOnline,
    this.currentPosition,
  });

  @override
  State<DriverDashboardView> createState() => _DriverDashboardViewState();
}

class _DriverDashboardViewState extends State<DriverDashboardView> {
  final MapController _mapController = MapController();
  bool _mapReady = false;

  void _focusOnDriver(Position position, {bool forceZoom = false}) {
    if (!_mapReady) return;
    _mapController.move(
      LatLng(position.latitude, position.longitude),
      forceZoom ? 16.5 : 15.8,
    );
  }

  @override
  void didUpdateWidget(DriverDashboardView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.currentPosition != null &&
        widget.currentPosition != oldWidget.currentPosition &&
        _mapReady) {
      _focusOnDriver(
        widget.currentPosition!,
        forceZoom: oldWidget.currentPosition == null,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isOnline) {
      return _buildOnlineView();
    }
    return _buildOfflineView();
  }

  // ── ONLINE: full-screen map + floating button ───────────────────────────────
  Widget _buildOnlineView() {
    final pos = widget.currentPosition;
    final initialCenter = pos != null
        ? LatLng(pos.latitude, pos.longitude)
        : const LatLng(20.5937, 78.9629); // India

    final driverMarkers = pos != null
        ? <Marker>[
            Marker(
              point: LatLng(pos.latitude, pos.longitude),
              width: 44,
              height: 44,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.cyanAccent.withOpacity(0.25),
                ),
                child: Center(
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.cyanAccent,
                      border: Border.all(color: Colors.white, width: 3),
                    ),
                  ),
                ),
              ),
            ),
          ]
        : <Marker>[];

    return Stack(
      children: [
        // ── Background free OpenStreetMap / CartoDB Dark map ──
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: initialCenter,
            initialZoom: pos != null ? 16.0 : 5.0,
            onMapReady: () {
              _mapReady = true;
              if (pos != null) {
                _focusOnDriver(pos, forceZoom: true);
              }
            },
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}{r}.png',
              subdomains: const ['a', 'b', 'c', 'd'],
              userAgentPackageName: 'com.emergency.emergency108_app',
            ),
            MarkerLayer(markers: driverMarkers),
          ],
        ),

        // ── Subtle top gradient so app bar remains readable ──
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 120,
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black.withOpacity(0.6), Colors.transparent],
              ),
            ),
          ),
        ),

        // ── Bottom panel: status + button ──
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: _buildOnlineBottomPanel(),
        ),
      ],
    );
  }

  Widget _buildOnlineBottomPanel() {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 36),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            Colors.black.withOpacity(0.92),
            Colors.black.withOpacity(0.75),
            Colors.transparent,
          ],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Status chip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.green.withOpacity(0.15),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.green.withOpacity(0.4)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.greenAccent,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'ONLINE · Awaiting Requests',
                  style: GoogleFonts.inter(
                    color: Colors.greenAccent,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    letterSpacing: 0.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          // Circular GO OFFLINE button
          GestureDetector(
            onTap: widget.isLoading ? null : widget.onToggleOnline,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 400),
              width: 150,
              height: 150,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  colors: [Colors.green, Color(0xFF006400)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.green.withOpacity(0.45),
                    blurRadius: 28,
                    spreadRadius: 4,
                    offset: const Offset(0, 8),
                  ),
                ],
                border: Border.all(color: Colors.white.withOpacity(0.15), width: 3),
              ),
              child: Center(
                child: widget.isLoading
                    ? const CircularProgressIndicator(color: Colors.white)
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.power_settings_new, size: 46, color: Colors.white.withOpacity(0.9)),
                          const SizedBox(height: 6),
                          Text(
                            'STOP',
                            style: GoogleFonts.poppins(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 2.0,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Tap to go offline',
            style: GoogleFonts.inter(color: Colors.white54, fontSize: 12),
          ),
        ],
      ),
    );
  }

  // ── OFFLINE: simple centered layout ────────────────────────────────────────
  Widget _buildOfflineView() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Verified badge
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.green.withOpacity(0.1),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.green.withOpacity(0.3)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.verified, color: Colors.green[700], size: 18),
                const SizedBox(width: 8),
                Text(
                  'VERIFIED PARTNER',
                  style: GoogleFonts.inter(
                    color: Colors.green[700],
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 40),

          Text(
            'You are Offline',
            style: GoogleFonts.poppins(
              color: AppTheme.black,
              fontSize: 32,
              fontWeight: FontWeight.bold,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 10),

          Text(
            'Go online to receive requests',
            style: GoogleFonts.inter(color: Colors.black54, fontSize: 16),
          ),
          const SizedBox(height: 60),

          // Circular GO ONLINE button
          GestureDetector(
            onTap: widget.isLoading ? null : widget.onToggleOnline,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 500),
              width: 200,
              height: 200,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [AppTheme.primaryRed, const Color(0xFF990000)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppTheme.primaryRed.withOpacity(0.4),
                    blurRadius: 30,
                    offset: const Offset(0, 10),
                  ),
                ],
                border: Border.all(color: Colors.black12, width: 4),
              ),
              child: Center(
                child: widget.isLoading
                    ? const CircularProgressIndicator(color: Colors.white)
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.power_settings_new, size: 60, color: Colors.white.withOpacity(0.9)),
                          const SizedBox(height: 8),
                          Text(
                            'GO',
                            style: GoogleFonts.poppins(
                              color: Colors.white,
                              fontSize: 32,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 2.0,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
