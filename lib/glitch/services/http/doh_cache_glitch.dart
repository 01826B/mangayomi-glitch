part of '../../../services/http/doh/doh_resolver.dart';

List<String>? dohCachedGlitch(String key) {
  final entry = DoHResolver._cache[key];
  return entry == null || entry.isExpired ? null : entry.ips;
}

List<String> dohRememberGlitch(String key, List<String> ips) {
  if (ips.isEmpty) {
    DoHResolver._cache[key] = _CacheEntry(const [], DateTime.now(), ttl: 5);
  }
  return ips;
}
