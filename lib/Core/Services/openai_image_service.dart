import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../Config/openai_config.dart';

/// Calls OpenAI Images Edits API, returns the path to the saved processed image.
class OpenAIImageService {
  OpenAIImageService({Dio? dio}) : _dio = dio ?? Dio();

  final Dio _dio;

  static const String _irisEditPrompt = '''
Process this iris image for scientific/artistic use. Apply these edits:

1. Resize the pupil to approximately 12% of the iris diameter (predefined standard).
2. Remove all visual artifacts:
   - Flash reflections and glare
   - Eyelashes and eyelash reflections
   - Eyelids and any visible skin
   - Stains, dust, or noise
3. Isolate and preserve only the iris region and its natural color and texture.
4. Enhance image quality (sharpness, contrast) where possible without altering iris appearance.

Output a clean, isolated iris image on a neutral dark or transparent background, suitable for further processing.
''';

  /// Sends multiple images to the API in parallel (one request per image).
  /// Returns paths to saved results in the same order as [imagePaths].
  /// Throws on first API error; partial results are not returned.
  Future<List<String>> editIrisImages(List<String> imagePaths) async {
    if (imagePaths.isEmpty) return [];
    final results = await Future.wait(
      imagePaths.map((p) => editIrisImage(p)),
    );
    return results;
  }

  /// Sends [imagePath] to OpenAI Images Edits API and returns the path to the saved result.
  /// Throws on API error or invalid response.
  Future<String> editIrisImage(String imagePath) async {
    if (kOpenAiApiKey.isEmpty) {
      throw Exception(
        'OpenAI API key not set. Run with: flutter run --dart-define=OPENAI_API_KEY=sk-...',
      );
    }

    final file = await MultipartFile.fromFile(
      imagePath,
      filename: 'iris.png',
    );

    final formData = FormData.fromMap({
      'model': kOpenAiEditsModel,
      'image': file,
      'prompt': _irisEditPrompt.trim(),
    });

    final response = await _dio.post<Map<String, dynamic>>(
      kOpenAiEditsUrl,
      data: formData,
      options: Options(
        headers: {'Authorization': 'Bearer $kOpenAiApiKey'},
        responseType: ResponseType.json,
        validateStatus: (s) => s != null && s < 500,
      ),
    );

    if (response.statusCode != 200) {
      final msg = response.data?['error'] is Map
          ? (response.data!['error'] as Map)['message']?.toString()
          : response.data?.toString();
      final full = msg ?? response.statusMessage ?? '';

      if (response.statusCode == 400 &&
          (full.toLowerCase().contains('billing') ||
              full.toLowerCase().contains('hard limit'))) {
        throw Exception(
          'OpenAI billing limit reached. Add payment or increase limits at platform.openai.com → Billing.',
        );
      }
      throw Exception('OpenAI API error: ${response.statusCode} $full');
    }

    final data = response.data;
    final list = data?['data'] as List<dynamic>?;
    if (list == null || list.isEmpty) {
      throw Exception('OpenAI API returned no image data.');
    }

    final first = list.first as Map<String, dynamic>?;
    final b64 = first?['b64_json'] as String?;
    if (b64 == null || b64.isEmpty) {
      throw Exception('OpenAI API response missing b64_json.');
    }

    final bytes = base64Decode(b64);
    final dir = await getTemporaryDirectory();
    final outPath = '${dir.path}/openai_iris_${DateTime.now().millisecondsSinceEpoch}.png';
    await File(outPath).writeAsBytes(bytes);
    return outPath;
  }
}
