import '../../data/models/song_model.dart';

final _whitespace = RegExp(r'\s+');

/// Splits [query] into lower-cased search terms, ignoring leading, trailing,
/// and repeated whitespace.
List<String> parseHarborSearchTerms(String query) {
  final trimmed = query.trim().toLowerCase();
  if (trimmed.isEmpty) return const [];
  return trimmed.split(_whitespace);
}

/// Returns whether [song] matches every word in [query] across its title,
/// artist, or album, regardless of word order, casing, or extra spaces.
bool matchesHarborSearch(SongModel song, String query) {
  final terms = parseHarborSearchTerms(query);
  if (terms.isEmpty) return true;
  return matchesHarborSearchTerms(song, terms);
}

/// Matches [song] against pre-parsed lower-cased [terms] so filtering a large
/// library splits the query only once.
bool matchesHarborSearchTerms(SongModel song, List<String> terms) {
  if (terms.isEmpty) return true;
  final title = song.title.toLowerCase();
  final artist = song.artist.toLowerCase();
  final album = song.album.toLowerCase();
  for (final term in terms) {
    if (!title.contains(term) &&
        !artist.contains(term) &&
        !album.contains(term)) {
      return false;
    }
  }
  return true;
}
