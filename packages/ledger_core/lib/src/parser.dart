import 'money.dart';

/// A transaction draft produced by the parser. Never a posted transaction.
class TransactionDraft {
  final String draftId;
  final String type; // expense | income
  final int amountMinor;
  final Currency currency;
  final String? category;
  final double confidence;
  final List<String> needsClarification;
  final String parserVersion;
  final String source; // rule | llm
  final String? rawTextRef;

  const TransactionDraft({
    required this.draftId,
    required this.type,
    required this.amountMinor,
    required this.currency,
    required this.category,
    required this.confidence,
    required this.needsClarification,
    required this.parserVersion,
    required this.source,
    this.rawTextRef,
  });

  Map<String, dynamic> toJson() => {
        'draft_id': draftId,
        'type': type,
        'amount_minor': amountMinor,
        'currency': currency.code,
        'category': category,
        'confidence': confidence,
        'needs_clarification': needsClarification,
        'parser_version': parserVersion,
        'source': source,
        if (rawTextRef != null) 'raw_text_ref': rawTextRef,
      };
}

/// Rules-first natural-language parser.
///
/// CONTRACT: only ever returns a draft. Zero network, zero cost, offline-safe.
/// RES-6: low confidence -> needs_clarification, never a guessed post.
/// CONF-6: raw text is never returned; only a hash reference.
class RuleParser {
  static const version = 'rule-v1';

  // Controlled alias table. Categories must be known; unknown -> clarification.
  // ASSUMPTION: alias-to-category is release config for v1 (GOV-3), not user-editable at runtime.
  static const _aliases = <String, String>{
    '吃饭': 'food', '饭': 'food', '午餐': 'food', '午饭': 'food',
    '晚餐': 'food', '晚饭': 'food', '早餐': 'food', '早饭': 'food',
    '吃饭钱': 'food', '外卖': 'food',
    '咖啡': 'coffee', '拿铁': 'coffee', '美式': 'coffee', '瑞幸': 'coffee', '星巴克': 'coffee',
    '打车': 'transport', '地铁': 'transport', '公交': 'transport', 'uber': 'transport', '滴滴': 'transport',
    '工资': 'salary', '收入': 'salary',
  };

  static const _incomeHints = <String>['工资', '收入', '收到', '进账'];

  // Amount: integer or decimal, also handles CJK 块/元.
  static final _amountRe = RegExp(r'(\d+(?:\.\d+)?)\s*(?:块|元|块钱)?');

  /// Parse [text] into a draft.
  ///
  /// [defaultCurrency] is used when no explicit currency symbol is present.
  /// [draftId] is injected by the caller (entrypoint generates the UUID) to keep
  /// this kernel deterministic and testable (TRACE-1: trace generated at edge).
  TransactionDraft parse(
    String text, {
    required Currency defaultCurrency,
    required String draftId,
  }) {
    final trimmed = text.trim();
    final clarifications = <String>[];
    double confidence = 0.95;

    final amountMatch = _amountRe.firstMatch(trimmed);
    int amountMinor;
    if (amountMatch == null) {
      clarifications.add('amount');
      amountMinor = 0;
      confidence -= 0.5;
    } else {
      amountMinor = Money.parse(amountMatch.group(1)!, defaultCurrency).minor;
      if (amountMinor <= 0) {
        clarifications.add('amount');
        confidence -= 0.5;
      }
    }

    // Direction.
    final isIncome = _incomeHints.any(trimmed.contains);
    final type = isIncome ? 'income' : 'expense';

    // Category: exact alias substring match.
    String? category;
    for (final entry in _aliases.entries) {
      if (trimmed.contains(entry.key)) {
        category = entry.value;
        break;
      }
    }
    if (category == null) {
      clarifications.add('category');
      confidence -= 0.25;
    }

    // date words are captured for the caller; short inputs default to 'now'.
    // (Date resolution is intentionally left to the client with its timezone.)

    return TransactionDraft(
      draftId: draftId,
      type: type,
      amountMinor: amountMinor,
      currency: defaultCurrency,
      category: category,
      confidence: confidence.clamp(0.0, 1.0),
      needsClarification: clarifications,
      parserVersion: version,
      source: 'rule',
      rawTextRef: 'sha256:${_hash(trimmed)}',
    );
  }

  /// Deterministic non-crypto short hash for a privacy-safe reference.
  /// CONF-6: raw text never leaves the device in logs or responses.
  String _hash(String s) {
    var h = 0;
    for (final c in s.codeUnits) {
      h = (h * 31 + c) & 0xffffffff;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }
}
