# LinkPeer Flutter Migration Analysis Report
**Migration Scope:** Create Post & Fetch Posts / Feed (Supabase to Spring Boot Backend)  
**Target Backend:** Java 21 + Spring Boot (Supabase PostgreSQL + Firebase Authentication)

---

## Executive Summary

The LinkPeer Flutter application currently communicates directly with Supabase PostgreSQL using the `supabase_flutter` SDK with anonymous key access. Authentication is handled by **Firebase Authentication** (`firebase_auth`). Supabase Auth is **not** used for user identity; instead, the Firebase User UID (`FirebaseAuth.instance.currentUser!.uid`) serves as the primary key `id` in the `users` table and foreign key `user_id` across `posts`, `post_likes`, `saved_posts`, `post_comments`, and `user_activities`.

The posts subsystem relies entirely on untyped `Map<String, dynamic>` structures with nested relational arrays. The feed currently pulls all posts in descending chronological order without server-side pagination, caching them locally in `SharedPreferences` under `'cached_posts'` for a cache-first offline user experience.

---

## Section A: Create Post

### 1. File Path & Function
- **File Path:** [`lib/Screens/Post/create_post_screen.dart`](file:///c:/Shibu/Everything/Dev/igit_connects/lib/Screens/Post/create_post_screen.dart#L204-L352)
- **Function:** `Future<void> createPost() async` (lines 204–352)

### 2. Relevant Supabase Insertion Code
```dart
// lib/Screens/Post/create_post_screen.dart (lines 308–327)
await Supabase.instance.client.from("posts").insert({
  "user_id": FirebaseAuth.instance.currentUser!.uid,
  "user_name": user["name"],
  "user_photo": user["photo_url"],
  "user_type": user["user_type"],
  "department": user["department"],
  "branch": user["branch"],
  "designation": user["designation"],
  "post_type": postType,
  "title": title.text.trim(),
  "content": content.text.trim(),
  "link": link.text.trim(),
  "image_urls": uploadedUrls,
});

// Insert into user_activities for immutable tracking
await Supabase.instance.client.from("user_activities").insert({
  "user_id": FirebaseAuth.instance.currentUser!.uid,
  "activity_type": uploadedUrls.isNotEmpty ? "image_post" : "text_post",
});
```

### 3. Fields Saved to `posts` Table During Creation
| Field | Data Type (Dart) | Source | Description |
| :--- | :--- | :--- | :--- |
| `user_id` | `String` | `FirebaseAuth.instance.currentUser!.uid` | Firebase UID of author |
| `user_name` | `String` | `user["name"]` | Cached/fetched from `userProvider` |
| `user_photo` | `String` | `user["photo_url"]` | Cached/fetched from `userProvider` |
| `user_type` | `String` | `user["user_type"]` | Role type (`"student"`, `"faculty"`, `"alumni"`) |
| `department` | `String?` | `user["department"]` | Author academic department |
| `branch` | `String?` | `user["branch"]` | Author engineering branch |
| `designation` | `String?` | `user["designation"]` | Faculty designation (e.g. `"Assistant Professor"`) |
| `post_type` | `String` | `postType` state variable | Category: `"normal"`, `"job"`, `"announcement"`, `"internship"` |
| `title` | `String` | `title.text.trim()` | Text title input |
| `content` | `String` | `content.text.trim()` | Text body input |
| `link` | `String` | `link.text.trim()` | Optional URL attachment |
| `image_urls` | `List<String>` | `uploadedUrls` | Array of public Supabase CDN image URLs |

> [!NOTE]
> **Omitted / Legacy Fields during Creation:**
> - `image_url` (single string): Not populated during creation; legacy fallback only.
> - `file_name` & `file_url`: Not populated in `CreatePostScreen` (no document picker is wired up in this screen, though `PostCard` contains read-only display logic for legacy rows).
> - `created_at`: Not sent by the client. PostgreSQL automatically assigns `DEFAULT now()` / `CURRENT_TIMESTAMP`.
> - `id`: Not sent by the client; automatically generated as primary key (bigint/serial/identity).

### 4. Image & Attachment Upload Process
1. **Picker:** Users pick up to their tier quota using `ImagePicker().pickMultiImage(imageQuality: 50)`.
2. **Storage Service:** Images are uploaded via `StorageBackend().uploadMultipleImages(_selectedXFiles)` in [`lib/storage_backend.dart`](file:///c:/Shibu/Everything/Dev/igit_connects/lib/storage_backend.dart#L104-L111).
3. **Storage Bucket & Key:**
   - Bucket: `'post_images'`
   - Storage Object Key: `'$uid/${DateTime.now().millisecondsSinceEpoch}_${image.name.hashCode}.$ext'`
   - Upload call: `await supabase.storage.from('post_images').upload(path, file)`.
   - Public CDN URL: `supabase.storage.from('post_images').getPublicUrl(path)`.
4. **Storage in DB:** The resulting `List<String>` of CDN URLs is saved directly to `image_urls`.

### 5. Validation, Default Values, & Pre-Conditions
- **Empty Post Guard:** Checks if `title`, `content`, `link` are empty AND `_selectedXFiles.isEmpty`. Shows `"You cannot publish an empty post."` if all are blank.
- **Profanity Filter:** Checks `ProfanityFilter.hasProfanity(...)` on `title`, `content`, and `link`. If true, displays `"Please remove inappropriate language from your post."`.
- **Default Post Type:** Defaults to `"normal"` (UI displays as `"General"`). User can switch to `"job"`, `"announcement"`, or `"internship"`.
- **Subscription Tier Quotas & Rate Limits:**
  - Queries `userProvider` for `subscription_plan`, `subscription_status`, and `role`.
  - Pro / Admin: Unlimited posts and up to 10/999 images.
  - Free Tier: Max 2 images per post, max 3 posts per day, max 5 picture posts per month.
  - Lite Tier: Max 4 images per post, max 10 posts per day, max 15 picture posts per month.
  - Queries `user_activities` table with `.gte("created_at", startOfDay)` and `.gte("created_at", startOfMonth)` to verify user hasn't breached daily or monthly limits.

### 6. Side Effects & Additional Operations
- **Secondary DB Insert:** After creating the post, inserts into `user_activities`:
  ```dart
  await Supabase.instance.client.from("user_activities").insert({
    "user_id": FirebaseAuth.instance.currentUser!.uid,
    "activity_type": uploadedUrls.isNotEmpty ? "image_post" : "text_post",
  });
  ```
- **Riverpod Invalidation:** Calls `ref.invalidate(postsProvider)` to force the feed to refresh.
- **Form Reset & Navigation:** Clears controllers and executes `Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const MainScreen()))`.
- **Supabase Realtime Broadcast:** Supabase emits an `INSERT` event on channel `'public:posts'`.

---

## Section B: Fetch Posts / Feed

### 1. File Path & Function
- **File Path:** [`lib/core/post_provider.dart`](file:///c:/Shibu/Everything/Dev/igit_connects/lib/core/post_provider.dart#L103-L119)
- **Functions:**
  - `_fetchNetwork()` (lines 103–119): Core network fetch.
  - `_loadCacheAndFetch()` (lines 70–91): Cache-first loading routine.
  - `_setupSubscription()` (lines 21–57): Supabase Realtime channel listener.

### 2. Relevant Supabase Query Code
```dart
// lib/core/post_provider.dart (lines 107–112)
final data = await Supabase.instance.client
    .from('posts')
    .select(
      '*, post_likes(user_id), saved_posts(user_id), post_comments(count), users!posts_user_id_fkey(is_verified, subscription_plan, role, faculty_verified, branch, designation, user_type)',
    )
    .order('created_at', ascending: false);
```

### 3. Query Mechanics: Filtering, Ordering, Pagination, Joins, & Caching
- **Filtering:** **None at the database level.** The query fetches the entire table. Feed filtering by tab category (`"all"`, `"job"`, `"announcement"`, `"internship"`) occurs in Flutter memory inside [`lib/Screens/home/home_screen.dart`](file:///c:/Shibu/Everything/Dev/igit_connects/lib/Screens/home/home_screen.dart#L276-L286).
- **Ordering:** `.order('created_at', ascending: false)` (chronological descending order).
- **Pagination:** **None.** No `.limit()` or `.range()` is applied.
- **Relational Joins:**
  1. `post_likes(user_id)`: Foreign key join returning array of `{ "user_id": string }`.
  2. `saved_posts(user_id)`: Foreign key join returning array of `{ "user_id": string }`.
  3. `post_comments(count)`: Aggregate count returning `[{ "count": number }]`.
  4. `users!posts_user_id_fkey(...)`: Explicit foreign key join mapping `posts.user_id -> users.id`, selecting `is_verified`, `subscription_plan`, `role`, `faculty_verified`, `branch`, `designation`, `user_type`.
- **Local Caching:** Results are encoded as JSON and stored in `SharedPreferences` under key `'cached_posts'`. When the app opens, `_loadCacheAndFetch()` emits cached posts instantly, then executes `_fetchNetworkAndUpdate()` silently in the background.
- **Realtime Listener:** Listens on `public:posts` for `INSERT`. When triggered, it queries `users` table for author metadata, synthesizes empty likes/saves/comments, and prepends the new post to the top of `state` via `_addNewPost()`.

### 4. Fields Expected by UI (`PostCard` & `FullPostScreen`)
The UI components ([`lib/Screens/home/components/post_card.dart`](file:///c:/Shibu/Everything/Dev/igit_connects/lib/Screens/home/components/post_card.dart#L390-L440) and [`lib/Screens/Post/full_post_screen.dart`](file:///c:/Shibu/Everything/Dev/igit_connects/lib/Screens/Post/full_post_screen.dart#L215-L260)) access the following keys on each post map:

| Key | Expected Type | Usage in UI | Fallback / Default |
| :--- | :--- | :--- | :--- |
| `id` | `dynamic` / `int` | Primary identifier, hero tags, like/save toggle, delete | Required |
| `user_id` | `String` | Author check (`currentUser.uid == post["user_id"]`), profile nav | `""` |
| `user_name` | `String` | Author display name | `"User"` / `"Anonymous"` |
| `user_photo` | `String` | Author avatar URL | `""` (renders placeholder) |
| `user_type` | `String` | Badge determination (`student`, `faculty`, `alumni`) | `users?["user_type"] ?? "student"` |
| `department` | `String` | Subtitle / headline | `""` |
| `branch` | `String` | Headline for student / alumni | `users?["branch"] ?? ""` |
| `designation` | `String` | Headline for faculty | `users?["designation"] ?? ""` |
| `post_type` | `String` | Tag badge color & label (`normal`, `job`, `announcement`, `internship`) | `"normal"` |
| `title` | `String` | Post title | `""` |
| `content` | `String` | Post body text | `""` |
| `link` | `String` | Clickable hyperlink attachment | `""` |
| `image_urls` | `List<dynamic>` | Primary image carousel/grid | `[]` |
| `image_url` | `String?` | Legacy single image fallback | `""` |
| `file_url` | `String?` | Legacy document/attachment URL | `""` |
| `file_name` | `String?` | Legacy document label | `""` |
| `created_at` | `String` | Timestamp string (ISO 8601) converted via `timeago` / `_formatTimestamp` | `""` |
| `post_likes` | `List<dynamic>` | Array of `{"user_id": string}`: computed count and user liked status | `[]` |
| `saved_posts` | `List<dynamic>` | Array of `{"user_id": string}`: computed user saved status | `[]` |
| `post_comments`| `List<dynamic>` | Array of `{"count": int}`: comment count badge | `[{"count": 0}]` |
| `users` | `Map<String, dynamic>?` | Joined author profile details | `null` |
| `is_verified` | `bool` | Blue verification checkmark badge | `users?["is_verified"] == true` |
| `faculty_verified` | `bool` | Gold faculty badge | `users?["faculty_verified"] == true` |

### 5. Interaction Mechanics: Likes, Saves, Comments, Author Info
- **Likes (`post_likes`):**
  ```dart
  final likesList = post["post_likes"] as List? ?? [];
  _likesCount = likesList.length;
  _isLiked = likesList.any((like) => like["user_id"] == currentUserId);
  ```
  Toggling a like performs an optimistic local state update via `postsProvider.notifier.updatePostLocally(updatedPost)` while running `Supabase.instance.client.from("post_likes").insert(...)` or `.delete()`.
- **Saves (`saved_posts`):**
  ```dart
  final savedList = post["saved_posts"] as List? ?? [];
  _isSaved = savedList.any((save) => save["user_id"] == currentUserId);
  ```
  Toggling a bookmark similarly updates local state and calls `insert` or `delete` on `saved_posts`.
- **Comments (`post_comments`):**
  ```dart
  final commentsData = post["post_comments"] as List? ?? [];
  _commentsCount = commentsData.isNotEmpty ? (commentsData.first["count"] as int? ?? 0) : 0;
  ```
- **Author Information Priority:** The UI uses a fallback precedence:
  ```dart
  final usersData = post["users"] as Map<String, dynamic>?;
  final userType = (usersData?["user_type"] ?? post["user_type"] ?? "student").toString();
  final branch = (usersData?["branch"] ?? post["branch"] ?? "").toString();
  final designation = (usersData?["designation"] ?? post["designation"] ?? "").toString();
  final isVerified = usersData?["is_verified"] == true || post["is_verified"] == true;
  ```

### 6. Dart Model / Mapping Code
**Confirmed:** There is **NO typed Dart model** for posts in the LinkPeer codebase.
- The Riverpod provider is typed as `AsyncNotifier<List<Map<String, dynamic>>>`.
- Database query responses are directly cast via `List<Map<String, dynamic>>.from(data)`.
- UI widgets (`PostCard`, `FullPostScreen`, `HomeScreen`) accept `Map<String, dynamic>` directly.

---

## Section C: Data Contract

### Outbound Payload (Create Post -> Database)
| Column Name | Database Column Type | Sent Value / Dart Type | Required | Notes |
| :--- | :--- | :--- | :--- | :--- |
| `user_id` | `text` / `varchar` | `String` (`FirebaseAuth.instance.currentUser!.uid`) | Yes | Foreign key to `users.id` |
| `user_name` | `text` | `String` | Yes | Denormalized user name |
| `user_photo` | `text` | `String` | No | Avatar URL |
| `user_type` | `text` | `String` | Yes | `"student"`, `"faculty"`, `"alumni"` |
| `department` | `text` | `String?` | No | Department string |
| `branch` | `text` | `String?` | No | Branch string |
| `designation`| `text` | `String?` | No | Designation string |
| `post_type` | `text` | `String` | Yes | `"normal"`, `"job"`, `"announcement"`, `"internship"` |
| `title` | `text` | `String` | Yes | Post title |
| `content` | `text` | `String` | Yes | Post content body |
| `link` | `text` | `String` | No | Link string |
| `image_urls` | `jsonb` / `text[]` | `List<String>` | Yes | Array of image CDN URLs (empty list if no images) |

### Inbound Payload (Database -> Feed / Fetch Posts)
Expected JSON response shape per post item:
```json
{
  "id": 101,
  "user_id": "firebase_uid_12345",
  "user_name": "John Doe",
  "user_photo": "https://...",
  "user_type": "student",
  "department": "CSEA",
  "branch": "CSEA",
  "designation": null,
  "post_type": "normal",
  "title": "Welcome to the semester",
  "content": "Excited for classes to begin!",
  "link": "",
  "image_urls": [
    "https://.../post_images/uid/timestamp_hash.jpg"
  ],
  "image_url": null,
  "file_url": null,
  "file_name": null,
  "created_at": "2026-10-29T13:48:00.000Z",
  "is_verified": false,
  "faculty_verified": false,
  "post_likes": [
    { "user_id": "firebase_uid_12345" },
    { "user_id": "firebase_uid_67890" }
  ],
  "saved_posts": [
    { "user_id": "firebase_uid_12345" }
  ],
  "post_comments": [
    { "count": 4 }
  ],
  "users": {
    "is_verified": true,
    "subscription_plan": "free",
    "role": "user",
    "faculty_verified": false,
    "branch": "CSEA",
    "designation": null,
    "user_type": "student"
  }
}
```

---

## Section D: Authentication

### 1. Accessing the Authenticated Firebase User
- Accessed via:
  ```dart
  final User? user = FirebaseAuth.instance.currentUser;
  ```
- Checked in [`lib/core/auth_gate.dart`](file:///c:/Shibu/Everything/Dev/igit_connects/lib/core/auth_gate.dart#L80), [`lib/core/user_provider.dart`](file:///c:/Shibu/Everything/Dev/igit_connects/lib/core/user_provider.dart#L14), and [`lib/Screens/Post/create_post_screen.dart`](file:///c:/Shibu/Everything/Dev/igit_connects/lib/Screens/Post/create_post_screen.dart#L309).

### 2. Obtaining a Fresh Firebase ID Token for API Requests
To pass the bearer token to Spring Boot's `FirebaseAuthenticationFilter`:
```dart
// Force refresh or return current valid token
final String? idToken = await FirebaseAuth.instance.currentUser?.getIdToken(true);

// HTTP Authorization Header format
final headers = {
  'Authorization': 'Bearer $idToken',
  'Content-Type': 'application/json',
};
```

### 3. User Identifier Reality Check
- **Supabase Auth vs. Firebase UID:**
  - The app **does not** sign into or use Supabase Auth.
  - When users sign in via Google OAuth ([`lib/core/google_auth_controller.dart`](file:///c:/Shibu/Everything/Dev/igit_connects/lib/core/google_auth_controller.dart#L39-L70)), the app inserts/updates a row in the Supabase PostgreSQL `users` table setting `id = user.uid` (the Firebase UID).
  - All foreign keys (`posts.user_id`, `post_likes.user_id`, `saved_posts.user_id`, `user_activities.user_id`) store the **Firebase UID**.
  - **Verdict:** The IDs are identical in the database because the Firebase UID is the database's user ID. Spring Boot's `FirebaseAuthenticationFilter` extracting `token.getUid()` will match `posts.user_id` and `users.id` exactly.

---

## Section E: Media Uploads

- **Upload Handler:** [`lib/storage_backend.dart`](file:///c:/Shibu/Everything/Dev/igit_connects/lib/storage_backend.dart)
- **Bucket:** Supabase Storage bucket named `'post_images'`.
- **Path Generation:**
  ```dart
  final uid = FirebaseAuth.instance.currentUser?.uid ?? 'anonymous';
  final ext = image.name.split('.').last;
  final fileName = '${DateTime.now().millisecondsSinceEpoch}_${image.name.hashCode}.$ext';
  String path = '$uid/$fileName';
  ```
- **Upload Method:** Direct client upload to Supabase Storage:
  ```dart
  await supabase.storage.from('post_images').upload(path, file);
  String imageUrl = supabase.storage.from('post_images').getPublicUrl(path);
  ```
- **Storage Strategy for Migration:**
  - As requested, media upload behavior is preserved. Flutter continues uploading binaries directly to Supabase Storage bucket `'post_images'` and obtains the public CDN URLs.
  - When creating a post, Flutter will send the resulting `List<String> imageUrls` in the JSON request body to Spring Boot.

---

## Section F: Existing Networking & Dependencies

### 1. HTTP Dependencies in `pubspec.yaml`
- `http: ^1.6.0` is installed.
- `dio` is **not** installed.
- `supabase_flutter: ^2.12.4` is installed.
- `firebase_auth: ^6.4.0` is installed.

### 2. Existing Networking Implementations
- **Main App:** Almost all network calls are made via `Supabase.instance.client` (PostgREST queries).
- **Alumni Feature Exception:** [`lib/features/alumni/services/alumni_service.dart`](file:///c:/Shibu/Everything/Dev/igit_connects/lib/features/alumni/services/alumni_service.dart) and [`lib/features/alumni/config/alumni_config.dart`](file:///c:/Shibu/Everything/Dev/igit_connects/lib/features/alumni/config/alumni_config.dart) use `package:http/http.dart` with a static pre-shared token (`ALUMNI_BEARER_TOKEN`) to communicate with an external microservice (`cse-alumni-backend-ll88.onrender.com`).
- **Spring Boot Backend:** **Zero existing network calls or configurations exist for the Spring Boot backend.**
  - No `baseUrl` exists for Spring Boot.
  - No HTTP interceptors or reusable Firebase token injector classes exist.

---

## Section G: Migration Risks

| # | Risk Factor | Impact | Mitigation Strategy |
| :- | :--- | :--- | :--- |
| **1** | **Shape Mismatch for Relations** | The UI strictly expects `post_likes` as `[{"user_id": "..."}]`, `saved_posts` as `[{"user_id": "..."}]`, and `post_comments` as `[{"count": X}]`. | Spring Boot DTOs must output the exact same nested JSON structure, or a typed Dart model / mapper must transform the response before assigning to `postsProvider`. |
| **2** | **In-Memory Filtering Across Screens** | `HomeScreen`, `BookmarksScreen`, `SearchScreen`, `ProfileScreen`, and `OtherUserProfileScreen` watch `postsProvider` and filter posts in-memory (e.g., `list.where(...)`). | If Spring Boot implements server-side pagination, those screens will only see posts from page 1. For Phase 1 (unpaginated feed), Spring Boot should return all posts, or pagination must be carefully scoped. |
| **3** | **Optimistic Updates & Local State** | When a user likes or saves a post, `PostCard` modifies `post["post_likes"]` and `post["saved_posts"]` in memory and calls `postsProvider.notifier.updatePostLocally()`. | The post data structure in `postsProvider` must continue supporting mutable map operations or provide equivalent state mutation methods. |
| **4** | **Supabase Realtime Feed Ingestion** | `PostsNotifier` subscribes to postgres `INSERT` on `public:posts`. | If posts are inserted by Spring Boot into the same Supabase PostgreSQL DB, Supabase Realtime will still fire. However, if clients transition to REST polling or if Realtime is detached, pull-to-refresh will be the primary refresh mechanism. |
| **5** | **Rate Limiting & `user_activities`** | `CreatePostScreen` queries and writes to `user_activities` for daily/monthly post limits. | Spring Boot's `POST /api/posts` endpoint must handle verifying user tier limits and inserting into `user_activities` within a transactional boundary, removing direct DB queries from Flutter. |
| **6** | **Profile Stats Row Desynchronization** | Profile counters (`ProfileStatsRow`) compute post counts and saved counts by filtering `postsProvider`. | Keeping the full feed in `postsProvider` maintains compatibility until dedicated profile/bookmark endpoints are migrated. |
| **7** | **Legacy / Fallback Author Details** | `posts` table has both denormalized columns (`user_name`, `branch`, etc.) and a foreign key join to `users`. The UI checks `usersData?["branch"] ?? post["branch"]`. | Spring Boot should either populate both or provide identical fields so UI null checks succeed. |

---

## Section H: Minimum Files to Share for Safe Migration

To implement the migration for **Create Post** and **Fetch Posts / Feed** safely, share these **6 files**:

1. **`lib/core/post_provider.dart`**  
   Contains the feed fetching query (`_fetchNetwork`), cache-first SharedPreferences persistence, Realtime subscription, and state management.
2. **`lib/Screens/Post/create_post_screen.dart`**  
   Contains `createPost()`, input validation, profanity checks, rate limiting, and the `posts` / `user_activities` insert calls.
3. **`lib/Screens/home/components/post_card.dart`**  
   Defines the complete data contract expected by the UI: all fields read from a post, like/save parsing, comment counts, author resolution, and media presentation.
4. **`lib/storage_backend.dart`**  
   Demonstrates how images are uploaded to Supabase Storage and how public CDN URLs are constructed prior to creating a post.
5. **`lib/features/alumni/services/alumni_service.dart`** (or `lib/features/alumni/config/alumni_config.dart`)  
   Acts as the existing reference pattern in the project for `http.Client`, error handling, and JSON parsing.
6. **`pubspec.yaml`**  
   Confirms existing dependencies (`http`, `firebase_auth`, `flutter_riverpod`, `supabase_flutter`).

