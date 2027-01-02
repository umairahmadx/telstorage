# Changelog

All notable changes to TelStorage are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- First-class Web, Linux, and Windows platform handling, including a desktop navigation rail for wide windows, platform capability gating, and platform-specific notification settings for Android, iOS/macOS, Linux, Windows, and Web.
- Web fallbacks for media playback and document/image viewing via in-memory downloads, user-triggered downloads, in-memory folder ZIP export, byte-backed sharing and storage.to uploads, and blob-based local subtitles.
- CI release build jobs for Web, Linux, and Windows.
- Linux `.deb` and Windows Inno Setup installer packaging scripts with CI artifacts for desktop installs.

### Changed

- Made the Dart formatting check a blocking quality gate now that the tree is format-clean.
- Upload file pickers use the native `file_picker` on desktop/web and the in-app picker on mobile; local folders are blocked on web with user feedback.
- Backup scheduling and scanning disable device-media and background-workman paths where unsupported; desktop/web backup is folder-based only.
- Updated Linux, Windows, and Web app metadata and window titles to TelStorage; web manifest orientation is now `any`.
- Hid the folder-upload action, empty backup-source add card, and unavailable backup controls on Web instead of exposing dead actions.

### Fixed

- Rebuilt the video player after rotating orientation so the rotate button icon reflects the active fullscreen state.
- Ignored stale online subtitle search results when the user changes the language or starts a newer search before an earlier request finishes.
- Handled PDF table-of-contents loading failures gracefully with snackbar feedback instead of an unhandled async exception.
- Ensured device PDF thumbnails always close their page and document handles, including when rendering fails, so failed previews cannot leak file handles.
- Restored PDF reading position and zoom even when saved preferences finish loading after the viewer becomes ready.
- Resolved smart file badge icons from the shared extension category sets so additional video, audio, archive, image, and document formats render with the right badge style.
- Fixed media picker Select All state to check actual asset selection in the current album so selections carried across album switches are handled correctly.
- Showed a retryable error state in the device media picker instead of an infinite spinner when permission, album listing, or album loading fails.
- Deferred audio progress-bar seeking to tap-up so touching down before a drag no longer jumps playback or emits a stray seek.
- Classified device picker thumbnails and icons with the shared video, audio, image, and archive extension sets so formats like `.m4v`, `.wmv`, `.wma`, and `.aiff` display correctly.
- Ignored stale directory listings in the device file picker when the user navigates back or to another folder before a slow load completes.
- Restored active share expiry and download-limit metadata in the share sheet when an existing share URL is supplied.
- Preserved stale local folders while they still contain files with pending sync actions, preventing orphaned files pointing at deleted folders.
- Resolved accurate streaming and web media MIME types for every categorized audio and video extension so browsers and loopback playback receive the right content type.
- Prevented stale device-file video thumbnail loads from overwriting the thumbnail displayed for a newly recycled file row.
- Restored selected volume and playback speed for each newly created video player instance so playback preferences persist across video loads.
- Restored the selected volume whenever the audio player creates a new playback instance, so switching tracks no longer resets the volume.
- Routed video and audio viewer playback by the shared categorized extension sets, so files such as `.m4v`, `.wmv`, `.ts`, `.mpeg`, `.wma`, `.aiff`, and `.alac` open in the right player even when their MIME type is missing or generic.
- Ignored stale paginated media responses after switching albums in the device media picker, so an older album's page can no longer append its thumbnails into the newly selected album's grid or overwrite its paging state.
- Controlled the Error & Diagnostic Logs search field with a text controller so tapping its clear button actually empties the visible input alongside resetting the log filter.
- Shared the video, audio, document, and archive extension sets between download folder routing, browser category filtering, and device picker filters, so files such as `.wmv`, `.wma`, `.rtf`, `.odt`, `.iso`, and `.001` archives land in the right TelStorage folder instead of `others` and stay visible under the matching filter.
- Classified legacy Office files (`.doc`, `.xls`, `.ppt`), RTF, and EPUB consistently as documents in remote metadata categories and browser filtering, instead of counting them under "others" or "archives"; metadata sync and storage reconciliation now share the same category helper.
- Disposed the rasterized `ui.Image`, scaled picture, and vector picture after rendering SVG thumbnails, including when rendering fails, so repeatedly browsing SVG media no longer leaks native image memory.
- Detected zero-based chunk metadata by the absence of an index equal to the chunk count instead of requiring index 1 to be missing, so multi-chunk videos with 0-based metadata stream instead of failing validation with a missing chunk error.
- Reset the audio progress bar's drag state when a horizontal scrub gesture is cancelled, so playback timestamps and the thumb no longer stay frozen at the dragged position without seeking.
- Re-downloaded completed browser downloads instead of reporting a missing local path, so tapping a finished web download in Transfers triggers the browser download again.
- Converted SRT and ASS/SSA subtitles to WebVTT before handing them to the browser video player, so online and locally picked subtitles render in HTML5 `<track>` elements on web instead of being silently ignored.
- Restored the app's portrait orientation lock when closing the video player, so exiting fullscreen playback no longer leaves Android and iOS free to auto-rotate.
- Stopped an album backup rule from treating another album's folder-scoped ledger entry as already backed up on its first run before its destination folder is resolved, so shared album assets are uploaded instead of silently skipped.
- Split and rebuilt device file picker breadcrumb paths with the native separator, so Windows folders navigate through `C:\...` paths correctly instead of showing one mixed-separator segment.
- Preserved the leading dot when copying hidden dotfiles, naming copies like `.env_copy` and `.env_copy.local` instead of `_copy.env`.
- Removed the saved ZIP archive when persisting its completed download record fails, so a failed folder export no longer leaves an orphaned file in Downloads without a queue entry.
- Prevented a stale video initialization that finishes after the user switches videos from overwriting the newer player, tearing down playback, or leaking the older player; stale setup now aborts and disposes its own player before attaching the video controller.
- Preserved underscores in custom storage.to vanity slugs instead of silently rewriting them to hyphens, matching the characters the share form allows.
- Anchored updated share-link expiration deadlines to the update time instead of the original completion time, so shortening or extending expiry on an older share no longer hides it immediately or expires it early.
- Used a sub-second video's actual duration for drag-scrub sensitivity instead of falling back to a 120-second scaling window, so short clips do not jump to the end on a small drag.
- Stopped reclaiming a live backup run lease when the device clock moves backwards past its timestamp, treating future claim timestamps as active instead of stale.
- Bounded Skia image decoding for portrait thumbnails to the 400px box on both axes before decoding, instead of limiting only width and allowing tall images to allocate oversized buffers.
- Applied MP4/MOV FastStart projection to web uploads streamed from in-memory bytes, so non-faststart videos uploaded from the browser move their moov atom before mdat just like native uploads.
- Preserved folder paths for directly selected files that belong to a selected folder, and for nested selected folders, during batch downloads and backup restore instead of hoisting them to the archive root.
- Preserved song titles that begin with numbers (such as `7 Rings` and `99 Luftballons`) when cleaning audio filenames for lyrics lookup, while still stripping track-number prefixes.
- Preserved hyphenated movie titles and WEB-DL/Blu-Ray style tags when building OpenSubtitles search queries instead of truncating titles such as `Spider-Man` or splitting `WEB-DL`.
- Retried video prefetch chunks whose in-flight download task failed or was cancelled instead of marking them completed and skipping the rest of the lookahead window.
- Kept orphaned files in place during storage reconciliation when their remote chunk metadata cannot be fetched, instead of purging their metadata message and leaving unenumerable chunks orphaned.
- Removed the pending thumbnail cache file when an upload task completes, fails, is cancelled, or resets, instead of leaving orphaned thumbnails in the cache directory.
- Recognized hidden dotfiles such as `.env` and `.gitignore` as text documents in the in-app viewer, even when their MIME type is generic octet-stream.
- Aborted account/channel reset without deleting remote or local state when existing metadata or any folder partition cannot be fetched, preventing orphaned channel messages and lost file indexes.
- Aborted folder deletion when a remote folder partition cannot be fetched, instead of deleting the partition message and losing the file index while leaving remote chunks orphaned.
- Classified every supported image format (TIFF, AVIF, SVG, RAW, and others) into the photo download folder, and OPUS/OGA audio into the audio folder, instead of the generic others folder.
- Marked downloads failed instead of leaving them stuck as downloading when the transfer coordinator resets while they wait for a permit, and preserved cancellation status.
- Bounded PDF and helper-compressed thumbnails to the 400px maximum dimension even when their JPEG output was already under 50KB, preserving aspect ratio.
- Bounded portrait image thumbnail decoding to the 400px maximum dimension without upscaling, preventing oversized thumbnails and unbounded decode sizes.
- Discarded zero-byte cached video chunks instead of returning them as valid cache hits or blocking replacement, and excluded them from cached-chunk indices.
- Handled transfer-coordinator resets while uploads, downloads, and ZIP exports wait for a permit, so logout no longer leaves unhandled reset errors or stuck queue slots.
- Refreshed the cross-isolate backup lease with a heartbeat during foreground and background runs, so backups longer than the stale timeout are not reclaimed by another isolate.
- Pruned the stale backup ledger row for a replaced cloud copy when a renamed asset is backed up, preventing duplicate ledger entries and retained-count drift.
- Detached the exact download, share, and file Hive listenables when closing `TransferCubit`, preventing closed screens and sessions from leaving live box-watch listeners behind.
- Preserved the paused state when a web share transitions from downloading to uploading, so a share paused during download no longer resumes itself and starts uploading before the user resumes it.
- Made web share uploads respect pause before upload initialization, single-part upload, multipart completion, and final confirmation instead of ignoring pause for single-part shares or finalizing while paused.
- Preserved paused upload status during progress updates and waited at upload stage boundaries, so pausing an upload no longer resumes immediately or lets the next chunk or metadata commit proceed.
- Kept a download cancelled while the connectivity check was still pending cancelled instead of overwriting it with a failed "No internet connection" job and failure notification.
- Recognized Windows Wi-Fi interface names such as `Wi-Fi` and `Wireless Network Connection` when classifying unmetered networks, so Wi-Fi-only backup status and eligibility no longer treat Windows wireless connections as metered.
- Skipped backup retention pruning when an auto-backup run uploads no completed files or is cancelled, preventing failed backups from deleting existing backup copies.
- Cancelled transfer tasks left in flight when logging out so old-session uploads, downloads, and shares cannot continue against the next account.
- Cancelled active video streams and prefetch downloads when clearing temporary cache, and prevented a cancelled prefetch from writing a stale chunk after the clear.
- Avoided deleting remote uploaded chunks after local commit has started, so a very late upload cancellation no longer leaves an orphaned Hive file record pointing at deleted Telegram messages.
- Kept an edited document's newly written cache file during cache-limit eviction and promoted it atomically, so saving a large edit leaves the active viewer with a readable file.
- Kept the freshly downloaded image or document cache file during budget eviction so files larger than the cache limit are not deleted before the viewer can display them.
- Cleared an incoming share's dedupe-window entry when the share flow completes, so sharing the same file again within 10 seconds is accepted instead of being silently ignored.
- Routed debounced metadata coordinator flushes through the shared metadata mutation lock so background flush batches cannot overwrite concurrent folder or reconciliation updates.
- Serialized the full storage reconciliation metadata update under the shared metadata mutation lock so an ongoing audit cannot overwrite folders or files changed concurrently.
- Consumed the derived completion future in `InFlightChunkRegistry` so a failed chunk download cleans up its registry entry without leaking an unhandled asynchronous error.
- Set HomeCubit's syncing state before the connectivity check so concurrent sync requests cannot both start duplicate remote synchronizations.
- Serialized folder deletion metadata updates under the shared mutation lock so deleting a folder concurrently with creating/renaming another no longer overwrites the newer metadata.
- Guarded audio/video player initialization cleanup so a stale generation finishing after a track switch only disposes its own player instead of tearing down the newer active player.
- Serialized folder create/rename/move metadata updates under the shared metadata mutation lock so concurrent folder operations no longer overwrite each other's remote metadata changes.
- Cleaned up video chunk staging temp files when a chunk write or rename fails, so failed cache commits no longer leave orphaned `.part.tmp` files behind.
- Stopped and disposed active audio playback, cleared stale playback state, and released the wakelock when the audio player is initialized with an empty playlist.
- Treated stale, empty, or unreadable cached thumbnails as cache misses and re-downloaded them instead of returning a broken local file path.
- Made image and document viewer cache writes use unique staging files that are always cleaned up on failure or eviction, so blocked/racing promotions no longer leave orphaned `.tmp` files behind.
- Cleared the transfer task emit throttle and updated the live transfer notification when clearing the transfer queue during logout/reset, so the Android foreground service and wakelock are stopped instead of lingering after tasks are dropped.
- Limited download-queue pause and cancel delegation to download tasks, so pausing or cancelling a share/upload task with the same id no longer mutates a completed download job or cancels an unrelated download.
- Released the backup run lease by clearing only the owner key and wrote the claim timestamp before the owner, so an old release cannot erase a new owner's timestamp and a freshly claimed lease is never paired with an apparently stale timestamp.
- Registered an in-flight video chunk before opening its Telegram stream, so concurrent range requests for the same chunk wait for the active download instead of starting duplicate network streams and sharing ownership.
- Cleaned up and closed the temporary video chunk cache file when committing a streamed chunk fails, instead of leaving orphaned `.part.tmp` files in the cache directory.
- Skipped backup rule saves when the source was removed from Hive during an active run, so deleting a backup source no longer lets the run's watermark, backfill, or enable-all updates recreate it.
- Awaited local thumbnail eviction when deleting files or folders and isolated each cache cleanup step, so deleting a file no longer returns before its thumbnail cache is removed or skips remaining cache and download cleanup when one step fails.
- Prevented cancelled or deleted web share jobs from being recreated in Hive by late progress, failure, or settings writes, so a share cancelled from the progress sheet no longer reappears as an active job and restarts on the next launch.
- Prevented an in-flight download from resurrecting its Hive job record after the user removed it from the queue, by skipping status saves for keys that no longer exist.
- Kept native folder ZIP exports cancelled while saving to Downloads in the cancelled state and deleted the saved archive, matching the browser export cancellation behavior instead of overwriting the task as completed.
- Failed partition overwrites when the existing folder partition cannot be fetched, instead of uploading a replacement and leaving the old partition message orphaned on Telegram with no metadata reference.
- Quarantined corrupt critical Hive boxes and reopened the clean replacement box in the default Hive directory even when startup did not pass an explicit directory, instead of skipping quarantine and creating a recovered box that was ignored on the next launch.
- Enforced the user-configured cache limit after writing prefetched and streamed video chunks instead of using a hardcoded 250 MB ceiling, and awaited the eviction before reporting the chunk saved.
- Spaced message-creating Telegram calls by the full send interval even when the rate-limiter queue is backlogged, instead of compressing sends after queued waiters and risking HTTP 429 floods.
- Enforced the configured cache limit against video chunks and other cache partitions together, and notified listeners after evicting video chunks, instead of leaving the total cache over budget.
- Deleted previously uploaded chunk and thumbnail messages from Telegram when cancelling a resumed upload, instead of only deleting the current attempt's messages and orphaning cached messages.
- Waited for cache-limit enforcement to finish after caching a full-resolution image, so eviction completes before the download reports ready and tests do not race temporary-directory cleanup.
- Rejected empty or whitespace-only directory paths when adding a backup source, instead of creating a rule pointing at `.`.
- Notified cache listeners after caching full-resolution images and after LRU eviction removes cached files, so cache stats and settings cards refresh consistently.
- Notified cache listeners after clearing thumbnail or temporary-transfer caches on native targets, matching the other cache partitions so cache stats and cards refresh consistently.
- Preserved a failed metadata flush's pending file addition and merged any newer rename/move update into it, instead of dropping the addition's file count and category totals on retry.
- Ignored picked local lyrics when the audio player switched tracks while the picker was open, instead of showing the previous track's lyrics on the new track.
- Removed a download's finalized file when cancellation arrives during the final save step instead of leaving an untracked file on disk.
- Kept the upload progress total accurate when cancelling an in-flight upload, so the next queued upload in the same batch is not shown with an out-of-range progress count.
- Kept a web folder ZIP export cancelled while the browser save was starting in the cancelled state instead of overwriting it as completed.
- Restored architecture guardrail compliance in the adaptive desktop UI by resolving breadcrumbs and upload actions through the browser/home layers and keeping the shared shell free of new feature dependencies.
- Kept edits typed while a document save is in flight marked as unsaved with the saved snapshot content, instead of treating the newer text as saved and leaving the editor read-only.
- Recorded the image that was actually saved when a save completes after the viewer swipes to another image, instead of marking the newly active image as saved.
- Preserved every diagnostic log emitted during the same frame in the Error Logs view instead of letting stale post-frame snapshots overwrite earlier records.
- Stopped the share sheet from polling forever when the expected share job never appears, returning to the config state with an error instead.
- Stopped uploads cancelled while a payload or metadata request was completing from being committed, and cleaned up their uploaded remote messages and resume cache.
- Restored a running download's task status and pause control when it resumes from pause instead of showing it as pending in the queue.
- Honoured web-share cancellation after a single-file upload completes, deleting the remote link and recording the job as cancelled instead of marking a cancelled share complete.
- Stopped old-session sync and metadata timers during `ServiceLocator.reset()` and cancelled in-flight thumbnail requests, so a logged-out account's timers cannot process or flush the next account's queued work.
- Made `TelegramRateLimiter.reset()` release the in-flight waiter and invalidate the old queue-processing loop, so logout/reset no longer leaves a request hanging or lets a stale loop race new requests.
- Prevented a permit released by a pre-reset transfer from decrementing the active count of transfers started after `TransferConcurrencyCoordinator.reset()`, preserving the global concurrency cap across logout/reset.
- Removed a pending move's file reference from its original source partition when the file is deleted before the debounced metadata flush, instead of leaving a stale reference behind and removing from the destination.
- Kept the foreground backup due flag armed when an empty run fails to record its watermark/stats, so the completion stamp is retried instead of silently clearing the pending work flag.
- Planned all background backup paths and subfolders before uploading, so a later folder-setup failure no longer leaves already-uploaded files without their batch metadata or ledger commit.
- Cleared a paused download's pause token when the file is re-enqueued, so a resumed in-flight transfer records progress and reports failures instead of staying stuck in the paused state.
- Cleared seeded video-stream metadata when a file unregisters, so reopening or replacing a video does not reuse stale chunk mappings from the previous playback session.
- Removed every partitioned file's remote metadata, chunks, and thumbnail messages during an account/channel reset, not only the recent-files shortcut, so old files no longer remain stored in the Telegram channel after a wipe.
- Preserved newer local file metadata ids and pending rename/move details when cloud sync seeds recent files, so a synced recently renamed file no longer points at its deleted old metadata message and becomes unreadable.
- Shifted FastStart MP4 chunk offsets only for media bytes moved with the `mdat` region, leaving sample offsets before `mdat` or after `moov` unchanged instead of corrupting files with trailing media boxes.
- Defaulted the video player's software brightness fallback to full brightness, so videos no longer start dimmed by a 50% overlay on platforms where hardware brightness control is unavailable.
- Held download completion after the final chunk when a download is paused, so pausing a single-chunk or final-chunk transfer no longer finishes the download while its status is still paused.
- Upgraded an already-queued thumbnail request to immediate network priority when a visible widget requests it as priority, instead of only moving it to the front of the queue.
- Stored the hash of the FastStart-projected upload payload for large MP4/MOV files instead of the unprojected source hash, so downloads pass SHA-256 verification instead of failing as corrupted.
- Notified audio player listeners when the final track finishes with repeat off, so the play button and artwork rotation stop instead of showing stale playing state.
- Preserved failed upload details as the terminal UploadBloc state instead of overwriting a failed or partially failed batch with `UploadSuccess("All files")` once the queue drained.
- Kept deduplicated uploads in the completed transfer state after reporting final progress, instead of reverting them to an active uploading task.
- Saved and shared converted RAW/EPS/JP2/JXL image previews with a matching `.jpg` filename and MIME type instead of mislabeling JPEG bytes with the original source extension.
- Limited batch download apply-to-all Skip to files that actually conflict, so non-conflicting files in the same batch or folder still download.
- Failed folder uploads when a nested TelStorage destination folder cannot be created, instead of silently uploading those files into the parent folder.
- Shared the full-resolution image from the native image viewer on cache misses instead of silently substituting the cached thumbnail.
- Preserved offline upload queue order and the three-upload concurrency limit after reconnect by keeping a single retry poller and claiming workers only once online.
- Reported failed multi-rule backup runs as failed with a retry instead of masking a failed rule as a successful run when another rule uploaded files.
- Made the image and video viewers' More options Rename and Delete actions work through confirmation dialogs and the storage repository instead of silently doing nothing or only closing the viewer.
- Matched Windows/desktop GPU and video-output player errors for automatic software-decoding fallback, and kept software decoding enabled when retrying a failed video.
- Reported background backup runs with unresolved media paths as failed with an explicit resolution message instead of claiming an empty successful backup.
- Removed local files belonging to folders deleted on another device during cloud sync, instead of leaving phantom files in local storage and file counts.
- Cleared stale browser error messages on subsequent UI changes and successful enqueue actions, so a previous failure snackbar no longer repeats or persists after the user moves on.
- Cleared the upload queue's waiting-for-network state when its last queued task is cancelled offline, instead of leaving the upload UI stuck waiting for a reconnect.
- Retried failed debounced metadata/partition commits with exponential backoff instead of leaving queued uploads, moves, and deletions uncommitted until another mutation happens.
- Reported failed metadata commits in background backup outcomes instead of counting those uploads as backed up, and aligned background outcome labels and failure status with foreground runs.
- Preserved skip counts and the capped-plan flag in foreground backup run stats, so the Backup dashboard reports the real last-run outcome instead of showing zero skips and a clean completion for capped batches.
- Cleared a failed or cancelled web share's public URL after its remote share is removed, so the share sheet no longer presents a dead link as active.
- Preserved a completed web share's formatted vanity URL and slug after share settings are applied, instead of overwriting them with the raw upload URL and slug.
- Preserved web-share enqueue failures through `GenerateWebShareUseCase`, so Transfers reports failed share requests instead of treating them as successful.
- Refreshed stale LRU-cached folder partitions when the cloud partition message id changed, so sync and partition edits no longer reuse or overwrite older partition contents.
- Removed the remote storage.to share when a share job is cancelled after upload, avoiding orphaned public shares.
- Surfaced failed video download enqueue requests in the player instead of always showing a “Download started” snackbar.
- Refreshed cached folder partitions during on-demand folder-tree sync when the cloud partition ID changed, so newer files from another device appear in browser downloads, restores, and ZIP exports.
- Failed folder ZIP exports and folder web-share packaging when an item download reports an unsuccessful save result, instead of silently producing an incomplete or empty archive.
- Surfaced browser download and web-share enqueue failures returned by the repository instead of silently ignoring rejected requests.
- Propagated folder-creation and nested file-copy failures from folder copy operations, so copying a folder no longer reports success when part of the tree could not be created or copied.
- Failed web-share jobs and removed the remote share when requested password, expiry, download cap, or vanity settings cannot be applied, instead of reporting a ready link without the requested protections.
- Continued syncing the remaining selected backup folders when one folder's tree sync fails, so one offline/rejected folder no longer blocks restoring files from the other selected folders.
- Surfaced failed folder/file deletions and file copies in browser batch actions instead of clearing the selection and reporting success when the repository rejected an item.
- Propagated downloaded-file cleanup failures after best-effort Hive cleanup, so Transfers no longer reports success when the local copy could not be deleted or the queue record could not be removed.
- Scoped album backup ledger lookups to the rule's destination folder, so moving an asset between albums no longer skips uploading it to the new album's backup.
- Surfaced partial backup runs in the Settings Auto Backup aggregate status instead of showing Ready while a source's last run had errors.
- Synced selected folder trees before counting batch download items, so nested files in unsynced folders are included in the confirmation and the download starts instead of reporting no files.
- Synced selected folder trees before planning browser batch restores, so files inside nested backup subfolders are included instead of reporting nothing to restore.
- Synced a backup source folder tree on demand before showing the Restore dialog, so nested backup files from another device are included instead of planning only locally cached partitions.
- Reported failed share-link and downloaded-file deletions in Transfers instead of showing a success snackbar when the action failed, and surfaced transfer-history clear failures.
- Cleared stale transfer task error, speed, and ETA values when pausing, retrying, or completing, so paused transfers no longer show outdated throughput or failure text.
- Prevented the backup daily-window slider from saving a zero-length start=end window that never matched, keeping at least a 30-minute window within day bounds.
- Cleared previous video position, duration, buffer, dimensions, audio/subtitle tracks, and subtitle delay when initializing a new video, so switching or retrying videos no longer shows stale playback state.
- Surfaced Home download, share, rename, and delete failures returned as repository `Result` failures instead of silently reporting success, clearing stale errors after a successful retry.
- Cleared previous track position, duration, and buffered ranges when loading a new audio track, so switching tracks no longer shows stale playback timing.
- Preserved the original source folder when coalescing a pending file move followed by a rename, so partitions and folder item counts no longer drift.
- Cleared browser multi-selection when navigating to another folder or category, so hidden selections from the previous view no longer leak into batch actions.
- Restored visibility of the browser batch Restore action inside backup folders by resolving the backup source from all indexed folders instead of only the current directory's children.
- Surfaced partial backup runs as “completed with errors” in source status and treated legacy `error` outcomes as health issues instead of reporting Ready.
- Refreshed backup source status lines while the Backup screen stays open, so charger, network, and backup-window changes update without leaving stale eligibility labels.
- Preserved nested folder ancestry when restoring browser-selected backup items, so files from deeper backup subfolders no longer flatten to the source root.
- Recorded completed no-op background backup runs so the dashboard updates its last-run outcome and skip counts instead of retaining an older failure or timestamp.
- Kept blocking eligibility reasons ahead of stale last-run results in the backup source status card, so a source waiting for charger, network, permission, or its backup window no longer reads as ready simply because a previous run completed.
- Prevented on-demand folder partition sync from restoring files whose folder deletion is still pending, matching full-sync protection for pending folder delete snapshots.
- Allocated distinct 32-bit notification ids for completion notices posted within the same second, so rapid batch completions no longer overwrite each other.
- Marked only the failing upload task as failed in the transfer queue when multiple queued files share the same name, instead of failing every task with that name.
- Kept consuming pending auto-backup work when re-arming the iOS background schedule fails on app resume, and prevented resume callback failures from escaping as unhandled async errors.
- Restored pending metadata additions, removals, and updates when the final pinned metadata update fails, so a transient upload error no longer drops the batch without a retry.
- Initialized fresh metadata with the canonical image, video, document, audio, archive, and other category buckets instead of a legacy `docs` key that never received document uploads.
- Decremented global category counts and sizes when storage reconciliation purges orphaned remote files, keeping category stats consistent with total file count and storage usage.
- Fixed FastStart virtual projection of MP4/MOV files whose `moov` box uses a 64-bit extended size header, so chunk offsets are still patched instead of being left pointing into the old layout.
- Restored persisted download and web-share tasks into the transfer queue during ServiceLocator startup, before initialization completed, so resumed transfers appear in active progress and notifications.
- Allowed skip-policy downloads to re-enqueue when the previous completed download file is missing on disk, not just bypassing the conflict probe.
- Prevented upload deduplication from linking new files to existing records whose metadata file id was empty or whitespace-only.
- Stopped completed download records with deleted local files from being treated as conflicts on native platforms, so skip-policy downloads can restore missing files.
- Protected remote partitions and snapshot files referenced by pending folder create/delete actions during storage reconciliation, preventing premature purges and double metadata count adjustments.
- Stopped cancelled multipart web-share uploads from calling the remote complete-multipart endpoint after the final part finished.
- Queued pending metadata sync actions when multi-file upload batch metadata commits fail, preventing uploaded files from being silently missing from the remote index.
- Completed queued file copies using the optimistic copy record when the source file was deleted locally before sync ran, avoiding permanently unsynced copies.
- Purged empty orphaned folder partitions during remote storage reconciliation instead of leaving their Telegram partition messages and catalog entries behind.
- Released in-flight video streaming chunk tasks and cancelled the network subscription when a partial HTTP range completes early or the stream aborts, preventing duplicate chunk requests from waiting forever.
- Fixed Web compilation of SVG image viewing by avoiding `dart:io` `File` in `flutter_svg`.
- Replaced deprecated `dart:html` downloads with `package:web` / `dart:js_interop`.
- Cleared the player buffering state when audio/video initialization fails, and prevented late progress callbacks from notifying disposed player view models.
- Hardened completion notifications so unsupported or failing platform plugins cannot turn a completed export/share into a false failure.
- Skipped queued web-share jobs that were cancelled before processing, preventing stale shares from downloading and uploading after cancellation.
- Wired the share-sheet cancel action to the transfer queue and stop storage.to uploads from confirming after cancellation.
- Respect download cancellation after the final chunk and on Web before reassembly/save, and avoid spawning duplicate download workers after pause/resume.
- Restrict temporary cache cleanup to TelStorage-owned prefixes so desktop builds do not delete unrelated files in the shared system temp directory.
- Restrict temporary cache size accounting to TelStorage-owned entries so shared desktop temp files do not distort cache usage or trigger unnecessary eviction.
- Preserve cancelled status for active uploads instead of letting UploadBloc overwrite it with failed and emit an error state.
- Guarded async share-sheet cancel/delete actions with mounted checks so dismissing the sheet mid-request cannot trigger a setState-after-dispose error.
- Guarded cache settings, Sync Center, and storage reconciliation async updates with mounted checks to avoid setState-after-dispose errors.
- Ignored empty file-picker paths in the desktop/web media picker fallback.
- Prevented directory upload traversal from recursing forever through symbolic-link cycles and fixed the upload progress label on native folder shares.
- Disposed stale video/audio players when initialization fails, and guarded player async callbacks and lyrics/chunk refreshes from notifying after disposal or track switches.
- Guarded DocumentViewerViewModel against notifying after disposal and fixed download-queue slot accounting so queued downloads cannot starve when global transfer permits are released.
- Guarded HomeCubit and TransferCubit against emitting state after close when async connectivity, sync, or queue operations finish late.
- Restore skip-policy conflict checks now probe the actual `Backup/<source>/<tree>` destination subpath instead of the default download subfolder.
- Prevented transient Telegram errors while discovering the pinned metadata message from triggering first-time metadata initialization that could overwrite an existing channel index.
- Prevented downloads cancelled while waiting for a global transfer permit from starting or overwriting their cancelled state when the permit later becomes available.
- Fixed the public-share sheet so live progress, cancellation, and failure states update during upload instead of polling only completed jobs.
- Prevented stale image downloads and thumbnails from a previous page from replacing the newly selected image after rapid gallery navigation.
- Renamed temporary subtitle, QR, thumbnail, and staged-ZIP entries to a single `telstorage_` prefix so desktop temp cleanup only removes files owned by TelStorage.
- Fixed Web media uploads and local subtitle picking by reading `PlatformFile.bytes` instead of accessing `PlatformFile.path`, which throws in browsers.
- Normalized Windows path separators when matching folder-backup ledger entries so repeated backups on Windows recognize already-uploaded files.
- Made Web folder ZIP export reject empty folders with the same failure state as native export instead of downloading an empty archive.
- Prevented thumbnail downloads that were in flight when a file was deleted from re-creating the evicted thumbnail in memory or on disk.
- Prevented full-resolution image downloads that were in flight during deletion from re-writing evicted image cache files.
- Fixed expired public-share links being treated as already completed on re-share; re-sharing now creates a fresh share job with cleared link and security settings.
- Excluded expired public-share links from repository lookups so Share sheets open the configuration state instead of presenting an expired link as active.
- Evicted cached document files when their files are deleted, including invalidating in-flight document downloads so deleted content is not re-cached.
- Excluded expired, failed, and URL-less share jobs from the Downloads shared-links list and total share count.
- Guarded download filenames and folder paths against Windows reserved device names such as CON, NUL, COM1, and LPT1.
- Kept public-share records when remote deletion fails so users can retry revoking the link instead of silently losing ownership while the remote link stays active.
- Stopped upload and Telegram request retry loops from retrying user-cancelled operations, avoiding cancel delays and duplicate upload attempts.
- Included cached video thumbnails in cache-limit LRU eviction so `video_thumbs` entries no longer bypass the configured cache ceiling.
- Swept orphaned download staging files across all TelStorage subfolders on resume instead of only the default `other` folder.
- Fixed Linux builds with newer Clang (`json.hpp` literal-operator warning), Windows CMake 4 configuration for the pdfx plugin, and MSVC experimental-coroutine plugin errors, and enabled CI triggers for `umair` and feature branches.
- Sanitized and uniquified temporary video source filenames so filenames with path separators or duplicates cannot fail or collide during thumbnail generation.
- Scoped download conflict checks and re-enqueued jobs to their target subpath so backup/folder restores do not skip files or save into a previous download's folder.
- Honored the skip conflict policy only when a completed download matches the requested target subpath, allowing restores to a different folder to proceed.
- Re-sharing a failed or cancelled job now creates a fresh job so cleared password, expiry, download-limit, and vanity settings do not carry over from the previous attempt.
- Clearing a public share's maximum download limit now persists the unlimited state locally instead of retaining the previous cap.
- Share-sheet cancellation now exits the progress state and reports record-cleanup errors instead of leaving the spinner stuck with the polling timer stopped.
- Treated storage.to API responses with `success: false` as remote share deletion failures so local share records are not dropped while the public link remains active.
- Avoided deleting active recent download staging files during stale-temp cleanup and awaited cleanup before resuming downloads.
- Saved QR code images through the platform save helper so Android/iOS/desktop exports land in the user-accessible TelStorage folder instead of app-private documents storage.
- Delayed revoking browser download object URLs so slower browsers finish starting downloads, and sanitized Windows reserved folder/file segment names before ZIP or local export.
- Fixed the Unlimited downloads quota option on the share sheet so selecting it clears the configured download limit instead of being ignored as a cancelled menu selection.
- Hardened video chunk cache folder names against `.`/`..` traversal, illegal characters, and Windows reserved device names.
- Sanitized thumbnail cache file identifiers so traversal segments and Windows reserved device names cannot escape the thumbnails cache directory.
- Sanitized document and image viewer cache identifiers (including eviction matching) so viewer cache files cannot escape their cache partitions or use invalid Windows names.
- Prevented directory auto-backup from adopting a same-named root-level cloud file for a nested file with a different tree-relative path.
- Enforced the directory backup scan file cap inside large single directories instead of only between directories.
- Normalized directory backup source paths in backup health summaries so Windows backslash and trailing-slash paths report the correct backed-up files and sizes.
- Failed partition saves instead of overwriting an unreadable folder partition with only the incoming refs, and failed removals instead of silently leaving stale refs after a transient fetch error.
- Preserved shared Telegram metadata, chunks, and thumbnails when deleting a deduplicated or copied file that still has another local copy referencing the same remote payload.
- Kept newer thumbnail request deduplication intact when a cancelled request finishes after a fresh request for the same file has been queued.
- Deferred a re-enqueued download until its cancelled in-flight run has unwound, preventing duplicate concurrent downloads and stale run state from overwriting the new job.
- Removed files safely when their MIME-derived category is missing from the metadata category map instead of crashing before metadata is updated.
- Aligned debounced metadata sync category keys with direct metadata updates so archives, documents, and uncategorized files update the same category buckets.
- Re-queued completed public-share records that are missing a share URL instead of treating them as active shares and ignoring the share action.
- Preserved shared Telegram metadata messages, chunks, and thumbnails during storage reconciliation when a surviving local file still references the same payload as an orphaned partition entry.
- Kept backfill pending when a backup rule is disabled mid-run so cancelled uploads are not marked complete.
- Stopped login from surfacing `NotInitializedError` when `.env` is missing by reading `SCRIPT_URL` safely and reporting a clear configuration message (with `--dart-define=SCRIPT_URL=...` fallback).
- Preserved shared per-file metadata messages when renaming or moving a deduplicated file that still has another local copy referencing the same remote metadata.
- Queued a background metadata sync when instant deduplication links a file but the metadata index update fails, instead of silently leaving the copy out of the remote catalog.
- Treated failure to delete the previous metadata message as non-fatal after the new metadata file is uploaded, pinned, and persisted.
- Cleared the in-memory thumbnail cache and cancelled in-flight thumbnail repopulation when users clear the thumbnail cache partition.
- Left folder partition sync uncached when a partition fetch fails so subsequent syncs retry instead of skipping the folder until its remote message changes.
- Invalidated in-flight image and document viewer downloads on cache clear and cleared web viewer memory caches so cleared content cannot repopulate disk or RAM.
- Preserved pending metadata sync mutations when a flush fails before committing the metadata index, so transient fetch or partition errors retry instead of dropping local changes.
- Cleared download, share, upload-resume, pending-action, and backup-lease boxes on logout/account reset so prior-account work never resumes.
- Folded rename/move metadata updates into pending debounced additions so rapid post-upload edits are not overwritten by stale file snapshots.
- Restored folder-share task status transitions to `sharing` while the folder ZIP uploads.
- Removed `dart:io` runtime dependencies from Web-reachable audio/video playback, document viewing, sharing, and QR download paths.
- Formatted all Dart sources under `lib/` and `test/` with the CI Dart formatter and split large files into helpers/extensions to keep every file under the 500-line limit.
- Removed the broken Android CMake cache restore step from Flutter CI that produced false `/usr/bin/tar` cache restore failure annotations.
- Cancelled active web-share jobs before deleting their record, so cancelling an in-progress share from Downloads aborts the upload and cleans up the remote copy instead of leaving an orphaned link.
- Made logout service reset safe before initialization or on repeated calls, and ensured credential storage is still cleared if service teardown throws during logout.
- Pruned QR-code export PNGs older than an hour from temporary storage before saving a new shared QR image, preventing stale temp files from accumulating after each share.

## [1.2.2] - 2026-12-18

### Added

- Production Android release signing via repository keystore secrets; signed releases are published as the latest non-prerelease build.

### Changed

- Upgraded Android Gradle Plugin to 9.5.3, Gradle wrapper to 9.9.3, and Kotlin Android plugin to 2.4.21 with AGP 9 compatibility settings and plugin `compileSdk` alignment.
- Updated GitHub Actions dependencies: `actions/checkout` v7, `actions/setup-java` v6, `actions/setup-python` v7, `actions/cache` v6, `actions/upload-artifact` v7, and `softprops/action-gh-release` v3.
- Updated `screen_brightness_android` to 2.1.7 for AGP 9 compatibility.
- Removed unused `docs/superpowers` and `.commandcode` folders and cleaned repository housekeeping references.
- Bumped application version to `1.2.2+3` and updated user-facing version labels.

### Fixed

- Android AAR metadata compile SDK compatibility for Flutter plugins under AGP 9.

## [1.2.1] - 2026-12-17

### Added

- Complete open-source repository documentation: rewritten `README.md`, `LICENSE` (MIT), `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `SECURITY.md`, `CHANGELOG.md`, issue forms, and a pull request template.
- Updated web app metadata description and manifest branding.

### Changed

- Bumped application version to `1.2.1+2` and updated user-facing version labels.
- Updated backend setup docs to use `WORKER_URL` in `.env` instead of editing source code.
- Documented optional `OPENSUBTITLES_API_KEY` in `.env.example`.

### Fixed

- Backup rules with legacy Hive rows missing appended counters now default those counters safely instead of failing to load ([#46](https://github.com/umairahmadx/telstorage/pull/46)).
- CI now validates Dependabot and fork pull requests without repository secrets ([#44](https://github.com/umairahmadx/telstorage/pull/44)).

## [1.2.0] - 2026-12-06

### Added

- Private Telegram channel storage backend with pinned metadata index, per-folder partitions, and per-file manifests.
- Streaming 19 MB chunked uploads with crash-safe per-chunk resume, SHA-256 verification, instant deduplication, and MP4 FastStart projection.
- Offline-first Hive cache, optimistic file/folder operations, and persistent sync queue with anti-reversion reconciliation.
- Folder management with rename, move, copy, delete, batch operations, search, filters, and storage analytics.
- Media viewers for images, streaming video, audio with LRCLIB lyrics, PDF documents, text/code editing, and Office fallback.
- Auto backup sources for albums and folders with scheduling, filters, retention, backfill, ledger deduplication, and backup health dashboard.
- Backup restore to device with conflict policies.
- Android share-sheet intake and public share links via storage.to with password, expiry, download cap, vanity slug, and folder ZIP sharing.
- In-app diagnostics with persisted logs, uncaught-error capture in UI and WorkManager isolates, and shareable reports.
- Architecture guardrails, Flutter CI pipeline, Dependabot configuration, and tag-driven release workflow producing signed or debug-signed Android APKs with SHA-256 checksums.

[1.2.2]: https://github.com/umairahmadx/telstorage/compare/v1.2.1...v1.2.2
[1.2.1]: https://github.com/umairahmadx/telstorage/compare/v1.2.0...v1.2.1
[1.2.0]: https://github.com/umairahmadx/telstorage/releases/tag/v1.2.0
