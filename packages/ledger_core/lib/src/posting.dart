/// Double-entry posting service (K-1).
///
/// Invariants (FR-2.1/2.2, GOV-4):
///  - every posted transaction has balanced debit/credit entries
///  - amounts are integer minor units, positive per entry
///  - posted transactions are immutable; corrections use a reversing entry
///  - never report success on an imbalanced transaction
library;

/// A single ledger entry. `amountMinor` is always positive; `side` gives direction.
class LedgerEntry {
  final String accountId; // 'expense:food', 'asset:wallet', 'income:salary', ...
  final String side; // 'debit' | 'credit'
  final int amountMinor;

  const LedgerEntry({
    required this.accountId,
    required this.side,
    required this.amountMinor,
  });

  Map<String, dynamic> toJson() => {
        'account_id': accountId,
        'side': side,
        'amount_minor': amountMinor,
      };
}

/// A posted (immutable) transaction.
class PostedTransaction {
  final String id;
  final String type; // expense | income | transfer | reversal
  final List<LedgerEntry> entries;
  final String currency;
  final String occurredAt; // RFC 3339
  final String? note;
  final String? reversesId; // set on a reversal
  final String? attachmentRef;

  const PostedTransaction({
    required this.id,
    required this.type,
    required this.entries,
    required this.currency,
    required this.occurredAt,
    this.note,
    this.reversesId,
    this.attachmentRef,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'currency': currency,
        'occurred_at': occurredAt,
        'entries': entries.map((e) => e.toJson()).toList(),
        if (note != null) 'note': note,
        if (reversesId != null) 'reverses_id': reversesId,
        if (attachmentRef != null) 'attachment_ref': attachmentRef,
      };
}

class PostingException implements Exception {
  final String code;
  final String message;
  const PostingException(this.code, this.message);
  @override
  String toString() => '$code: $message';
}

/// Thrown when attempting to mutate a posted transaction.
class ImmutableTransactionException implements Exception {
  final String id;
  const ImmutableTransactionException(this.id);
  @override
  String toString() => 'TRANSACTION_IMMUTABLE: $id cannot be edited; use reversal';
}

/// Validates and builds balanced postings. Deterministic and dependency-free.
class PostingService {
  /// Build an expense post: debit expense account, credit asset account.
  PostedTransaction postExpense({
    required String id,
    required int amountMinor,
    required String currency,
    required String categoryId,
    required String assetAccountId,
    required String occurredAt,
    String? note,
    String? attachmentRef,
  }) {
    if (amountMinor <= 0) {
      throw const PostingException('INVALID_AMOUNT', 'amount must be positive');
    }
    return PostedTransaction(
      id: id,
      type: 'expense',
      currency: currency,
      occurredAt: occurredAt,
      note: note,
      attachmentRef: attachmentRef,
      entries: <LedgerEntry>[
        LedgerEntry(accountId: 'expense:$categoryId', side: 'debit', amountMinor: amountMinor),
        LedgerEntry(accountId: assetAccountId, side: 'credit', amountMinor: amountMinor),
      ],
    );
  }

  /// Build an income post: debit asset account, credit income account.
  PostedTransaction postIncome({
    required String id,
    required int amountMinor,
    required String currency,
    required String categoryId,
    required String assetAccountId,
    required String occurredAt,
    String? note,
    String? attachmentRef,
  }) {
    if (amountMinor <= 0) {
      throw const PostingException('INVALID_AMOUNT', 'amount must be positive');
    }
    return PostedTransaction(
      id: id,
      type: 'income',
      currency: currency,
      occurredAt: occurredAt,
      note: note,
      attachmentRef: attachmentRef,
      entries: <LedgerEntry>[
        LedgerEntry(accountId: assetAccountId, side: 'debit', amountMinor: amountMinor),
        LedgerEntry(accountId: 'income:$categoryId', side: 'credit', amountMinor: amountMinor),
      ],
    );
  }

  /// Build a transfer: debit target asset, credit source asset.
  PostedTransaction postTransfer({
    required String id,
    required int amountMinor,
    required String currency,
    required String fromAccountId,
    required String toAccountId,
    required String occurredAt,
    String? note,
  }) {
    if (amountMinor <= 0) {
      throw const PostingException('INVALID_AMOUNT', 'amount must be positive');
    }
    if (fromAccountId == toAccountId) {
      throw const PostingException('SAME_ACCOUNT', 'source and target must differ');
    }
    return PostedTransaction(
      id: id,
      type: 'transfer',
      currency: currency,
      occurredAt: occurredAt,
      note: note,
      entries: <LedgerEntry>[
        LedgerEntry(accountId: toAccountId, side: 'debit', amountMinor: amountMinor),
        LedgerEntry(accountId: fromAccountId, side: 'credit', amountMinor: amountMinor),
      ],
    );
  }

  /// Create a reversing transaction. The original is never mutated (FR-2.2).
  PostedTransaction reverse({
    required PostedTransaction original,
    required String reversalId,
    required String occurredAt,
  }) {
    final reversedEntries = original.entries
        .map(
          (e) => LedgerEntry(
            accountId: e.accountId,
            side: e.side == 'debit' ? 'credit' : 'debit',
            amountMinor: e.amountMinor,
          ),
        )
        .toList(growable: false);
    return PostedTransaction(
      id: reversalId,
      type: 'reversal',
      currency: original.currency,
      occurredAt: occurredAt,
      reversesId: original.id,
      note: original.note,
      entries: reversedEntries,
    );
  }

  /// Verify the fundamental invariant. Returns false instead of throwing so
  /// callers can fail closed (GOV-4) with their own error handling.
  bool isBalanced(PostedTransaction tx) {
    int debit = 0;
    int credit = 0;
    for (final e in tx.entries) {
      if (e.amountMinor <= 0) return false;
      if (e.side == 'debit') {
        debit += e.amountMinor;
      } else if (e.side == 'credit') {
        credit += e.amountMinor;
      } else {
        return false;
      }
    }
    return tx.entries.length >= 2 && debit == credit;
  }

  /// Guard used by stores: a posted transaction can never be edited in place.
  void assertMutable(String id) {
    throw ImmutableTransactionException(id);
  }
}
