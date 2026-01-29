import 'dart:io' show Platform;

/// OpenAI API configuration.
/// TODO: Move to env / dart-define / secure storage before shipping.
const String _kOpenAiApiKeyEnv = String.fromEnvironment(
  'OPENAI_API_KEY',
  defaultValue: '',
);

String get kOpenAiApiKey {
  if (_kOpenAiApiKeyEnv.isNotEmpty) return _kOpenAiApiKeyEnv;
  final env = Platform.environment['OPENAI_API_KEY'];
  if (env != null && env.isNotEmpty) return env;
  return '';
}

const String kOpenAiEditsModel = 'gpt-image-1.5';
const String kOpenAiEditsUrl = 'https://api.openai.com/v1/images/edits';
