import 'models.dart';

Future<LocalBrowserControl> openLocalBrowser(
  LocalBrowserHandler handler, {
  Duration Function()? elapsed,
}) async => throw UnsupportedError(
  'The local configuration server requires a desktop app.',
);
