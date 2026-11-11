import 'package:http/http.dart' as http;

// Without a limit an unreachable server is waited for by the OS (about 75 s on
// iOS, 2 min on Android), and one that accepted the connection but never
// answers is waited for forever: the app sits on a spinner. Every Supabase
// request (auth, RPC, functions) that gets no response headers in [timeout]
// fails instead, so the screen can offer «Повторить».
class TimeoutHttpClient extends http.BaseClient {
  TimeoutHttpClient(
      {http.Client? inner, this.timeout = const Duration(seconds: 30)})
      : _inner = inner ?? http.Client();

  final http.Client _inner;
  final Duration timeout;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request).timeout(timeout);

  @override
  void close() => _inner.close();
}
