import 'dart:convert';
import 'dart:math' as math;

// Small models predict numbers instead of computing them, so they get
// arithmetic wrong. Echo gives them a calculator: for a question with
// numbers, the model first writes the working as named steps
// ("solids = 100 * 0.01", "new_weight = solids / 0.02") without
// computing anything, Echo works each one out exactly here, and the model
// then answers with those results. The model sets the problem up; the
// arithmetic can't be wrong.

/// One worked step: [name] = [expr] = [value], and what it means.
class Calculation {
  Calculation({
    required this.name,
    required this.expr,
    required this.value,
    this.meaning = '',
  });

  factory Calculation.fromJson(Map<String, dynamic> j) => Calculation(
    name: j['name'] as String? ?? '',
    expr: j['expr'] as String? ?? '',
    value: (j['value'] as num?)?.toDouble() ?? double.nan,
    meaning: j['meaning'] as String? ?? '',
  );

  final String name;
  final String expr;
  final double value;
  final String meaning;

  /// "new_weight = solids ÷ 0.02 = 50"
  String get line =>
      '${name.replaceAll('_', ' ')} = ${prettyExpr(expr)} = ${formatNumber(value)}';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    'expr': expr,
    'value': value,
    if (meaning.isNotEmpty) 'meaning': meaning,
  };
}

/// An expression the calculator can't work out.
class CalcError implements Exception {
  CalcError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Works out [expr] exactly. Supports numbers (1,000 and 2.5e3 too), %
/// ("5%" is 0.05), + - * / ^ and × ÷ −, brackets, names from [vars], pi,
/// e, and sqrt, cbrt, abs, round, floor, ceil, ln, log, log10, log2, exp,
/// sin, cos, tan (in degrees), min, max, pow. Nothing else runs.
double evaluate(String expr, [Map<String, double> vars = const {}]) =>
    _Parser(expr, vars).parse();

class _Parser {
  _Parser(String expr, this.vars)
    : s = expr
          .replaceAll('×', '*')
          .replaceAll('·', '*')
          .replaceAll('÷', '/')
          .replaceAll('−', '-')
          .replaceAll('–', '-')
          .replaceAll('**', '^')
          .replaceAllMapped(
            RegExp(r'(\d),(\d{3})(?!\d)'),
            (Match m) => '${m[1]}${m[2]}',
          );

  final String s;
  final Map<String, double> vars;
  int i = 0;

  double parse() {
    if (s.trim().isEmpty) throw CalcError('empty');
    final double v = _sum();
    _space();
    if (i < s.length) throw CalcError('unexpected "${s[i]}"');
    if (v.isNaN || v.isInfinite) throw CalcError('no finite result');
    return v;
  }

  void _space() {
    while (i < s.length && ' \t\n'.contains(s[i])) {
      i++;
    }
  }

  bool _eat(String c) {
    _space();
    if (i < s.length && s[i] == c) {
      i++;
      return true;
    }
    return false;
  }

  double _sum() {
    double v = _product();
    while (true) {
      if (_eat('+')) {
        v += _product();
      } else if (_eat('-')) {
        v -= _product();
      } else {
        return v;
      }
    }
  }

  double _product() {
    double v = _power();
    while (true) {
      if (_eat('*')) {
        v *= _power();
      } else if (_eat('/')) {
        final double d = _power();
        if (d == 0) throw CalcError('division by zero');
        v /= d;
      } else {
        return v;
      }
    }
  }

  double _power() {
    final double base = _unary();
    if (_eat('^')) return math.pow(base, _power()).toDouble();
    return base;
  }

  double _unary() {
    if (_eat('-')) return -_unary();
    if (_eat('+')) return _unary();
    double v = _atom();
    // "5%" is 0.05.
    while (_eat('%')) {
      v /= 100;
    }
    return v;
  }

  double _atom() {
    _space();
    if (i >= s.length) throw CalcError('unexpected end');
    if (_eat('(')) {
      final double v = _sum();
      if (!_eat(')')) throw CalcError('missing )');
      return v;
    }
    final Match? num = RegExp(r'\d+(?:\.\d+)?(?:[eE][-+]?\d+)?|\.\d+')
        .matchAsPrefix(s, i);
    if (num != null) {
      i = num.end;
      return double.parse(num[0]!);
    }
    final Match? word = RegExp(r'[A-Za-z_][A-Za-z_0-9]*').matchAsPrefix(s, i);
    if (word == null) throw CalcError('unexpected "${s[i]}"');
    i = word.end;
    final String w = word[0]!;
    if (_eat('(')) {
      final List<double> args = <double>[_sum()];
      while (_eat(',')) {
        args.add(_sum());
      }
      if (!_eat(')')) throw CalcError('missing )');
      return _call(w.toLowerCase(), args);
    }
    final double? v = vars[w] ?? vars[w.toLowerCase()];
    if (v != null) return v;
    switch (w.toLowerCase()) {
      case 'pi':
        return math.pi;
      case 'e':
        return math.e;
    }
    throw CalcError('unknown name "$w"');
  }

  double _call(String f, List<double> a) {
    double one() {
      if (a.length != 1) throw CalcError('$f takes one value');
      return a.single;
    }

    const double deg = math.pi / 180;
    switch (f) {
      case 'sqrt':
        if (one() < 0) throw CalcError('square root of a negative number');
        return math.sqrt(a.single);
      case 'cbrt':
        final double x = one();
        return x < 0
            ? -math.pow(-x, 1 / 3).toDouble()
            : math.pow(x, 1 / 3).toDouble();
      case 'abs':
        return one().abs();
      case 'round':
        if (a.length == 2) {
          final num p = math.pow(10, a[1].round());
          return (a[0] * p).round() / p;
        }
        return one().roundToDouble();
      case 'floor':
        return one().floorToDouble();
      case 'ceil':
        return one().ceilToDouble();
      case 'ln':
        return math.log(one());
      case 'log':
      case 'log10':
        return math.log(one()) / math.ln10;
      case 'log2':
        return math.log(one()) / math.ln2;
      case 'exp':
        return math.exp(one());
      case 'sin':
        return math.sin(one() * deg);
      case 'cos':
        return math.cos(one() * deg);
      case 'tan':
        return math.tan(one() * deg);
      case 'min':
        return a.reduce(math.min);
      case 'max':
        return a.reduce(math.max);
      case 'pow':
        if (a.length != 2) throw CalcError('pow takes two values');
        return math.pow(a[0], a[1]).toDouble();
    }
    throw CalcError('unknown function "$f"');
  }
}

/// A result as people write it: 50, 0.125, 1,234,567.89, 3.333333333.
String formatNumber(double v) {
  if (v.isNaN || v.isInfinite) return '?';
  if (v == v.roundToDouble() && v.abs() < 1e15) {
    return _group(v.round().toString());
  }
  if (v.abs() >= 1e15 || v.abs() < 1e-6) return v.toStringAsExponential(6);
  String t = v.toStringAsPrecision(10);
  if (t.contains('e')) return v.toStringAsExponential(6);
  if (t.contains('.')) t = t.replaceFirst(RegExp(r'\.?0+$'), '');
  final List<String> parts = t.split('.');
  return parts.length == 1
      ? _group(parts[0])
      : '${_group(parts[0])}.${parts[1]}';
}

String _group(String digits) {
  final bool neg = digits.startsWith('-');
  final String d = neg ? digits.substring(1) : digits;
  if (d.length <= 4) return digits;
  final StringBuffer b = StringBuffer();
  for (int k = 0; k < d.length; k++) {
    if (k > 0 && (d.length - k) % 3 == 0) b.write(',');
    b.write(d[k]);
  }
  return '${neg ? '-' : ''}$b';
}

/// "solids / 0.02" → "solids ÷ 0.02"
String prettyExpr(String expr) => expr
    .replaceAll('**', '^')
    .replaceAll('*', '×')
    .replaceAll('/', '÷')
    .replaceAll(' - ', ' − ')
    .replaceAll('_', ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Whether [text] probably needs arithmetic: numbers, and either an
/// operator between them or a word that asks for a quantity.
bool needsCalculation(String text) {
  final String t = text.toLowerCase();
  final int numbers = RegExp(r'\d').allMatches(t).length;
  if (numbers == 0) return false;
  if (RegExp(r'\d\s*[-+*/^x×÷%]\s*\d|\d\s*%').hasMatch(t)) return true;
  if (RegExp(r'\b(sqrt|square root|percent|percentage)\b').hasMatch(t)) {
    return true;
  }
  return RegExp(
    r'\b(how (much|many|long|far|fast|old)|calculate|compute|solve|total|'
    r'sum|average|mean|cost|price|pay|split|each|per|profit|interest|'
    r'discount|tax|tip|salary|convert|weigh|weight|area|volume|speed|'
    r'distance|ratio|times|twice|double|half|divided|multiplied|plus|'
    r'minus|remaining|left over|altogether)\b',
  ).hasMatch(t);
}

/// Whether [text], sent after a reply that used the calculator, carries on
/// that problem: "continue", "are you sure?", "it should be 50 kg". Those
/// are set up again from the start rather than answered from memory.
bool continuesCalculation(String text) {
  final String t = text.trim().toLowerCase();
  if (t.isEmpty) return false;
  if (RegExp(r'\d').hasMatch(t)) return true;
  if (t.split(RegExp(r'\s+')).length <= 6) return true;
  return RegExp(
    r"\b(wrong|incorrect|mistake|right|sure|check|again|redo|recalculate|"
    r"continue|should be|isn'?t it|actually|explain|how did you|why)\b",
  ).hasMatch(t);
}

const String calculationInstruction =
    'You set up maths for a calculator. Read the conversation and break the '
    "user's question into steps. Don't work anything out yourself: write "
    'each step as an expression, and the calculator computes it.\n'
    'First write plan: one or two sentences on what each number means and '
    'how they connect. Then the steps. Each step has:\n'
    '- name: a short name in snake_case, like dry_weight\n'
    '- expr: numbers, + - * / ^ ( ), %, sqrt(), round(x, 2), and names of '
    'earlier steps\n'
    '- meaning: what the result is, with its unit\n'
    'Rules:\n'
    '- When a percentage of something changes, first find the part that '
    'stays the same, then use it to find the new total.\n'
    '- The last step is the answer to the question.\n'
    '- If the user says an earlier answer is wrong, or asks to continue, set '
    'the whole problem up again from the start. Earlier answers may be wrong: '
    "don't copy them.\n"
    '- If the question needs no calculation, return no steps.\n'
    'Reply with JSON only.\n'
    'Example 1: "A shirt costs \$40 with 25% off. What do I pay?" → '
    '{"plan": "25% of the price comes off.", "steps": [{"name": "discount", '
    '"expr": "40 * 25%", "meaning": "money off, \$"}, {"name": "price", '
    '"expr": "40 - discount", "meaning": "price to pay, \$"}]}\n'
    'Example 2: "50 kg of grapes are 80% water. They dry until they are 20% '
    'water. What do they weigh?" → {"plan": "Only water dries off, so the '
    'dry part stays the same. Before, it was 20% of 50 kg; after, it is '
    '80% of the new weight.", "steps": [{"name": "dry_part", "expr": '
    '"50 * (100% - 80%)", "meaning": "dry part, kg"}, {"name": '
    '"new_weight", "expr": "dry_part / (100% - 20%)", "meaning": "weight '
    'after drying, kg"}]}';

const Map<String, dynamic> calculationFormat = <String, dynamic>{
  'type': 'json_schema',
  'json_schema': <String, dynamic>{
    'name': 'calculation',
    'schema': <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        // Before the steps, so the model reasons about the problem before
        // writing any expression.
        'plan': <String, dynamic>{'type': 'string'},
        'steps': <String, dynamic>{
          'type': 'array',
          'maxItems': 8,
          'items': <String, dynamic>{
            'type': 'object',
            'properties': <String, dynamic>{
              'name': <String, dynamic>{'type': 'string'},
              'expr': <String, dynamic>{'type': 'string'},
              'meaning': <String, dynamic>{'type': 'string'},
            },
            'required': <String>['name', 'expr', 'meaning'],
          },
        },
      },
      'required': <String>['plan', 'steps'],
    },
  },
};

/// Works out the steps in the model's [reply], in order, each able to use
/// the ones before it. A step that can't be worked out is left out, and so
/// is anything that depends on it.
List<Calculation> runCalculation(String reply) {
  final int start = reply.indexOf('{');
  final int end = reply.lastIndexOf('}');
  if (start < 0 || end <= start) return const <Calculation>[];
  final Object? j;
  try {
    j = jsonDecode(reply.substring(start, end + 1));
  } on FormatException {
    return const <Calculation>[];
  }
  if (j is! Map<String, dynamic>) return const <Calculation>[];
  final List<Calculation> done = <Calculation>[];
  final Map<String, double> vars = <String, double>{};
  for (final Object? step in j['steps'] as List<dynamic>? ?? <dynamic>[]) {
    if (step is! Map<String, dynamic>) continue;
    final String name = (step['name'] as String? ?? '').trim().replaceAll(
      RegExp(r'[^A-Za-z0-9_]+'),
      '_',
    );
    final String expr = (step['expr'] as String? ?? '').trim();
    if (expr.isEmpty || expr.length > 200) continue;
    try {
      final double v = evaluate(expr, vars);
      final String key = name.isEmpty ? 'step_${done.length + 1}' : name;
      vars[key] = v;
      done.add(
        Calculation(
          name: key,
          expr: expr,
          value: v,
          meaning: (step['meaning'] as String? ?? '').trim(),
        ),
      );
    } on CalcError {
      continue;
    }
  }
  return done;
}

/// How many times, at most, a problem is set up before answering.
const int calculationTries = 3;

/// Whether two set-ups reach the same final answer.
bool sameAnswer(List<Calculation> a, List<Calculation> b) {
  if (a.isEmpty || b.isEmpty) return false;
  final double x = a.last.value;
  final double y = b.last.value;
  return (x - y).abs() <= 1e-9 * math.max(1, math.max(x.abs(), y.abs()));
}

/// The set-up whose final answer most [tries] agree on. A tie goes to the
/// earliest, which ran at the lowest temperature. Empty when no try
/// produced steps.
List<Calculation> pickConsensus(List<List<Calculation>> tries) {
  List<Calculation> best = const <Calculation>[];
  int bestVotes = 0;
  for (final List<Calculation> t in tries) {
    if (t.isEmpty) continue;
    final int votes = tries
        .where((List<Calculation> o) => sameAnswer(t, o))
        .length;
    if (votes > bestVotes) {
      best = t;
      bestVotes = votes;
    }
  }
  return best;
}

/// The results, added to the end of the user's latest message for the
/// answer, where a small model pays the most attention to them.
String calculationNotes(List<Calculation> steps) => <String>[
  '[Calculator results for this question. They are exact. Answer with '
      'them: show this working briefly and give the last result as the '
      'answer. Do not redo the arithmetic, and if an earlier reply in this '
      'chat disagrees, the earlier reply was wrong.]',
  for (final Calculation c in steps)
    '- ${c.line}${c.meaning.isEmpty ? '' : ' (${c.meaning})'}',
].join('\n');
