import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toneharbor/core/utils/platform_utils.dart';
import 'package:toneharbor/core/utils/song_options_modal.dart';
import 'package:toneharbor/data/database/isar_service.dart';
import 'package:toneharbor/data/models/cached_song.dart';
import 'package:toneharbor/data/models/playlist_model.dart';
import 'package:toneharbor/data/models/song_model.dart';
import 'package:toneharbor/data/repositories/artwork_preferences.dart';
import 'package:toneharbor/data/repositories/custom_library_repository.dart';
import 'package:toneharbor/data/repositories/favorites_repository.dart';
import 'package:toneharbor/data/repositories/playlist_repository.dart';

class _InMemoryPlaylists extends StateNotifier<AsyncValue<List<PlaylistModel>>>
    implements PlaylistRepositoryNotifier {
  final List<PlaylistModel> _playlists;

  _InMemoryPlaylists(this._playlists) : super(AsyncData(_playlists));

  @override
  Future<void> replaceSongId(int oldId, int newId) async {
    for (final playlist in _playlists) {
      if (!playlist.songIds.contains(oldId)) continue;
      playlist.songIds = replacePlaylistSongId(playlist.songIds, oldId, newId);
    }
    state = AsyncData(List<PlaylistModel>.of(_playlists));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PlaylistModel _playlist(int id, String name, List<int> songIds) =>
    PlaylistModel()
      ..id = id
      ..name = name
      ..createdAt = DateTime(2026)
      ..songIds = List<int>.of(songIds);

void main() {
  group('replacePlaylistSongId', () {
    test('replaces old id at the exact same position and avoids duplicates',
        () {
      expect(replacePlaylistSongId([10, 20, 30], 20, 99), [10, 99, 30]);
      expect(replacePlaylistSongId([20, 30], 20, 99), [99, 30]);
      expect(replacePlaylistSongId([10, 30, 20], 20, 99), [10, 30, 99]);
      expect(replacePlaylistSongId([10, 20, 99, 30], 20, 99), [10, 99, 30]);
      expect(replacePlaylistSongId([10, 30], 20, 99), [10, 30]);
      expect(replacePlaylistSongId([10, 20, 30], 20, 20), [10, 20, 30]);
    });
  });

  group('buildRenamedCachedSong', () {
    test('preserves dateAddedSeconds and metadata on the new path', () {
      final existing = CachedSong()
        ..path = r'C:\music\old.mp3'
        ..title = 'Original'
        ..artist = 'Artist'
        ..album = 'Album'
        ..durationMs = 185000
        ..dateAddedSeconds = 1700000123
        ..lastModifiedMs = 1700009999000;

      final moved = buildRenamedCachedSong(existing, r'C:\music\new.mp3');

      expect(moved.path, r'C:\music\new.mp3');
      expect(moved.title, 'Original');
      expect(moved.artist, 'Artist');
      expect(moved.album, 'Album');
      expect(moved.durationMs, 185000);
      expect(moved.dateAddedSeconds, 1700000123);
      expect(moved.lastModifiedMs, 1700009999000);
    });
  });

  group('renameDesktopSong', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('toneharbor-rename-');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
        'carries over favorite, playlist position, custom title, picture and single added file',
        () async {
      final oldFile = File(p.join(tempDir.path, 'old_name.mp3'));
      await oldFile.writeAsString('audio-bytes');
      final expectedNewPath = p.join(tempDir.path, 'new_name.mp3');

      final oldId = stablePathId(oldFile.path);
      final newId = stablePathId(expectedNewPath);
      const otherBefore = 111;
      const otherAfter = 222;
      const picturePath = 'custom-cover.png';

      SharedPreferences.setMockInitialValues({
        'favorite_songs': ['$oldId', '$otherBefore'],
        'custom_music_files': [oldFile.path, p.join(tempDir.path, 'keep.mp3')],
        'custom_song_titles': jsonEncode({
          normalizePath(oldFile.path): 'My Custom Title',
        }),
        'harbor_artwork_v1': jsonEncode({
          trackPictureKey(oldFile.path): picturePath,
        }),
      });

      final favorites = FavoritesNotifier();
      final customLibrary = CustomLibraryNotifier();
      final artwork = ArtworkPreferences(directory: () async => tempDir);
      final playlists = _InMemoryPlaylists([
        _playlist(1, 'Evening', [otherBefore, oldId, otherAfter]),
        _playlist(2, 'Recent', [oldId, otherAfter]),
        _playlist(3, 'Unrelated', [otherBefore, otherAfter]),
      ]);
      addTearDown(favorites.dispose);
      addTearDown(customLibrary.dispose);
      addTearDown(artwork.dispose);
      addTearDown(playlists.dispose);

      await customLibrary.ready;
      await artwork.ready;

      final song = SongModel(
        id: oldId,
        title: 'My Custom Title',
        artist: 'Artist',
        album: 'Album',
        data: oldFile.path,
        duration: 180000,
        dateAdded: 1700000000,
      );

      var refreshed = 0;
      final cachedMoves = <(String, String)>[];
      final renamedPath = await renameDesktopSong(
        song: song,
        finalName: 'new_name.mp3',
        favorites: favorites,
        playlists: playlists,
        customLibrary: customLibrary,
        artwork: artwork,
        renameCachedSong: (oldPath, newPath) async =>
            cachedMoves.add((oldPath, newPath)),
        onRenamed: () async => refreshed++,
      );

      expect(renamedPath, expectedNewPath);
      expect(await oldFile.exists(), isFalse);
      expect(await File(expectedNewPath).exists(), isTrue);
      expect(refreshed, 1);
      expect(cachedMoves, [(oldFile.path, expectedNewPath)]);

      // Favorite carried over.
      expect(favorites.state, {otherBefore, newId});

      // Playlist entries kept in exact same position.
      final updatedPlaylists = playlists.state.value!;
      expect(updatedPlaylists[0].songIds, [otherBefore, newId, otherAfter]);
      expect(updatedPlaylists[1].songIds, [newId, otherAfter]);
      expect(updatedPlaylists[2].songIds, [otherBefore, otherAfter]);

      // Single added file and custom title carried over.
      expect(customLibrary.state.files, [
        expectedNewPath,
        p.join(tempDir.path, 'keep.mp3'),
      ]);
      expect(customLibrary.state.customTitles.containsKey(normalizePath(oldFile.path)),
          isFalse);
      expect(customLibrary.state.customTitles[normalizePath(expectedNewPath)],
          'My Custom Title');

      // Track picture carried over.
      expect(artwork.state.containsKey(trackPictureKey(oldFile.path)), isFalse);
      expect(artwork.state[trackPictureKey(expectedNewPath)], picturePath);

      // Verify persistence across fresh instances.
      final reloadedFavorites = FavoritesNotifier();
      final reloadedLibrary = CustomLibraryNotifier();
      final reloadedArtwork =
          ArtworkPreferences(directory: () async => tempDir);
      addTearDown(reloadedFavorites.dispose);
      addTearDown(reloadedLibrary.dispose);
      addTearDown(reloadedArtwork.dispose);
      await reloadedLibrary.ready;
      await reloadedArtwork.ready;
      await reloadedFavorites.replaceId(newId, newId); // awaits _ready

      expect(reloadedFavorites.state, {otherBefore, newId});
      expect(reloadedLibrary.state.files, [
        expectedNewPath,
        p.join(tempDir.path, 'keep.mp3'),
      ]);
      expect(reloadedLibrary.state.customTitles[normalizePath(expectedNewPath)],
          'My Custom Title');
      expect(
          reloadedArtwork.state[trackPictureKey(expectedNewPath)], picturePath);
    });

    test('leaves everything unchanged when target file already exists',
        () async {
      final oldFile = File(p.join(tempDir.path, 'first.mp3'));
      final existingTarget = File(p.join(tempDir.path, 'second.mp3'));
      await oldFile.writeAsString('first-audio');
      await existingTarget.writeAsString('second-audio');

      final oldId = stablePathId(oldFile.path);
      const otherId = 333;

      SharedPreferences.setMockInitialValues({
        'favorite_songs': ['$oldId'],
        'custom_music_files': [oldFile.path],
        'custom_song_titles': jsonEncode({
          normalizePath(oldFile.path): 'Keep Title',
        }),
        'harbor_artwork_v1': jsonEncode({
          trackPictureKey(oldFile.path): 'keep-art.png',
        }),
      });

      final favorites = FavoritesNotifier();
      final customLibrary = CustomLibraryNotifier();
      final artwork = ArtworkPreferences(directory: () async => tempDir);
      final playlists = _InMemoryPlaylists([
        _playlist(1, 'Mix', [otherId, oldId]),
      ]);
      addTearDown(favorites.dispose);
      addTearDown(customLibrary.dispose);
      addTearDown(artwork.dispose);
      addTearDown(playlists.dispose);
      await customLibrary.ready;
      await artwork.ready;
      await favorites.replaceId(oldId, oldId);

      final song = SongModel(
        id: oldId,
        title: 'Keep Title',
        artist: 'Artist',
        album: 'Album',
        data: oldFile.path,
        duration: 120000,
        dateAdded: 1700000000,
      );

      var refreshed = 0;
      final cachedMoves = <(String, String)>[];
      await expectLater(
        renameDesktopSong(
          song: song,
          finalName: 'second.mp3',
          favorites: favorites,
          playlists: playlists,
          customLibrary: customLibrary,
          artwork: artwork,
          renameCachedSong: (oldPath, newPath) async =>
              cachedMoves.add((oldPath, newPath)),
          onRenamed: () async => refreshed++,
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(refreshed, 0);
      expect(cachedMoves, isEmpty);
      expect(await oldFile.readAsString(), 'first-audio');
      expect(await existingTarget.readAsString(), 'second-audio');
      expect(favorites.state, {oldId});
      expect(playlists.state.value!.single.songIds, [otherId, oldId]);
      expect(customLibrary.state.files, [oldFile.path]);
      expect(customLibrary.state.customTitles[normalizePath(oldFile.path)],
          'Keep Title');
      expect(artwork.state[trackPictureKey(oldFile.path)], 'keep-art.png');
    });

    test('leaves everything unchanged when disk rename fails (missing source)',
        () async {
      final missingPath = p.join(tempDir.path, 'missing.mp3');
      final oldId = stablePathId(missingPath);

      SharedPreferences.setMockInitialValues({
        'favorite_songs': ['$oldId'],
        'custom_music_files': [missingPath],
        'custom_song_titles': jsonEncode({
          normalizePath(missingPath): 'Original Title',
        }),
        'harbor_artwork_v1': jsonEncode({
          trackPictureKey(missingPath): 'original-art.png',
        }),
      });

      final favorites = FavoritesNotifier();
      final customLibrary = CustomLibraryNotifier();
      final artwork = ArtworkPreferences(directory: () async => tempDir);
      final playlists = _InMemoryPlaylists([
        _playlist(1, 'Mix', [oldId]),
      ]);
      addTearDown(favorites.dispose);
      addTearDown(customLibrary.dispose);
      addTearDown(artwork.dispose);
      addTearDown(playlists.dispose);
      await customLibrary.ready;
      await artwork.ready;
      await favorites.replaceId(oldId, oldId);

      final song = SongModel(
        id: oldId,
        title: 'Original Title',
        artist: 'Artist',
        album: 'Album',
        data: missingPath,
        duration: 120000,
        dateAdded: 1700000000,
      );

      var refreshed = 0;
      final cachedMoves = <(String, String)>[];
      await expectLater(
        renameDesktopSong(
          song: song,
          finalName: 'renamed.mp3',
          favorites: favorites,
          playlists: playlists,
          customLibrary: customLibrary,
          artwork: artwork,
          renameCachedSong: (oldPath, newPath) async =>
              cachedMoves.add((oldPath, newPath)),
          onRenamed: () async => refreshed++,
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(refreshed, 0);
      expect(cachedMoves, isEmpty);
      expect(favorites.state, {oldId});
      expect(playlists.state.value!.single.songIds, [oldId]);
      expect(customLibrary.state.files, [missingPath]);
      expect(customLibrary.state.customTitles[normalizePath(missingPath)],
          'Original Title');
      expect(artwork.state[trackPictureKey(missingPath)], 'original-art.png');
    });

    test('does not add a folder-scanned file to single added files on rename',
        () async {
      final oldFile = File(p.join(tempDir.path, 'folder_track.mp3'));
      await oldFile.writeAsString('audio');
      final expectedNewPath = p.join(tempDir.path, 'folder_track_v2.mp3');
      final oldId = stablePathId(oldFile.path);
      final newId = stablePathId(expectedNewPath);

      SharedPreferences.setMockInitialValues({
        'favorite_songs': ['$oldId'],
      });

      final favorites = FavoritesNotifier();
      final customLibrary = CustomLibraryNotifier();
      final artwork = ArtworkPreferences(directory: () async => tempDir);
      final playlists = _InMemoryPlaylists([]);
      addTearDown(favorites.dispose);
      addTearDown(customLibrary.dispose);
      addTearDown(artwork.dispose);
      addTearDown(playlists.dispose);
      await customLibrary.ready;
      await artwork.ready;

      final song = SongModel(
        id: oldId,
        title: 'Folder Track',
        artist: 'Artist',
        album: 'Album',
        data: oldFile.path,
        duration: 60000,
        dateAdded: 1700000000,
      );

      await renameDesktopSong(
        song: song,
        finalName: 'folder_track_v2.mp3',
        favorites: favorites,
        playlists: playlists,
        customLibrary: customLibrary,
        artwork: artwork,
        renameCachedSong: (_, __) async {},
      );

      expect(favorites.state, {newId});
      expect(customLibrary.state.files, isEmpty);
    });
  });
}
