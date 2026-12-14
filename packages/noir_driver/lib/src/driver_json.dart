/// Typed reads from a decoded drive-mode response.
///
/// A response the app should never send is a protocol fault, so every read
/// that finds the wrong shape throws a [FormatException] naming the field
/// rather than letting a cast fail somewhere inside the client. Internal to
/// the driver client.
library;

/// Reads [key] of [json] as a [T].
///
/// A nullable [T] accepts a missing key.
T readJson<T>(Map<String, Object?> json, String key) =>
    _expect<T>(json[key], '"$key"', json);

/// Reads [key] of [json] as a JSON object.
Map<String, Object?> readJsonObject(Map<String, Object?> json, String key) =>
    jsonObject(json[key], '"$key"', json);

/// Reads [key] of [json] as a list whose every element is a [T].
List<T> readJsonList<T>(Map<String, Object?> json, String key) {
  final list = _expect<List<Object?>>(json[key], '"$key"', json);
  return <T>[
    for (final (index, element) in list.indexed)
      _expect<T>(element, '"$key"[$index]', json),
  ];
}

/// Returns [value] as a JSON object, describing it as [what] in [source].
Map<String, Object?> jsonObject(Object? value, String what, Object? source) {
  if (value is Map<String, Object?>) return value;
  if (value is Map && value.keys.every((key) => key is String)) {
    return <String, Object?>{
      for (final MapEntry(:key, :value) in value.entries) key as String: value,
    };
  }
  throw _malformed(what, 'a JSON object', value, source);
}

T _expect<T>(Object? value, String what, Object? source) {
  if (value is T) return value;
  throw _malformed(what, '$T', value, source);
}

FormatException _malformed(
  String what,
  String expected,
  Object? value,
  Object? source,
) => FormatException(
  value == null
      ? 'Expected $what to be $expected, but it is missing'
      : 'Expected $what to be $expected, got ${value.runtimeType}',
  source,
);
