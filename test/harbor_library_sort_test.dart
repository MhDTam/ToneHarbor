import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toneharbor/data/models/song_model.dart';
import 'package:toneharbor/features/desktop/harbor_library_sort.dart';

SongModel song(int id, String title, String artist, String album, String file,
        int duration, int date) =>
    SongModel(
        id: id,
        title: title,
        artist: artist,
        album: album,
        data: file,
        duration: duration,
        dateAdded: date);

void main() {
  final songs = [
    song(1, 'Beta', 'Alpha', 'Second', r'C:\Z\b.wav', 30, 20),
    song(2, 'alpha', 'Zulu', 'First', r'C:\A\z.mp3', 10, 40),
    song(3, 'Gamma', 'Beta', 'Third', r'C:\B\a.flac', 20, 30),
  ];
  test('sort choices use the corresponding metadata and both directions', () {
    final orders = {
      HarborSort.title: [2, 1, 3],
      HarborSort.artist: [1, 3, 2],
      HarborSort.album: [2, 1, 3],
      HarborSort.duration: [2, 3, 1],
      HarborSort.dateAdded: [1, 3, 2],
      HarborSort.fileType: [3, 2, 1],
      HarborSort.fileName: [3, 1, 2],
      HarborSort.folder: [2, 3, 1],
    };
    for (final entry in orders.entries) {
      expect(
          sortHarborSongs(
                  songs, HarborSortSettings(mode: entry.key, ascending: true))
              .map((s) => s.id),
          entry.value,
          reason: '${entry.key}');
      expect(
          sortHarborSongs(
                  songs, HarborSortSettings(mode: entry.key, ascending: false))
              .map((s) => s.id),
          entry.value.reversed,
          reason: '${entry.key}');
    }
    expect(songs.first.id, 1);
  });
  test(
      'recent sorting leaves unplayed tracks after played tracks in either direction',
      () {
    expect(
        sortHarborSongs(
            songs,
            const HarborSortSettings(
                mode: HarborSort.recentlyPlayed, ascending: true),
            recentIds: [3, 1]).map((s) => s.id),
        [3, 1, 2]);
    expect(
        sortHarborSongs(
            songs, const HarborSortSettings(mode: HarborSort.recentlyPlayed),
            recentIds: [3, 1]).map((s) => s.id),
        [1, 3, 2]);
  });
  test('sort choice and direction survive a fresh notifier', () async {
    SharedPreferences.setMockInitialValues({});
    final first = HarborSortNotifier();
    await first.set(HarborSort.album, false);
    first.dispose();
    final next = HarborSortNotifier();
    await Future<void>.delayed(Duration.zero);
    expect(next.state.mode, HarborSort.album);
    expect(next.state.ascending, isFalse);
    next.dispose();
  });

  group('compareNatural', () {
    test('compares embedded digit groups numerically', () {
      final values = ['Track 10', 'Track 2', 'Track 1', 'Track 20', 'Track 3'];
      values.sort(compareNatural);
      expect(values, ['Track 1', 'Track 2', 'Track 3', 'Track 10', 'Track 20']);
    });

    test('handles multiple numeric groups and leading zeros deterministically',
        () {
      final values = [
        'Disc 2 Track 10',
        'Disc 1 Track 2',
        'Disc 10 Track 1',
        'Disc 2 Track 2',
        'Disc 1 Track 02',
        'Disc 1 Track 10',
      ];
      values.sort(compareNatural);
      expect(values, [
        'Disc 1 Track 2',
        'Disc 1 Track 02',
        'Disc 1 Track 10',
        'Disc 2 Track 2',
        'Disc 2 Track 10',
        'Disc 10 Track 1',
      ]);
    });

    test('keeps standard order for strings without digits', () {
      final values = ['Gamma', 'Alpha', 'Beta', 'Alphaa', ''];
      final natural = List<String>.of(values)..sort(compareNatural);
      final standard = List<String>.of(values)..sort();
      expect(natural, standard);
    });

    test('compares arbitrarily long digit sequences without throwing', () {
      const a = 'Track 9999999999999999999999999999999999999998';
      const b = 'Track 9999999999999999999999999999999999999999';
      const c = 'Track 10000000000000000000000000000000000000000';
      const d = 'Track 00000000000000000000000000000000000000001';

      expect(compareNatural(d, a), lessThan(0));
      expect(compareNatural(a, b), lessThan(0));
      expect(compareNatural(b, c), lessThan(0));
      expect(compareNatural(c, b), greaterThan(0));
      expect(compareNatural(b, b), 0);
    });

    test('defines a strict total order on tricky combinations', () {
      const samples = [
        '',
        '0',
        '00',
        '1',
        '01',
        '001',
        '01a',
        '1a',
        '1b',
        '01b',
        '2',
        '10',
        'a',
        'a0',
        'a00',
        'a1',
        'a01',
        'a2',
        'a10',
      ];
      for (final x in samples) {
        expect(compareNatural(x, x), 0);
        for (final y in samples) {
          final xy = compareNatural(x, y);
          final yx = compareNatural(y, x);
          expect(xy.sign, -yx.sign, reason: '$x vs $y');
          if (xy == 0) {
            expect(x, y);
          }
          for (final z in samples) {
            if (xy < 0 && compareNatural(y, z) < 0) {
              expect(compareNatural(x, z), lessThan(0),
                  reason: '$x < $y < $z');
            }
          }
        }
      }
    });
  });

  test('text sort modes order numbers naturally in both directions', () {
    final numbered = [
      song(10, 'Track 10', 'Artist 10', 'Album 10',
          r'C:\Folder 10\file 10.mp10', 10, 10),
      song(2, 'Track 2', 'Artist 2', 'Album 2', r'C:\Folder 2\file 2.mp2', 10,
          10),
      song(1, 'Track 1', 'Artist 1', 'Album 1', r'C:\Folder 1\file 1.mp1', 10,
          10),
    ];
    const textModes = [
      HarborSort.title,
      HarborSort.artist,
      HarborSort.album,
      HarborSort.fileType,
      HarborSort.fileName,
      HarborSort.folder,
    ];
    for (final mode in textModes) {
      expect(
        sortHarborSongs(
          numbered,
          HarborSortSettings(mode: mode, ascending: true),
        ).map((s) => s.id),
        [1, 2, 10],
        reason: '$mode ascending',
      );
      expect(
        sortHarborSongs(
          numbered,
          HarborSortSettings(mode: mode, ascending: false),
        ).map((s) => s.id),
        [10, 2, 1],
        reason: '$mode descending',
      );
    }

    // Tie-breaking by title also uses natural order.
    expect(
      sortHarborSongs(
        numbered,
        const HarborSortSettings(mode: HarborSort.duration, ascending: true),
      ).map((s) => s.id),
      [1, 2, 10],
    );
  });

  test('sortHarborGroupKeys respects mode, direction, and recent order', () {
    final groups = {
      'Album 10': [song(1, 'A', 'X', 'Album 10', 'a.mp3', 100, 100)],
      'Album 2': [song(2, 'B', 'Y', 'Album 2', 'b.mp3', 500, 300)],
      'Album 1': [song(3, 'C', 'Z', 'Album 1', 'c.mp3', 200, 200)],
    };
    expect(
      sortHarborGroupKeys(
        groups,
        const HarborSortSettings(mode: HarborSort.album, ascending: true),
      ),
      ['Album 1', 'Album 2', 'Album 10'],
    );
    expect(
      sortHarborGroupKeys(
        groups,
        const HarborSortSettings(mode: HarborSort.album, ascending: false),
      ),
      ['Album 10', 'Album 2', 'Album 1'],
    );
    expect(
      sortHarborGroupKeys(
        groups,
        const HarborSortSettings(mode: HarborSort.dateAdded, ascending: false),
      ),
      ['Album 2', 'Album 1', 'Album 10'],
    );
    expect(
      sortHarborGroupKeys(
        groups,
        const HarborSortSettings(mode: HarborSort.duration, ascending: false),
      ),
      ['Album 2', 'Album 1', 'Album 10'],
    );
    expect(
      sortHarborGroupKeys(
        groups,
        const HarborSortSettings(
            mode: HarborSort.recentlyPlayed, ascending: true),
        recentIds: [3, 1],
      ),
      ['Album 1', 'Album 10', 'Album 2'],
    );
  });
}
