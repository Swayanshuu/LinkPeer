# LinkPeer Technical Architecture & Spring Boot Integration Report
**Project Name:** `igit_connects` (LinkPeer)  
**Target Migration:** Direct Supabase PostgREST $\rightarrow$ Spring Boot REST API (`FirebaseAuthenticationFilter`) with Supabase Fallback  
**Scope:** Architecture Audit, Authentication, Networking, Data Flow, Feed Implementation, Fallback Strategy, and Phased Integration Plan  

---

## 1. Executive Summary & Core Findings

LinkPeer is a Flutter application backed by **Firebase Authentication** for user identity and **Supabase PostgreSQL** for data persistence and object storage.
- **Supabase Auth is NOT used:** The app never signs into Supabase Auth (`supabase.auth.currentUser` is `null`). Instead, the **Firebase UID** (`user.uid`) is used directly as the primary key `id` in the Supabase `users` table and as the foreign key `user_id` across `posts`, `post_likes`, `saved_posts`, `post_comments`, and `user_activities`.
- **Feed & Post Data are Untyped Maps:** There is currently **no `Post` or `User` Dart model class**. The feed state in `postsProvider` is strictly typed as `List<Map<String, dynamic>>`. Downstream UI widgets (`HomeScreen`, `PostCard`, `FullPostScreen`, `BookmarksScreen`, `SearchScreen`, and `ProfileScreen`) directly index into these nested maps.
- **Zero-Dependency Networking:** The project already depends on `http: ^1.6.0` and `flutter_dotenv: ^6.0.1`. No new dependencies (like `dio`) are needed to connect to Spring Boot.

---

## 2. Project Architecture & State Management

### 2.1 Directory Structure Overview

```
igit_connects/
├── android/
├── assets/
│   ├── images/
│   └── videos/                     # logoAnimation.mp4 (AuthGate splash)
├── lib/
│   ├── main.dart                   # Bootstrap: dotenv, Firebase, Supabase, AdMob, AppLinks
│   ├── main_screen.dart            # Root BottomNavigationBar shell + connectivity monitoring
│   ├── storage_backend.dart        # Supabase Storage client (post_images, images, broadcast)
│   ├── firebase_options.dart       # Firebase platform options
│   │
│   ├── core/                       # Shared infrastructure & global providers
│   │   ├── app_colors.dart         # Dynamic light/dark theme color palette
│   │   ├── app_constants.dart      # Branches, streams, departments, designations
│   │   ├── auth_gate.dart          # Auth routing state machine & splash controller
│   │   ├── google_auth_controller.dart # Google Sign-In & Supabase users table upsert
│   │   ├── post_provider.dart      # PostsNotifier (Feed cache, fetch, realtime listener)
│   │   ├── user_provider.dart      # UserNotifier (User profile cache & fetch)
│   │   ├── theme_provider.dart     # Light/Dark mode state
│   │   ├── notification_provider.dart # Notifications state notifier
│   │   ├── models/                 # comment_model.dart, notification_model.dart
│   │   ├── providers/              # comment_provider.dart
│   │   ├── repositories/           # notification_repository.dart
│   │   ├── services/               # comment_service.dart, notification_service.dart
│   │   ├── about/                  # Dev profile & support links models/services
│   │   └── update/                 # App version update check model/service
│   │
│   ├── features/                   # Domain-driven modular features
│   │   ├── alumni/                 # Alumni opportunities (HTTP microservice, cached)
│   │   │   ├── config/             # alumni_config.dart (base URL & bearer token)
│   │   │   ├── models/             # alumni_job_model.dart, alumni_event_model.dart
│   │   │   ├── providers/          # alumni_provider.dart
│   │   │   ├── screens/            # Jobs & events list/details, create job
│   │   │   └── services/           # alumni_service.dart (uses package:http)
│   │   ├── broadcast/              # Campus broadcast announcements
│   │   │   ├── models/             # broadcast_model.dart
│   │   │   ├── screens/            # broadcast_tab.dart, admin_broadcast_screen.dart
│   │   │   └── services/           # broadcast_service.dart
│   │   └── notices/                # Official notice board
│   │       ├── models/             # notice_model.dart, notice_attachment_model.dart
│   │       ├── provider/           # notice_provider.dart
│   │       ├── repository/         # notice_publisher_repository.dart
│   │       ├── screens/            # notice_board_screen.dart, notice_detail_screen.dart
│   │       └── services/           # notice_service.dart, notice_storage_service.dart
│   │
│   ├── Screens/                    # Primary application views
│   │   ├── auth/                   # login_screen.dart, faculty_verification_screen.dart
│   │   ├── home/                   # home_screen.dart + components (post_card, feed_filter_bar)
│   │   ├── Post/                   # create_post_screen.dart, edit_post_screen.dart, full_post_screen.dart
│   │   ├── bookmarks/              # bookmarks_screen.dart (saved posts)
│   │   ├── search/                 # search_screen.dart (in-memory post search)
│   │   ├── Profile/                # profile_screen.dart, edit_profile_screen.dart, etc.
│   │   ├── onboarding/             # onboarding_user_details_screen.dart
│   │   ├── notifications/          # notification_screen.dart
│   │   └── premium/                # subscription_screen.dart, payment_result_screen.dart
│   │
│   ├── shared_components/          # app_drawer.dart, custom_snackbar.dart, native_ad_widget.dart
│   └── utils/                      # profanity_filter.dart, share_service.dart, ad_position.dart
└── pubspec.yaml
```

### 2.2 State Management Approach
- **Framework:** `flutter_riverpod: ^3.3.1`.
- **Notifier Types:**
  - `AsyncNotifier<T>`: Used for primary data caches (`PostsNotifier` managing `List<Map<String, dynamic>>`, `UserNotifier` managing `Map<String, dynamic>`, `NotificationNotifier`).
  - `Notifier<T>`: Used for synchronous state like `themeProvider`.
  - `StateProvider<bool>`: Used for global flags like `isOfflineProvider`.
  - `FutureProvider.autoDispose<T>`: Used for scoped queries (`alumniJobsProvider`, `isNoticePublisherProvider`, `unreadCountProvider`).
  - `ChangeNotifierProvider.family`: Used for comment thread state (`commentProvider`).

### 2.3 API / Service / Repository Layer Architecture
The codebase currently exhibits a **hybrid architecture**:
1. **Clean Service/Repository Pattern:** Implemented in `features/alumni/` (`AlumniService`, `AlumniConfig`), `features/notices/` (`NoticeService`, `NoticePublisherRepository`), and `core/services/` (`CommentService`, `NotificationRepository`).
2. **Coupled Notifier/UI Pattern:** Implemented for **Posts** and **Users**.
   - `PostsNotifier` in `lib/core/post_provider.dart` queries Supabase directly and handles disk caching via `SharedPreferences`.
   - `CreatePostScreen` in `lib/Screens/Post/create_post_screen.dart` directly performs validation, uploads images to Supabase Storage, queries `user_activities` for quotas, and executes raw `.insert()` operations.
   - There is currently **no dedicated `PostService` or `PostRepository`**.

---

## 3. Current Authentication Flow

### 3.1 Firebase Initialization
In `lib/main.dart` (lines 39–47):
```dart
Firebase.initializeApp(
  options: DefaultFirebaseOptions.currentPlatform,
).catchError((e) {
  if (e is FirebaseException && e.code == 'duplicate-app') {
    return Firebase.app();
  }
  throw e;
}).then((_) => debugPrint("Firebase Initialized"));
```

### 3.2 Login Mechanisms
Login is handled exclusively in `lib/Screens/auth/login_screen.dart` and `lib/core/google_auth_controller.dart`. There is **no email/password login** in this project.
1. **Google Sign-In:**
   - **Flutter Web:** Uses `FirebaseAuth.instance.signInWithPopup(GoogleAuthProvider())`.
   - **Android:** Uses `GoogleSignIn.instance.authenticate()` $\rightarrow$ extracts `idToken` and `accessToken` $\rightarrow$ calls `FirebaseAuth.instance.signInWithCredential(...)`.
   - **Post-Login Hook:** Both paths call `Googleauthcontroller._upsertUser(user)`:
     ```dart
     final client = Supabase.instance.client;
     final existingUser = await client.from('users').select('id').eq('id', user.uid).maybeSingle();
     if (existingUser != null) {
       await client.from('users').update({
         'name': user.displayName ?? 'User',
         'photo_url': user.photoURL ?? '',
         'last_login': DateTime.now().toIso8601String(),
       }).eq('id', user.uid);
     } else {
       await client.from('users').insert({
         'id': user.uid,
         'name': user.displayName ?? 'User',
         'email': user.email,
         'photo_url': user.photoURL ?? '',
         'role': 'user',
         'last_login': DateTime.now().toIso8601String(),
       });
     }
     ```
   - **FCM Token Registration:** Immediately follows login via `NotificationService().saveFCMToken()`.
2. **Anonymous / Guest Login:**
   - Uses `FirebaseAuth.instance.signInAnonymously()`.
   - The user is treated as `user_type: "guest"`, with read-only access to feeds.

### 3.3 Accessing the Current User & Firebase UID
- Current authenticated user: `FirebaseAuth.instance.currentUser`
- Firebase UID: `FirebaseAuth.instance.currentUser?.uid` (used as the primary user key throughout the entire app)
- Cached user profile metadata: `ref.watch(userProvider)`

### 3.4 Retrieving & Refreshing Firebase ID Tokens
Spring Boot's `FirebaseAuthenticationFilter` expects an HTTP header: `Authorization: Bearer <Firebase_ID_Token>`.
To obtain a valid token in Flutter:
```dart
// Retrieve current valid token or silently refresh if expired
final String? idToken = await FirebaseAuth.instance.currentUser?.getIdToken();

// To force an immediate token refresh (e.g. on 401 retry)
final String? freshIdToken = await FirebaseAuth.instance.currentUser?.getIdToken(true);
```

### 3.5 Centralization of Authentication State
- Lifecycle routing is centrally managed by `lib/core/auth_gate.dart`:
  - If `currentUser == null` $\rightarrow$ navigates to `LoginScreen2()`.
  - If `currentUser.isAnonymous` $\rightarrow$ navigates to `MainScreen()` (Guest mode).
  - If user exists $\rightarrow$ checks `profile_completed_$uid` in `SharedPreferences`. If missing, fetches from `users` table via `userProvider`. If completed $\rightarrow$ navigates to `MainScreen()`; otherwise $\rightarrow$ navigates to `OnboardingScreen()`.
- Sign out is executed in `lib/shared_components/app_drawer.dart` (lines 63–73):
  ```dart
  await Supabase.instance.client.auth.signOut();
  await FirebaseAuth.instance.signOut();
  Navigator.of(context).pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => const AuthGate(userMode: "student")),
    (route) => false,
  );
  ```

---

## 4. Current Supabase Integration & Data Flow

### 4.1 Initialization
In `lib/main.dart` (lines 34–37):
```dart
await Supabase.initialize(
  url: dotenv.env['SUPABASE_URL']!,
  anonKey: dotenv.env['SUPABASE_ANON_KEY']!,
);
```

### 4.2 Database Tables Directly Queried from Flutter

| Table Name | Operations | Feature / File |
| :--- | :--- | :--- |
| `posts` | `SELECT`, `INSERT`, `UPDATE`, `DELETE` | `post_provider.dart`, `create_post_screen.dart`, `edit_post_screen.dart`, `post_card.dart` |
| `users` | `SELECT`, `INSERT`, `UPDATE`, `UPSERT` | `user_provider.dart`, `google_auth_controller.dart`, `onboarding_user_details_screen.dart`, `edit_profile_screen.dart` |
| `post_likes` | `INSERT`, `DELETE` | `post_card.dart` (`_toggleLike()`) |
| `saved_posts` | `INSERT`, `DELETE` | `post_card.dart` (`_toggleSave()`) |
| `post_comments` | `SELECT`, `INSERT`, `DELETE` | `comment_service.dart` |
| `user_activities`| `SELECT`, `INSERT` | `create_post_screen.dart` (tier rate-limiting & audit logging) |
| `notifications` | `SELECT`, `UPDATE` | `notification_repository.dart`, `notification_service.dart` |
| `notices` | `SELECT`, `INSERT`, `UPDATE`, `DELETE` | `notice_service.dart` |
| `notice_attachments` | `SELECT`, `INSERT`, `DELETE` | `notice_service.dart` |
| `notice_publishers` | `SELECT`, `INSERT` | `notice_publisher_repository.dart` |
| `broadcasts` | `SELECT`, `INSERT`, `DELETE` | `broadcast_service.dart` |

### 4.3 Storage Buckets Directly Queried
Managed in `lib/storage_backend.dart`:
- `post_images`: Multi-image uploads for feed posts.
- `images`: Faculty ID verification documents.
- `broadcast`: Broadcast attachment images.

### 4.4 RPC Functions & Realtime Channels
- **RPC:** `toggle_comment_like` called in `lib/core/services/comment_service.dart` (line 35).
- **Realtime Channels:**
  - `public:posts`: In `lib/core/post_provider.dart` (line 22), listens for postgres `INSERT` events and prepends new posts to the live feed.
  - `public:post_comments:post_id=$postId`: In `comment_provider.dart`, listens for live comments on open threads.

---

## 5. Existing Networking Implementation

### 5.1 Dependencies in `pubspec.yaml`
- `http: ^1.6.0` $\rightarrow$ Present and active.
- `flutter_dotenv: ^6.0.1` $\rightarrow$ Present and active.
- `dio` $\rightarrow$ **Not present.**
- `supabase_flutter: ^2.12.4` $\rightarrow$ Present.
- `firebase_auth: ^6.4.0` $\rightarrow$ Present.

### 5.2 Existing HTTP Pattern (Reference Implementation)
The only existing HTTP client code is in `lib/features/alumni/services/alumni_service.dart` and `lib/features/alumni/config/alumni_config.dart`.
- Uses `http.Client` injected via constructor.
- Reads base URL from `.env` via `dotenv.env['ALUMNI_BASE_URL']`.
- Attaches pre-shared bearer token in headers.
- Implements custom `AlumniApiException`.
- Wraps requests in `.timeout(const Duration(seconds: 15))`.

### 5.3 Gap Analysis for Spring Boot
There is **currently NO client, base URL, interceptor, or token injection for Spring Boot**.
- No `API_BASE_URL` in `.env`.
- No class that extracts `FirebaseAuth.instance.currentUser?.getIdToken()` and attaches it to outgoing requests.
- No automated token refresh on `401 Unauthorized`.

---

## 6. Data Models Analysis

### 6.1 Post & User Data Structure
- **No Dart class exists for `Post` or `User`.**
- `postsProvider` returns `List<Map<String, dynamic>>`.
- `userProvider` returns `Map<String, dynamic>`.
- The UI relies heavily on map lookups: `post["title"]`, `post["post_likes"]`, `post["users"]["branch"]`.

### 6.2 Existing Domain Models
The following features use explicit Dart models with manual JSON serialization:
- `CommentModel` (`lib/core/models/comment_model.dart`)
- `NotificationModel` (`lib/core/models/notification_model.dart`)
- `NoticeModel` (`lib/features/notices/models/notice_model.dart`)
- `AlumniJob` & `AlumniEvent` (`lib/features/alumni/models/`)
- `BroadcastModel` (`lib/features/broadcast/models/broadcast_model.dart`)

### 6.3 Reusability for Spring Boot Responses
Because all models use manual `factory Model.fromJson(Map<String, dynamic> json)` parsing, Spring Boot DTOs that match the current Supabase JSON field names will deserialize seamlessly without requiring any code generators (`build_runner` / `json_serializable`).

---

## 7. Feed Implementation: End-to-End Trace

```mermaid
sequenceDiagram
    autonumber
    actor User as User / App Launch
    participant UI as HomeScreen
    participant State as PostsNotifier (post_provider.dart)
    participant Cache as SharedPreferences ('cached_posts')
    participant Primary as Spring Boot API (Target)
    participant Fallback as Supabase Client (Current / Fallback)
    participant CDN as Supabase Storage ('post_images')

    User->>UI: Opens App / Feed Tab
    UI->>State: ref.watch(postsProvider)
    State->>Cache: Read 'cached_posts'
    Cache-->>State: Return cached JSON
    State-->>UI: Instantly render cached posts (0ms)
    
    rect rgb(240, 248, 255)
    note over State,Fallback: Background Refresh
    State->>Primary: GET /api/posts (Bearer Firebase ID Token)
    alt Spring Boot Success
        Primary-->>State: 200 OK (List<PostDTO>)
    else Spring Boot Failed (5xx / Timeout)
        State->>Fallback: Supabase PostgREST query
        Fallback-->>State: PostgREST response
    end
    State->>Cache: Save fresh JSON to 'cached_posts'
    State-->>UI: Silently update feed state
    end
```

### 7.1 Detailed Feed Flow
1. **Screen Level (`lib/Screens/home/home_screen.dart`):**
   - In `build()`, watches `postsProvider`: `final posts = ref.watch(postsProvider);`.
   - Category filtering (`"all"`, `"job"`, `"announcement"`, `"internship"`) runs **in memory**:
     ```dart
     final filtered = selected == "all"
         ? list
         : list.where((p) => p["post_type"].toString().toLowerCase() == selected).toList();
     ```
   - Intersperses native ads using `generateAdPositions(filtered.length)`.
   - Pull-to-refresh triggers `ref.refresh(postsProvider.future)`.
2. **Provider Level (`lib/core/post_provider.dart`):**
   - `build()` unsubscribes old channels, sets up Realtime subscription on `public:posts`, and calls `_loadCacheAndFetch()`.
   - `_loadCacheAndFetch()` reads `cached_posts` from `SharedPreferences`. If found, emits cache and dispatches `_fetchNetworkAndUpdate()` silently.
   - `_fetchNetwork()` executes:
     ```dart
     final data = await Supabase.instance.client
         .from('posts')
         .select('*, post_likes(user_id), saved_posts(user_id), post_comments(count), users!posts_user_id_fkey(is_verified, subscription_plan, role, faculty_verified, branch, designation, user_type)')
         .order('created_at', ascending: false);
     await prefs.setString(cacheKey, jsonEncode(data));
     return List<Map<String, dynamic>>.from(data);
     ```
3. **Card Level (`lib/Screens/home/components/post_card.dart`):**
   - Parses likes: `likesList.any((l) => l["user_id"] == currentUserId)`.
   - Parses saves: `savedList.any((s) => s["user_id"] == currentUserId)`.
   - Comments count: `(post["post_comments"] as List).first["count"] ?? 0`.
   - Optimistic interactions: When like/save is tapped, local map is modified and pushed to `ref.read(postsProvider.notifier).updatePostLocally(updatedPost)` while firing background DB queries.
4. **Other Consumers of `postsProvider`:**
   - `BookmarksScreen`: Filters `postsProvider` in-memory where `saved_posts.any((s) => s["user_id"] == myId)`.
   - `SearchScreen`: Filters `postsProvider` in-memory matching title, content, and author.
   - `ProfilePostsSection` & `ProfileStatsRow`: Compute user posts and bookmarks by filtering `postsProvider`.

---

## 8. Fallback Architecture & Migration Risks

### 8.1 Primary (Spring Boot) with Supabase Fallback Strategy
To make Spring Boot the primary API while retaining Supabase as a fallback **without touching UI code**, the abstraction must live entirely inside the data/service layer.

```mermaid
flowchart TD
    UI[UI Widgets: PostCard, HomeScreen, CreatePostScreen] --> Provider[postsProvider / PostService]
    Provider --> Primary{Try Spring Boot API}
    Primary -- Success --> Return[Return Response & Update Cache]
    Primary -- Network Error / 5xx / Timeout --> Fallback[Fallback to Supabase PostgREST]
    Fallback --> Return
```

### 8.2 Critical Migration Risks & Mitigations

> [!WARNING]
> **Risk 1: Authentication & Authorization Disparity**  
> - Spring Boot authenticates via `Authorization: Bearer <Firebase_ID_Token>`. If a token is expired or unauthorized (HTTP 401/403), falling back to Supabase could bypass Spring Boot's business rules because Supabase queries currently use the public anon key without evaluating Firebase ID tokens.  
> - **Mitigation:** Only fallback on **network failures, timeouts, and HTTP 5xx errors**. Do **NOT** fallback on HTTP 401 or 403 (unauthorized/forbidden).

> [!CAUTION]
> **Risk 2: Duplicate Writes / Split-Brain on Create Post**  
> - If `POST /api/posts` times out on the client *after* Spring Boot committed the row to PostgreSQL, a client fallback that inserts into Supabase will create a **duplicate post**.  
> - In addition, `CreatePostScreen` writes to `user_activities` for daily/monthly quota tracking. If Spring Boot logs activities server-side, a fallback write to Supabase must also handle logging; otherwise, limits will drift.  
> - **Mitigation:** Client generates a unique post `client_id` (or `uuid`/`nanoid`, which is already in `pubspec.yaml`). Spring Boot must enforce an idempotency constraint on `client_id`.

> [!IMPORTANT]
> **Risk 3: UI Schema Contract Mismatch**  
> - The UI strictly expects nested relational structures:
>   - `post["post_likes"]` as `List<{"user_id": String}>`
>   - `post["saved_posts"]` as `List<{"user_id": String}>`
>   - `post["post_comments"]` as `List<{"count": int}>`
>   - `post["users"]` as `Map<String, dynamic>`
> - If Spring Boot returns flat counts (e.g. `"like_count": 5`) instead of the user ID array, the UI cannot compute whether the logged-in user liked or saved the post.  
> - **Mitigation:** Spring Boot must return the exact same JSON structure, or a Flutter adapter must map Spring Boot DTOs into this structure before feeding `postsProvider`.

> [!NOTE]
> **Risk 4: Realtime Event Duplication**  
> - `PostsNotifier` listens on Supabase Realtime channel `public:posts`. If Spring Boot inserts directly into Supabase PostgreSQL, Supabase Realtime will automatically fire. If Flutter *also* receives the HTTP 200 response and adds the post to state, duplicate items could flash.  
> - **Mitigation:** `PostsNotifier._addNewPost()` already contains duplicate prevention: `if (!currentPosts.any((p) => p['id'] == newPost['id']))`. Ensure Spring Boot returns the assigned database `id`.

---

## 9. Important Files Catalog

| File Path | Role & Functionality | Key Code Snippets / Notes |
| :--- | :--- | :--- |
| `lib/main.dart` | App initialization; loads `.env`, initializes Supabase & Firebase. | Lines 27–47 (`dotenv.load`, `Supabase.initialize`, `Firebase.initializeApp`). |
| `lib/core/auth_gate.dart` | Central auth state router and launch gate. | Lines 80–148 (checks `currentUser`, checks profile completion). |
| `lib/core/google_auth_controller.dart` | Google Sign-In and user database sync. | Lines 39–70 (`_upsertUser(User user)` writing to Supabase `users` table). |
| `lib/core/post_provider.dart` | Feed state management, caching, network fetch, and Realtime subscription. | Lines 103–119 (`_fetchNetwork()`), lines 21–57 (`_setupSubscription()`), lines 133–142 (`updatePostLocally()`). |
| `lib/Screens/Post/create_post_screen.dart` | Post creation screen; quota validation, media picking, and Supabase inserts. | Lines 233–298 (quota checks), lines 308–328 (insert into `posts` & `user_activities`). |
| `lib/Screens/home/home_screen.dart` | Main feed screen; category tab filtering, ads interspersing, pull-to-refresh. | Lines 111–114 (pull-to-refresh), lines 276–286 (in-memory post filtering). |
| `lib/Screens/home/components/post_card.dart` | Feed item presentation; like/save toggling, comments trigger, author badge logic. | Lines 61–80 (`_initializeLikesAndSaves`), lines 82–133 (`_toggleLike`), lines 390–440 (all field lookups). |
| `lib/storage_backend.dart` | Media upload service for Supabase Storage buckets. | Lines 87–111 (`uploadPostImage`, `uploadMultipleImages`). |
| `lib/features/alumni/services/alumni_service.dart` | Reference networking implementation using `package:http`. | Lines 21–25 (`http.Client` pattern), error handling with `AlumniApiException`. |
| `pubspec.yaml` | Package dependencies (`http: ^1.6.0`, `flutter_riverpod: ^3.3.1`, etc.). | Lines 30–71. |

---

## 10. Exact Files That Need Modification

To migrate **Create Post** and **Fetch Feed** to Spring Boot with Supabase fallback, only the following files should be touched or created:

### Files to CREATE:
1. **`lib/core/services/api_client.dart`** (New File):
   - Central HTTP client using `http.Client`.
   - Injects fresh Firebase ID token (`FirebaseAuth.instance.currentUser?.getIdToken()`).
   - Configures timeouts and standard error handling.
2. **`lib/core/services/post_service.dart`** (New File):
   - Encapsulates `getFeed()` and `createPost()`.
   - Implements the primary Spring Boot call and fallback to `Supabase.instance.client`.

### Files to MODIFY:
1. **`.env`**:
   - Add `SPRING_BOOT_BASE_URL=https://your-backend-api.com` (or `http://10.0.2.2:8080` for Android emulator).
2. **`lib/core/post_provider.dart`**:
   - Update `_fetchNetwork()` to call `PostService.getFeed()`.
   - Keeps `state` as `List<Map<String, dynamic>>` so **zero UI widgets need changes**.
3. **`lib/Screens/Post/create_post_screen.dart`**:
   - In `createPost()`, retain image uploading via `StorageBackend().uploadMultipleImages(_selectedXFiles)`.
   - Delegate the post creation and `user_activities` tracking to `PostService.createPost(...)`.

### Files Kept UNTOUCHED:
- All UI files: `home_screen.dart`, `post_card.dart`, `full_post_screen.dart`, `bookmarks_screen.dart`, `search_screen.dart`, `profile_screen.dart`.
- Media storage: `storage_backend.dart` (images continue uploading to Supabase Storage).
- Auth system: `login_screen.dart`, `auth_gate.dart`, `google_auth_controller.dart`.

---

## 11. Recommended Step-by-Step Implementation Plan

### Step 1: Environment & Centralized API Client Setup
1. Add `SPRING_BOOT_BASE_URL` to `.env`.
2. Create `ApiClient` in `lib/core/services/api_client.dart`:
   - Inject `http.Client`.
   - Implement `getHeaders()`:
     ```dart
     final token = await FirebaseAuth.instance.currentUser?.getIdToken();
     return {
       'Content-Type': 'application/json',
       'Accept': 'application/json',
       if (token != null) 'Authorization': 'Bearer $token',
     };
     ```
   - Standardize error handling and timeouts (e.g. 15s).

### Step 2: Create `PostService` with Dual-Path Fallback
Create `lib/core/services/post_service.dart`:
- **`fetchFeed()`**:
  1. Attempt `apiClient.get('/api/posts')`.
  2. If successful, decode JSON as `List<Map<String, dynamic>>`.
  3. If network exception / timeout / 5xx occurs, log warning and call existing Supabase query:
     ```dart
     await Supabase.instance.client
         .from('posts')
         .select('*, post_likes(user_id), saved_posts(user_id), post_comments(count), users!posts_user_id_fkey(is_verified, subscription_plan, role, faculty_verified, branch, designation, user_type)')
         .order('created_at', ascending: false);
     ```
- **`createPost(Map<String, dynamic> postPayload)`**:
  1. Attempt `apiClient.post('/api/posts', body: postPayload)`.
  2. If successful, return created post.
  3. If network/5xx error occurs, fallback to direct Supabase insert into `posts` and `user_activities`.

### Step 3: Wire `PostService` into `PostsNotifier`
- In `lib/core/post_provider.dart`, replace the direct Supabase call in `_fetchNetwork()` with `PostService.fetchFeed()`.
- Preserve the existing `SharedPreferences` cache write (`prefs.setString('cached_posts', ...)`) so that offline mode and instant screen loading continue working without any regression.

### Step 4: Wire `createPost()` in `CreatePostScreen`
- In `lib/Screens/Post/create_post_screen.dart`:
  - Retain profanity filtering and local empty post checks.
  - Upload images through `StorageBackend().uploadMultipleImages(...)` to obtain CDN URLs.
  - Call `PostService.createPost(...)` with post metadata and image URLs.
  - If Spring Boot handles user quota verification and activity logging server-side, catch 429 / quota exceeded errors from Spring Boot and display `_showPremiumPrompt(...)`.

### Step 5: Verification & Testing
1. Test with Spring Boot running:
   - Verify Firebase ID token is received and authenticated by Spring Boot's `FirebaseAuthenticationFilter`.
   - Verify post feed displays identically with likes, saves, and badges intact.
   - Verify new post creation writes successfully.
2. Test fallback with Spring Boot stopped:
   - Kill the Spring Boot server.
   - Verify Flutter logs the fallback warning and seamlessly fetches feed data and writes posts via Supabase.

