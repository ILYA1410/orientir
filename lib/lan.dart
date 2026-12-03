import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

const publicRelay = String.fromEnvironment(
  'ORIENTIR_RELAY_URL',
  defaultValue: 'https://orientir.ishakuswww.site:8447',
);

const pcmBytesPerSecond = 16000 * 2;
const legacyAudioLimit = 8 * pcmBytesPerSecond;
const maxAudioLimit = 25 * pcmBytesPerSecond;

int advertisedAudioLimit(Map<String, dynamic> health) {
  final limit = health['max_audio_bytes'];
  return limit is int && limit >= legacyAudioLimit && limit <= maxAudioLimit
      ? limit - limit % 2
      : legacyAudioLimit;
}

class LanError implements Exception {
  const LanError(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
}

Uri? serverAddress(String value) {
  final text = value.trim();
  final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  if (uri.port < 1 || uri.port > 65535) return null;
  return uri.replace(path: '');
}

class LanClient {
  LanClient(this.address, String code)
    : _headers = {if (code.isNotEmpty) 'X-Orientir-Code': code},
      _client = IOClient(HttpClient()..findProxy = (_) => 'DIRECT');

  final Uri address;
  final Map<String, String> _headers;
  final http.Client _client;

  void close() => _client.close();

  Future<Map<String, dynamic>> health() => _request('GET', '/health');

  Future<Map<String, dynamic>> detect(Uint8List jpeg) =>
      _request('POST', '/frame', body: jpeg, contentType: 'image/jpeg');

  Future<Map<String, dynamic>> ask(
    Uint8List jpeg,
    Uint8List pcm, {
    bool readText = false,
  }) async {
    if (pcm.length > maxAudioLimit) {
      throw const LanError('Вопрос слишком длинный.', statusCode: 413);
    }
    final body = BytesBuilder(copy: false);
    body.add(jpeg);
    body.add(pcm);
    return _request(
      'POST',
      '/ask',
      query: {'jpeg_bytes': '${jpeg.length}', if (readText) 'mode': 'read'},
      body: body.takeBytes(),
      contentType: 'application/octet-stream',
      timeout: const Duration(seconds: 50),
    );
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, String>? query,
    Uint8List? body,
    String? contentType,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final request =
        http.Request(
            method,
            address.replace(path: path, queryParameters: query),
          )
          ..followRedirects = false
          ..headers.addAll(_headers);
    if (body != null) {
      request.headers['Content-Type'] = contentType!;
      request.bodyBytes = body;
    }
    try {
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
      if (response.statusCode == 401) {
        throw const LanError(
          'Проверьте ключ доступа к сервису.',
          statusCode: 401,
        );
      }
      if (response.statusCode == 429) {
        throw const LanError(
          'Сервис занят. Повторите через несколько секунд.',
          statusCode: 429,
        );
      }
      final value =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (response.statusCode != 200) {
        final detail = value['detail'];
        throw LanError(
          detail is String ? detail : 'Сервер не обработал запрос.',
          statusCode: response.statusCode,
        );
      }
      return value;
    } on LanError {
      rethrow;
    } catch (_) {
      throw const LanError(
        'Нет связи с сервером. Проверьте интернет и адрес HTTPS.',
      );
    }
  }
}
