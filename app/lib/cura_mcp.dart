/// Curator as the user's own agent reaches it (Settings ▸ Cura ▸ Bring your own agent): Cura's
/// tools ([CuraMcp]) served over MCP's Streamable HTTP, on this computer only, at
/// `http://127.0.0.1:<port>/mcp`, to a client that gives the token (in the address, or as a bearer
/// token).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:score_engine/score_engine.dart';

import 'ai_usage.dart';
import 'app_settings.dart';
import 'cura_code.dart' show CuraCodeKinds;
import 'cura_host.dart';
import 'cura_skills.dart';
import 'remote_ai.dart';
import 'updater.dart' show appVersion;

/// Where the server stands, as Settings shows it: listening on [port]; or not, the port it wanted
/// being in use ([taken]) or for another [error] (the system's words); and the agents at work
/// lately ([CuraMcpServer.lately]), by the names they gave, the latest first.
typedef CuraMcpState = ({int? port, int? taken, String? error, List<String> agents});

/// The server, listening while the settings say so ([AppSettings.curaOwnAgent], AI shown), on
/// their port, for their token, and told again as they change, from when a window [attach]es its
/// projects (its tabs) until it lets go of them ([detach]). Made by main() alone: a test's window
/// opens no port.
class CuraMcpServer {
  CuraMcpServer(this.settings);

  final AppSettings settings;

  /// The projects a call reaches: the attached window's, none before.
  List<CuraMcpProject> Function()? _projects;

  late final mcp = CuraMcp(
    projects: () => _projects?.call() ?? const [],
    areas: AppCuraHost.projectAreas,
    sources: AppCuraHost.projectSources,
    code: CuraCodeKinds.project,
    skills: CuraSkills.project,
    version: appVersion,
    onUse: (use) => AiUsage.shared.called(use), // (the one main() set)
  );

  /// Where the server stands now, for Settings ▸ Cura.
  static final state = ValueNotifier<CuraMcpState>((port: null, taken: null, error: null, agents: const []));

  /// Its address as an agent is given it: the token in it (for clients without header config).
  static String address(int port, String token) => 'http://127.0.0.1:$port/mcp/$token';

  /// Its endpoint without the token in the URL, for clients sending `Authorization: Bearer <token>`.
  static String endpoint(int port) => 'http://127.0.0.1:$port/mcp';

  /// Claude Code's command adding Curator, for every folder, using `Authorization: Bearer` rather
  /// than putting the token in the URL path: an earlier address's entry taken out first, as
  /// `claude mcp add` refuses a name it has and can't replace one. One command a line: pasted,
  /// every shell runs the two one after the other (Command Prompt, PowerShell, bash, zsh), and
  /// the add even when the remove finds none (the first time), where `;` fails in Command Prompt,
  /// `&` in PowerShell (and runs the remove beside the add in PowerShell 7) and `&&` skips the add
  /// after the remove fails.
  static String claudeCode(int port, String token) =>
      'claude mcp remove -s user curator\nclaude mcp add -s user --transport http --header "Authorization: Bearer $token" curator ${endpoint(port)}';

  HttpServer? _server;
  ({int port, String token})? _serving;

  /// The sessions held, by Mcp-Session-Id, the latest used last (a request of its come or
  /// answered: [_heard]): past [mostSessions], the least lately used go, one with a call waiting
  /// or under way last.
  final _sessions = <String, CuraMcpSession>{};
  static const mostSessions = 32;

  /// Bytes a request may hold, and messages a batch.
  static const mostBytes = 8 << 20, mostInBatch = 100;

  /// Serves [projects] as the settings say, and goes on doing so as they change, until [detach].
  void attach(List<CuraMcpProject> Function() projects) {
    _projects = projects;
    settings.addListener(_changed);
    _changed();
  }

  /// Stops serving: the window has gone.
  void detach() {
    _projects = null;
    settings.removeListener(_changed);
    unawaited(_inTurn(_stop));
  }

  void _changed() => unawaited(_inTurn(_follow));

  /// [_follow] and [_stop], one after the other in the order asked: the last asked holds.
  Future<void> _turn = Future.value();

  Future<void> _inTurn(Future<void> Function() job) {
    final done = _turn.then((_) => job());
    _turn = done.then<void>((_) {}, onError: (Object _) {});
    return done;
  }

  /// Listening where the settings say: on, on their port, for their token; off while the user's
  /// own agent is off or AI is hidden. A port taken by something else is said, and tried again
  /// as the settings next change.
  Future<void> _follow() async {
    final wanted = settings.curaOwnAgent && !RemoteAi.hidden ? (port: settings.curaMcpPort, token: settings.curaMcpToken) : null;
    if (wanted == _serving && (wanted == null ? _failed == null : _server != null)) return;
    // Stopped to listen elsewhere or to try again, what was said (the port taken) is kept until the new try says:
    // taken away first, it would blink out as any setting changes.
    if (wanted?.port != _serving?.port || wanted == null) await _stop(quiet: wanted != null);
    if (wanted == null) return;
    // A new token: the sessions made with the old one go with it.
    if (wanted.token != _serving?.token) _endSessions();
    _serving = wanted;
    if (_server == null) {
      try {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, wanted.port);
        server.listen((r) => unawaited(_serve(r)), onError: (Object _) {});
        _server = server;
        _failed = null;
      } on SocketException catch (e) {
        _serving = null;
        _failed = (taken: _inUse(e) ? wanted.port : null, error: _inUse(e) ? null : e.osError?.message ?? e.message);
        _tell();
        return;
      }
    }
    _tell();
  }

  /// Whether [e] says the port is taken: by another program (EADDRINUSE: macOS 48, Linux 98,
  /// Windows 10048), or by this one (Attacca's link), which Dart's VM refuses itself.
  static bool _inUse(SocketException e) => switch (e.osError) {
        final os? => const {48, 98, 10048}.contains(os.errorCode) || os.errorCode == -1 && os.message.contains('shared'),
        null => false,
      };

  /// No longer listening, its sessions ended; [quiet], with nothing said of it: [_follow] is about
  /// to listen again, and says how that went.
  Future<void> _stop({bool quiet = false}) async {
    final server = _server;
    _server = null;
    _serving = null;
    _endSessions();
    if (server != null) await server.close(force: true);
    if (quiet) return;
    _failed = null;
    _tell();
  }

  /// Every session gone (a new address, the server stopping): what their calls do stopped, those
  /// waiting never made, so that nothing changes the project once the agent is cut off.
  void _endSessions() {
    for (final s in _sessions.values) {
      mcp.stop(s);
    }
    _sessions.clear();
  }

  /// Why it isn't listening as the settings say (the port taken, another failure), till it next
  /// tries: kept, so that what is told as a call ends (one under way as the port changed) doesn't
  /// take it away.
  ({int? taken, String? error})? _failed;

  /// How long an agent is said to be there after its session was last used (a request of its
  /// came or was answered), any while a call of its is under way: a client gone says nothing, and
  /// Claude Code never ends its session, so one held is no sign of one there.
  @visibleForTesting
  static var lately = const Duration(minutes: 5);

  /// When each session was last used, and the next time one said to be there is no longer.
  final _used = Expando<DateTime>();
  Timer? _fading;

  /// [session] used now, a request of its come or answered: said to be there, at once (a long
  /// call's agent, back after a while), and the latest used of those held, so the last to go. By
  /// its answer too: one whose long call has just ended would else be the least lately used, by
  /// when the call came, and the next session begun push it out.
  void _heard(CuraMcpSession session) {
    _used[session] = DateTime.now();
    if (identical(_sessions[session.id], session)) {
      _sessions.remove(session.id);
      _sessions[session.id] = session;
    }
    _tell();
  }

  void _tell() {
    final now = DateTime.now(), seen = <String>{}, agents = <String>[];
    DateTime? fades;
    for (final s in _sessions.values.toList().reversed) {
      final until = _used[s]?.add(lately);
      if (!s.busy && (until == null || !until.isAfter(now))) continue;
      if (!s.busy && (fades == null || until!.isBefore(fades))) fades = until;
      if (s.client case final name? when seen.add(name)) agents.add(name);
    }
    _fading?.cancel();
    _fading = fades == null ? null : Timer(fades.difference(now), _tell);
    state.value = (port: _server?.port, taken: _failed?.taken, error: _failed?.error, agents: agents);
  }

  // MARK: Requests

  Future<void> _serve(HttpRequest r) async {
    final out = r.response..headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    try {
      final serving = _serving;
      // Only from this computer, never a page's in a browser: a name the page's own server could
      // be reached by (DNS rebinding), or another site's page, is refused.
      if (serving == null || !_local(r.headers.host) || !_fromHere(r.headers.value('origin'))) {
        return _refuse(out, HttpStatus.forbidden, 'only from this computer');
      }
      // The token as a bearer's (/mcp), or in the address (/mcp/<token>).
      final path = r.uri.path.endsWith('/') && r.uri.path.length > 1 ? r.uri.path.substring(0, r.uri.path.length - 1) : r.uri.path;
      if (path == '/mcp') {
        final given = _bearer(r.headers.value(HttpHeaders.authorizationHeader));
        if (given == null || !_same(given, serving.token)) {
          out.headers.set(HttpHeaders.wwwAuthenticateHeader, 'Bearer');
          return _refuse(out, HttpStatus.unauthorized, 'the token is wrong: copy the address again from Settings ▸ Cura');
        }
      } else if (!path.startsWith('/mcp/') || !_same(path.substring(5), serving.token)) {
        return _refuse(out, HttpStatus.notFound, 'not found: copy the address again from Settings ▸ Cura');
      }
      switch (r.method) {
        case 'POST':
          return await _post(r, out);
        case 'DELETE':
          final id = r.headers.value('mcp-session-id');
          if (id == null) return _refuse(out, HttpStatus.badRequest, 'no Mcp-Session-Id');
          final gone = _sessions.remove(id);
          if (gone != null) mcp.stop(gone);
          _tell();
          return gone == null ? _refuse(out, HttpStatus.notFound, 'Session not found', code: -32001) : _status(out, HttpStatus.ok);
        default:
          // No stream of the server's own (GET): it asks the client nothing.
          out.headers.set(HttpHeaders.allowHeader, 'POST, DELETE');
          return _refuse(out, HttpStatus.methodNotAllowed, 'Method not allowed');
      }
    } on Object {
      try {
        out.statusCode = HttpStatus.internalServerError;
      } on Object {
        // (the headers went already)
      }
    } finally {
      await out.close().catchError((Object _) {});
    }
  }

  Future<void> _post(HttpRequest r, HttpResponse out) async {
    if (r.headers.contentType?.mimeType != 'application/json') {
      return _refuse(out, HttpStatus.unsupportedMediaType, 'Content-Type must be application/json');
    }
    final Uint8List? bytes;
    try {
      bytes = await _body(r).timeout(_bodyTimeout);
    } on TimeoutException {
      return _refuse(out, HttpStatus.requestTimeout, 'request timed out');
    }
    if (bytes == null) return _refuse(out, HttpStatus.requestEntityTooLarge, 'too large');
    final Object? body;
    try {
      body = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      return _json(out, CuraMcp.parseError, status: HttpStatus.badRequest);
    }
    final batch = body is List, messages = batch ? body : [body];
    // Batches (2025-03-26's only), as an SDK takes them: 100 messages at most.
    if (messages.isEmpty || messages.length > mostInBatch) return _refuse(out, HttpStatus.badRequest, 'a batch of 1 to $mostInBatch messages', code: -32600);
    final CuraMcpSession session;
    if (messages.any(CuraMcp.initializes)) {
      // A session begins with initialize, alone.
      if (messages.length != 1) return _refuse(out, HttpStatus.badRequest, 'initialize alone', code: -32600);
      session = mcp.session(_newId());
      _sessions[session.id] = session;
      // Past the most held, the least lately used goes: not one whose call waits or is under way, which is in use
      // however long ago its request came (all of them so, the first all the same). Only forgotten, its call answered
      // still.
      while (_sessions.length > mostSessions) {
        _sessions.remove(_sessions.entries.where((e) => !e.value.busy && e.value != session).firstOrNull?.key ?? _sessions.keys.first);
      }
      out.headers.set('Mcp-Session-Id', session.id);
    } else {
      // No session (a client of a later, sessionless protocol asking first: server/discover): a 400
      // of -32000, which tells it to begin with initialize, as it does.
      final id = r.headers.value('mcp-session-id');
      if (id == null) return _refuse(out, HttpStatus.badRequest, 'Bad Request: no Mcp-Session-Id: initialize first');
      final known = _sessions.remove(id);
      if (known == null) return _refuse(out, HttpStatus.notFound, 'Session not found', code: -32001); // (the client begins again)
      _sessions[id] = session = known; // the latest used last ([_heard] too, as it is answered)
      final version = r.headers.value('mcp-protocol-version');
      if (version != null && !CuraMcp.versions.contains(version)) {
        return _refuse(out, HttpStatus.badRequest, 'Bad Request: Unsupported protocol version: $version (supported versions: ${CuraMcp.versions.join(', ')})');
      }
    }
    _heard(session);
    // A call, where the client takes a stream, answered as one: see [_stream].
    if (!batch && body is Map && body['method'] == 'tools/call' && body.containsKey('id') && _streams(r)) return _stream(out, session, body);
    final answers = await mcp.handleAll(session, messages);
    _heard(session);
    if (answers.isEmpty) return _status(out, HttpStatus.accepted);
    return _json(out, batch ? answers : answers.single);
  }

  /// How often a call under way says it still is ([_stream]).
  static const beat = Duration(seconds: 20);

  /// [call] answered as a stream of its own (SSE): its first bytes at once, and every [beat] a
  /// comment, or where the client gave a progress token a progress notification, until its
  /// answer. A client that gives up on a call by its first byte or by silence (Claude Code: in a
  /// minute, in five) then waits for a long one (a macro aligning a long recording), which goes
  /// on all the same. One that has gone (it isn't a cancellation) is written to no more.
  Future<void> _stream(HttpResponse out, CuraMcpSession session, Map<Object?, Object?> call) async {
    // Unbuffered: a buffered response's flush keeps what was written until 8 KB or the end, the
    // beats with it.
    out
      ..statusCode = HttpStatus.ok
      ..bufferOutput = false
      ..headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8')
      ..headers.set('x-accel-buffering', 'no');
    var writing = Future<void>.value();
    // One write at a time: one while another is flushed would throw.
    void send(String text) => writing = writing.then((_) {
          out.write(text);
          return out.flush();
        }).catchError((Object _) {});
    String event(Object? message) => 'event: message\ndata: ${jsonEncode(message)}\n\n';
    final token = switch (call['params']) {
      {'_meta': {'progressToken': final Object token}} when token is String || token is num => token,
      _ => null,
    };
    var beats = 0;
    send(':\n\n');
    final still = Timer.periodic(beat, (_) {
      beats++;
      send(token == null
          ? ':\n\n'
          : event({
              'jsonrpc': '2.0',
              'method': 'notifications/progress',
              'params': {'progressToken': token, 'progress': beats},
            }));
    });
    try {
      final answer = await mcp.handle(session, call);
      _heard(session);
      send(event(answer));
    } finally {
      still.cancel();
      await writing;
    }
  }

  /// Whether [r]'s client takes a stream (SSE) as an answer, as an MCP client says it does.
  static bool _streams(HttpRequest r) => r.headers[HttpHeaders.acceptHeader]?.any((v) => v.contains('text/event-stream')) ?? false;

  /// How long a client may take to send a request body before timing out.
  static const _bodyTimeout = Duration(seconds: 30);

  /// [r]'s body, [mostBytes] at most; null past them, the rest read all the same and kept no more:
  /// a request left unread there has its connection closed by dart:io, before the answer saying it
  /// was too large is written.
  static Future<Uint8List?> _body(HttpRequest r) async {
    final bytes = BytesBuilder(copy: false);
    var over = false;
    await for (final chunk in r) {
      if (over) continue;
      if (bytes.length + chunk.length > mostBytes) {
        over = true;
        bytes.clear();
        continue;
      }
      bytes.add(chunk);
    }
    return over ? null : bytes.takeBytes();
  }

  static void _status(HttpResponse out, int status) => out.statusCode = status;

  /// [status], its body a JSON-RPC error of no id ([code], [message]), as SDKs send one.
  static void _refuse(HttpResponse out, int status, String message, {int code = -32000}) => _json(
        out,
        {
          'jsonrpc': '2.0',
          'id': null,
          'error': {'code': code, 'message': message},
        },
        status: status,
      );

  static void _json(HttpResponse out, Object? body, {int status = HttpStatus.ok}) {
    out
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
  }

  /// Whether [host] (the Host header's name; none, an HTTP/1.0 client's) is this computer's.
  static bool _local(String? host) => host == null || _here.contains(host.toLowerCase());
  static const _here = {'127.0.0.1', 'localhost', '::1', '[::1]'};

  /// Whether a request with [origin] may come: none (not a browser's page), or a page of this
  /// computer's; one that can't be read ("null": a sandboxed page's) may not.
  static bool _fromHere(String? origin) => origin == null || _here.contains((Uri.tryParse(origin)?.host ?? '').toLowerCase());

  /// The token of an Authorization header's Bearer.
  static String? _bearer(String? header) {
    final m = RegExp(r'^\s*Bearer\s+(\S+)\s*$', caseSensitive: false).firstMatch(header ?? '');
    return m?[1];
  }

  /// Whether [a] is [b], in a time that doesn't say how much of it was.
  static bool _same(String a, String b) {
    var differ = a.length ^ b.length;
    for (var i = 0; i < a.length; i++) {
      differ |= a.codeUnitAt(i) ^ b.codeUnitAt(i % math.max(1, b.length));
    }
    return differ == 0 && b.isNotEmpty;
  }

  static String _newId() {
    final random = math.Random.secure();
    return [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  }
}
