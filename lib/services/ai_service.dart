import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Supported providers. 'other' is any OpenAI-compatible endpoint the user
/// configures (base URL + key), future-proofing new services.
const kAiProviders = ['gemini', 'openrouter', 'agnes', 'other'];

const kAgnesBaseUrl = 'https://apihub.agnes-ai.com/v1';

/// AI provider settings. Every provider keeps its OWN key and model —
/// switching provider never overwrites another provider's key.
class AiSettings {
  final String provider; // gemini | openrouter | agnes | other
  final Map<String, String> keys; // provider -> api key
  final Map<String, String> models; // provider -> model id
  final String otherBaseUrl; // for 'other' (OpenAI-compatible)

  const AiSettings({
    required this.provider,
    required this.keys,
    required this.models,
    required this.otherBaseUrl,
  });

  static const Map<String, String> defaultModels = {
    'gemini': 'gemini-2.5-flash',
    'openrouter': 'openai/gpt-oss-120b:free',
    'agnes': 'agnes-2.0-flash',
    'other': '',
  };

  /// Static fallbacks when the live model list can't be fetched.
  static const Map<String, List<String>> fallbackModels = {
    'gemini': [
      'gemini-2.5-flash',
      'gemini-2.5-flash-lite',
      'gemini-2.0-flash',
      'gemini-2.0-flash-lite',
    ],
    'openrouter': [
      'openai/gpt-oss-120b:free',
      'meta-llama/llama-3.3-70b-instruct:free',
      'qwen/qwen3-next-80b-a3b-instruct:free',
      'nvidia/nemotron-3-super-120b-a12b:free',
    ],
    'agnes': ['agnes-2.0-flash'],
    'other': [],
  };

  String get apiKey => keys[provider] ?? '';
  String get model {
    final m = models[provider] ?? '';
    return m.isNotEmpty ? m : (defaultModels[provider] ?? '');
  }

  bool get isConfigured => apiKey.trim().isNotEmpty;

  static Future<AiSettings> load() async {
    final prefs = await SharedPreferences.getInstance();

    // One-time migration from the old single-key storage.
    final legacyKey = prefs.getString('ai_api_key');
    if (legacyKey != null) {
      final legacyProvider = prefs.getString('ai_provider') ?? 'gemini';
      final slot = kAiProviders.contains(legacyProvider) ? legacyProvider : 'gemini';
      if ((prefs.getString('ai_key_$slot') ?? '').isEmpty) {
        await prefs.setString('ai_key_$slot', legacyKey);
        final legacyModel = prefs.getString('ai_model');
        if (legacyModel != null && legacyModel.isNotEmpty) {
          await prefs.setString('ai_model_$slot', legacyModel);
        }
      }
      await prefs.remove('ai_api_key');
      await prefs.remove('ai_model');
    }

    final provider = prefs.getString('ai_provider') ?? 'gemini';
    return AiSettings(
      provider: kAiProviders.contains(provider) ? provider : 'gemini',
      keys: {
        for (final p in kAiProviders) p: prefs.getString('ai_key_$p') ?? '',
      },
      models: {
        for (final p in kAiProviders)
          p: prefs.getString('ai_model_$p') ?? defaultModels[p] ?? '',
      },
      otherBaseUrl: prefs.getString('ai_other_base_url') ?? '',
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('ai_provider', provider);
    for (final p in kAiProviders) {
      await prefs.setString('ai_key_$p', keys[p] ?? '');
      await prefs.setString('ai_model_$p', models[p] ?? '');
    }
    await prefs.setString('ai_other_base_url', otherBaseUrl);
  }

  AiSettings copyWith({
    String? provider,
    Map<String, String>? keys,
    Map<String, String>? models,
    String? otherBaseUrl,
  }) =>
      AiSettings(
        provider: provider ?? this.provider,
        keys: keys ?? this.keys,
        models: models ?? this.models,
        otherBaseUrl: otherBaseUrl ?? this.otherBaseUrl,
      );
}

class AiException implements Exception {
  final String message;
  const AiException(this.message);
  @override
  String toString() => message;
}

/// Single entry point for LLM completion + model listing across providers.
class AiService {
  final http.Client _client;

  AiService({http.Client? client}) : _client = client ?? http.Client();

  /// [temperature] is left to the provider's default unless given. The rule
  /// backtest passes a low value: it asks the same question twice, with and
  /// without a candidate 条例, and wants any difference to come from the
  /// 条例 rather than from sampling.
  Future<String> complete(String prompt, AiSettings settings,
      {double? temperature}) async {
    if (!settings.isConfigured) {
      throw const AiException('尚未设置 API Key，请先在设置中填入。');
    }
    // Every failure leaves here as an AiException a person can act on. A
    // dropped connection used to escape as a raw ClientException, which the
    // pages showed verbatim and the 条例 backtest did not catch at all.
    try {
      return await _dispatch(prompt, settings, temperature);
    } on TimeoutException {
      throw const AiException('等了两分钟仍没有回应，请稍后再试，或在设置里换一个模型。');
    } on http.ClientException {
      throw const AiException('连不上 AI 服务，请检查网络（部分地区需要代理）后再试。');
    } on FormatException {
      throw const AiException('AI 服务返回了无法识别的内容，请再试一次，或换一个模型。');
    }
  }

  Future<String> _dispatch(
      String prompt, AiSettings settings, double? temperature) {
    switch (settings.provider) {
      case 'openrouter':
        return _openAiCompatible(
            'https://openrouter.ai/api/v1', settings.apiKey, settings.model, prompt,
            providerName: 'OpenRouter', temperature: temperature);
      case 'agnes':
        return _openAiCompatible(
            kAgnesBaseUrl, settings.apiKey, settings.model, prompt,
            providerName: 'Agnes', temperature: temperature);
      case 'other':
        final base = _normalizeBase(settings.otherBaseUrl);
        if (base.isEmpty) {
          throw const AiException('自定义服务尚未填写 API 地址（Base URL）。');
        }
        return _openAiCompatible(base, settings.apiKey, settings.model, prompt,
            providerName: '自定义服务', temperature: temperature);
      default:
        return _gemini(prompt, settings, temperature: temperature);
    }
  }

  /// List available models for a provider. For OpenRouter only :free models
  /// are returned (paid ones would surprise users expecting a free app).
  Future<List<String>> listModels(AiSettings settings) async {
    try {
      switch (settings.provider) {
        case 'gemini':
          return await _listGemini(settings.apiKey);
        case 'openrouter':
          return await _listOpenAiCompatible(
            'https://openrouter.ai/api/v1',
            apiKey: null, // public endpoint
            filter: (id) => id.endsWith(':free'),
          );
        case 'agnes':
          return await _listOpenAiCompatible(kAgnesBaseUrl,
              apiKey: settings.apiKey);
        case 'other':
          final base = _normalizeBase(settings.otherBaseUrl);
          if (base.isEmpty) return const [];
          return await _listOpenAiCompatible(base, apiKey: settings.apiKey);
      }
    } catch (_) {
      // fall through to static fallback
    }
    return AiSettings.fallbackModels[settings.provider] ?? const [];
  }

  // -------------------------------------------------------------------
  // Gemini
  // -------------------------------------------------------------------

  Future<String> _gemini(String prompt, AiSettings s,
      {double? temperature}) async {
    final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/${s.model}:generateContent');
    final resp = await _client
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'x-goog-api-key': s.apiKey,
          },
          body: jsonEncode({
            'contents': [
              {
                'parts': [
                  {'text': prompt}
                ]
              }
            ],
            if (temperature != null)
              'generationConfig': {'temperature': temperature},
          }),
        )
        .timeout(const Duration(seconds: 120));
    if (resp.statusCode != 200) {
      throw _httpError('Gemini', resp);
    }
    final json = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final text = (((json['candidates'] as List?)?.firstOrNull
            as Map<String, dynamic>?)?['content']
        as Map<String, dynamic>?)?['parts']?[0]?['text'] as String?;
    if (text == null || text.isEmpty) {
      throw const AiException('Gemini 返回为空，可能触发安全过滤或额度用尽。');
    }
    return text;
  }

  Future<List<String>> _listGemini(String apiKey) async {
    if (apiKey.trim().isEmpty) {
      throw const AiException('需要 API Key 才能获取模型列表');
    }
    final resp = await _client.get(
      Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models?pageSize=100'),
      headers: {'x-goog-api-key': apiKey},
    ).timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) {
      throw AiException('获取模型列表失败 (${resp.statusCode})');
    }
    final json = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final models = <String>[
      for (final m in (json['models'] as List? ?? []))
        if (((m as Map<String, dynamic>)['supportedGenerationMethods'] as List?)
                ?.contains('generateContent') ??
            false)
          (m['name'] as String).replaceFirst('models/', ''),
    ];
    // Chat-oriented gemini models first.
    models.sort((a, b) {
      final ag = a.startsWith('gemini') ? 0 : 1;
      final bg = b.startsWith('gemini') ? 0 : 1;
      return ag != bg ? ag - bg : b.compareTo(a);
    });
    return models;
  }

  // -------------------------------------------------------------------
  // OpenAI-compatible (OpenRouter / Agnes / Other)
  // -------------------------------------------------------------------

  Future<String> _openAiCompatible(
    String baseUrl,
    String apiKey,
    String model,
    String prompt, {
    required String providerName,
    double? temperature,
  }) async {
    if (model.trim().isEmpty) {
      throw AiException('$providerName 尚未选择模型。');
    }
    final resp = await _client
        .post(
          Uri.parse('$baseUrl/chat/completions'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $apiKey',
          },
          body: jsonEncode({
            'model': model,
            'messages': [
              {'role': 'user', 'content': prompt}
            ],
            'temperature': ?temperature,
          }),
        )
        .timeout(const Duration(seconds: 120));
    if (resp.statusCode != 200) {
      throw _httpError(providerName, resp);
    }
    final json = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final text = ((json['choices'] as List?)?.firstOrNull
        as Map<String, dynamic>?)?['message']?['content'] as String?;
    if (text == null || text.isEmpty) {
      throw AiException('$providerName 返回为空，模型可能暂不可用，请换一个模型试试。');
    }
    return text;
  }

  Future<List<String>> _listOpenAiCompatible(
    String baseUrl, {
    String? apiKey,
    bool Function(String id)? filter,
  }) async {
    final resp = await _client.get(
      Uri.parse('$baseUrl/models'),
      headers: {
        if (apiKey != null && apiKey.trim().isNotEmpty)
          'Authorization': 'Bearer $apiKey',
      },
    ).timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) {
      throw AiException('获取模型列表失败 (${resp.statusCode})');
    }
    final json = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final ids = <String>[
      for (final m in (json['data'] as List? ?? []))
        (m as Map<String, dynamic>)['id'] as String,
    ];
    final result = filter == null ? ids : ids.where(filter).toList();
    result.sort();
    if (result.isEmpty) {
      throw const AiException('模型列表为空');
    }
    return result;
  }

  /// What went wrong and what to do about it, instead of the provider's raw
  /// JSON. The status code stays in the text: it is what to quote when
  /// asking for help, and the backtest looks for 429 to decide on a retry.
  static AiException _httpError(String provider, http.Response resp) {
    final code = resp.statusCode;
    final body = utf8.decode(resp.bodyBytes, allowMalformed: true);
    final badKey = code == 401 ||
        code == 403 ||
        (code == 400 && body.contains('API key'));
    final hint = switch (code) {
      _ when body.contains('location is not supported') =>
        '你所在的地区不支持此服务，请在「AI 设置」换一个服务。',
      _ when badKey => 'API Key 无效或没有权限，请到「AI 设置」检查。',
      402 => '账户余额不足，请充值或在「AI 设置」里换一个免费模型。',
      404 => '找不到这个模型，可能已下架，请到「AI 设置」重新选择。',
      429 => '请求太频繁或今日免费额度已用完，请过几分钟再试，或换一个模型。',
      >= 500 => '服务方暂时繁忙，请稍后再试。',
      _ => _shorten(body),
    };
    return AiException('$provider 请求失败 ($code)：$hint');
  }

  static String _normalizeBase(String url) {
    var u = url.trim();
    if (u.isEmpty) return '';
    if (u.endsWith('/')) u = u.substring(0, u.length - 1);
    if (u.endsWith('/chat/completions')) {
      u = u.substring(0, u.length - '/chat/completions'.length);
    }
    return u;
  }

  static String _shorten(String s) => s.length > 200 ? s.substring(0, 200) : s;
}
