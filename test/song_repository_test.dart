import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:toneharbor/core/utils/platform_utils.dart';
import 'package:toneharbor/data/models/cached_song.dart';
import 'package:toneharbor/data/models/song_model.dart';
import 'package:toneharbor/data/repositories/song_repository.dart';

void main() {
  group('buildSongFromScannedFile', () {
    final sep = Platform.pathSeparator;
    final samplePath = ['Music', 'Quiet', 'track.mp3'].join(sep);

    test('keeps cached dateAddedSeconds and refreshes tags when a file changes',
        () {
      const originalDateAdded = 1700000000;
      const originalModifiedMs = 1700000000000;
      const updatedModifiedMs = 1750000000000;

      final existing = CachedSong()
        ..id = 42
        ..path = samplePath
        ..title = 'Old Title'
        ..artist = 'Old Artist'
        ..album = 'Quiet'
        ..durationMs = 120000
        ..dateAddedSeconds = originalDateAdded
        ..lastModifiedMs = originalModifiedMs;

      final cacheMap = {normalizePath(samplePath): existing};
      final updates = <CachedSong>[];

      final song = buildSongFromScannedFile(
        file: File(samplePath),
        lastModifiedMs: updatedModifiedMs,
        cacheMap: cacheMap,
        metadata: {
          samplePath: [samplePath, 'New Title', 'New Artist', 185000, true],
        },
        newOrUpdatedCache: updates,
      );

      expect(song.dateAdded, originalDateAdded);
      expect(song.title, 'New Title');
      expect(song.artist, 'New Artist');
      expect(song.duration, 185000);
      expect(song.album, 'Quiet');

      expect(updates, hasLength(1));
      final updatedCache = updates.single;
      expect(updatedCache.id, 42);
      expect(updatedCache.dateAddedSeconds, originalDateAdded);
      expect(updatedCache.lastModifiedMs, updatedModifiedMs);
      expect(updatedCache.title, 'New Title');
      expect(updatedCache.artist, 'New Artist');
      expect(updatedCache.durationMs, 185000);

      // A subsequent scan with the new timestamp hits the cache and keeps the
      // original dateAddedSeconds.
      final secondUpdates = <CachedSong>[];
      final cachedHit = buildSongFromScannedFile(
        file: File(samplePath),
        lastModifiedMs: updatedModifiedMs,
        cacheMap: {normalizePath(samplePath): updatedCache},
        metadata: const {},
        newOrUpdatedCache: secondUpdates,
      );

      expect(secondUpdates, isEmpty);
      expect(cachedHit.dateAdded, originalDateAdded);
      expect(cachedHit.title, 'New Title');
      expect(cachedHit.artist, 'New Artist');
      expect(cachedHit.duration, 185000);
    });

    test('uses file modified time as dateAdded for new uncached files', () {
      const modifiedMs = 1750000500999;
      final updates = <CachedSong>[];

      final song = buildSongFromScannedFile(
        file: File(samplePath),
        lastModifiedMs: modifiedMs,
        cacheMap: const {},
        metadata: {
          samplePath: [samplePath, 'Fresh Track', 'Harbor', 210000, true],
        },
        newOrUpdatedCache: updates,
      );

      expect(song.dateAdded, modifiedMs ~/ 1000);
      expect(song.title, 'Fresh Track');
      expect(song.artist, 'Harbor');
      expect(song.duration, 210000);

      expect(updates, hasLength(1));
      expect(updates.single.id, Isar.autoIncrement);
      expect(updates.single.dateAddedSeconds, modifiedMs ~/ 1000);
      expect(updates.single.lastModifiedMs, modifiedMs);
    });

    test('reuses cached entry without writing updates when file is unchanged',
        () {
      const originalDateAdded = 1690000000;
      const modifiedMs = 1700000000000;

      final existing = CachedSong()
        ..id = 7
        ..path = samplePath
        ..title = 'Cached Title'
        ..artist = 'Cached Artist'
        ..album = 'Quiet'
        ..durationMs = 95000
        ..dateAddedSeconds = originalDateAdded
        ..lastModifiedMs = modifiedMs;

      final updates = <CachedSong>[];
      final song = buildSongFromScannedFile(
        file: File(samplePath),
        lastModifiedMs: modifiedMs,
        cacheMap: {normalizePath(samplePath): existing},
        metadata: const {},
        newOrUpdatedCache: updates,
      );

      expect(updates, isEmpty);
      expect(song.dateAdded, originalDateAdded);
      expect(song.title, 'Cached Title');
      expect(song.artist, 'Cached Artist');
      expect(song.duration, 95000);
    });
  });

  group('filteredSongsProvider search', () {
    SongModel song(int id, String title, String artist, String album) =>
        SongModel(
          id: id,
          title: title,
          artist: artist,
          album: album,
          data: '$id.mp3',
          duration: 180000,
          dateAdded: id,
        );

    Future<List<int>> search(String query) async {
      final container = ProviderContainer(overrides: [
        songLibraryProvider.overrideWith((_) async => [
              song(1, 'Time', 'Pink Floyd', 'The Dark Side of the Moon'),
              song(2, 'Bohemian Rhapsody', 'Queen', 'A Night at the Opera'),
            ]),
      ]);
      addTearDown(container.dispose);
      container.read(songSearchQueryProvider.notifier).state = query;
      await container.read(songLibraryProvider.future);
      return container
          .read(filteredSongsProvider)
          .requireValue
          .map((s) => s.id)
          .toList();
    }

    test('matches words in any order across title, artist and album',
        () async {
      expect(await search('floyd time'), [1]);
      expect(await search('  RHAPSODY   bohemian\t'), [2]);
      expect(await search('moon pink'), [1]);
    });

    test('requires every word and shows all songs for an empty query',
        () async {
      expect(await search('time eclipse'), isEmpty);
      expect(await search('   '), [2, 1]);
    });
  });
}
