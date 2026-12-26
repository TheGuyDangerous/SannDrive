import 'package:flutter_test/flutter_test.dart';

Future<void> waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  var waited = Duration.zero;
  const step = Duration(milliseconds: 5);
  while (!condition()) {
    if (waited >= timeout) fail('condition not met within $timeout');
    await Future<void>.delayed(step);
    waited += step;
  }
}
