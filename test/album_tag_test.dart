import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toneharbor/core/utils/platform_utils.dart';
import 'package:toneharbor/data/models/cached_song.dart';
import 'package:toneharbor/data/models/song_model.dart';
import 'package:toneharbor/data/repositories/song_repository.dart';
import 'package:toneharbor/features/metadata_editor/metadata_editor_screen.dart';
import 'package:toneharbor/l10n/app_localizations.dart';
import 'package:toneharbor/services/audio/artwork_provider.dart';
import 'package:toneharbor/services/audio/audio_player_service.dart';
import 'package:toneharbor/services/audio/metadata_scan.dart';
import 'package:toneharbor/services/audio/safe_metadata_reader.dart';
import 'package:toneharbor/services/ffmpeg_service.dart';

Uint8List _id3TextFrame(String id, String value) {
  final textBytes = ascii.encode(value);
  final bodySize = 1 + textBytes.length;
  final out = BytesBuilder();
  out.add(ascii.encode(id));
  out.add([
    (bodySize >> 24) & 0xFF,
    (bodySize >> 16) & 0xFF,
    (bodySize >> 8) & 0xFF,
    bodySize & 0xFF,
  ]);
  out.add([0x00, 0x00]); // flags
  out.addByte(0x00); // ISO-8859-1
  out.add(textBytes);
  return out.toBytes();
}

/// Builds a minimal valid MP3 file (optional ID3v2.3 header + one silent
/// MPEG-1 Layer III 128 kbps 44.1 kHz frame).
Uint8List _buildSyntheticMp3({String? title, String? artist, String? album}) {
  final frames = BytesBuilder();
  if (title != null) frames.add(_id3TextFrame('TIT2', title));
  if (artist != null) frames.add(_id3TextFrame('TPE1', artist));
  if (album != null) frames.add(_id3TextFrame('TALB', album));
  final frameBytes = frames.toBytes();

  final out = BytesBuilder();
  if (frameBytes.isNotEmpty) {
    final size = frameBytes.length;
    out.add(ascii.encode('ID3'));
    out.add([0x03, 0x00, 0x00]); // ID3v2.3, no flags
    // Synchsafe 28-bit size
    out.add([
      (size >> 21) & 0x7F,
      (size >> 14) & 0x7F,
      (size >> 7) & 0x7F,
      size & 0x7F,
    ]);
    out.add(frameBytes);
  }
  // 417-byte MPEG-1 Layer III frame (128 kbps, 44.1 kHz, no padding).
  out.add([0xFF, 0xFB, 0x90, 0x00]);
  out.add(Uint8List(413));
  return out.toBytes();
}

class _RecordingFfmpegService extends FFmpegService {
  String? lastTitle;
  String? lastArtist;
  String? lastAlbum;
  int calls = 0;

  @override
  Future<String?> updateAudioMetadata({
    required String inputPath,
    required String outputPath,
    String? title,
    String? artist,
    String? album,
    String? imagePath,
  }) async {
    calls++;
    lastTitle = title;
    lastArtist = artist;
    lastAlbum = album;
    await File(inputPath).copy(outputPath);
    return outputPath;
  }
}

class _StubPlayer extends StateNotifier<PlayerState>
    implements AudioPlayerNotifier {
  _StubPlayer() : super(const PlayerState());
  @override
  Future<void> stop() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('toneharbor-album-tag-');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('reads album tag when present and falls back to folder name when empty',
      () async {
    final cd1A = await Directory(p.join(tempDir.path, 'ArtistA', 'CD1'))
        .create(recursive: true);
    final cd1B = await Directory(p.join(tempDir.path, 'ArtistB', 'CD1'))
        .create(recursive: true);
    final noTagDir = await Directory(p.join(tempDir.path, 'UntaggedFolder'))
        .create(recursive: true);

    final withAlbumA = File(p.join(cd1A.path, 'track1.mp3'));
    final withAlbumB = File(p.join(cd1B.path, 'track1.mp3'));
    final withoutAlbum = File(p.join(noTagDir.path, 'plain.mp3'));

    await withAlbumA.writeAsBytes(_buildSyntheticMp3(
      title: 'Dawn',
      artist: 'Artist A',
      album: 'First Album',
    ));
    await withAlbumB.writeAsBytes(_buildSyntheticMp3(
      title: 'Dusk',
      artist: 'Artist B',
      album: 'Second Album',
    ));
    await withoutAlbum.writeAsBytes(_buildSyntheticMp3(
      title: 'Solo Track',
      artist: 'Artist C',
    ));

    // Direct tag reader.
    expect(readAudioTags(withAlbumA.path).album, 'First Album');
    expect(readAudioTags(withAlbumB.path).album, 'Second Album');
    expect(readAudioTags(withoutAlbum.path).album, isNull);

    // Background scan worker returns album tag at index 5.
    final scan = MetadataScan();
    addTearDown(scan.cancel);
    final rows =
        await scan.read([withAlbumA.path, withAlbumB.path, withoutAlbum.path]);
    final metadata = {for (final row in rows) row[0] as String: row};

    expect(metadata[withAlbumA.path]![5], 'First Album');
    expect(metadata[withAlbumB.path]![5], 'Second Album');
    expect(metadata[withoutAlbum.path]![5], '');

    // Repository builder uses album tag, keeping two CD1 folders separate, and
    // falls back to folder name only when album tag is empty.
    final updates = <CachedSong>[];
    final songA = buildSongFromScannedFile(
      file: withAlbumA,
      lastModifiedMs: 1700000000000,
      cacheMap: const {},
      metadata: metadata,
      newOrUpdatedCache: updates,
    );
    final songB = buildSongFromScannedFile(
      file: withAlbumB,
      lastModifiedMs: 1700000000000,
      cacheMap: const {},
      metadata: metadata,
      newOrUpdatedCache: updates,
    );
    final songNoAlbum = buildSongFromScannedFile(
      file: withoutAlbum,
      lastModifiedMs: 1700000000000,
      cacheMap: const {},
      metadata: metadata,
      newOrUpdatedCache: updates,
    );

    expect(songA.album, 'First Album');
    expect(songB.album, 'Second Album');
    expect(songNoAlbum.album, 'UntaggedFolder');

    // Cache entries store the actual album tag (empty when absent) and return
    // the same albums on subsequent cache hits.
    final cacheMap = {for (final c in updates) normalizePath(c.path): c};
    expect(cacheMap[normalizePath(withAlbumA.path)]!.album, 'First Album');
    expect(cacheMap[normalizePath(withoutAlbum.path)]!.album, '');

    final secondUpdates = <CachedSong>[];
    final cachedA = buildSongFromScannedFile(
      file: withAlbumA,
      lastModifiedMs: 1700000000000,
      cacheMap: cacheMap,
      metadata: const {},
      newOrUpdatedCache: secondUpdates,
    );
    final cachedNoAlbum = buildSongFromScannedFile(
      file: withoutAlbum,
      lastModifiedMs: 1700000000000,
      cacheMap: cacheMap,
      metadata: const {},
      newOrUpdatedCache: secondUpdates,
    );

    expect(secondUpdates, isEmpty);
    expect(cachedA.album, 'First Album');
    expect(cachedNoAlbum.album, 'UntaggedFolder');
  });

  test('one-time refresh updates old folder-name cache entries once', () async {
    final cd1 =
        await Directory(p.join(tempDir.path, 'CD1')).create(recursive: true);
    final file = File(p.join(cd1.path, 'old.mp3'));
    await file.writeAsBytes(_buildSyntheticMp3(
      title: 'Old Song',
      artist: 'Old Artist',
      album: 'Real Album',
    ));

    const modifiedMs = 1700000000000;
    const originalDateAdded = 1650000000;
    final legacyCached = CachedSong()
      ..id = 99
      ..path = file.path
      ..title = 'Old Song'
      ..artist = 'Old Artist'
      ..album = 'CD1' // Legacy folder name cached by older app versions.
      ..durationMs = 120000
      ..dateAddedSeconds = originalDateAdded
      ..lastModifiedMs = modifiedMs;

    expect(
      shouldReadMetadataForCandidate(
        legacyCached,
        modifiedMs,
        forceRefresh: true,
      ),
      isTrue,
    );
    expect(
      shouldReadMetadataForCandidate(
        legacyCached,
        modifiedMs,
        forceRefresh: false,
      ),
      isFalse,
    );

    final updates = <CachedSong>[];
    final refreshed = buildSongFromScannedFile(
      file: file,
      lastModifiedMs: modifiedMs,
      cacheMap: {normalizePath(file.path): legacyCached},
      metadata: {
        file.path: [file.path, 'Old Song', 'Old Artist', 120000, true, 'Real Album'],
      },
      newOrUpdatedCache: updates,
      forceRefresh: true,
    );

    expect(refreshed.album, 'Real Album');
    expect(refreshed.dateAdded, originalDateAdded);
    expect(updates, hasLength(1));
    expect(updates.single.id, 99);
    expect(updates.single.album, 'Real Album');
    expect(updates.single.dateAddedSeconds, originalDateAdded);

    // Subsequent scan without forceRefresh reuses the updated cache entry.
    final nextUpdates = <CachedSong>[];
    final cachedHit = buildSongFromScannedFile(
      file: file,
      lastModifiedMs: modifiedMs,
      cacheMap: {normalizePath(file.path): updates.single},
      metadata: const {},
      newOrUpdatedCache: nextUpdates,
      forceRefresh: false,
    );

    expect(nextUpdates, isEmpty);
    expect(cachedHit.album, 'Real Album');
    expect(cachedHit.dateAdded, originalDateAdded);
  });

  group('MetadataEditorScreen album preservation', () {
    Future<void> pumpEditor(
      WidgetTester tester, {
      required SongModel song,
      required _RecordingFfmpegService ffmpeg,
    }) async {
      SharedPreferences.setMockInitialValues({});
      final router = GoRouter(
        initialLocation: '/edit',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, __) => const Scaffold(body: Text('home')),
            routes: [
              GoRoute(
                path: 'edit',
                builder: (_, __) => MetadataEditorScreen(song: song),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            songLibraryProvider.overrideWith((_) async => const []),
            ffmpegServiceProvider.overrideWithValue(ffmpeg),
            audioPlayerProvider.overrideWith((_) => _StubPlayer()),
            artworkBytesProvider.overrideWith((_, __) async => null),
          ],
          child: MaterialApp.router(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tapSaveAndFlush(
      WidgetTester tester,
      _RecordingFfmpegService ffmpeg,
    ) async {
      await tester.tap(find.text('Save'));
      await tester.pump();
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
            ffmpeg.calls > 0) {
          break;
        }
      }
      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
    }

    testWidgets(
        'keeps existing album tag when user edits only title, even if song.album was folder name',
        (tester) async {
      final cd1 = Directory(p.join(tempDir.path, 'CD1'))
        ..createSync(recursive: true);
      final file = File(p.join(cd1.path, 'tagged.mp3'))
        ..writeAsBytesSync(_buildSyntheticMp3(
          title: 'Original Title',
          artist: 'Artist',
          album: 'Real Album',
        ));

      final ffmpeg = _RecordingFfmpegService();
      final song = SongModel(
        id: stablePathId(file.path),
        title: 'Original Title',
        artist: 'Artist',
        album: 'CD1', // Simulates stale folder fallback
        data: file.path,
        duration: 1000,
        dateAdded: 1700000000,
      );

      await pumpEditor(tester, song: song, ffmpeg: ffmpeg);

      // Editor shows the file's real album tag, not the folder name.
      final fields = find.byType(TextField);
      expect(tester.widget<TextField>(fields.at(2)).controller!.text,
          'Real Album');

      // Change only title and save.
      await tester.enterText(fields.at(0), 'Updated Title');
      await tapSaveAndFlush(tester, ffmpeg);

      expect(ffmpeg.calls, 1);
      expect(ffmpeg.lastTitle, 'Updated Title');
      expect(ffmpeg.lastAlbum, isNull);
    });

    testWidgets(
        'does not write folder name into album tag for untagged file, and writes album when user edits it',
        (tester) async {
      final cd1 = Directory(p.join(tempDir.path, 'CD1'))
        ..createSync(recursive: true);
      final file = File(p.join(cd1.path, 'untagged.mp3'))
        ..writeAsBytesSync(_buildSyntheticMp3(
          title: 'Plain Track',
          artist: 'Artist',
        ));

      final ffmpeg = _RecordingFfmpegService();
      final song = SongModel(
        id: stablePathId(file.path),
        title: 'Plain Track',
        artist: 'Artist',
        album: 'CD1', // Folder name fallback from library display
        data: file.path,
        duration: 1000,
        dateAdded: 1700000000,
      );

      await pumpEditor(tester, song: song, ffmpeg: ffmpeg);

      // Editor starts with empty album field rather than folder name 'CD1'.
      final fields = find.byType(TextField);
      expect(tester.widget<TextField>(fields.at(2)).controller!.text, '');

      // Edit only title -> album stays null (untouched).
      await tester.enterText(fields.at(0), 'Renamed Plain Track');
      await tapSaveAndFlush(tester, ffmpeg);

      expect(ffmpeg.calls, 1);
      expect(ffmpeg.lastTitle, 'Renamed Plain Track');
      expect(ffmpeg.lastAlbum, isNull);

      // Now open again and explicitly set an album -> album is written.
      final ffmpeg2 = _RecordingFfmpegService();
      await pumpEditor(tester, song: song, ffmpeg: ffmpeg2);
      final fields2 = find.byType(TextField);
      await tester.enterText(fields2.at(2), 'Chosen Album');
      await tapSaveAndFlush(tester, ffmpeg2);

      expect(ffmpeg2.calls, 1);
      expect(ffmpeg2.lastAlbum, 'Chosen Album');
    });
  });
}
