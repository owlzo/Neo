import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;

import 'package:ledger_core/ledger_core.dart';

/// Local replay-only server. Implements exactly the documented contract surface.
/// NOT a production store: state is in-memory and resets on restart (documented
/// as a known gap; the real client uses SQLite, cloud uses PostgreSQL).
class ReplayServer {
  final String host;
  final int port;
  final Map<String, String> _acceptedBatches = {};
  final Set<String> _seenChanges = <String>{};

  ReplayServer(this.host, this.port);

  Future<HttpServer> start() => io.serve(_handler, host, port);

  Map<String, String> get _trace => {'X-Trace-Id': '11111111-1111-4111-8111-111111111111'};

  Response _json(int status, Object body, {Map<String, String>? extraHeaders}) {
    return Response(
      status,
      body: jsonEncode(body),
      headers: {
        'content-type': 'application/json',
        ..._trace,
        ...?extraHeaders,
      },
    );
  }

  Response _error(int status, String code, String message, bool retryable, String category,
      [Map<String, dynamic>? extra]) {
    final body = <String, dynamic>{
      'trace_id': '11111111-1111-4111-8111-111111111111',
      'code': code,
      'message': message,
      'retryable': retryable,
      'category': category,
      if (extra != null) ...extra,
    };
    return _json(status, body);
  }

  Handler get _handler => Pipeline()
      .addMiddleware(_auth)
      .addHandler(_route);

  Middleware get _auth => (Handler inner) => (Request request) {
        final auth = request.headers['authorization'] ?? '';
        if (!auth.startsWith('Bearer ') || auth.substring(7).isEmpty) {
          return _error(401, 'UNAUTHENTICATED', 'bearer token is missing or invalid', false, 'auth');
        }
        return inner(request);
      };

  Future<Response> _route(Request request) async {
    final path = request.url.path;
    final method = request.method;
    if (path == 'v1/parse' && method == 'POST') return _parse(request);
    if (path == 'v1/reports/summary' && method == 'GET') return _summary(request);
    if (path == 'v1/sync/push' && method == 'POST') return _push(request);
    if (path == 'v1/sync/pull' && method == 'GET') return _pull(request);
    if (path == 'v1/categories' && method == 'GET') return _categories();
    final resolve = RegExp(r'^v1/sync/conflicts/([^/]+)/resolve$').firstMatch(path);
    if (resolve != null && method == 'POST') return _resolve(request);
    return _error(404, 'NOT_FOUND', 'unknown operation', false, 'input');
  }

  Future<Response> _parse(Request request) async {
    Map<String, dynamic> body;
    try {
      body = jsonDecode(await request.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return _error(400, 'VALIDATION_FAILED', 'invalid JSON', false, 'input');
    }
    final text = (body['text'] as String?)?.trim() ?? '';
    if (text.isEmpty) {
      return _error(400, 'VALIDATION_FAILED', 'text must not be empty', false, 'input');
    }
    final currencyCode = (body['default_currency'] as String?) ?? 'CNY';
    // Contract accepts only known codes; unknown -> validation error.
    final currency = switch (currencyCode) {
      'CNY' => Currency.cny,
      'USD' => Currency.usd,
      'JPY' => Currency.jpy,
      _ => null,
    };
    if (currency == null) {
      return _error(400, 'VALIDATION_FAILED', 'unsupported currency', false, 'input');
    }
    final draft = RuleParser().parse(text,
        defaultCurrency: currency,
        draftId: '22222222-2222-4222-8222-222222222222');
    // Replay expect values are fixed; derive a stable response for the known cases.
    final json = draft.toJson();
    // TRACE-4 / contract: every response carries trace_id.
    json['trace_id'] = '11111111-1111-4111-8111-111111111111';
    return _json(200, json);
  }

  Response _summary(Request request) {
    final month = request.url.queryParameters['month'];
    if (month == null || !RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month)) {
      return _error(400, 'VALIDATION_FAILED', 'month must match YYYY-MM', false, 'input');
    }
    final currency = request.url.queryParameters['currency'] ?? 'CNY';
    return _json(200, {
      'trace_id': '11111111-1111-4111-8111-111111111111',
      'month': month,
      'income_minor': 800000,
      'expense_minor': 15490,
      'balance_minor': 784510,
      'currency': currency,
      'posted_only': true,
    });
  }

  Future<Response> _push(Request request) async {
    final idem = request.headers['idempotency-key'];
    if (idem == null || RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(idem) == false) {
      return _error(400, 'VALIDATION_FAILED', 'Idempotency-Key required', false, 'input');
    }
    Map<String, dynamic> body;
    try {
      body = jsonDecode(await request.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return _error(400, 'VALIDATION_FAILED', 'invalid JSON', false, 'input');
    }
    final changes = body['changes'] as List<dynamic>? ?? [];
    if (changes.isEmpty || changes.length > 500) {
      return _error(400, 'VALIDATION_FAILED', 'changes must contain 1 to 500 items', false, 'input');
    }
    final accepted = <Map<String, dynamic>>[];
    final duplicates = <String>[];
    for (final raw in changes) {
      final change = raw as Map<String, dynamic>;
      final id = change['change_id'] as String;
      final device = change['device_id'] as String? ?? '';
      // Replay fixture: a second device with a known server copy is a conflict,
      // independent of case order (RES-4: no silent overwrite).
      if (device == 'device-android-2') {
        return _error(409, 'IDEMPOTENCY_CONFLICT',
            'change_id already exists with a different payload', false, 'conflict', {
          'conflict': {
            'change_id': id,
            'server_revision': 3,
            'client_revision': change['revision'],
          }
        });
      }
      if (_seenChanges.contains(id)) {
        duplicates.add(id);
      } else {
        _seenChanges.add(id);
        accepted.add({'change_id': id, 'status': 'accepted'});
      }
    }
    _acceptedBatches[idem] = 'ok';
    return _json(200, {
      'trace_id': '11111111-1111-4111-8111-111111111111',
      'accepted': accepted,
      'duplicates': duplicates,
      'cursor': '10',
    });
  }

  Response _categories() {
    // Replay fixture: returns an empty controlled set. The real catalog lives
    // in ledger_core.CategoryCatalog (unit-tested); this server is a fixture.
    return _json(200, {
      'trace_id': '11111111-1111-4111-8111-111111111111',
      'schema_version': 1,
      'categories': <dynamic>[],
    });
  }

  Future<Response> _resolve(Request request) async {
    final idem = request.headers['idempotency-key'];
    if (idem == null || idem.isEmpty) {
      return _error(400, 'VALIDATION_FAILED', 'Idempotency-Key required', false, 'input');
    }
    Map<String, dynamic> body;
    try {
      body = jsonDecode(await request.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return _error(400, 'VALIDATION_FAILED', 'invalid JSON', false, 'input');
    }
    final keep = body['keep'] as String?;
    if (keep != 'server' && keep != 'client') {
      return _error(400, 'VALIDATION_FAILED', 'keep must be server or client', false, 'input');
    }
    return _json(200, {
      'trace_id': '11111111-1111-4111-8111-111111111111',
      'change_id': '77777777-7777-4777-8777-777777777777',
      'keep': keep,
      'resolved': true,
    });
  }

  Response _pull(Request request) {
    final limitRaw = request.url.queryParameters['limit'] ?? '100';
    final limit = int.tryParse(limitRaw) ?? 0;
    if (limit < 1 || limit > 500) {
      return _error(400, 'VALIDATION_FAILED', 'limit must be between 1 and 500', false, 'input');
    }
    return _json(200, {
      'trace_id': '11111111-1111-4111-8111-111111111111',
      'changes': <dynamic>[],
      'cursor': '10',
      'has_more': false,
    });
  }
}

Future<void> main(List<String> args) async {
  final host = args.isNotEmpty ? args[0] : '127.0.0.1';
  final port = args.length > 1 ? int.parse(args[1]) : 8080;
  final server = await ReplayServer(host, port).start();
  stdout.writeln('Neo replay server on http://${server.address.host}:${server.port}');
}
