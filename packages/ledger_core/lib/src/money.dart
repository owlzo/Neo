/// ISO 4217 currency metadata with the minor-unit exponent.
///
/// Amounts are stored as integer minor units; never as floating point.
/// COMPAT: adding a currency is additive; exponents must be release config.
class Currency {
  final String code;
  final int minorUnits;

  const Currency(this.code, this.minorUnits);

  static const cny = Currency('CNY', 2);
  static const usd = Currency('USD', 2);
  static const eur = Currency('EUR', 2);
  static const jpy = Currency('JPY', 0);
  static const kwd = Currency('KWD', 3);
  static const gbp = Currency('GBP', 2);
  static const hkd = Currency('HKD', 2);

  static const _all = <Currency>[cny, usd, eur, jpy, kwd, gbp, hkd];

  /// # ASSUMPTION: mainstream currencies are this fixed release-controlled set.
  /// Adding one is a release, not a runtime mutation (GOV-3, CONF-1).
  static Currency? fromCode(String code) {
    final upper = code.toUpperCase();
    for (final c in _all) {
      if (c.code == upper) return c;
    }
    return null;
  }

  @override
  String toString() => '$code(minorUnits=$minorUnits)';
}

/// An immutable amount in minor units.
class Money {
  final int minor;
  final Currency currency;

  const Money(this.minor, this.currency);

  /// Parse a decimal string into minor units without floating point.
  /// e.g. '9.9' + CNY -> 990, '15' + JPY -> 15, '1.500' + KWD -> 1500.
  static Money parse(String raw, Currency currency) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) throw const FormatException('empty amount');
    final neg = trimmed.startsWith('-');
    final body = neg ? trimmed.substring(1) : trimmed;
    final parts = body.split('.');
    if (parts.length > 2) throw FormatException('bad amount: $raw');
    final whole = int.tryParse(parts[0]);
    if (whole == null) throw FormatException('bad amount: $raw');
    var fraction = '';
    if (parts.length == 2) fraction = parts[1];
    if (fraction.length > currency.minorUnits) {
      throw FormatException('too many decimals for ${currency.code}: $raw');
    }
    fraction = fraction.padRight(currency.minorUnits, '0');
    final fracValue = fraction.isEmpty ? 0 : int.parse(fraction);
    final total = whole * _pow10(currency.minorUnits) + fracValue;
    return Money(neg ? -total : total, currency);
  }

  static int _pow10(int n) {
    var v = 1;
    for (var i = 0; i < n; i++) {
      v *= 10;
    }
    return v;
  }

  @override
  String toString() => '$minor ${currency.code}';
}
