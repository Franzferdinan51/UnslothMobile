import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:unsloth_studio/core/api_client.dart';

void main() {
  test('StudioApi refreshes an expired session on 401 and retries once', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var modelsCalls = 0;
    var refreshCalls = 0;
    server.listen((req) async {
      final path = req.uri.path;
      if (path == '/api/auth/refresh') {
        refreshCalls++;
        final body = jsonDecode(await utf8.decoder.bind(req).join());
        expect(body['refresh_token'], 'r1');
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'access_token': 'a2', 'refresh_token': 'r2', 'token_type': 'bearer'}));
        await req.response.close();
        return;
      }
      if (path == '/api/models/list') {
        modelsCalls++;
        if (req.headers.value('authorization') != 'Bearer a2') {
          req.response.statusCode = 401;
          req.response.write(jsonEncode({'detail': 'expired'}));
          await req.response.close();
          return;
        }
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'models': []}));
        await req.response.close();
        return;
      }
      req.response.statusCode = 404;
      await req.response.close();
    });
    addTearDown(() => server.close(force: true));

    final base = 'http://127.0.0.1:${server.port}';
    final api = StudioApi(base, 'a-expired');
    var refreshes = 0;
    api.onUnauthorized = () async {
      refreshes++;
      final res = await StudioApi.refreshSession(base, 'r1');
      api.token = res['access_token'] as String;
      return true;
    };

    final out = await api.get('/api/models/list');
    expect(out, isA<Map>());
    expect(refreshes, 1);
    expect(refreshCalls, 1);
    expect(modelsCalls, 2);
    expect(api.token, 'a2');
  });
}
