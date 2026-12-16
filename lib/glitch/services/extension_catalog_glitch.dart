import 'package:http/http.dart' as http;
import 'package:http_interceptor/http_interceptor.dart';
import 'package:mangayomi/glitch/services/extension_repositories_glitch.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/source_repository.dart';
import 'package:mangayomi/services/extension_store_service.dart';

final _pending = <String, Future<ExtensionStoreFetchResult?>>{};
final _installing = <int, Future<void>>{};

Future<ExtensionStoreFetchResult?> readCatalogGlitch(
  String url,
  InterceptedClient client,
) => _pending.putIfAbsent(
  url,
  () => ExtensionStoreService.fetchStore(url, client).whenComplete(() {
    _pending.remove(url);
  }),
);

Future<void> installOnceGlitch(Source source, Future<void> Function() install) {
  final id = source.id;
  if (id == null) throw StateError('Missing extension ID');
  return _installing.putIfAbsent(
    id,
    () => install().whenComplete(() {
      _installing.remove(id);
    }),
  );
}

Future<http.Response> downloadExtensionGlitch(
  InterceptedClient client,
  String url,
) async {
  try {
    final response = await client.get(Uri.parse(url));
    if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
      return response;
    }
  } catch (error) {
    if (!privateRepoGlitch(url)) rethrow;
  }
  throw StateError('Extension download failed');
}

Future<bool> newListingGlitch(Source listing, Repo repo) async {
  final id = listing.id;
  if (id == null) return false;
  final existing = await sourceRepository.findByIdAsync(id);
  if (existing == null) return true;
  if (existing.isLocal == true ||
      existing.sourceCodeLanguage != listing.sourceCodeLanguage ||
      repoKeyGlitch(existing.repo?.jsonUrl) != repoKeyGlitch(repo.jsonUrl)) {
    return false;
  }
  if (existing.isAdded != true &&
      !listing.unclassifiedGlitch &&
      existing.itemType != listing.itemType) {
    return true;
  }
  if (existing.unclassifiedGlitch != listing.unclassifiedGlitch) {
    await sourceRepository.save(
      existing..unclassifiedGlitch = listing.unclassifiedGlitch,
    );
  }
  return false;
}
