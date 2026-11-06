import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;

/// Base custom exception representing API errors, timeouts, and network failures.
class ApiException implements Exception {
  final String message;
  final int? statusCode;
  final dynamic data;

  const ApiException(this.message, {this.statusCode, this.data});

  /// Whether the error represents an authentication or authorization failure (401 / 403).
  bool get isAuthError => this is ApiAuthException || statusCode == 401 || statusCode == 403;

  /// Whether the error represents a timeout (HTTP 408 or network timeout).
  bool get isTimeout => statusCode == 408;

  /// Whether the error represents a server-side 5xx failure.
  bool get isServerError => statusCode != null && statusCode! >= 500 && statusCode! < 600;

  /// Whether the error represents a network connectivity failure.
  bool get isNetworkError => this is ApiNetworkException || statusCode == null;

  @override
  String toString() {
    if (statusCode != null) {
      return '$runtimeType: [$statusCode] $message';
    }
    return '$runtimeType: $message';
  }
}

/// Thrown specifically for authentication failures (token retrieval failure, user null, HTTP 401, HTTP 403).
class ApiAuthException extends ApiException {
  const ApiAuthException(super.message, {super.statusCode = 401, super.data});
}

/// Thrown specifically for network-level failures (connectivity lost, DNS failure, SocketException, TimeoutException).
class ApiNetworkException extends ApiException {
  const ApiNetworkException(super.message, {super.statusCode, super.data});
}

/// Centralized HTTP client configured for communicating with the Spring Boot backend.
///
/// Features:
/// - Reads base URL dynamically from `.env` (`SPRING_BOOT_BASE_URL`).
/// - Automatically retrieves and attaches fresh Firebase ID tokens as Bearer tokens.
/// - Supports both Google-authenticated and Firebase anonymous (guest) users.
/// - Enforces standard 15-second request timeouts.
/// - Handles HTTP status codes, network errors (SocketException), timeouts, and JSON error bodies cleanly.
class ApiClient {
  final http.Client _client;
  final String? _customBaseUrl;

  /// Default request timeout across all API calls.
  static const Duration defaultTimeout = Duration(seconds: 15);

  ApiClient({
    http.Client? client,
    String? baseUrl,
  })  : _client = client ?? http.Client(),
        _customBaseUrl = baseUrl;

  /// Retrieves the backend base URL.
  /// Priority:
  /// 1. Explicit `baseUrl` passed to constructor.
  /// 2. `SPRING_BOOT_BASE_URL` defined in `.env`.
  String get baseUrl {
    if (_customBaseUrl != null && _customBaseUrl.trim().isNotEmpty) {
      return _customBaseUrl.trim();
    }
    final envUrl = dotenv.env['SPRING_BOOT_BASE_URL'];
    if (envUrl != null && envUrl.trim().isNotEmpty) {
      return envUrl.trim();
    }
    return '';
  }

  /// Automatically retrieves a fresh Firebase ID token for the currently authenticated user.
  ///
  /// Works for both Google-signed-in users and Firebase anonymous users.
  /// Throws [AuthException] if token retrieval encounters an authentication error.
  /// Returns `null` if no user is signed in.
  Future<String?> getFirebaseIdToken({bool forceRefresh = false}) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        return null;
      }
      return await user.getIdToken(forceRefresh);
    } catch (e) {
      debugPrint('ApiClient: Error retrieving Firebase ID token: $e');
      throw ApiAuthException('Failed to retrieve Firebase ID token: $e');
    }
  }

  /// Builds standard request headers:
  /// - `Content-Type: application/json`
  /// - `Accept: application/json`
  /// - `Authorization: Bearer <ID_TOKEN>` (required when [requiresAuth] is true)
  Future<Map<String, String>> _buildHeaders({
    Map<String, String>? additionalHeaders,
    bool requiresAuth = true,
  }) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };

    String? idToken;
    try {
      idToken = await getFirebaseIdToken();
    } on ApiAuthException {
      if (requiresAuth) rethrow;
    } catch (e) {
      if (requiresAuth) {
        throw ApiAuthException('Failed to retrieve Firebase authentication token: $e');
      }
    }

    if (requiresAuth) {
      if (idToken == null || idToken.isEmpty) {
        throw const ApiAuthException(
          'Authentication required: No valid Firebase ID token found.',
          statusCode: 401,
        );
      }
      headers['Authorization'] = 'Bearer $idToken';
    } else if (idToken != null && idToken.isNotEmpty) {
      // Optional authentication for public endpoints
      headers['Authorization'] = 'Bearer $idToken';
    }

    if (additionalHeaders != null && additionalHeaders.isNotEmpty) {
      headers.addAll(additionalHeaders);
    }

    return headers;
  }

  /// Combines the base URL and endpoint path, preserving query parameters.
  /// Does not enforce any fixed prefix, allowing flexible endpoints (e.g. `/posts`).
  Uri _buildUri(String path, [Map<String, dynamic>? queryParameters]) {
    final base = baseUrl;
    if (base.isEmpty) {
      throw const ApiException(
        'SPRING_BOOT_BASE_URL is not configured in .env file.',
      );
    }

    final normalizedBase = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final fullUrl = '$normalizedBase$normalizedPath';

    final uri = Uri.parse(fullUrl);
    if (queryParameters == null || queryParameters.isEmpty) {
      return uri;
    }

    // Convert non-null values to strings
    final Map<String, dynamic> cleanParams = {};
    queryParameters.forEach((key, value) {
      if (value != null) {
        if (value is Iterable) {
          cleanParams[key] = value.map((e) => e.toString()).toList();
        } else {
          cleanParams[key] = value.toString();
        }
      }
    });

    return uri.replace(queryParameters: cleanParams.isNotEmpty ? cleanParams : null);
  }

  /// Safely encodes request body into a JSON string if needed.
  Object? _encodeBody(dynamic body) {
    if (body == null) return null;
    if (body is String) return body;
    return jsonEncode(body);
  }

  /// Wraps HTTP execution with timeout enforcement and unified error translation.
  Future<http.Response> _execute(
    Future<http.Response> Function() requestFn, {
    Duration timeout = defaultTimeout,
  }) async {
    try {
      final response = await requestFn().timeout(timeout);

      // 2xx Success status codes
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return response;
      }

      // Non-2xx response handling
      String errorMessage = 'Request failed with status code ${response.statusCode}';
      dynamic errorData;

      try {
        if (response.body.isNotEmpty) {
          final decoded = jsonDecode(response.body);
          errorData = decoded;
          if (decoded is Map<String, dynamic>) {
            if (decoded.containsKey('message') && decoded['message'] != null) {
              errorMessage = decoded['message'].toString();
            } else if (decoded.containsKey('error') && decoded['error'] != null) {
              errorMessage = decoded['error'].toString();
            }
          }
        }
      } catch (_) {
        // Body was not valid JSON, use default status code message
      }

      if (response.statusCode == 401 || response.statusCode == 403) {
        throw ApiAuthException(
          errorMessage,
          statusCode: response.statusCode,
          data: errorData,
        );
      }

      throw ApiException(
        errorMessage,
        statusCode: response.statusCode,
        data: errorData,
      );
    } on TimeoutException {
      throw const ApiNetworkException(
        'Connection timed out. Please check your network connection.',
        statusCode: 408,
      );
    } on SocketException catch (e) {
      throw ApiNetworkException(
        'Network error: Unable to reach server (${e.message}).',
      );
    } on http.ClientException catch (e) {
      throw ApiNetworkException(
        'HTTP client error: ${e.message}',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Reusable HTTP Methods
  // ---------------------------------------------------------------------------

  /// Sends a GET request to the specified [path].
  Future<http.Response> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    bool requiresAuth = true,
    Duration timeout = defaultTimeout,
  }) async {
    final uri = _buildUri(path, queryParameters);
    final reqHeaders = await _buildHeaders(
      additionalHeaders: headers,
      requiresAuth: requiresAuth,
    );
    return _execute(() => _client.get(uri, headers: reqHeaders), timeout: timeout);
  }

  /// Sends a POST request to the specified [path] with optional [body].
  Future<http.Response> post(
    String path, {
    dynamic body,
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    bool requiresAuth = true,
    Duration timeout = defaultTimeout,
  }) async {
    final uri = _buildUri(path, queryParameters);
    final reqHeaders = await _buildHeaders(
      additionalHeaders: headers,
      requiresAuth: requiresAuth,
    );
    final encodedBody = _encodeBody(body);
    return _execute(
      () => _client.post(uri, headers: reqHeaders, body: encodedBody),
      timeout: timeout,
    );
  }

  /// Sends a PUT request to the specified [path] with optional [body].
  Future<http.Response> put(
    String path, {
    dynamic body,
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    bool requiresAuth = true,
    Duration timeout = defaultTimeout,
  }) async {
    final uri = _buildUri(path, queryParameters);
    final reqHeaders = await _buildHeaders(
      additionalHeaders: headers,
      requiresAuth: requiresAuth,
    );
    final encodedBody = _encodeBody(body);
    return _execute(
      () => _client.put(uri, headers: reqHeaders, body: encodedBody),
      timeout: timeout,
    );
  }

  /// Sends a DELETE request to the specified [path].
  Future<http.Response> delete(
    String path, {
    dynamic body,
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    bool requiresAuth = true,
    Duration timeout = defaultTimeout,
  }) async {
    final uri = _buildUri(path, queryParameters);
    final reqHeaders = await _buildHeaders(
      additionalHeaders: headers,
      requiresAuth: requiresAuth,
    );
    final encodedBody = _encodeBody(body);
    return _execute(
      () => _client.delete(uri, headers: reqHeaders, body: encodedBody),
      timeout: timeout,
    );
  }

  /// Closes the underlying HTTP client.
  void close() {
    _client.close();
  }
}

