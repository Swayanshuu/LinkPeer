import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:igit_connects/core/services/api_client.dart';
import 'package:igit_connects/core/services/user_service.dart';

class UserNotifier extends AsyncNotifier<Map<String, dynamic>> {
  final UserService _userService = UserService();

  @override
  Future<Map<String, dynamic>> build() async {
    return _loadCacheAndFetch();
  }

  Future<Map<String, dynamic>> _loadCacheAndFetch() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous) {
      return {'user_type': 'guest'};
    }
    
    final uid = user.uid;
    final prefs = await SharedPreferences.getInstance();
    final cacheKey = 'cached_user_$uid';
    final cachedStr = prefs.getString(cacheKey);

    if (cachedStr != null) {
      try {
        final cachedData = jsonDecode(cachedStr) as Map<String, dynamic>;
        
        // Trigger background fetch to update the state silently
        _fetchNetworkAndUpdate(uid, cacheKey, prefs);
        
        return cachedData;
      } catch (_) {}
    }

    // No cache available, fetch from network and wait
    return await _fetchNetwork(uid, cacheKey, prefs);
  }

  Future<void> _fetchNetworkAndUpdate(String uid, String cacheKey, SharedPreferences prefs) async {
    try {
      final freshData = await _fetchNetwork(uid, cacheKey, prefs);
      state = AsyncData(freshData);
    } catch (e) {
      // Background fetch failed, silently ignore to keep cache shown
    }
  }

  Future<Map<String, dynamic>> _fetchNetwork(String uid, String cacheKey, SharedPreferences prefs) async {
    Map<String, dynamic>? data;

    // 1. Try Spring Boot first
    try {
      data = await _userService.getCurrentUser();
    } on ApiAuthException catch (e) {
      // 2. Strict Auth Check: Token failure, 401, or 403 must NEVER fall back
      debugPrint('UserNotifier: Authentication failure (${e.statusCode}): ${e.message}. Fallback blocked.');
      rethrow;
    } on ApiNetworkException catch (e) {
      // 3. Fall back on network failures and timeouts
      debugPrint('UserNotifier: Network error (${e.message}). Falling back to Supabase.');
      data = await _fetchFromSupabase(uid);
    } on ApiException catch (e) {
      // 4. Fall back ONLY on HTTP 5xx server errors
      if (e.isServerError) {
        debugPrint('UserNotifier: Server error ${e.statusCode} from Spring Boot. Falling back to Supabase.');
        data = await _fetchFromSupabase(uid);
      } else {
        // Other 4xx client errors (400, 404, etc.) must NOT fall back
        debugPrint('UserNotifier: Client error ${e.statusCode} from Spring Boot. Fallback blocked.');
        rethrow;
      }
    }

    // Cache the latest user data
    await prefs.setString(cacheKey, jsonEncode(data));
    return data;
  }

  Future<Map<String, dynamic>> _fetchFromSupabase(String uid) async {
    final response = await Supabase.instance.client
        .from('users')
        .select(
          'name, photo_url, user_type, id, profile_completed, department, email, role, created_at, last_login, branch, college, stream, graduating_year, designation, phone, github, link2, description, is_verified, subscription_plan, subscription_status, faculty_verified, faculty_verification_image',
        )
        .eq('id', uid)
        .single();
    return Map<String, dynamic>.from(response);
  }

  // Use this for pull-to-refresh on profile screen
  Future<void> forceRefresh() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous) return;
    
    final uid = user.uid;
    final prefs = await SharedPreferences.getInstance();
    final cacheKey = 'cached_user_$uid';

    state = const AsyncLoading();
    try {
      final freshData = await _fetchNetwork(uid, cacheKey, prefs);
      state = AsyncData(freshData);
    } catch (e, st) {
      state = AsyncError(e, st);
    }
  }
}

final userProvider = AsyncNotifierProvider<UserNotifier, Map<String, dynamic>>(
  () => UserNotifier(),
);
