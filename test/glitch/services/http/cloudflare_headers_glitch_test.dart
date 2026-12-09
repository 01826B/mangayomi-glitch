import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mangayomi/glitch/services/http/cloudflare_headers_glitch.dart';
import 'package:mangayomi/services/http/m_client.dart';

http.Request request({String? userAgent, String? cookie}) {
  final request = http.Request('GET', Uri.parse('https://source.example/'));
  if (userAgent != null) request.headers['User-Agent'] = userAgent;
  if (cookie != null) request.headers['Cookie'] = cookie;
  return request;
}

const clearance = {HttpHeaders.cookieHeader: 'cf_clearance=abc; other=1'};

void main() {
  group('stored Cloudflare headers', () {
    test('clearance cookie replaces a source-specific user agent', () {
      final r = request(userAgent: 'Source browser');
      applyStoredRequestHeaders(
        r,
        cookieHeaders: clearance,
        userAgent: '"WebView browser"',
        useDefaultUserAgent: false,
      );
      expect(r.headers['User-Agent'], 'WebView browser');
      expect(r.headers['Cookie'], 'cf_clearance=abc; other=1');
    });

    test('cookies without clearance keep the source user agent', () {
      final r = request(userAgent: 'Source browser');
      applyStoredRequestHeaders(
        r,
        cookieHeaders: const {HttpHeaders.cookieHeader: 'session=1'},
        userAgent: 'WebView browser',
        useDefaultUserAgent: false,
      );
      expect(r.headers['User-Agent'], 'Source browser');
      expect(r.headers['Cookie'], 'session=1');
    });

    test('stored cookies merge into the source cookie header', () {
      final r = request(cookie: 'cf_clearance=old; other=2; mine=x');
      applyStoredRequestHeaders(
        r,
        cookieHeaders: clearance,
        userAgent: 'WebView browser',
        useDefaultUserAgent: false,
      );
      expect(r.headers['Cookie'], 'cf_clearance=abc; other=2; mine=x');
      expect(r.headers['User-Agent'], 'WebView browser');
    });

    test('empty stored user agent leaves the source user agent', () {
      final r = request(userAgent: 'Source browser');
      applyStoredRequestHeaders(
        r,
        cookieHeaders: clearance,
        userAgent: ' ',
        useDefaultUserAgent: false,
      );
      expect(r.headers['User-Agent'], 'Source browser');
    });

    test('nothing stored defers to the upstream path', () {
      final r = request(userAgent: 'Source browser');
      expect(
        applyStoredRequestHeadersGlitch(
          r,
          cookieHeaders: const {},
          userAgent: 'WebView browser',
        ),
        isFalse,
      );
      expect(r.headers, {'User-Agent': 'Source browser'});
    });

    test('cookie pairs ignore malformed parts', () {
      expect(cookiePairsGlitch(' a=1; ;b; c=x=y '), {'a': '1', 'c': 'x=y'});
      expect(cookiePairsGlitch(null), isEmpty);
    });

    test('quoted user agent values are unwrapped', () {
      expect(userAgentGlitch('"Mozilla/5.0 (X11)"'), 'Mozilla/5.0 (X11)');
      expect(userAgentGlitch('"   "'), isEmpty);
      expect(userAgentGlitch(null), isEmpty);
    });
  });
}
