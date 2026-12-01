import 'dart:convert';
import 'dart:typed_data';

/// Zerlegt eine große JSON-Datei der Form
/// `{"version":1,"createdAt":"...","products":[{...},{...}]}`
/// stückweise in ihre Einträge, ohne die ganze Datei in den Speicher zu laden.
///
/// Die Cardmarket-Dateien sind 15 bis 27 MB groß und ungepackt. Ein
/// vollständiges `jsonDecode` würde auf dem Handy mehrere hundert MB belegen.
class JsonObjectStream {
  JsonObjectStream({required this.onObject, this.elementDepth = 2});

  /// So tief liegen die Einträge: 2 in `{"products":[{…}]}`, 1 in einer
  /// Datei, die gleich mit der Liste beginnt (`[{…},{…}]`).
  final int elementDepth;

  /// Wird für jeden Eintrag der Liste aufgerufen.
  final void Function(Map<String, dynamic> object) onObject;

  static final _decoder = const Utf8Decoder().fuse(const JsonDecoder());

  final BytesBuilder _pending = BytesBuilder(copy: true);
  final BytesBuilder _header = BytesBuilder(copy: true);
  int _depth = 0;
  bool _inString = false;
  bool _escaped = false;
  bool _inElement = false;
  bool _headerDone = false;
  int count = 0;

  /// Text vor dem ersten Eintrag, enthält zum Beispiel `createdAt`.
  String get header => utf8.decode(_header.toBytes(), allowMalformed: true);

  /// Liest ein Feld mit Textwert aus dem Kopf der Datei.
  String? headerValue(String key) =>
      RegExp('"$key"\\s*:\\s*"([^"]*)"').firstMatch(header)?.group(1);

  void add(List<int> chunk) {
    var start = _inElement ? 0 : -1;
    for (var i = 0; i < chunk.length; i++) {
      final b = chunk[i];
      if (!_headerDone && _header.length < 4096) _header.addByte(b);
      if (_inString) {
        if (_escaped) {
          _escaped = false;
        } else if (b == 0x5C) {
          _escaped = true;
        } else if (b == 0x22) {
          _inString = false;
        }
        continue;
      }
      switch (b) {
        case 0x22: // "
          _inString = true;
        case 0x7B: // {
          if (_depth == elementDepth && !_inElement) {
            _inElement = true;
            start = i;
            _headerDone = true;
          }
          _depth++;
        case 0x5B: // [
          _depth++;
        case 0x5D: // ]
          _depth--;
        case 0x7D: // }
          _depth--;
          if (_depth == elementDepth && _inElement) {
            _emit(chunk, start, i + 1);
            _inElement = false;
            start = -1;
          }
      }
    }
    if (_inElement) {
      _pending.add(start <= 0 ? chunk : chunk.sublist(start));
    }
  }

  void _emit(List<int> chunk, int start, int end) {
    final List<int> bytes;
    if (_pending.isEmpty) {
      bytes = start == 0 && end == chunk.length ? chunk : chunk.sublist(start, end);
    } else {
      _pending.add(chunk.sublist(0, end));
      bytes = _pending.takeBytes();
    }
    final decoded = _decoder.convert(bytes);
    if (decoded is Map<String, dynamic>) {
      count++;
      onObject(decoded);
    }
  }
}
