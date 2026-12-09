bool hostsMatchGlitch(String a, String b) =>
    a == b || a.endsWith('.$b') || b.endsWith('.$a');
