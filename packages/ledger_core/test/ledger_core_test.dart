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
      expect(d.parserVersion, 'rule-v1');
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

    test('unknown input -> clarification, never a guessed post', () {
      final d = parser.parse('买东西',
          defaultCurrency: Currency.cny, draftId: 'draft-4');
      expect(d.needsClarification, contains('amount'));
      expect(d.needsClarification, contains('category'));
      expect(d.confidence, lessThan(0.9));
    });

    test('raw text never leaks into output', () {
      final d = parser.parse('吃饭15',
          defaultCurrency: Currency.cny, draftId: 'draft-5');
      expect(d.toJson().containsKey('raw_text'), isFalse);
      expect(d.rawTextRef, startsWith('sha256:'));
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
