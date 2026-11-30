import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

const publicRelay = 'https://95.182.121.37:8447';

class LanError implements Exception {
  const LanError(this.message);
  final String message;
}

Uri? serverAddress(String value) {
  final text = value.trim();
  final uri = Uri.tryParse(text.contains('://') ? text : 'http://$text');
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  if (uri.scheme == 'https') return uri;
  final address = InternetAddress.tryParse(uri.host);
  if (address == null || address.type != InternetAddressType.IPv4) return null;
  final bytes = address.rawAddress;
  final private =
      bytes[0] == 10 ||
      bytes[0] == 127 ||
      (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
      (bytes[0] == 192 && bytes[1] == 168);
  if (!private) return null;
  final port = uri.hasPort ? uri.port : 8765;
  if (port < 1 || port > 65535) return null;
  return uri.replace(port: port);
}

class LanClient {
  LanClient(this.address, String code, {Uint8List? trustedCertificate})
    : _headers = {'X-Orientir-Code': code},
      _client = IOClient(
        HttpClient(
          context: trustedCertificate == null
              ? null
              : (SecurityContext(withTrustedRoots: true)
                  ..setTrustedCertificatesBytes(trustedCertificate)),
        )..findProxy = (_) => 'DIRECT',
      );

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
  }) {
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
        throw const LanError('Проверьте код подключения.');
      }
      if (response.statusCode == 429) {
        throw const LanError('Сервер занят. Повторите через несколько секунд.');
      }
      final value =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (response.statusCode != 200) {
        final detail = value['detail'];
        throw LanError(
          detail is String ? detail : 'Сервер не обработал запрос.',
        );
      }
      return value;
    } on LanError {
      rethrow;
    } catch (_) {
      throw LanError(
        address.scheme == 'https'
            ? 'Нет связи с сервером. Проверьте интернет.'
            : 'Сервер не отвечает. Проверьте Wi-Fi и адрес компьютера.',
      );
    }
  }
}
