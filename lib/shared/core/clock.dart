import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The current time, overridable in tests (resend countdowns).
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);
