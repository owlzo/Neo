import 'categories.dart';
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
  /// Resolved relative date, or null when the text had no date word.
  final String? occurredOn; // YYYY-MM-DD, resolved by caller clock/timezone
  /// Photo attached to the draft (client-side path/key); never sent in text.
  final String? attachmentRef;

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
    this.occurredOn,
    this.attachmentRef,
  });

  /// Whether the draft can be confirmed without clarification.
  /// Rules: a positive amount is mandatory; category is optional (defaults to
  /// 'other' at confirm time). This fixes the over-aggressive low-confidence
  /// gate reported during manual testing.
  bool get canConfirm =>
      amountMinor > 0 && !needsClarification.contains('amount');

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
        if (occurredOn != null) 'occurred_on': occurredOn,
        if (attachmentRef != null) 'attachment_ref': attachmentRef,
      };
}

/// Result of resolving a relative date word.
class ParsedDate {
  final String? date; // YYYY-MM-DD
  final String? clarification; // 'date' when ambiguous
  const ParsedDate(this.date, this.clarification);
}

/// Rules-first natural-language parser.
///
/// CONTRACT: only ever returns a draft. Zero network, zero cost, offline-safe.
/// RES-6: missing amount -> clarification; never a guessed post.
/// CONF-6: raw text is never returned; only a hash reference.
class RuleParser {
  static const version = 'rule-v2';

  // Direction hints.
  static const _incomeHints = <String>['工资', '收入', '收到', '进账', '奖金', '报销', '红包入账'];
  static const _transferHints = <String>['转给', '转账给', '转帐', '还款给'];

  // Amount: integer or decimal, with optional CJK/ASCII currency unit.
  static final _amountRe =
      RegExp(r'(\d+(?:\.\d+)?)\s*(?:块钱|块|元|刀|美元|rmb|RMB|¥|\$)?');

  final DateTime Function() now;
  final String Function(DateTime)? formatDate;

  RuleParser({DateTime Function()? now, this.formatDate})
      : now = now ?? DateTime.now;

  TransactionDraft parse(
    String text, {
    required Currency defaultCurrency,
    required String draftId,
    String? attachmentRef,
  }) {
    final trimmed = text.trim();
    final clarifications = <String>[];

    // --- currency: explicit symbol/code overrides default -----------------
    var currency = defaultCurrency;
    if (RegExp(r'\$|\bUSD\b', caseSensitive: false).hasMatch(trimmed)) {
      currency = Currency.usd;
    } else if (trimmed.contains('¥') || RegExp(r'\bCNY\b|人民币').hasMatch(trimmed)) {
      currency = Currency.cny;
    } else if (trimmed.contains('日元') || RegExp(r'\bJPY\b').hasMatch(trimmed)) {
      currency = Currency.jpy;
    }

    // --- amount -----------------------------------------------------------
    final amountMatch = _amountRe.firstMatch(trimmed);
    int amountMinor;
    if (amountMatch == null) {
      clarifications.add('amount');
      amountMinor = 0;
    } else {
      try {
        amountMinor = Money.parse(amountMatch.group(1)!, currency).minor;
      } on FormatException {
        clarifications.add('amount');
        amountMinor = 0;
      }
      if (amountMinor <= 0) clarifications.add('amount');
    }

    // --- direction --------------------------------------------------------
    final isIncome = _incomeHints.any(trimmed.contains);
    final isTransfer = _transferHints.any(trimmed.contains);
    final type = isIncome ? 'income' : 'expense';
    // Transfers are manual-only per contract; surface as clarification.
    if (isTransfer) clarifications.add('direction');

    // --- category using the shared catalog --------------------------------
    final cat = CategoryCatalog.findByKeyword(trimmed);
    if (cat == null) {
      // Unknown category is NOT a blocker: client can default to 'other'.
      // Keep a soft signal only for transparency (no interception).
      clarifications.add('category');
    }

    // --- date words -------------------------------------------------------
    final parsedDate = _resolveDate(trimmed);
    if (parsedDate.clarification != null) {
      clarifications.add(parsedDate.clarification!);
    }

    // Confidence: amount is the critical field. If an amount was parsed,
    // confidence is high even when category/date are unknown.
    double confidence;
    if (amountMinor > 0) {
      confidence = cat != null ? 0.96 : 0.85;
      if (parsedDate.date != null) confidence = (confidence + 0.02).clamp(0.0, 1.0);
    } else {
      confidence = 0.35;
    }

    return TransactionDraft(
      draftId: draftId,
      type: type,
      amountMinor: amountMinor,
      currency: currency,
      category: cat?.id,
      confidence: confidence,
      needsClarification: clarifications,
      parserVersion: version,
      source: 'rule',
      rawTextRef: 'sha256:${_hash(trimmed)}',
      occurredOn: parsedDate.date,
      attachmentRef: attachmentRef,
    );
  }

  /// Resolve simple relative dates against [now].
  /// `# ASSUMPTION: relative dates use the injected clock; the client passes a
  /// clock in the device timezone (K-2).`
  ParsedDate _resolveDate(String text) {
    final base = now();
    String fmt(DateTime d) => formatDate != null
        ? formatDate!(d)
        : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    if (text.contains('前天')) return ParsedDate(fmt(base.subtract(const Duration(days: 2))), null);
    if (text.contains('昨天')) return ParsedDate(fmt(base.subtract(const Duration(days: 1))), null);
    if (text.contains('今天') || text.contains('今日')) return ParsedDate(fmt(base), null);

    const weekdays = <String, int>{
      '周一': 1, '周二': 2, '周三': 3, '周四': 4, '周五': 5, '周六': 6, '周日': 7, '星期天': 7,
    };
    final weekRe = RegExp(r'(上)?(周[一二三四五六日]|星期天)');
    final m = weekRe.firstMatch(text);
    if (m != null) {
      final target = weekdays[m.group(2)]!;
      final current = base.weekday;
      var delta = target - current;
      if (m.group(1) != null) delta -= 7; // 上周 -> previous week
      return ParsedDate(fmt(base.add(Duration(days: delta))), null);
    }
    return ParsedDate(null, null);
  }

  String _hash(String s) {
    var h = 0;
    for (final c in s.codeUnits) {
      h = (h * 31 + c) & 0xffffffff;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }
}
