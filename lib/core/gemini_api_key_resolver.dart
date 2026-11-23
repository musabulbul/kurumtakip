/// API secrets are exclusively resolved by the server.
@Deprecated('Use AiProxyService')
class GeminiApiKeyResolver {
  static Future<String> resolve() async => '';
}
