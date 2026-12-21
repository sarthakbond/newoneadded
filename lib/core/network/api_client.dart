import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:emergency108_app/core/config/app_config.dart';
import 'package:emergency108_app/core/services/auth_session_service.dart';

/// Optional callback registered by the router layer to redirect to `/login`
/// on 401 responses without creating a circular import between api_client and app_router.
void Function()? onUnauthorizedRedirect;

bool _isRedirectingToLogin = false;

bool _isPublicAuthEndpoint(String path) {
  return path.contains('/auth/send-otp') ||
      path.contains('/auth/verify-otp') ||
      path.contains('/auth/google-login') ||
      path.contains('/auth/admin-login');
}

final apiClientProvider = Provider<Dio>((ref) {
  final dio = Dio(BaseOptions(
    baseUrl: AppConfig.backendUrl,
    connectTimeout: const Duration(seconds: 30),
    receiveTimeout: const Duration(seconds: 30),
    headers: {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      // Required on free ngrok tier to bypass the ERR_NGROK_6024 HTML warning page
      'ngrok-skip-browser-warning': 'true',
    },
  ));

  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) async {
        if (!_isPublicAuthEndpoint(options.path) &&
            !options.headers.containsKey('Authorization')) {
          final token = await AuthSessionService().readAuthToken();
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          }
        }
        handler.next(options);
      },
      onError: (error, handler) async {
        if (error.response?.statusCode == 401 &&
            !_isPublicAuthEndpoint(error.requestOptions.path)) {
          if (!_isRedirectingToLogin) {
            _isRedirectingToLogin = true;
            try {
              await AuthSessionService().clearAuthToken();
              onUnauthorizedRedirect?.call();
            } finally {
              Future.delayed(const Duration(seconds: 2), () {
                _isRedirectingToLogin = false;
              });
            }
          }
        }
        handler.next(error);
      },
    ),
  );

  // Only add LogInterceptor in debug builds (zero overhead in release APKs).
  if (kDebugMode) {
    dio.interceptors.add(LogInterceptor(
      requestBody: false,
      responseBody: false,
    ));
  }

  return dio;
});
