import 'dart:convert';
import 'package:igit_connects/core/services/api_client.dart';

/// Service responsible for fetching user profile data from the Spring Boot backend.
class UserService {
  final ApiClient _apiClient;

  UserService({ApiClient? apiClient}) : _apiClient = apiClient ?? ApiClient();

  /// Calls GET /users/me to fetch the authenticated user's profile.
  ///
  /// Returns a [Map<String, dynamic>] with keys normalized to maintain compatibility
  /// with both existing snake_case UI lookups and Spring Boot camelCase fields.
  Future<Map<String, dynamic>> getCurrentUser() async {
    final response = await _apiClient.get('/users/me');
    final dynamic decoded = jsonDecode(response.body);

    if (decoded is Map<String, dynamic>) {
      return _normalizeUserData(decoded);
    }

    throw const ApiException('Invalid user profile response format from backend.');
  }

  /// Normalizes user data by converting camelCase fields returned by the
  /// Spring Boot UserResponse into the exact snake_case keys expected across
  /// the existing Flutter UI, preserving all actual backend values without defaults.
  Map<String, dynamic> _normalizeUserData(Map<String, dynamic> raw) {
    final map = Map<String, dynamic>.from(raw);

    // Required camelCase to snake_case mappings
    if (map.containsKey('photoUrl')) {
      map['photo_url'] = map['photoUrl'];
    }
    if (map.containsKey('userType')) {
      map['user_type'] = map['userType'];
    }
    if (map.containsKey('profileCompleted')) {
      map['profile_completed'] = map['profileCompleted'];
    }
    if (map.containsKey('graduatingYear')) {
      map['graduating_year'] = map['graduatingYear'];
    }
    if (map.containsKey('isVerified')) {
      map['is_verified'] = map['isVerified'];
    }
    if (map.containsKey('facultyVerified')) {
      map['faculty_verified'] = map['facultyVerified'];
    }
    if (map.containsKey('facultyVerificationImage')) {
      map['faculty_verification_image'] = map['facultyVerificationImage'];
    }
    if (map.containsKey('subscriptionPlan')) {
      map['subscription_plan'] = map['subscriptionPlan'];
    }
    if (map.containsKey('subscriptionStatus')) {
      map['subscription_status'] = map['subscriptionStatus'];
    }
    if (map.containsKey('createdAt')) {
      map['created_at'] = map['createdAt'];
    }
    if (map.containsKey('lastLogin')) {
      map['last_login'] = map['lastLogin'];
    }

    return map;
  }
}

