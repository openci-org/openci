class FunctionResponse {
  const FunctionResponse(this.statusCode, this.body);
  final int statusCode;
  final Map<String, dynamic>? body;
  bool get isSuccessful => statusCode >= 200 && statusCode < 300;
}
