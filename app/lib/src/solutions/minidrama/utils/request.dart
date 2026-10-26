import 'package:logger/logger.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final logger = Logger();

// Error codes raised by the backend functions
const ERROR_INSUFFICIENT_COINS = 'INSUFFICIENT_COINS';

class Request {
  // Calls a Postgres function exposed by Supabase and returns its JSON result.
  static Future<dynamic> rpc(String function,
      [Map<String, dynamic>? params]) async {
    try {
      final result =
          await Supabase.instance.client.rpc(function, params: params);
      logger.d('rpc $function success');
      return result;
    } on PostgrestException catch (e) {
      logger.d('rpc $function failed: ${e.message}');
      rethrow;
    }
  }

  static bool isInsufficientCoins(Object error) {
    return error is PostgrestException &&
        error.message.contains(ERROR_INSUFFICIENT_COINS);
  }
}
