import 'dart:io';

import 'package:http/io_client.dart';
import 'package:mangayomi/glitch/services/http/certificate_policy_glitch.dart';
import 'package:mangayomi/glitch/services/http/sni_fragment_glitch.dart';

final hlsClientGlitch = GlitchCertificateClient(
  (ignoreErrors, exitPort) => IOClient(
    glitchConfigureCertificateValidation(
      HttpClient()
        ..findProxy = exitFindProxyGlitch(exitPort)
        ..idleTimeout = const Duration(seconds: 120),
      ignoreErrors,
    ),
  ),
);
