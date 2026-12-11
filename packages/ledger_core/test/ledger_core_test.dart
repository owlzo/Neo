import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  group('Money', () {
    test('CNY 15 -> 1500 minor units', () {
      expect(Money.parse('15', Currency.cny).minor, 1500);
    });
    test('9.9 -> 990 (no floating point)', () {
      expect(Money.parse('9.9', Currency.cny).minor, 990);
    });
    test('JPY has exponent 0', () {
      expect(Currency.jpy.minorUnits, 0);
      expect(Money.parse('15', Currency.jpy).minor, 15);
    });
    test('KWD has exponent 3', () {
      expect(Currency.kwd.minorUnits, 3);
      expect(Money.parse('1.500', Currency.kwd).minor, 1500);
    });
    test('too many decimals rejected', () {
      expect(() => Money.parse('1.234', Currency.cny), throwsFormatException);
    });
  });

  group('RuleParser', () {
    final parser = RuleParser();
    test('吃饭15 -> expense food 1500, high confidence', () {
      final d = parser.parse('吃饭15',
          defaultCurrency: Currency.cny, draftId: 'draft-1');
      expect(d.type, 'expense');
      expect(d.amountMinor, 1500);
      expect(d.category, 'food');
      expect(d.confidence, greaterThanOrEqualTo(0.9));
      expect(d.needsClarification, isEmpty);
      expect(d.source, 'rule');
      expect(d.parserVersion, 'rule-v2');
      // CONTRACT: never a posted transaction.
      expect(d.toJson().containsKey('status'), isFalse);
    });

    test('咖啡9.9 -> expense coffee 990', () {
      final d = parser.parse('咖啡9.9',
          defaultCurrency: Currency.cny, draftId: 'draft-2');
      expect(d.amountMinor, 990);
      expect(d.category, 'coffee');
    });

    test('salary is income', () {
      final d = parser.parse('工资8000',
          defaultCurrency: Currency.cny, draftId: 'draft-3');
      expect(d.type, 'income');
      expect(d.amountMinor, 800000);
    });

    test('missing amount -> clarification, never a guessed post', () {
      final d = parser.parse('吃饭',
          defaultCurrency: Currency.cny, draftId: 'draft-4');
      expect(d.needsClarification, contains('amount'));
      expect(d.canConfirm, isFalse);
      expect(d.confidence, lessThan(0.9));
    });

    test('raw text never leaks into output', () {
      final d = parser.parse('吃饭15',
          defaultCurrency: Currency.cny, draftId: 'draft-5');
      expect(d.toJson().containsKey('raw_text'), isFalse);
      expect(d.rawTextRef, startsWith('sha256:'));
    });
  });

  group('RuleParser extended rules', () {
    final base = DateTime(2026, 6, 24);
    late RuleParser parser;
    setUp(() => parser = RuleParser(now: () => base));

    test('昨天打车32 resolves date and transport', () {
      final d = parser.parse('昨天打车32',
          defaultCurrency: Currency.cny, draftId: 'd-1');
      expect(d.amountMinor, 3200);
      expect(d.category, 'transport');
      expect(d.occurredOn, '2026-06-23');
      expect(d.confidence, greaterThanOrEqualTo(0.85));
      expect(d.canConfirm, isTrue);
    });

    test('咖啡9.9 no longer blocked by low confidence', () {
      final d = parser.parse('咖啡9.9',
          defaultCurrency: Currency.cny, draftId: 'd-2');
      expect(d.canConfirm, isTrue);
      expect(d.confidence, greaterThanOrEqualTo(0.85));
    });

    test('买东西30 is fully recognized (shopping keyword)', () {
      final d = parser.parse('买东西30',
          defaultCurrency: Currency.cny, draftId: 'd-3');
      expect(d.amountMinor, 3000);
      expect(d.category, 'shopping');
      expect(d.canConfirm, isTrue);
      expect(d.needsClarification, isEmpty);
    });

    test('no amount -> not confirmable', () {
      final d = parser.parse('买东西',
          defaultCurrency: Currency.cny, draftId: 'd-4');
      expect(d.canConfirm, isFalse);
      expect(d.needsClarification, contains('amount'));
    });

    test('attachment ref is carried on the draft', () {
      final d = parser.parse('吃饭20',
          defaultCurrency: Currency.cny,
          draftId: 'd-5',
          attachmentRef: 'local://photo/abc');
      expect(d.attachmentRef, 'local://photo/abc');
      expect(d.toJson()['attachment_ref'], 'local://photo/abc');
    });
  });

  group('CategoryCatalog', () {
    test('major and sub categories exist', () {
      expect(CategoryCatalog.majors().map((c) => c.id), contains('food'));
      expect(CategoryCatalog.subsOf('food').map((c) => c.id), contains('coffee'));
    });
    test('longest keyword wins (晚饭 before 饭)', () {
      expect(CategoryCatalog.findByKeyword('晚饭')?.id, 'food');
      expect(CategoryCatalog.findByKeyword('瑞幸')?.id, 'coffee');
    });
  });

  group('PostingService', () {
    final posting = PostingService();
    test('expense is balanced', () {
      final tx = posting.postExpense(
        id: 'tx1', amountMinor: 1500, currency: 'CNY',
        categoryId: 'food', assetAccountId: 'asset:wallet',
        occurredAt: '2026-06-24T10:00:00Z');
      expect(posting.isBalanced(tx), isTrue);
      expect(tx.entries.length, 2);
    });
    test('income is balanced', () {
      final tx = posting.postIncome(
        id: 'tx2', amountMinor: 800000, currency: 'CNY',
        categoryId: 'salary', assetAccountId: 'asset:bank',
        occurredAt: '2026-06-24T10:00:00Z');
      expect(posting.isBalanced(tx), isTrue);
    });
    test('transfer is balanced and distinct accounts', () {
      final tx = posting.postTransfer(
        id: 'tx3', amountMinor: 5000, currency: 'CNY',
        fromAccountId: 'asset:wallet', toAccountId: 'asset:bank',
        occurredAt: '2026-06-24T10:00:00Z');
      expect(posting.isBalanced(tx), isTrue);
      expect(() => posting.postTransfer(
        id: 'tx4', amountMinor: 100, currency: 'CNY',
        fromAccountId: 'a', toAccountId: 'a',
        occurredAt: '2026-06-24T10:00:00Z'), throwsA(isA<PostingException>()));
    });
    test('reversal balances and does not mutate original', () {
      final original = posting.postExpense(
        id: 'tx5', amountMinor: 990, currency: 'CNY',
        categoryId: 'coffee', assetAccountId: 'asset:wallet',
        occurredAt: '2026-06-24T10:00:00Z');
      final rev = posting.reverse(
        original: original, reversalId: 'tx6',
        occurredAt: '2026-06-24T12:00:00Z');
      expect(posting.isBalanced(rev), isTrue);
      expect(rev.reversesId, 'tx5');
      expect(original.entries.first.side, 'debit'); // unchanged
      expect(rev.entries.first.side, 'credit');
    });
    test('imbalanced entries are rejected by isBalanced', () {
      final bad = PostedTransaction(
        id: 'bad', type: 'expense', currency: 'CNY',
        occurredAt: '2026-06-24T10:00:00Z',
        entries: const [
          LedgerEntry(accountId: 'expense:x', side: 'debit', amountMinor: 100),
          LedgerEntry(accountId: 'asset:w', side: 'credit', amountMinor: 90),
        ]);
      expect(posting.isBalanced(bad), isFalse);
    });
    test('posted transaction cannot be edited in place', () {
      expect(() => posting.assertMutable('tx1'),
          throwsA(isA<ImmutableTransactionException>()));
    });
  });

  group('InMemoryOutbox', () {
    ChangeRecord rec({
      String changeId = 'c1',
      String device = 'dev1',
      int revision = 1,
      int amount = 1500,
    }) {
      return ChangeRecord(
        changeId: changeId,
        deviceId: device,
        revision: revision,
        schemaVersion: 1,
        entityType: 'transaction',
        entityId: 'tx1',
        payload: {'amount_minor': amount, 'currency': 'CNY'},
        occurredAt: '2026-06-24T10:00:00Z',
      );
    }

    test('same change_id twice -> one write, second is duplicate', () {
      final box = InMemoryOutbox();
      final first = box.apply([rec()]);
      final second = box.apply([rec()]);
      expect(first.accepted, ['c1']);
      expect(second.duplicates, ['c1']);
      expect(box.length, 1);
    });

    test('same change_id different payload -> conflict, no overwrite', () {
      final box = InMemoryOutbox();
      box.apply([rec(amount: 1500)]);
      final result = box.apply([rec(amount: 990, revision: 2)]);
      expect(result.conflicts, ['c1']);
      expect(result.accepted, isEmpty);
      expect(box.length, 1);
    });

    test('unknown payload fields are preserved (COMPAT-3)', () {
      final r = rec();
      r.payload['future_field'] = {'x': 1};
      final copy = ChangeRecord.fromJson(r.toJson());
      expect(copy.payload['future_field'], {'x': 1});
    });
  });
}
