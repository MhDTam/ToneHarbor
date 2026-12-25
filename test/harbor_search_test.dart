import 'package:flutter_test/flutter_test.dart';
import 'package:toneharbor/data/models/song_model.dart';
import 'package:toneharbor/features/desktop/harbor_search.dart';

SongModel _song(int id, String title, String artist, String album) => SongModel(
      id: id,
      title: title,
      artist: artist,
      album: album,
      data: 'C:/Music/$id.mp3',
      duration: 180000,
      dateAdded: id,
    );

void main() {
  final blueNight = _song(1, 'Blue Night', 'Sara', 'Quiet Hours');
  final morningLight = _song(2, 'Morning Light', 'Harbor', 'First Dawn');
  final songs = [blueNight, morningLight];

  group('matchesHarborSearch', () {
    test('matches words across title, artist, and album in any order', () {
      expect(matchesHarborSearch(blueNight, 'blue night sara'), isTrue);
      expect(matchesHarborSearch(blueNight, 'sara blue night'), isTrue);
      expect(matchesHarborSearch(blueNight, 'hours sara blue'), isTrue);
      expect(matchesHarborSearch(blueNight, 'quiet night'), isTrue);
    });

    test('ignores casing and extra whitespace between words', () {
      expect(matchesHarborSearch(blueNight, '  SARA   BLUE\t\tnight  '), isTrue);
      expect(matchesHarborSearch(blueNight, 'QUIET   hours'), isTrue);
    });

    test('requires every query word to match', () {
      expect(matchesHarborSearch(blueNight, 'sara harbor'), isFalse);
      expect(matchesHarborSearch(blueNight, 'blue dawn'), isFalse);
      expect(
        songs.where((s) => matchesHarborSearch(s, 'sara night')).map((s) => s.id),
        [1],
      );
    });

    test('empty or whitespace-only query matches every track', () {
      expect(
        songs.where((s) => matchesHarborSearch(s, '')).map((s) => s.id),
        [1, 2],
      );
      expect(
        songs.where((s) => matchesHarborSearch(s, '   \t\n  ')).map((s) => s.id),
        [1, 2],
      );
    });

    test('parseHarborSearchTerms and matchesHarborSearchTerms agree', () {
      final terms = parseHarborSearchTerms('  Dawn   HARBOR  ');
      expect(terms, ['dawn', 'harbor']);
      expect(matchesHarborSearchTerms(morningLight, terms), isTrue);
      expect(matchesHarborSearchTerms(blueNight, terms), isFalse);
      expect(parseHarborSearchTerms('   '), isEmpty);
    });
  });
}
