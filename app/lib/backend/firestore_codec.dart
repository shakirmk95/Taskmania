/// Conversion between plain JSON and Firestore REST `Value`s.
class FirestoreCodec {
  static Map<String, dynamic> encodeValue(Object? v) {
    if (v == null) return {'nullValue': null};
    if (v is bool) return {'booleanValue': v};
    if (v is int) return {'integerValue': '$v'};
    if (v is double) return {'doubleValue': v};
    if (v is String) return {'stringValue': v};
    if (v is DateTime) return {'timestampValue': v.toUtc().toIso8601String()};
    if (v is List) return {'arrayValue': {'values': v.map(encodeValue).toList()}};
    if (v is Map) return {'mapValue': {'fields': encodeFields(Map<String, dynamic>.from(v))}};
    throw ArgumentError('Unsupported Firestore value: ${v.runtimeType}');
  }

  static Map<String, dynamic> encodeFields(Map<String, dynamic> m) => {
        for (final e in m.entries) e.key: encodeValue(e.value),
      };

  /// Timestamps decode to microseconds since epoch (int).
  static Object? decodeValue(Map<String, dynamic> v) {
    if (v.containsKey('nullValue')) return null;
    if (v.containsKey('booleanValue')) return v['booleanValue'] as bool;
    if (v.containsKey('integerValue')) return int.parse('${v['integerValue']}');
    if (v.containsKey('doubleValue')) return (v['doubleValue'] as num).toDouble();
    if (v.containsKey('stringValue')) return v['stringValue'] as String;
    if (v.containsKey('timestampValue')) return timestampToUs(v['timestampValue'] as String);
    if (v.containsKey('arrayValue')) {
      final vals = (v['arrayValue'] as Map)['values'] as List? ?? const [];
      return vals.map((x) => decodeValue(Map<String, dynamic>.from(x as Map))).toList();
    }
    if (v.containsKey('mapValue')) {
      return decodeFields(Map<String, dynamic>.from((v['mapValue'] as Map)['fields'] as Map? ?? const {}));
    }
    if (v.containsKey('referenceValue')) return v['referenceValue'];
    if (v.containsKey('bytesValue')) return v['bytesValue'];
    if (v.containsKey('geoPointValue')) return v['geoPointValue'];
    return null;
  }

  static Map<String, dynamic> decodeFields(Map<String, dynamic> fields) => {
        for (final e in fields.entries) e.key: decodeValue(Map<String, dynamic>.from(e.value as Map)),
      };

  /// RFC 3339 with up to nanosecond precision → microseconds since epoch.
  static int timestampToUs(String s) {
    // DateTime.parse keeps microseconds but rejects >6 fractional digits on some platforms.
    final m = RegExp(r'^(.*T\d\d:\d\d:\d\d)(?:\.(\d+))?(Z|[+-]\d\d:\d\d)$').firstMatch(s);
    if (m == null) return DateTime.parse(s).microsecondsSinceEpoch;
    final frac = (m.group(2) ?? '').padRight(6, '0').substring(0, 6);
    final base = DateTime.parse('${m.group(1)}${m.group(3)}').microsecondsSinceEpoch;
    return base + int.parse(frac);
  }

  /// Microseconds → RFC 3339 UTC with microsecond precision.
  static String usToTimestamp(int us) =>
      DateTime.fromMicrosecondsSinceEpoch(us, isUtc: true).toIso8601String();
}
