import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

Future<Uri> openGitHub(Uri url) async => Uri.parse(
  await FlutterWebAuth2.authenticate(
    url: url.toString(),
    callbackUrlScheme: 'genuineci',
  ),
);
