/// Keeps the download browser on the file host (#47). Most hosts' Download
/// button also fires an ad, in a new tab or in place of the page. The browser
/// opens those out of sight ([stayOn]); a jump that gets past that is sent
/// back to the last host page.
/// The forums' own pages (a masked link, say) pass you on to whatever host
/// they lead to. Kept free of the browser so it can be tested on its own.
class RedirectGuard {
  String _home = '';
  String _lastGood = '';
  final _returns = <DateTime>[];

  /// The page last stopped, for "Go there anyway". Null when nothing was.
  String? blocked;

  /// A new start: [address] is the page the Get sheet opened.
  void reset(String address) {
    _home = siteOf(address);
    _lastGood = address;
    _returns.clear();
    blocked = null;
  }

  /// Called with each page the browser shows. Returns the address to go back
  /// to when [url] is a jump away from the host, otherwise null.
  String? onUrl(String url, {DateTime? now}) {
    final site = siteOf(url);
    if (site.isEmpty) return null; // about:blank and the like
    if (_home.isEmpty || site == _home || isForumSite(_home) || isForumSite(site)) {
      _home = site;
      _lastGood = url;
      blocked = null;
      return null;
    }
    blocked = url;
    // A page that sends you away every time it loads would loop: after three
    // returns in ten seconds, stop and leave it to the person.
    final t = now ?? DateTime.now();
    _returns.removeWhere((r) => t.difference(r) > const Duration(seconds: 10));
    if (_returns.length >= 3) return null;
    _returns.add(t);
    return _lastGood;
  }

  /// The sites the browser itself keeps to: the host and the forums. Empty
  /// (anywhere) while the forums are the home, since their pages pass you on.
  List<String> get stayOn =>
      _home.isEmpty || isForumSite(_home) ? const [] : [_home, ...forumSites];

  /// The browser kept itself from going to [url] and opened it out of sight.
  void stopped(String url) => blocked = url;

  /// "Go there anyway": [url]'s site becomes the one to stay on.
  void allow(String url) {
    _home = siteOf(url);
    _lastGood = url;
    _returns.clear();
    blocked = null;
  }
}

/// The site an address belongs to, without subdomains: "dl3.example.com" and
/// "www.example.com" are both "example.com"; "files.example.co.uk" is
/// "example.co.uk". Empty for anything that isn't a web page.
String siteOf(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return '';
  final host = uri.host.toLowerCase();
  if (host.isEmpty || RegExp(r'^[\d.]+$').hasMatch(host) || host.contains(':')) return host;
  final labels = host.split('.');
  if (labels.length <= 2) return host;
  final second = labels[labels.length - 2];
  final countryPair = labels.last.length == 2 && const {'co', 'com', 'net', 'org', 'ac', 'gov', 'edu'}.contains(second);
  return labels.sublist(labels.length - (countryPair ? 3 : 2)).join('.');
}

/// The forums whose pages hand you on to a file host.
const forumSites = ['f95zone.to', 'lewdcorner.com', 'azkoselscorner.com'];

bool isForumSite(String site) => forumSites.contains(site);

/// A forum link read as the site serves it: Azkosel's Corner's RSS posts its
/// thread links over http, while the site, the saved logins and the browser
/// all speak https. Anything else passes through unchanged.
String forumUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'http' || !isForumSite(siteOf(url))) return url;
  return uri.replace(scheme: 'https').toString();
}

/// A forum page the app may open in its signed-in browser, on one of the
/// forums. An http link counts too, but open what [forumUrl] makes of it,
/// never the link itself. Links saved in a game's data are checked with this first, since
/// that data can come from anywhere.
bool isForumUrl(String url) => Uri.tryParse(forumUrl(url))?.scheme == 'https' && isForumSite(siteOf(url));

/// Mega's site saves files from inside the page, so the browser never reports
/// them as downloads; the download folder is watched instead.
bool isMegaSite(String site) => site == 'mega.nz' || site == 'mega.io' || site == 'mega.co.nz';
