import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path/path.dart' as p;
import '../../data/models/song_model.dart';

enum HarborSort {
  dateAdded,
  title,
  artist,
  album,
  duration,
  fileType,
  fileName,
  folder,
  recentlyPlayed
}

extension HarborSortLabel on HarborSort {
  String get label => switch (this) {
        HarborSort.dateAdded => 'Date added',
        HarborSort.title => 'Title',
        HarborSort.artist => 'Artist',
        HarborSort.album => 'Album',
        HarborSort.duration => 'Duration',
        HarborSort.fileType => 'File type',
        HarborSort.fileName => 'File name',
        HarborSort.folder => 'Folder',
        HarborSort.recentlyPlayed => 'Recently played',
      };
  bool get defaultAscending =>
      this != HarborSort.dateAdded && this != HarborSort.duration;
}

class HarborSortSettings {
  final HarborSort mode;
  final bool ascending;
  const HarborSortSettings(
      {this.mode = HarborSort.dateAdded, this.ascending = false});
}

class HarborSortNotifier extends StateNotifier<HarborSortSettings> {
  bool _changed = false;
  HarborSortNotifier() : super(const HarborSortSettings()) {
    _load();
  }
  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final name = prefs.getString('harbor_library_sort');
    if (!mounted || _changed) return;
    final mode = HarborSort.values.where((s) => s.name == name).firstOrNull ??
        HarborSort.dateAdded;
    state = HarborSortSettings(
        mode: mode,
        ascending:
            prefs.getBool('harbor_sort_ascending') ?? mode.defaultAscending);
  }

  Future<void> set(HarborSort mode, bool ascending) async {
    _changed = true;
    state = HarborSortSettings(mode: mode, ascending: ascending);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('harbor_library_sort', mode.name);
    await prefs.setBool('harbor_sort_ascending', ascending);
  }
}

final harborLibrarySortProvider =
    StateNotifierProvider<HarborSortNotifier, HarborSortSettings>(
        (_) => HarborSortNotifier());

bool _isDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;

int compareNatural(String a, String b) {
  var i = 0;
  var j = 0;
  var leadingZeroTieBreaker = 0;

  while (i < a.length && j < b.length) {
    final ca = a.codeUnitAt(i);
    final cb = b.codeUnitAt(j);
    if (_isDigit(ca) && _isDigit(cb)) {
      final aStart = i;
      while (i < a.length && _isDigit(a.codeUnitAt(i))) {
        i++;
      }
      final bStart = j;
      while (j < b.length && _isDigit(b.codeUnitAt(j))) {
        j++;
      }

      var aNonZero = aStart;
      while (aNonZero < i && a.codeUnitAt(aNonZero) == 0x30) {
        aNonZero++;
      }
      var bNonZero = bStart;
      while (bNonZero < j && b.codeUnitAt(bNonZero) == 0x30) {
        bNonZero++;
      }

      final aLen = i - aNonZero;
      final bLen = j - bNonZero;
      if (aLen != bLen) return aLen.compareTo(bLen);

      for (var k = 0; k < aLen; k++) {
        final diff =
            a.codeUnitAt(aNonZero + k).compareTo(b.codeUnitAt(bNonZero + k));
        if (diff != 0) return diff;
      }

      if (leadingZeroTieBreaker == 0) {
        leadingZeroTieBreaker = (i - aStart).compareTo(j - bStart);
      }
    } else {
      if (ca != cb) return ca.compareTo(cb);
      i++;
      j++;
    }
  }

  if (i < a.length) return 1;
  if (j < b.length) return -1;
  return leadingZeroTieBreaker;
}

List<SongModel> sortHarborSongs(
    List<SongModel> songs, HarborSortSettings settings,
    {List<int> recentIds = const []}) {
  final recent = {for (var i = 0; i < recentIds.length; i++) recentIds[i]: i};
  final text = <int, String>{};
  for (final song in songs) {
    text[song.id] = (switch (settings.mode) {
      HarborSort.title => song.title,
      HarborSort.artist => song.artist,
      HarborSort.album => song.album,
      HarborSort.fileType => p.extension(song.data),
      HarborSort.fileName => p.basename(song.data),
      HarborSort.folder => p.dirname(song.data),
      _ => song.title,
    })
        .toLowerCase();
  }
  final result = List<SongModel>.of(songs);
  result.sort((a, b) {
    if (settings.mode == HarborSort.recentlyPlayed &&
        recent.containsKey(a.id) != recent.containsKey(b.id)) {
      return recent.containsKey(a.id) ? -1 : 1;
    }
    var comparison = switch (settings.mode) {
      HarborSort.dateAdded => a.dateAdded.compareTo(b.dateAdded),
      HarborSort.duration => a.duration.compareTo(b.duration),
      HarborSort.recentlyPlayed =>
        (recent[a.id] ?? 0x7fffffff).compareTo(recent[b.id] ?? 0x7fffffff),
      _ => compareNatural(text[a.id]!, text[b.id]!),
    };
    if (!settings.ascending) comparison = -comparison;
    if (comparison != 0) return comparison;
    final titleComparison =
        compareNatural(a.title.toLowerCase(), b.title.toLowerCase());
    return titleComparison != 0 ? titleComparison : a.id.compareTo(b.id);
  });
  return result;
}

/// Orders Albums/Artists group keys using the active [HarborSortSettings].
List<String> sortHarborGroupKeys(
  Map<String, List<SongModel>> groups,
  HarborSortSettings settings, {
  List<int> recentIds = const [],
}) {
  final recent = {for (var i = 0; i < recentIds.length; i++) recentIds[i]: i};
  final latestDate = <String, int>{};
  final totalDuration = <String, int>{};
  final earliestRecent = <String, int>{};
  for (final entry in groups.entries) {
    var maxDate = 0;
    var sumDur = 0;
    int? minRecent;
    for (final song in entry.value) {
      if (song.dateAdded > maxDate) maxDate = song.dateAdded;
      sumDur += song.duration;
      final idx = recent[song.id];
      if (idx != null && (minRecent == null || idx < minRecent)) {
        minRecent = idx;
      }
    }
    latestDate[entry.key] = maxDate;
    totalDuration[entry.key] = sumDur;
    if (minRecent != null) earliestRecent[entry.key] = minRecent;
  }

  final keys = groups.keys.toList();
  keys.sort((a, b) {
    if (settings.mode == HarborSort.recentlyPlayed &&
        earliestRecent.containsKey(a) != earliestRecent.containsKey(b)) {
      return earliestRecent.containsKey(a) ? -1 : 1;
    }
    var comparison = switch (settings.mode) {
      HarborSort.dateAdded => latestDate[a]!.compareTo(latestDate[b]!),
      HarborSort.duration => totalDuration[a]!.compareTo(totalDuration[b]!),
      HarborSort.recentlyPlayed => (earliestRecent[a] ?? 0x7fffffff)
          .compareTo(earliestRecent[b] ?? 0x7fffffff),
      _ => compareNatural(a.toLowerCase(), b.toLowerCase()),
    };
    if (!settings.ascending) comparison = -comparison;
    if (comparison != 0) return comparison;
    return compareNatural(a.toLowerCase(), b.toLowerCase());
  });
  return keys;
}
