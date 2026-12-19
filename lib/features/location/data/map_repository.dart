import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import '../../../../core/network/api_client.dart';

final mapRepositoryProvider = Provider<MapRepository>((ref) {
  return MapRepository(ref.watch(apiClientProvider));
});

/// Fetches real driving routes from the free public HTTPS OSRM endpoint
/// (zero API key or billing required), with a graceful straight-line fallback
/// when offline or rate-limited.
class MapRepository {
  // ignore: unused_field
  final Dio _dio;
  final Dio _osrmDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 5),
    ),
  );

  MapRepository(this._dio);

  Future<List<LatLng>> getRouteCoordinates(
    LatLng origin,
    LatLng destination,
    String _unusedApiKey,
  ) async {
    final url =
        'https://router.project-osrm.org/route/v1/driving/'
        '${origin.longitude},${origin.latitude};'
        '${destination.longitude},${destination.latitude}'
        '?overview=full&geometries=geojson';

    debugPrint('MapRepository: Fetching OSRM route from $url');

    try {
      final response = await _osrmDio.get(url);
      if (response.statusCode == 200 && response.data is Map) {
        final routes = response.data['routes'];
        if (routes is List && routes.isNotEmpty) {
          final coords = routes[0]['geometry']?['coordinates'];
          if (coords is List && coords.isNotEmpty) {
            return coords
                .map<LatLng>((c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()))
                .toList();
          }
        }
      }
      return _fallbackRoute(origin, destination);
    } catch (e) {
      debugPrint('MapRepository: OSRM route failed, using straight-line fallback: $e');
      return _fallbackRoute(origin, destination);
    }
  }

  /// Get route with waypoint (Driver -> Patient -> Hospital) using HTTPS OSRM.
  Future<List<LatLng>> getMultilegRoute(
    LatLng origin,
    LatLng waypoint,
    LatLng destination,
    String _unusedApiKey,
  ) async {
    final url =
        'https://router.project-osrm.org/route/v1/driving/'
        '${origin.longitude},${origin.latitude};'
        '${waypoint.longitude},${waypoint.latitude};'
        '${destination.longitude},${destination.latitude}'
        '?overview=full&geometries=geojson';

    try {
      final response = await _osrmDio.get(url);
      if (response.statusCode == 200 && response.data is Map) {
        final routes = response.data['routes'];
        if (routes is List && routes.isNotEmpty) {
          final coords = routes[0]['geometry']?['coordinates'];
          if (coords is List && coords.isNotEmpty) {
            return coords
                .map<LatLng>((c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()))
                .toList();
          }
        }
      }
      return [origin, waypoint, destination];
    } catch (e) {
      debugPrint('MapRepository: OSRM multi-leg failed: $e');
      return [origin, waypoint, destination];
    }
  }

  List<LatLng> _fallbackRoute(LatLng start, LatLng end) {
    return [start, end];
  }
}
