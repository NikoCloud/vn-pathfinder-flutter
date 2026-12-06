import 'package:url_launcher/url_launcher.dart';

/// Opens a web page in the user's own browser. Only http and https: a link
/// from a forum post, a feed or a game's saved data could name any kind of
/// address (a file, a share, a Windows protocol), and those aren't opened.
Future<bool> launchWebUrl(String url) async {
  final uri = webUri(url);
  if (uri == null) return false;
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// [url] as a web address, or null if it isn't an http or https one.
Uri? webUri(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) return null;
  return uri;
}
