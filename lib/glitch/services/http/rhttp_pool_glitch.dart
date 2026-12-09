import 'dart:convert';

import 'package:http/http.dart';

import 'package:mangayomi/services/http/doh/doh_providers.dart';
import 'package:mangayomi/services/http/doh/doh_resolver.dart';
import 'package:mangayomi/services/http/rhttp/src/model/settings.dart';

typedef DnsResolverGlitch = Future<List<String>> Function(String host);

final _dohResolvers = <String, DnsResolverGlitch>{};
final _staticResolvers = <String, DnsResolverGlitch>{};

DnsResolverGlitch dohResolverGlitch(DoHProvider provider) =>
    _dohResolvers.putIfAbsent(
      '${provider.id}|${provider.url}',
      () =>
          (host) => DoHResolver.resolve(host, provider: provider),
    );

DnsResolverGlitch staticDnsResolverGlitch(String address) =>
    _staticResolvers.putIfAbsent(
      address,
      () =>
          (_) async => [address],
    );

String rhttpPoolKeyGlitch(ClientSettings s) => jsonEncode([
  s.baseUrl,
  s.timeout?.inMicroseconds,
  if (s.timeoutSettings case final t?)
    [
      t.timeout?.inMicroseconds,
      t.connectTimeout?.inMicroseconds,
      t.keepAliveTimeout?.inMicroseconds,
      t.keepAlivePing.inMicroseconds,
    ],
  s.throwOnStatusCode,
  switch (s.proxySettings) {
    null => null,
    NoProxy() => 'none',
    StaticProxy p => [p.url, p.condition.name],
    CustomProxyList l => [
      for (final p in l.proxies)
        if (p is StaticProxy) [p.url, p.condition.name],
    ],
  },
  switch (s.redirectSettings) {
    null => null,
    NoRedirectSetting() => 'none',
    LimitedRedirects r => r.maxRedirects,
  },
  if (s.tlsSettings case final t?)
    [
      t.trustRootCertificates,
      t.trustedRootCertificates,
      t.verifyCertificates,
      t.clientCertificate?.certificate,
      t.clientCertificate?.privateKey,
      t.minTlsVersion?.name,
      t.maxTlsVersion?.name,
    ],
  switch (s.dnsSettings) {
    null => null,
    StaticDnsSettings d => [d.overrides, d.fallback],
    DynamicDnsSettings d => identityHashCode(d.resolver),
  },
]);

class SharedClientGlitch extends BaseClient {
  SharedClientGlitch(this.inner);

  final Client inner;

  @override
  Future<StreamedResponse> send(BaseRequest request) => inner.send(request);

  @override
  void close() {}
}
