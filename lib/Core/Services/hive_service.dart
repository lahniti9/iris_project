import 'dart:convert';

import 'package:hive_flutter/hive_flutter.dart';
import 'package:iris_designer/Features/EDITOR/Domain/entities/circling_edit.dart';
import 'package:iris_designer/Features/ONBOARDING/Domain/entities/client_session.dart';

class HiveService {
  static const String _boxName = 'sessions_box';
  static const String _circlingEditsBoxName = 'circling_edits';

  // 1. Initialize Hive (Call this in main.dart)
  static Future<void> init() async {
    await Hive.initFlutter();
    Hive.registerAdapter(ClientSessionAdapter());
    await Hive.openBox<ClientSession>(_boxName);
    await Hive.openBox<String>(_circlingEditsBoxName);
    await Hive.openBox<String>(_finalImagesBoxName);
    await Hive.openBox<String>(_workspaceImagesBoxName);
    await Hive.openBox<String>(_generatedEditsBoxName);
    await Hive.openBox<String>(_nextTabImagesBoxName);
    await Hive.openBox<String>(_studioStateBoxName);
  }

  // --- Studio tab state (effect, layout size, canvas images) per session ---

  static const String _studioStateBoxName = 'studio_state';

  static Future<void> saveStudioState(
    String sessionId, {
    required String effect,
    required String? size,
    required List<String> canvasImagePaths,
  }) async {
    final box = Hive.box<String>(_studioStateBoxName);
    await box.put(
      sessionId,
      jsonEncode({
        'effect': effect,
        'size': size,
        'canvasImagePaths': canvasImagePaths,
      }),
    );
  }

  static Map<String, dynamic> getStudioState(String sessionId) {
    try {
      final box = Hive.box<String>(_studioStateBoxName);
      final raw = box.get(sessionId);
      if (raw == null) return {};
      final map = jsonDecode(raw) as Map<String, dynamic>?;
      return map ?? {};
    } catch (_) {
      return {};
    }
  }

  // --- Workspace images (dropped in Final images tab) per session ---

  static Future<void> saveWorkspaceImages(String sessionId, List<String> paths) async {
    final box = Hive.box<String>(_workspaceImagesBoxName);
    await box.put(sessionId, jsonEncode(paths));
  }

  static List<String> getWorkspaceImages(String sessionId) {
    try {
      final box = Hive.box<String>(_workspaceImagesBoxName);
      final raw = box.get(sessionId);
      if (raw == null) return [];
      final list = jsonDecode(raw) as List<dynamic>?;
      return list?.map((e) => e.toString()).toList() ?? [];
    } catch (_) {
      return [];
    }
  }

  static Future<void> clearWorkspaceImages(String sessionId) async {
    final box = Hive.box<String>(_workspaceImagesBoxName);
    await box.delete(sessionId);
  }

  // --- Generated tab per-image edits (persist per session) ---

  static const String _generatedEditsBoxName = 'generated_edits';

  static Future<void> saveGeneratedEdits(String sessionId, Map<String, Map<String, dynamic>> pathToEdits) async {
    final box = Hive.box<String>(_generatedEditsBoxName);
    await box.put(sessionId, jsonEncode(pathToEdits));
  }

  static Map<String, Map<String, dynamic>> getGeneratedEdits(String sessionId) {
    try {
      final box = Hive.box<String>(_generatedEditsBoxName);
      final raw = box.get(sessionId);
      if (raw == null) return {};
      final map = jsonDecode(raw) as Map<String, dynamic>?;
      if (map == null) return {};
      return map.map((k, v) => MapEntry(k.toString(), (v as Map<String, dynamic>)));
    } catch (_) {
      return {};
    }
  }

  // --- Next tab images (exported edited images from Generated tab) per session ---

  static const String _nextTabImagesBoxName = 'next_tab_images';

  static Future<void> saveNextTabImages(String sessionId, List<String> paths) async {
    final box = Hive.box<String>(_nextTabImagesBoxName);
    await box.put(sessionId, jsonEncode(paths));
  }

  static List<String> getNextTabImages(String sessionId) {
    try {
      final box = Hive.box<String>(_nextTabImagesBoxName);
      final raw = box.get(sessionId);
      if (raw == null) return [];
      final list = jsonDecode(raw) as List<dynamic>?;
      return list?.map((e) => e.toString()).toList() ?? [];
    } catch (_) {
      return [];
    }
  }

  // --- Circling edits (persist selection per image path) ---

  static Future<void> saveCirclingEdit(String imagePath, CirclingEdit edit) async {
    final box = Hive.box<String>(_circlingEditsBoxName);
    await box.put(imagePath, jsonEncode(edit.toJson()));
  }

  static CirclingEdit? getCirclingEdit(String imagePath) {
    final box = Hive.box<String>(_circlingEditsBoxName);
    final raw = box.get(imagePath);
    if (raw == null) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>?;
      return CirclingEdit.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearCirclingEdit(String imagePath) async {
    final box = Hive.box<String>(_circlingEditsBoxName);
    await box.delete(imagePath);
  }

  // --- Final images (cropped from circling) per session ---

  static const String _finalImagesBoxName = 'final_images';
  static const String _workspaceImagesBoxName = 'workspace_images';

  static Future<void> saveFinalImages(String sessionId, List<String> paths) async {
    final box = Hive.box<String>(_finalImagesBoxName);
    await box.put(sessionId, jsonEncode(paths));
  }

  static List<String> getFinalImages(String sessionId) {
    try {
      final box = Hive.box<String>(_finalImagesBoxName);
      final raw = box.get(sessionId);
      if (raw == null) return [];
      final list = jsonDecode(raw) as List<dynamic>?;
      return list?.map((e) => e.toString()).toList() ?? [];
    } catch (_) {
      return [];
    }
  }

  // 2. Save or Update Session
  static Future<void> saveSession(ClientSession session) async {
    final box = Hive.box<ClientSession>(_boxName);
    await box.put(session.id, session);
  }

  // 3. Get Active Sessions (Auto-delete expired ones)
  static List<ClientSession> getActiveSessions() {
    final box = Hive.box<ClientSession>(_boxName);
    final now = DateTime.now();
    final List<String> keysToDelete = [];
    final List<ClientSession> activeSessions = [];

    for (var key in box.keys) {
      final session = box.get(key);
      if (session != null) {
        // Calculate difference
        final difference = now.difference(session.createdAt);
        
        if (difference.inHours >= 24) {
          // ❌ Expired: Mark for deletion
          keysToDelete.add(key.toString());
        } else {
          // ✅ Active: Add to list
          activeSessions.add(session);
        }
      }
    }

    // Clean up expired data
    if (keysToDelete.isNotEmpty) {
      box.deleteAll(keysToDelete);
    }

    return activeSessions;
  }
  
  // 4. Get Session by ID
  static ClientSession? getSessionById(String sessionId) {
    final box = Hive.box<ClientSession>(_boxName);
    return box.get(sessionId);
  }

  // 5. Update Session with Raw Images (imported photos)
  static Future<void> updateSessionImages(String sessionId, List<String> imagePaths) async {
    final box = Hive.box<ClientSession>(_boxName);
    final session = box.get(sessionId);
    
    if (session != null) {
      // Create updated session with new image paths
      final updatedSession = session.copyWith(
        importedPhotos: imagePaths,
      );
      await box.put(sessionId, updatedSession);
    }
  }

  // 6. Update Session with Generated Art (edited/final images)
  static Future<void> updateSessionGeneratedArt(String sessionId, List<String> artPaths) async {
    final box = Hive.box<ClientSession>(_boxName);
    final session = box.get(sessionId);
    
    if (session != null) {
      // Create updated session with new art paths
      final updatedSession = session.copyWith(
        generatedArt: artPaths,
      );
      await box.put(sessionId, updatedSession);
    }
  }

  // 7. Add Single Image to Session (for incremental updates)
  static Future<void> addImageToSession(String sessionId, String imagePath) async {
    final box = Hive.box<ClientSession>(_boxName);
    final session = box.get(sessionId);
    
    if (session != null) {
      // Avoid duplicates
      final updatedPhotos = List<String>.from(session.importedPhotos);
      if (!updatedPhotos.contains(imagePath)) {
        updatedPhotos.add(imagePath);
        final updatedSession = session.copyWith(importedPhotos: updatedPhotos);
        await box.put(sessionId, updatedSession);
      }
    }
  }

  // 8. Remove Single Image from Session
  static Future<void> removeImageFromSession(String sessionId, String imagePath) async {
    final box = Hive.box<ClientSession>(_boxName);
    final session = box.get(sessionId);
    
    if (session != null) {
      final updatedPhotos = List<String>.from(session.importedPhotos)
        ..remove(imagePath);
      final updatedSession = session.copyWith(importedPhotos: updatedPhotos);
      await box.put(sessionId, updatedSession);
    }
  }
  
  // 9. Clear All (Optional, for debugging)
  static Future<void> clearAll() async {
    final box = Hive.box<ClientSession>(_boxName);
    await box.clear();
  }
}
