import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../design/spot.dart';
import '../design/chrome.dart';
import '../navigation.dart';
import '../providers.dart';
import '../services/artwork.dart';
import '../services/follows_controller.dart';
import '../services/library_sort.dart';
import '../widgets/artwork_pressable.dart';
import '../widgets/empty_state.dart';
import '../widgets/library_sort_button.dart';
import '../widgets/sub_page.dart';
import '../widgets/thumbnail.dart';

/// The artists you follow, like the "Artists" entry in Apple's library.
///
/// The star on an artist's page already saved them, but they were not
/// visible anywhere: only Siri used them, for "play" followed by the
/// name.
///
/// A grid of round photos rather than a list: a list of five names with
/// the arrow at the end of the row, on a wide window, left the arrow a
/// meter away from the name and three quarters of the page empty. Here the
/// artist is recognised by the face before the name, as in the Apple
/// Music library on Mac and iPad.
///
/// Alphabetical like Music, ignoring a leading "The"; or by the most
/// recently followed.
class ArtistsScreen extends ConsumerStatefulWidget {
  const ArtistsScreen({super.key});

  @override
  ConsumerState<ArtistsScreen> createState() => _ArtistsScreenState();
}

class _ArtistsScreenState extends ConsumerState<ArtistsScreen> {
  late final _store = LibraryViewStore(
    ref.read(storageServiceProvider),
    'artists',
    options: SortKey.artists,
  );
  late LibraryView _view = _store.load();
  final _sorted = Memo<List<FollowedArtist>>();

  void _setView(LibraryView view) {
    setState(() => _view = view);
    _store.save(view);
  }

  @override
  Widget build(BuildContext context) {
    final follows = ref.watch(followsProvider);
    final artists = _sorted(
      (follows, _view),
      () => sortArtists(
        follows,
        _view,
        followedAt: ref.read(storageServiceProvider).marks('artist'),
      ),
    );

    return SubPage(
      title: 'Artists',
      actions: [
        if (follows.length > 1)
          LibrarySortButton(
            view: _view,
            options: SortKey.artists,
            onChanged: _setView,
          ),
      ],
      child: artists.isEmpty
          ? const EmptyState(
              icon: Icons.person_rounded,
              title: 'No artists yet',
              message: 'Tap the star on an artist page: they show up here.',
            )
          : LayoutBuilder(
              builder: (context, box) {
                // Columns from the width: three on a phone, six or seven
                // on a monitor, with photos that stay a human size.
                final columns = (box.maxWidth / 170).floor().clamp(2, 8);
                final tile =
                    (box.maxWidth -
                        AppSpacing.gutter * 2 -
                        AppSpacing.lg * (columns - 1)) /
                    columns;
                return GridView.builder(
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.gutter,
                    AppSpacing.md,
                    AppSpacing.gutter,
                    listBottomPadding(context, ref),
                  ),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: AppSpacing.lg,
                    mainAxisSpacing: AppSpacing.lg,
                    mainAxisExtent: tile + 36,
                  ),
                  itemCount: artists.length,
                  itemBuilder: (context, i) {
                    final a = artists[i];
                    final art = a.thumbnailUrl ?? '';
                    // The reaction on the photo only, on its blob: with an
                    // InkWell on mouse hover a grey square appeared
                    // behind the shape. The seed is the original address,
                    // not the enlarged one, so the artist gets the same
                    // blob as the cards on the other pages.
                    return ArtworkPressable(
                      onTap: () => openArtist(context, a.browseId, a.name),
                      builder: (context, state) => Column(
                        children: [
                          SpotMotionBuilder(
                            builder: (context, t) => PressableArtwork(
                              state: state,
                              shape: SpotBorder(
                                seed: art,
                                time: t,
                                music: SpotMotion.musicOf(context),
                              ),
                              child: SizedBox.square(
                                dimension: tile,
                                child: Spot(
                                  seed: art,
                                  rim: Colors.white.withValues(alpha: 0.08),
                                  child: Thumbnail(
                                    url: hiResArtwork(art) ?? art,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            a.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: context.texts.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
    );
  }
}
