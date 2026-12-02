import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../i18n/i18n.dart';

class SecretPromptException implements Exception {
  const SecretPromptException(this.message);
  final String message;
}

const _maxValueBytes = 65536;

class LocalSecretPrompt {
  LocalSecretPrompt({
    this.openBrowser = _openBrowser,
    this.timeout = const Duration(minutes: 5),
  });

  final Future<void> Function(Uri) openBrowser;
  final Duration timeout;
  Completer<String?>? _cancelled;

  Future<String?> read(String name, String teamId) async {
    if (_cancelled != null) {
      throw const SecretPromptException('A secret entry form is already open.');
    }
    final cancelled = _cancelled = Completer<String?>();
    HttpServer? server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (cancelled.isCompleted) return null;
      server.defaultResponseHeaders
        ..set(HttpHeaders.cacheControlHeader, 'no-store')
        ..set('Referrer-Policy', 'same-origin')
        ..set('X-Content-Type-Options', 'nosniff')
        ..set(
          'Content-Security-Policy',
          "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'",
        );
      final random = Random.secure();
      final token = base64Url.encode(
        List.generate(24, (_) => random.nextInt(256)),
      );
      final url = Uri.http('127.0.0.1:${server.port}', '/$token');
      // Some desktop launchers stay alive while the browser is running.
      return await Future.any([
        _receive(server, url, name, teamId),
        openBrowser(url).then((_) => cancelled.future),
        cancelled.future,
      ]).timeout(
        timeout,
        onTimeout: () => throw const SecretPromptException(
          'The local secret entry form expired. Start registration again.',
        ),
      );
    } on SecretPromptException {
      rethrow;
    } catch (_) {
      throw const SecretPromptException(
        'Could not open the local secret form. Run openci register secret in a terminal.',
      );
    } finally {
      cancel();
      await server?.close(force: true);
      _cancelled = null;
    }
  }

  void cancel() {
    final cancelled = _cancelled;
    if (cancelled != null && !cancelled.isCompleted) cancelled.complete(null);
  }
}

Future<void> _openBrowser(Uri url) async {
  final (executable, args) = switch (Platform.operatingSystem) {
    'macos' => ('/usr/bin/open', [url.toString()]),
    'windows' => (
      'rundll32.exe',
      ['url.dll,FileProtocolHandler', url.toString()],
    ),
    'linux' => ('xdg-open', [url.toString()]),
    _ => throw UnsupportedError('No desktop browser launcher'),
  };
  final result = await Process.run(
    executable,
    args,
    stdoutEncoding: null,
    stderrEncoding: null,
  );
  if (result.exitCode != 0) throw StateError('Browser launch failed');
}

Future<String?> _receive(
  HttpServer server,
  Uri url,
  String name,
  String teamId,
) async {
  final labels = t.register.secret.browser;
  await for (final request in server) {
    final response = request.response;
    try {
      if (request.headers.value(HttpHeaders.hostHeader) != url.authority ||
          request.uri.toString() != url.path) {
        response.statusCode = HttpStatus.notFound;
        continue;
      }
      if (request.method == 'GET') {
        response.headers.contentType = ContentType.html;
        response.write(_form(name, teamId));
        continue;
      }
      if (request.method != 'POST') {
        response.statusCode = HttpStatus.methodNotAllowed;
        continue;
      }
      if (request.headers.value('Origin') != url.origin ||
          request.headers.contentType?.mimeType !=
              'application/x-www-form-urlencoded') {
        response.statusCode = HttpStatus.forbidden;
        continue;
      }
      final fields = await _readFields(request);
      response.headers.contentType = ContentType.text;
      if (fields.length == 1 && fields['cancel'] == '1') {
        response.write(labels.cancelled);
        return null;
      }
      final value = fields['value'];
      if (fields.length != 1 ||
          value == null ||
          value.trim().isEmpty ||
          value.contains('\x00') ||
          utf8.encode(value).length > _maxValueBytes) {
        throw const FormatException();
      }
      response.write(labels.submitted);
      return value;
    } on FormatException {
      response.statusCode = HttpStatus.badRequest;
      response.headers.contentType = ContentType.html;
      response.write(_form(name, teamId, error: labels.invalidValue));
    } on IOException {
      // A closed browser connection has no submission to act on.
      continue;
    } finally {
      try {
        await response.close();
      } on IOException {
        // The tab may have closed while the response was in flight.
      }
    }
  }
  return null;
}

Future<Map<String, String>> _readFields(HttpRequest request) async {
  // A form-encoded byte can occupy three bytes, plus the "value=" prefix.
  const maxFormBytes = 3 * _maxValueBytes + 6;
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in request) {
    if (bytes.length + chunk.length > maxFormBytes) {
      throw const FormatException();
    }
    bytes.add(chunk);
  }
  // Uri uses ArgumentError for malformed percent escapes.
  try {
    return Uri.splitQueryString(ascii.decode(bytes.takeBytes()));
  } on ArgumentError {
    throw const FormatException();
  }
}

String _form(String name, String teamId, {String? error}) {
  final labels = t.register.secret.browser;
  final destination = labels.destination(name: name, teamId: teamId);
  return '''<!doctype html>
<html lang="${LocaleSettings.currentLocale.languageCode}">
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${labels.title}</title>
<style>
  :root { color-scheme: light dark; font: 16px/1.5 Inter, system-ui, sans-serif }
  main { max-width: 28rem; margin: 12vh auto; padding: 1.5rem; overflow-wrap: anywhere }
  h1 { font-size: 1.6rem }
  input { box-sizing: border-box; display: block; width: 100%; padding: .6rem; margin: .3rem 0 1rem; font: inherit }
  button { font: inherit; padding: .35rem .85rem; cursor: pointer }
</style>
<main>
  <h1>${labels.title}</h1>
  <p>${htmlEscape.convert(destination)}</p>
  ${error == null ? '' : '<p role="alert">${htmlEscape.convert(error)}</p>'}
  <form method="post" autocomplete="off">
    <label for="value">${labels.value}</label>
    <input id="value" name="value" type="password" required autofocus maxlength="$_maxValueBytes" autocomplete="off">
    <button type="submit">${labels.save}</button>
    <button type="submit" form="cancel">${labels.cancel}</button>
  </form>
  <form id="cancel" method="post"><input type="hidden" name="cancel" value="1"></form>
</main></html>''';
}
