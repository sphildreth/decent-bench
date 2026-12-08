import 'import_transforms.dart';

/// Parses the compact expression text used by the transform editor.
///
/// Syntax:
///   - bare identifiers are source columns: `region`
///   - quoted strings are literals: `"-"` or `'-'`
///   - numbers/booleans/null are literals
///   - functions are calls: `splitpart(region, "-", 2)`, `regexextract(email, "([a-z]+)@", 1)`
///   - `col("name")` is an explicit column reference
///
/// Operators are intentionally not parsed; use the existing function forms
/// (`add`, `concat`, `eq`, ...) instead.
class ImportExpressionParser {
  ImportExpressionParser._(this._source);

  final String _source;
  int _position = 0;

  static ImportExpression parseExpression(String source) {
    final parser = ImportExpressionParser._(source);
    final expression = parser._parseExpression();
    parser._skipWhitespace();
    if (!parser._atEnd) {
      throw FormatException(
        'Unexpected token at position ${parser._position} in `$source`.',
      );
    }
    return expression;
  }

  bool get _atEnd => _position >= _source.length;

  ImportExpression _parseExpression() {
    _skipWhitespace();
    if (_atEnd) {
      throw const FormatException('Expression is empty.');
    }
    final char = _source[_position];
    if (char == '"' || char == "'") {
      return ImportExpression.literal(_parseString());
    }
    if (char == '-' || _isDigit(char)) {
      return ImportExpression.literal(_parseNumber());
    }
    final identifier = _parseIdentifier();
    final lower = identifier.toLowerCase();
    if (lower == 'true') {
      return const ImportExpression.literal(true);
    }
    if (lower == 'false') {
      return const ImportExpression.literal(false);
    }
    if (lower == 'null') {
      return const ImportExpression.literal(null);
    }
    _skipWhitespace();
    if (!_atEnd && _source[_position] == '(') {
      _position++;
      final arguments = <ImportExpression>[];
      _skipWhitespace();
      if (!_atEnd && _source[_position] == ')') {
        _position++;
      } else {
        while (true) {
          arguments.add(_parseExpression());
          _skipWhitespace();
          if (_atEnd) {
            throw const FormatException('Unclosed function call.');
          }
          if (_source[_position] == ',') {
            _position++;
            continue;
          }
          if (_source[_position] == ')') {
            _position++;
            break;
          }
          throw FormatException('Expected `,` or `)` at position $_position.');
        }
      }
      if (lower == 'col' || lower == 'column') {
        if (arguments.length != 1) {
          throw const FormatException('col() expects exactly one argument.');
        }
        final argument = arguments.single;
        if (argument.kind != 'literal' || argument.value is! String) {
          throw const FormatException('col() expects a string column name.');
        }
        return ImportExpression.column(argument.value! as String);
      }
      if (lower == 'literal') {
        if (arguments.length != 1 || arguments.single.kind != 'literal') {
          throw const FormatException('literal() expects one literal value.');
        }
        return ImportExpression.literal(arguments.single.value);
      }
      return ImportExpression.call(identifier, arguments);
    }
    return ImportExpression.column(identifier);
  }

  String _parseString() {
    final quote = _source[_position++];
    final buffer = StringBuffer();
    while (!_atEnd) {
      final char = _source[_position++];
      if (char == quote) {
        return buffer.toString();
      }
      if (char == r'\' && !_atEnd) {
        final escaped = _source[_position++];
        buffer.write(switch (escaped) {
          'n' => '\n',
          't' => '\t',
          'r' => '\r',
          _ => escaped,
        });
        continue;
      }
      buffer.write(char);
    }
    throw const FormatException('Unclosed string literal.');
  }

  num _parseNumber() {
    final start = _position;
    if (!_atEnd && _source[_position] == '-') {
      _position++;
    }
    while (!_atEnd && _isDigit(_source[_position])) {
      _position++;
    }
    if (!_atEnd && _source[_position] == '.') {
      _position++;
      while (!_atEnd && _isDigit(_source[_position])) {
        _position++;
      }
    }
    final text = _source.substring(start, _position);
    return num.tryParse(text) ??
        (throw FormatException('Invalid number `$text`.'));
  }

  String _parseIdentifier() {
    _skipWhitespace();
    final start = _position;
    while (!_atEnd) {
      final char = _source[_position];
      if (!RegExp(r'[A-Za-z0-9_$]').hasMatch(char)) {
        break;
      }
      _position++;
    }
    if (_position == start) {
      throw FormatException(
        'Expected an identifier at position $_position in `$_source`.',
      );
    }
    return _source.substring(start, _position);
  }

  void _skipWhitespace() {
    while (!_atEnd && _source[_position].trim().isEmpty) {
      _position++;
    }
  }

  bool _isDigit(String char) =>
      char.codeUnitAt(0) >= 48 && char.codeUnitAt(0) <= 57;
}

/// Renders a structured expression back to the compact editor syntax.
String formatImportExpression(ImportExpression expression) {
  switch (expression.kind) {
    case 'literal':
      final value = expression.value;
      if (value == null) {
        return 'null';
      }
      if (value is String) {
        return '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
      }
      return '$value';
    case 'column':
      return _isSimpleIdentifier(expression.name)
          ? expression.name
          : 'col("${expression.name.replaceAll('"', r'\"')}")';
    case 'call':
      return '${expression.name}('
          '${expression.arguments.map(formatImportExpression).join(', ')})';
    default:
      return 'null';
  }
}

bool _isSimpleIdentifier(String value) {
  return RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(value) &&
      !const <String>{
        'true',
        'false',
        'null',
        'col',
        'column',
        'literal',
      }.contains(value.toLowerCase());
}
