import 'package:http/http.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/glitch/services/http/sni_fragment_glitch.dart';

Object? _configuration;
final _clients = <(bool, bool), Client>{};

Client imageHttpClientGlitch({
  required bool showCloudFlareError,
  bool useDartHttpClient = false,
}) {
  final settings = settingsRepository.currentOrNull;
  final configuration = (
    settings?.doHEnabled,
    settings?.doHProviderId,
    settings?.customDohUrl,
    customDns,
    GlitchSniProxy.port,
  );
  if (_configuration != configuration) {
    _configuration = configuration;
    _clients.clear();
  }
  return _clients.putIfAbsent(
    (showCloudFlareError, useDartHttpClient),
    () => MClient.init(
      showCloudFlareError: showCloudFlareError,
      reqcopyWith: useDartHttpClient ? {'useDartHttpClient': true} : null,
    ),
  );
}

bool imageRetryWithDartGlitch(int status) => status == 403 || status >= 500;
