import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:latlong2/latlong.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/config/app_config.dart';
import '../../../location/data/map_repository.dart';

class ActiveMissionView extends ConsumerStatefulWidget {
  final Map<String, dynamic> missionData;
  final Position? currentDriverPosition; // Live GPS from WsLocationService
  final VoidCallback onStatusUpdate;
  final VoidCallback onCancel;
  final bool isLoading;

  const ActiveMissionView({
    super.key,
    required this.missionData,
    this.currentDriverPosition,
    required this.onStatusUpdate,
    required this.onCancel,
    this.isLoading = false,
  });

  @override
  ConsumerState<ActiveMissionView> createState() => _ActiveMissionViewState();
}

class _ActiveMissionViewState extends ConsumerState<ActiveMissionView> {
  final MapController _mapController = MapController();
  bool _mapReady = false;
  List<Polyline> _polylines = [];
  List<Marker> _markers = [];
  Timer? _debounceTimer;
  LatLng? _lastRouteDest;
  bool _isUpdatingMap = false;

  static const LatLng _defaultCenter = LatLng(28.6139, 77.2090);

  @override
  void initState() {
    super.initState();
    _updateMap();
  }

  @override
  void didUpdateWidget(covariant ActiveMissionView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Re-draw map whenever driver GPS moves or mission step changes
    if (widget.currentDriverPosition != oldWidget.currentDriverPosition ||
        widget.missionData['status'] != oldWidget.missionData['status']) {
      _updateMap();
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }

  double _metersApart(LatLng a, LatLng b) {
    const r = 6371000.0;
    final dLat = (b.latitude - a.latitude) * pi / 180;
    final dLon = (b.longitude - a.longitude) * pi / 180;
    final sq = sin(dLat / 2) * sin(dLat / 2) +
        cos(a.latitude * pi / 180) * cos(b.latitude * pi / 180) *
        sin(dLon / 2) * sin(dLon / 2);
    return r * 2 * atan2(sqrt(sq), sqrt(1 - sq));
  }

  Future<void> _updateMap() async {
    if (_isUpdatingMap) return;
    _isUpdatingMap = true;
    try {
      await _doUpdateMap();
    } finally {
      _isUpdatingMap = false;
    }
  }

  Future<void> _doUpdateMap() async {
    // Driver location — use live GPS if available, fall back to New Delhi
    LatLng driverLoc;
    if (widget.currentDriverPosition != null) {
      driverLoc = LatLng(
        widget.currentDriverPosition!.latitude,
        widget.currentDriverPosition!.longitude,
      );
    } else {
      driverLoc = const LatLng(28.6139, 77.2090); // Fallback until GPS is ready
    }
    // Patient Location from missionData
    // Structure: missionData = { "emergency": { "latitude": X, "longitude": Y, ... }, "status": "ASSIGNED" }
    // Also supports flat structure for backward compat
    LatLng patientLoc = const LatLng(28.6200, 77.2100);

    // Try nested emergency object first (standard API structure)
    final emergencyMap = widget.missionData['emergency'] as Map<String, dynamic>?;
    final rawLat = emergencyMap?['latitude'] ?? widget.missionData['latitude'];
    final rawLng = emergencyMap?['longitude'] ?? widget.missionData['longitude'];

    if (rawLat != null && rawLng != null) {
       patientLoc = LatLng(
         double.tryParse(rawLat.toString()) ?? 28.6200,
         double.tryParse(rawLng.toString()) ?? 77.2100,
       );
    }

    // Hospital — available after markPatientPickedUp (TO_HOSPITAL phase).
    // Two sources:
    //   1. Freshly stored from markPatientPickedUp response: missionData['hospital']
    //   2. App restart — comes from the assignment entity:    missionData['assignment']['destinationHospital']
    LatLng? hospitalLoc;
    String? hospitalName;
    Map<String, dynamic>? hospitalMap =
        widget.missionData['hospital'] as Map<String, dynamic>?;
    if (hospitalMap == null) {
      final assignmentEntity =
          widget.missionData['assignment'] as Map<String, dynamic>?;
      hospitalMap =
          assignmentEntity?['destinationHospital'] as Map<String, dynamic>?;
    }
    if (hospitalMap != null) {
      final hLat = hospitalMap['latitude'];
      final hLng = hospitalMap['longitude'];
      if (hLat != null && hLng != null) {
        hospitalLoc = LatLng(
          double.tryParse(hLat.toString()) ?? patientLoc.latitude,
          double.tryParse(hLng.toString()) ?? patientLoc.longitude,
        );
        hospitalName = hospitalMap['name']?.toString();
      }
    }

    final status = widget.missionData['status'] ?? 'ASSIGNED';
    // During TO_HOSPITAL, route and camera should focus on hospital, otherwise patient
    final LatLng routeDestination =
        (status == 'TO_HOSPITAL' && hospitalLoc != null) ? hospitalLoc : patientLoc;

    // 2. Update Markers
    setState(() {
      _markers = [
        Marker(
          point: driverLoc,
          width: 38,
          height: 38,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.blueAccent,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2.5),
            ),
            child: const Icon(Icons.navigation, color: Colors.white, size: 20),
          ),
        ),
        Marker(
          point: patientLoc,
          width: 36,
          height: 36,
          child: const Icon(Icons.person_pin_circle, color: Colors.redAccent, size: 36),
        ),
        if (hospitalLoc != null)
          Marker(
            point: hospitalLoc,
            width: 34,
            height: 34,
            child: const Icon(Icons.local_hospital, color: Colors.green, size: 32),
          ),
      ];
    });

    // 3. Keep Camera Focused
    if (_mapReady) {
      final List<LatLng> boundsPoints = [
        driverLoc,
        routeDestination,
        if (hospitalLoc != null && status == 'TO_HOSPITAL') hospitalLoc,
      ];
      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(boundsPoints),
          padding: const EdgeInsets.all(80),
          maxZoom: 16.5,
        ),
      );
    }

    // Route fetch — debounced + cached via free HTTPS OSRM.
    final bool destChanged = _lastRouteDest == null ||
        _metersApart(_lastRouteDest!, routeDestination) > 30;
    if (!destChanged) return;

    _lastRouteDest = routeDestination;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 700), () async {
      try {
        final route = await ref.read(mapRepositoryProvider).getRouteCoordinates(
          driverLoc,
          routeDestination,
          AppConfig.googleMapsApiKey,
        );
        if (mounted) {
          setState(() {
            _polylines = [
              Polyline(
                points: route.isNotEmpty ? route : [driverLoc, routeDestination],
                color: Colors.blue,
                strokeWidth: 5,
              ),
            ];
          });
        }
      } catch (e) {
        debugPrint('Route fetch error: $e');
        if (mounted) {
          setState(() {
            _polylines = [
              Polyline(
                points: [driverLoc, routeDestination],
                color: Colors.blue.withOpacity(0.6),
                strokeWidth: 4,
              ),
            ];
          });
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.missionData['status'] ?? 'ASSIGNED';

    // Logic for next action button
    String nextActionText = "Accept Mission";
    Color nextActionColor = Colors.green;
    
    if (status == 'ASSIGNED') {
      nextActionText = "Accept Mission";
    } else if (status == 'ACCEPTED') {
      nextActionText = "Arrived at Location";
    } else if (status == 'AT_PATIENT') {
       nextActionText = "Heading to Hospital";
    } else if (status == 'TO_HOSPITAL') {
       nextActionText = "Complete Mission";
    } else {
       nextActionText = "Mission Completed";
    }

    int stepIdx = 0;
    if (status == 'ACCEPTED') stepIdx = 1;
    else if (status == 'AT_PATIENT') stepIdx = 2;
    else if (status == 'TO_HOSPITAL') stepIdx = 3;
    else if (status == 'COMPLETED') stepIdx = 4;

    // Determine current navigation destination for the external Maps button
    LatLng? _navDestination;
    String? hospitalName;
    final emergencyMap = widget.missionData['emergency'] as Map<String, dynamic>?;
    final rawLat = emergencyMap?['latitude'] ?? widget.missionData['latitude'];
    final rawLng = emergencyMap?['longitude'] ?? widget.missionData['longitude'];
    if (rawLat != null && rawLng != null) {
      _navDestination = LatLng(
        double.tryParse(rawLat.toString()) ?? 28.6200,
        double.tryParse(rawLng.toString()) ?? 77.2100,
      );
    }
    if (status == 'TO_HOSPITAL') {
      Map<String, dynamic>? hospitalMap =
          widget.missionData['hospital'] as Map<String, dynamic>?;
      if (hospitalMap == null) {
        final assignmentEntity =
            widget.missionData['assignment'] as Map<String, dynamic>?;
        hospitalMap =
            assignmentEntity?['destinationHospital'] as Map<String, dynamic>?;
      }
      if (hospitalMap != null) {
        hospitalName = hospitalMap['name']?.toString();
        final hLat = hospitalMap['latitude'];
        final hLng = hospitalMap['longitude'];
        if (hLat != null && hLng != null) {
          _navDestination = LatLng(
            double.tryParse(hLat.toString()) ?? _navDestination?.latitude ?? 28.6200,
            double.tryParse(hLng.toString()) ?? _navDestination?.longitude ?? 77.2090,
          );
        }
      }
    }

    return Stack(
      children: [
        // 1. Full Screen Map (RepaintBoundary isolates map from bottom sheet rebuilds)
        RepaintBoundary(
          child: SizedBox(
           height: MediaQuery.of(context).size.height,
           width: MediaQuery.of(context).size.width,
           child: FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: _defaultCenter,
                initialZoom: 14.5,
                onMapReady: () {
                  _mapReady = true;
                  _updateMap();
                },
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.emergency.emergency108_app',
                ),
                PolylineLayer(polylines: _polylines),
                MarkerLayer(markers: _markers),
              ],
            ),
          ),
        ),

        // 2. Action Bottom Sheet
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(24),
                topRight: Radius.circular(24),
              ),
              border: Border(top: BorderSide(color: Colors.grey.shade200, width: 1)),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF0F172A).withOpacity(0.14),
                  blurRadius: 18,
                  offset: const Offset(0, -4),
                )
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Handle
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                // Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      status == 'TO_HOSPITAL' ? 'Heading to Hospital' : 'Active Mission',
                      style: GoogleFonts.ibmPlexSans(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF0F172A),
                        letterSpacing: -0.3,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF3C7),
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(color: const Color(0xFFFCD34D)),
                      ),
                      child: Text(
                        status.replaceAll('_', ' '),
                        style: GoogleFonts.ibmPlexSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF92400E),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _buildStepProgress(stepIdx),
                const SizedBox(height: 16),

                // Patient / Destination Info
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 21,
                        backgroundColor: status == 'TO_HOSPITAL'
                            ? const Color(0xFFDBEAFE)
                            : const Color(0xFFFFE4E6),
                        child: Icon(
                          status == 'TO_HOSPITAL'
                              ? Icons.local_hospital_rounded
                              : Icons.person_rounded,
                          color: status == 'TO_HOSPITAL'
                              ? const Color(0xFF1D4ED8)
                              : const Color(0xFFBE123C),
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              status == 'TO_HOSPITAL'
                                  ? (hospitalName ?? 'Destination Hospital')
                                  : (emergencyMap?['patientName'] ?? 'Patient').toString(),
                              style: GoogleFonts.ibmPlexSans(
                                fontWeight: FontWeight.w600,
                                fontSize: 15,
                                color: const Color(0xFF0F172A),
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Builder(builder: (context) {
                              final pos = widget.currentDriverPosition;
                              String distText = 'Locating…';
                              if (pos != null) {
                                final dest = _navDestination;
                                if (dest != null) {
                                  final metres = _metersApart(
                                    LatLng(pos.latitude, pos.longitude),
                                    dest,
                                  );
                                  distText = metres < 1000
                                      ? '${metres.round()} m away'
                                      : '${(metres / 1000).toStringAsFixed(1)} km away';
                                }
                              }
                              return Text(
                                distText,
                                style: GoogleFonts.ibmPlexSans(
                                  color: const Color(0xFF475569),
                                  fontSize: 13,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                      Builder(builder: (context) {
                        final phone = emergencyMap?['patientPhone']?.toString();
                        if (phone == null) return const SizedBox.shrink();
                        return IconButton.filledTonal(
                          style: IconButton.styleFrom(
                            backgroundColor: const Color(0xFFDCFCE7),
                            foregroundColor: const Color(0xFF15803D),
                          ),
                          icon: const Icon(Icons.call_rounded, size: 20),
                          tooltip: 'Call patient',
                          onPressed: () async {
                            final uri = Uri(scheme: 'tel', path: phone);
                            if (await canLaunchUrl(uri)) await launchUrl(uri);
                          },
                        );
                      }),
                    ],
                  ),
                ),

                const SizedBox(height: 14),

                // Navigate in Google Maps button (native turn-by-turn with web fallback)
                OutlinedButton.icon(
                  onPressed: _navDestination == null
                      ? null
                      : () async {
                          final dest = _navDestination!;
                          final lat = dest.latitude;
                          final lng = dest.longitude;
                          final nativeUri = Uri.parse('google.navigation:q=$lat,$lng&mode=d');
                          final webUri = Uri.parse(
                              'https://www.google.com/maps/dir/?api=1&destination=$lat,$lng&travelmode=driving');
                          if (await canLaunchUrl(nativeUri)) {
                            await launchUrl(nativeUri);
                          } else {
                            await launchUrl(webUri, mode: LaunchMode.externalApplication);
                          }
                        },
                  icon: const Icon(Icons.directions_rounded, size: 20),
                  label: Text(
                    'Navigate in Google Maps',
                    style: GoogleFonts.ibmPlexSans(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF0369A1),
                    side: const BorderSide(color: Color(0xFF0284C7), width: 1.5),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),

                const SizedBox(height: 10),

                // Primary Mission Status Action
                ElevatedButton(
                  onPressed: widget.isLoading || status == 'COMPLETED' ? null : widget.onStatusUpdate,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    disabledBackgroundColor: const Color(0xFF94A3B8),
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    elevation: 0,
                  ),
                  child: widget.isLoading
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2.5,
                          ),
                        )
                      : Text(
                          nextActionText,
                          style: GoogleFonts.ibmPlexSans(
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                            color: Colors.white,
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStepProgress(int stepIdx) {
    const labels = ['Assigned', 'En Route', 'On Site', 'Hospital', 'Done'];
    const completedColor = Color(0xFF1565C0);

    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(5, (i) {
            final bool done = i < stepIdx;
            final bool active = i == stepIdx;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  width: active ? 26 : 10,
                  height: 10,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5),
                    color: done
                        ? completedColor
                        : active
                            ? Colors.green
                            : Colors.grey[300],
                  ),
                ),
                if (i < 4)
                  Container(
                    width: 14,
                    height: 2,
                    color: done ? completedColor : Colors.grey[300],
                  ),
              ],
            );
          }),
        ),
        const SizedBox(height: 6),
        Text(
          labels[stepIdx.clamp(0, 4)],
          style: const TextStyle(
            fontSize: 11,
            color: Colors.green,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.5,
          ),
        ),
      ],
    );
  }
}
