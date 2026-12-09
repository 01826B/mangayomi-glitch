part of '../../../services/http/m_client.dart';

Client defaultClientGlitch() => GlitchCertificateClient(
  (ignoreErrors, exitPort) => IOClient(
    glitchConfigureCertificateValidation(
      HttpClient()..findProxy = exitFindProxyGlitch(exitPort),
      ignoreErrors,
    ),
  ),
);

Client httpClientGlitch({
  Map<String, dynamic>? reqcopyWith,
  rhttp.ClientSettings? settings,
}) => GlitchCertificateClient(
  (ignoreErrors, _) => MClient._httpClient(
    reqcopyWith: reqcopyWith,
    settings: settings,
    ignoreErrors: ignoreErrors,
  ),
);
