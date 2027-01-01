class BillingException implements Exception {
  const BillingException(this.code);

  final String code;

  @override
  String toString() => code;
}

const cardTermsVersion = 'ci-jpy1-tax-included-monthly-v1';

Uri? billingRedirect(String action, Map<String, dynamic> body) {
  if (action == 'setupCard' && body['registered'] == true) return null;
  final url = body['url'];
  final uri = url is String ? Uri.tryParse(url) : null;
  final portal = action == 'portal';
  final host = portal ? 'billing.stripe.com' : 'checkout.stripe.com';
  final path = uri?.path ?? '';
  final hasSessionPath = portal
      ? path.startsWith('/p/session/') && path.length > '/p/session/'.length
      : RegExp(r'^/[cg]/pay/[^/]').hasMatch(path);
  final hasPortalQuerySession =
      portal &&
      path == '/p/session' &&
      (uri?.queryParameters['secret']?.trim().isNotEmpty ?? false);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != host ||
      uri.userInfo.isNotEmpty ||
      uri.port != 443 ||
      (!hasSessionPath && !hasPortalQuerySession)) {
    throw const BillingException('invalid_redirect');
  }
  return uri;
}
