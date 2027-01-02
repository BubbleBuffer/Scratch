---
type: topic
layer: state
summary: "Scratch takes its UI tokens, components and the optional agent chat from bb-ui; the pin and how to update it."
parent: "[[app/index]]"
status: current
---

# bb-ui dependency

Scratch's design tokens, UI components and the optional agent chat come from one package, `bb_ui` in [BubbleBuffer/bb-ui](https://github.com/BubbleBuffer/bb-ui), shared with BubblePaw Desktop. Until 0.26 the chat was a separate repository, agent-kit; its widgets, models and BubblePaw backend are now libraries of `bb_ui`.

## What comes from the kit

- `package:bb_ui/tokens.dart`: colours, spacing, sizes, type, motion, `Density`, `SizeClass` and `AppTheme`. `ui/tokens.dart` re-exports it with the app clock (`clockNow` from `core/clock.dart`) and Scratch's own token libraries (below).
- `package:bb_ui/bb_ui.dart`: every component. `ui/kit.dart` re-exports it, and `ui/ui.dart` re-exports that with Scratch's own parts, so screens import one file.
- `package:bb_ui/chat.dart`: the agent chat and its models. Only the agent code imports it, because its many names would clash with the app's.

`ui/kit.dart` hides the names Scratch defines itself (`SearchResultRow`, `TreeRow`, `showToast` and others). A file that wants the kit's `Toggle` imports it from `bb_ui.dart` with `show Toggle`; `ui/database/widgets.dart` has its own.

The tooltip's command shortcuts stay in Scratch: the kit's `AppTooltip.commandShortcuts` is a lookup the app sets. `commandRegistry` (`registry/command_registry.dart`) points it at itself when it is created. `test/ui/app_tooltip_test.dart` covers this through the registry.

The fonts stay bundled in Scratch (`app/pubspec.yaml`); the kit names the same families. Everything else in `ui/` is Scratch's own (note previews, embeds, page icons, boards, databases, emoji picker, toasts and the rest).

## Controls (bb-ui 0.39)

Buttons and text fields are the kit's `Button` and `Field`, used directly: Scratch has no button or field widget of its own. A button that opens a menu passes `open:` for its chevron, a label above another control is `Labelled`, and a question that shows something first (a certificate's fingerprint) is `showConfirm(body:)`. An action that only opens a panel or dialog is `Run.open`, so its button doesn't show busy meanwhile; one that works after the dialog closes stays `Run`. What stays:

- The page editor's text editing and surfaces, and the compact inline inputs (`FieldFrame` or `InputBox` around `PlainField`): chat rename, the emoji search.
- Icons come from `Ico` where the kit has one. `Ix`, `Sx` and `DbIco` keep only what it lacks.

## The other packages (bb-ui 0.39)

- `bb_app`: the log buffer, error hooks and shake rule behind [feedback](feedback.md).
- `bb_files`: the file and folder dialogs (`core/files.dart`). They have no custom titles.
- `bb_lints` as a dev dependency, for `dart run bb_lints:platform_check .` in CI: `dart:io`, `dart:ffi` and native plugins belong in `lib/main*.dart` and `lib/platform/`. `app/platform-exceptions.txt` lists the files that still import them elsewhere; the list only gets shorter (`--update` takes out lines that are no longer needed).

## Design tokens, density and size classes (bb-ui 0.8 and 0.9)

No widget writes a number for spacing, sizes, type, strokes, opacity, colour or durations; it reads a token. The [bb_lints](https://github.com/BubbleBuffer/bb-ui/tree/main/packages/bb_lints) analyzer plugin enforces this: `app/analysis_options.yaml` enables it, and CI runs `dart analyze --fatal-infos` in `app/` (not `flutter analyze`, which does not report plugin diagnostics, and without `lib`/`test` arguments, which skip plugins). A raw value is suppressed only on its line with a reason: icon glyph geometry, the QR matrix and the calico art.

- Shared values come from bb_tokens: `Space`, `ControlSize`, `IconSize`, `Stroke`, `Alpha`, `Radii`, `Widths`, `Heights`, `Sizes`, `Motion`, the type roles (`context.type.ui`, `.item`, `.uiSmall`...) and `Weight` (0.9 has two UI weights, `regular` and `strong`, and the display face's `display` and `displayStrong`; token values come from the design repository).
- Scratch's own values have names in `app/lib/ui/tokens/` (exported by `ui/tokens.dart`; the lint accepts raw values in `*_tokens.dart` files): `shell_tokens` (pile, home, compact dock and tree, sidebar, toasts, search), `editor_tokens` (block rhythm, handles, columns, headings, block parts, page chrome and header, editor menus), `inline_tokens` (inline marks and chips), `today_tokens`, `calendar_tokens`, `settings_tokens` (the settings family, sync, trash, QR), `agent_tokens`, `panel_tokens`, `picker_tokens`, `board_tokens`, `space_tokens`, `type_tokens`, `glyph_tokens`, `art_tokens` and the colours: `block_color_tokens` (block palette), `color_tokens` (image overlays, cover swatches). The database's are in `ui/database/db_tokens.dart`.
- The shell (`shell/app_shell.dart`) sets the `Density` from the platform (`Density.forPlatform`: touch on Android and iOS, pointer on desktop; `NotesShell.density` overrides it in tests) and a `SizeClassScope` from the window size (`shellSizeClass`: on Android a window whose shortest side is under 600 is compact in both orientations; otherwise below 768 wide, the old breakpoint, the window counts as compact because the sidebar beside the page pile needs the room; bb_ui's medium and expanded above). bb_ui's own overlays that follow the window (`SelectButton`, `showPickerSheet`, the command palette) use bb_ui's 600 breakpoint, so between 600 and 768 they open as popovers or panels while the shell shows its compact layout. The kit's `BbThemeScope` takes the same density. On a compact window the shell also takes the left and right system insets for every screen and popup and removes them from the `MediaQuery` below (the strips are desk colour); top and bottom stay with the screens. A popup route placed from a global rectangle must convert it into the overlay's coordinates, as the kit's `showPopover` does.
- `context.mobile` is gone. Layout decisions (the compact home and its dock, stack navigation, sheets instead of popovers, full screens instead of panels, stacked rows, gutters) read `context.sizeClass.isCompact`; sizes, hover, long presses, the soft keyboard's toolbar and native text selection read `context.touch` or `context.metrics`. A narrow desktop window gets the compact layout with pointer sizes; a tablet the wide layout with touch sizes. `BlockContext` has `touch` and `compact`.
- Text-bearing rows and buttons take a minimum height, not a fixed one.

## The pin

`app/pubspec.yaml` pins `bb_ui`, `bb_app`, `bb_files`, `bb_ui_testing` and `bb_lints` to one bb-ui tag, and `app/analysis_options.yaml` pins the `bb_lints` plugin to the same one. `bb_tokens` comes with `bb_ui` through a path inside that repository, so Scratch does not declare it: a direct declaration would be a second source for pub. `pubspec.lock` records the resolved commit.

## Bumping it

1. Read bb-ui's migration guides for the versions in between and run its migrate tool (`dart run bb_lints:migrate app`).
2. Change the tag in both files, run `flutter pub get` in `app/`, and commit `pubspec.yaml` with `pubspec.lock`. Run analyze, the add-on boundaries and the agent tests; require CI green.
3. If the kit changed anything visible, the pull request shows before/after screenshots and updates the goldens on purpose.

To try an unreleased kit change, point `ref:` at a branch or commit for a draft pull request, or use `dependency_overrides` with local `path:` entries; never merge either.

## The chat pane's packages

The agent chat's outline and the Agent chat pane (`app/lib/addons/agent/kit_*.dart`, see [Agent](../addons/agent.md)) use the chat widgets, models and backend that ship inside `bb_ui`. They have no pin of their own: the one `bb_ui` tag in `app/pubspec.yaml` covers them.

## The chat outline

The local Rust reader in [`crates/agent`](../../crates/agent/src/lib.rs) chooses the notes-owned `agent/chat_outline.sqlite` outline first (including a saved empty outline), then BubblePaw's LCM `context_subject_chapters` and `context_episodes`, then legacy `context_chapters`. It reads LCM through the pinned SDK's public store APIs. A session with no LCM rows retains the legacy behavior.

LCM subject chapters have consecutive episode membership. Their ordinal defines chapter order; each episode becomes a section with its title, summary and inclusive message anchors. Chapter anchors span their first and last episodes, timestamps come from those messages, and the SDK's open/closed status determines whether the chapter is ongoing. LCM split decisions are not displayed as user decisions.

The shared [LCM title helper](../../crates/agent/src/outline_lcm.rs) uses a closed chapter's generated description, or an open chapter's first episode title. Without an episode it returns an empty title; it invents no placeholder. Automatic chat titles use the same rule and source order, and explicit user renames remain sticky. The SDK writer creates a chapter together with its first episode, so the no-episode title case is covered directly by the helper test. The outline DTO and Dart adapter are unchanged; this read path does not add Hub outline RPCs.

Chapter cards and headings, section dividers, the where-am-I strip, Contents and their menus, the fold and jump state, the indexed list and its row layout come from the kit (`OutlineController`, `OutlineList`, `OutlineWhereStrip` and the rest of `agent_kit`'s outline area). Scratch's side is `addons/agent/agent_outline.dart` (the store's `ChatOutline` becomes the kit's `Outline`), `ChatReaderController` (composes the kit's `OutlineController`; keeps following the end of a live reply, pending references, the plain list and `keepMessagePosition`) and `ScratchChatBody`, which passes the host actions as `OutlineAction`s. `ItemRow` carries an item id, so the chat looks the item up when a row is built. The chat itself is `ScratchChatPane(store, panel)`.

The kit reads its tokens through `BbThemeScope`. `NotesShell` wraps the app in one, above the navigator, because the kit's sheets and menus are routes and read the scope too.

## Compacted history data (trial)

The Rust agent exposes `read_session_compacted_history(store, session)`,
`session_compacted_history_at(data_dir, session)`, and
`Agent::session_compacted_history(session)`. Flutter calls
`NotesAgent.compactedHistory(sessionId: ...)` through the generated bridge.
The data call is a projection only. The trial UI that draws it is described under "Compacted history in the chat".

The call reads the SDK's legacy checkpoint, legacy chapters, LCM subject chapters,
episodes and canonical messages on demand. It never reads the notes-owned
outline, writes summaries, caches results or creates tables. The outline keeps
its existing source precedence independently.

`CompactedHistory` contains `compactable`, `message_count`, `message_ids`, `boundary` and ordered
`segments`. Rust segments are `LegacyCard`, `ChapterCard` or `Messages`. The
bridge uses a plain tagged DTO: `kind`, `range`, and nullable `legacy` and
`chapter` payloads; exactly the payload selected by the kind is present.
Uncovered gaps appear as Messages at their original position. The final segment
is always Messages, including an empty range when all messages are summarized.
Its start is the boundary for “Full messages from here”. An empty chat has
`Messages(0..0)` and boundary 0. Any overlapping summary coverage returns
`compactable: false`, no segments and boundary 0; consumers display the chat in
full. Remote agents likewise return `compactable: false`, since this local-only
call cannot inspect the hub's store.
For a one-based “message N” label, display `boundary + 1`.

A gap between episodes inside a chapter splits it into contiguous ChapterCard
parts, with Messages between them. The parts share the chapter ID, title, status
and summary. Their one-based `part` and `parts` identify their position; each part
has its own range, anchors, times and episodes. Only the last part carries
`message_count` and `episode_count` (nullable footer totals for the whole
chapter), plus `decisions` and `sections`. Earlier parts have no footer counts
and empty metadata lists. The message total sums the
episode ranges, excluding the uncovered gaps. An unsplit chapter has
`part = parts = 1` and both footer totals.

All ranges are **zero-based, start-inclusive and end-exclusive**, in canonical
`Store::messages` order. They are not global SQLite sequences or indexes into a
filtered UI transcript. Counts include canonical runtime notices; Scratch's
ordinary session-state projection filters those notices. Card and episode
message IDs and a complete canonical `message_ids` index-to-ID map are supplied
so a later UI adapter can locate every segment in the displayed messages without
treating canonical indexes as filtered indexes. It can slice the ID map for a
Messages range and select the matching displayed messages, omitting hidden notices.

| Data | Source |
| --- | --- |
| Legacy checkpoint | Range starts at 0 and ends just after `through_message_id`; stored summary; no title. |
| Legacy chapter | Stored ID, title and summary; first and last message IDs give its range. No episodes are fabricated. |
| LCM chapter | Stored ID and open/closed status; the shared #57 title helper uses the closed description or first episode title. Closed summary is returned as stored; open summary is absent. |
| Chapter decisions and sections | Core v0.3.0's optional close-time `context_subject_chapters.data` keys. Decisions preserve stored strings. Sections preserve names and convert Core's session episode ordinals to inclusive, one-based chapter-local episode positions. Ranges must tile all chapter episodes in order. Missing or malformed keys give an empty list independently; open chapters always have empty lists. Nothing is inferred from prose or episode Actions. |
| Chapter times and counts | First and last covered timestamps for the part. Only the last part carries whole-chapter totals: summed episode range lengths and episode count. |
| Episode | Stored ID, title and message anchors; timestamps and count from those canonical messages. Gist and action rows are parsed from the stored summary. |
| Actions | The existing port of BubblePaw-base's v3 Actions parser, including its upstream tests. This pin update preserves the current action projection. Summaries without Actions return an empty list. |
| Action metadata | Stored verb and target; conservative target classification; change and outcome joined as the change marker when present; explicit point-of-interest kind and reason. No missing marker or reason is invented. |
| Episode counters | Parsed row count, rows with an explicit point of interest (including errors), and rows explicitly marked error. |

Explicit `page:` and HTTP(S) targets classify as pages; Ran and Asked classify
as commands and questions. Read and file-edit verbs require path or filename
syntax to classify as paths; ambiguous targets remain Other.

The reader and real SDK-writer fixtures are in
[`compacted_history.rs`](../../crates/agent/src/compacted_history.rs) and
[`tests/compacted_history.rs`](../../crates/agent/tests/compacted_history.rs).
The optional metadata follows the [Core v0.3.0 contract](https://github.com/BubbleBuffer/BubblePaw-Core/blob/v0.3.0/docs/lcm-contract.md).
The normal chapter read uses the SDK. If typed decoding fails, a read-only
connection to the SDK-resolved chat file decodes the same chapter rows with only
the optional decisions/sections keys removed, then reads those keys independently.
Malformed optional metadata cannot discard otherwise readable history or alter
stored data. The fallback does not load telemetry because the display projection
does not expose chapter usage or reasoning. Invalid base chapter data still
reports its normal read error.
The parser was ported from BubblePaw-base `8c27a80e`,
`crates/bubblepaw-runner/src/episode_actions.rs`; upstream verb aliases, malformed
row handling and v2 compatibility are retained.

## Compacted history in the chat (trial)

Each chat has a setting, **Chat history: Full | Compacted (trial)**, default Full. It is saved per chat on this device in `agent_chats.json` (`"history": "compacted"`, written only when on; `AgentChatPref.compacted`, `AgentStore.historyCompacted` and `setHistoryCompacted`). A gear above the transcript opens the popover (a sheet on a phone) with the mockup's copy (`agent_history_setting.dart`). The gear shows only for a chat whose history has summary cards; every other chat looks exactly as before, so the Full goldens are unchanged.

In Compacted, older history is the kit's history cards (agent-kit 0.15.1, `history/`, documented in its `docs/agent-kit.md`): a legacy summary card, a closed chapter card that opens into episode cards, and for the open chapter a plain group header over its always-listed episodes. An episode opens into its action log and from there into its original messages. A hairline, "Full messages from here · message N" (N is `boundary + 1`), marks where full messages begin; below it is the live end, drawn by the same item views as the Full list. The chat opens scrolled to the hairline.

Scratch's side:

- `agent_history.dart` maps the store's `CompactedHistory` onto the kit's plain view models (`HistoryChapter`, `HistoryEpisode`, `HistoryLegacy`) and builds the `TranscriptList` entries. `historySegments` gives every covered message the key of its episode, legacy card or stretch shown in full, and `agentTurns` splits turns along those keys, so no turn straddles a card edge. A card's original messages are built only when an episode opens ("Show messages"). A Messages stretch inside a split chapter stays in place between its parts.
- `AgentStore` loads `compactedHistory(sessionId:)` with the outline and keeps it as `compacted` for the open chat. It is read-only data: nothing is written back.
- The compacted list is a third body of `ScratchChatBody`, beside the plain list and the outline list. It has its own scroll controller, viewport key and `HistoryController` (what is open), so switching never shares a position with the other lists. The outline strip is hidden in this mode and the outline's own sync is skipped.
- Shown as Full whatever the setting says: a chat with `compactable: false` (no notice), a chat with no card, and a chat with a pending reference (it needs the full transcript to jump into).
- Switching the setting keeps the draft (the composer stays mounted) and the place: the message at the top of the view is measured before the switch and the new list opens there (a card, when the message is inside one).
- A chapter card shows the chapter's `decisions` (one `◆` line each) and `sections` (a coloured bar and a name each) under its summary, and `N sections` in the counts. `historyChapter` maps both from `ChapterCard`; they are set on the last part of a split chapter only, and an empty list leaves its row out, so a chapter without them looks as before. Section episode ordinals are kept on the view model but not drawn.

Tests: `agent_history_map_test.dart` (mapping and entry order, no native core), `agent_history_test.dart` (opening on the hairline, the folding toggles, draft and place across a switch both ways, `compactable: false` as Full, Full as default) and `agent_history_golden_test.dart` (desktop and phone, light and dark: `goldens/compacted/`). The compacted baselines are Linux renders (the other goldens are Windows baselines). CI compares them in the `flutter` job (step "compacted-history goldens, Linux baselines") on a pinned Flutter version; to change them, re-render with `flutter test --update-goldens test/agent_history_golden_test.dart` on that Flutter on Linux (a CI run that uploads the PNGs), review, and commit. A Flutter bump needs the same re-render.

## Search widgets

The search presentation is bb_ui's (`package:bb_ui/search.dart`, imported as `bb`): `SearchPanel` (field, filter slot, arrow and Enter selection, notes), `SearchResultsList`, `SearchResultRow`, `SearchGroupHeader`, `HighlightedText` and `SearchTypeChips` over neutral `SearchResult`, `SearchResultSection` and `SearchTypeChip` models, with `termHighlights` for the marked ranges. Scratch keeps the mapping and the data. It is shared by the Ctrl+K overlay, the mobile search screen and home's inline results through `app/lib/shell/search_widgets.dart`, which re-exports three files: `search_result_widgets.dart` (`searchResultOf` maps a `Hit` to a `bb.SearchResult`: title tone, page icon and path or the source's icon, highlights; plus the Hit-typed `SearchResultRow` and `SearchResultsList` adapters that map a picked result back to its `Hit`), `search_type_chips.dart` (which `type:` chips a query shows, drawn by bb) and `search_panel_body.dart` (a thin wrapper around `bb.SearchPanel` that keeps the `type:` rewrite). The shared list builds all result models up front instead of one per visible row. Rows from registered sources are opaque to them: a hit's `target` is read only by the source that wrote it, and `openChatHit` (`addons/agent/chat_search.dart`) is the Agent source's open. `ChatSearchTarget` (`chat_search_target.dart`) reads and writes that JSON and imports nothing from navigation. `test/search_open_contract_test.dart` pins the open contract: a malformed target says why, an anchored hit asks for its range with the hit's labels, and a chat the agent does not have is reported.

## Command palette

The command palette is bb_ui's (`package:bb_ui/palette.dart`, bb-ui 0.7.1): `showCommandPalette` opens a 560-wide panel near the top of the window (the full screen with a Cancel button on a phone) over a list of neutral `PaletteCommand`s (id, title, subtitle, group, shortcut label, enabled with a reason, icon from `Ico`). Typing fuzzy-filters (case-insensitive, characters in order, a contiguous or word-start match ranks higher, matches marked); Up and Down move the selection and stop at the ends, Enter runs it, Escape closes, Tab stays in the field. A disabled command is listed with its reason and never runs. Focus goes back to what had it, and the future completes only after that, with the picked command.

Scratch's side is `app/lib/shell/command_palette.dart`: `paletteCommands` maps `commandRegistry` onto the neutral model, sorted by label (enabled checks run when the palette opens; `Command.disabledReason` is the text shown for a disabled one, "Not available now" when a command gave none; the shortcut label is the command's first shortcut), and `openCommandPalette` runs the picked command through `CommandRegistry.run`, so its `BuildContext` action, shortcut binding and enabled check stay in the registry. The palette lists every registered command except `palette.open`. The command `palette.open` ("Command palette") is registered with the shell commands and opens with **Ctrl+Shift+P**, because Ctrl+K and Ctrl+P already open search. `test/command_palette_test.dart` covers opening by the shortcut, filtering, running, focus restore, a disabled command and the phone layout without the native core.

## Chat preferences

Each chat's host ("Runs on"), picked model and history setting stay in Scratch; no kit widget reads them, so agent-kit has no preferences API. `AgentChatPrefs` (`addons/agent/agent_chat_prefs.dart`) holds the choices and goes through a small `AgentChatPrefsStorage` interface (`read`, `write`). `AgentChatPrefsFile` (`agent_chat_prefs_file.dart`) is the only implementation: the device's `<data dir>/agent_chats.json`, never synced, in the same format as before (an object keyed by chat id, `{"host": ..., "model": ...}`, plus `"history": "compacted"` while that chat shows compacted history, two-space indent). `AgentStore` builds it with that file, or with no storage (memory only) when it has neither a data dir nor a settings file. A missing or unreadable file, and entries that are not a valid choice, give no choices. A save writes `agent_chats.json.tmp` and renames it over the file; a failed save is dropped, so the choice stays in memory for the run, the old file is left as it was and the next save that works writes everything. `test/agent_runner_select_test.dart` covers the round trip, a junk file, a file saved by earlier versions (loaded and re-saved byte for byte), a failed save and a throwing storage.

## MCP and runner settings

The MCP servers (Settings > Connectors > Tools for the agent) and the runner pickers (Settings > Agent) stay in Scratch. Their rows, fields, toggles and select buttons already come from `bb_ui` (the settings controls); nothing else in them is used twice, and no kit consumer needs agent-specific settings, so neither bb-ui nor agent-kit has a settings API for them. Each is split into logic without widgets and a layout file:

- `agent_mcp_draft.dart`: a server as editor text (`McpServerDraft`), `validateMcpServer`, `mcpServerJson` and the list edits (save in place or at the end, turn on or off, remove). The format is BubblePaw's `McpServerSettings`. A save starts from the server as saved, so keys the editor doesn't show (`cwd`, `env_from`, timeouts, anything newer) stay as they are; a change of type drops only the other type's keys (a URL server has no `command`, `args`, `env`, `env_from` or `cwd`; a command server no `url` or `headers_from`).
- `agent_mcp_controller.dart`: `McpServersController`, the section's state (polled server states, the open editor, its error) over `read`, `write` and `status` functions. `McpServersSettings` (`agent_mcp_settings.dart`) wires them to this device's AI settings (`agentMcpServers`, not synced) and `AgentStore.mcpStatus`, and lays the section out.
- `agent_runner_choices.dart`: the chosen runner, the help lines and the model pickers' options; `agent_runner_settings.dart` lays them out and saves through `AgentStore` (vault defaults, synced).

`test/agent_mcp_server_json_test.dart` has the table tests (every validation message, duplicate names, both transports and a change between them, unknown keys through load, edit and save, byte for byte). `test/agent_mcp_controller_test.dart` covers the controller and the runner choices; `test/agent_mcp_settings_test.dart` and `test/agent_runner_select_test.dart` cover the screens.

## Transcript and composer port (plan)

Port plan step 7: the chat's transcript and composer move onto the kit's surfaces (`agent_kit`: transcript, activity, approval, composer) fed by Scratch adapters, in increments that each land as one pull request. Scratch's current look is the target. A pull request either leaves the agent goldens byte-identical or lists every changed image with the reason; a change the kit cannot make without altering what the user sees or does is a design question and waits for an answer.

What stays in Scratch, through the kit's hooks: reference chips and the vault's page mentions (`MarkdownRenderer`, `MentionSource`), page-edit rows with their undo that finishes later (`onUndo`), a draft that is kept when a send fails, the page, selection and chat context a message carries, and the chat store itself. The kit never reads `AgentStore`.

### Protective tests (done first)

These run on the code before any increment and stay green through all of them.

- `test/agent_composer_input_test.dart`: an `@` answer for an older query that arrives after a newer one is dropped (arriving after, and arriving while the newer one is pending); an answer after the `@` is gone shows no menu; a send that fails (a model no provider serves) keeps the draft, the picked mention, the page chip and the quoted selection, and the same draft then goes out whole; a chat that cannot be created keeps the draft. `AgentComposer` takes an optional `mentionSource` (default `mentionPages`) so the test controls when each answer arrives; this is the seam the kit's `MentionSource` replaces.
- Already in place: `test/agent_transcript_order_test.dart` (item order and tool ownership), `test/agent_chat_partb_test.dart` (live turn, edits, undo, context chips, composer layout), `test/agent_test.dart` (approvals, steer and stop), `test/agent_golden_test.dart`, `test/agent_panel_golden_test.dart`, `test/chat_reference_golden_test.dart`, `test/mobile_agent_golden_test.dart`.

### Increments

| # | Increment | Moves to the kit | Stays in Scratch | Protected by |
|---|---|---|---|---|
| 0 | Protective tests, the `mentionSource` seam, this plan | nothing | everything | the tests above |
| 1 | Transcript adapter: `AgentSessionState` and the open chat's live state to the kit's `TranscriptItem`s, with no widget change | nothing visible | the mapping (`agent_transcript.dart` keeps ordering, ownership and outline segments) | order test; new mapping tests; goldens identical by construction |
| 2 | Approval (done) | `ApprovalBar` (keys 1, 2, 3, "Needs approval", waiting time, Details) replaces `ApprovalCard` | the mapping from `AgentApproval` (`kitApproval`, `kitToolTarget`) | approval tests in `agent_test.dart` and `agent_chat_partb_test.dart`; approval goldens |
| 3 | Tool and code cells (done) | `ActivityGroupView` replaces the work row's list (agent-kit 0.10.0: verb-count summary by default, `summaryOf` and `footer` hooks) | Scratch's verb line (`workSummary`, passed as `summaryOf`), the "Show code" disclosure and `CodeCellRow` (the `footer`), the mapping from tool activity to `ToolRow`s | partb activity tests (the toggle is now the summary text); agent goldens |
| 4 | Edit rows (done) | `FileEditRow` and `DiffView` replace the edit row's body (agent-kit 0.10.0: `FileEdit.label`, `openEveryEdit`, `UndoRefused`) | `AgentEditRow` as the wrapper: wording ("Moved X to trash"), Open at the changed blocks, undo that finishes later with its refusal text, the untitled-page name (`kitFileEdit`) | partb edit and undo tests (controls are found by their text), `agent_store_partb_test`, the panel golden |
| 5 | Turn view (done, agent-kit 0.12.0: `TurnLayout`; the working line stays in Scratch, the kit has none) | `AssistantProse` and the kit notice lines (Stopped, run error: now muted and danger ink with an icon) replace the turn's text and notice widgets | `AgentMarkdown` as the `MarkdownRenderer` (reference chips, page links), `Add to note` | partb live-turn test; reference goldens |
| 6 | Transcript list (done, agent-kit 0.14.0: the plain list is `TranscriptList(entries:)`; uniform 14 px `rowGap` plus `gapBefore`, host `entries`, external `scroll`, `viewportKey`, `gutter` and `padding` hooks; a block of summary cards above a "Full messages from here" boundary fits through `entries` and `gapBefore`, not built; the reader keeps the plain-to-indexed handoff, pending references and keep-position) | `TranscriptList` under the outline rows (follow the end, jump to latest, anchor restore) | `ChatReaderController` (pending references, keep message position) | outline widget, split and live tests; order test |
| 7 | Composer (done, agent-kit 0.13.0: the kit composer takes Scratch's look, via `bb_ui` primitives; hooks `ComposerKeys`, `chipKeyOf`, `onMentionPicked`, `mentionLook`, `runningSendLabel`, `workspaceLocked`) | `AgentComposer` with a `MentionSource`; chips from `KitRef`s | the mention source over pages and chats, the page, selection and chat context, host and model pickers, the draft kept on a failed send | `agent_composer_input_test.dart`; partb composer tests; composer goldens |

Each increment from 2 on first checks whether the kit can draw Scratch's current look. Where it cannot, the kit change is released first (agent-kit v0.7.x, bb-ui v0.6.x, pinned by commit SHA as under "Bumping it") and the Scratch pull request follows. The pull request runs a temporary workflow that renders the agent goldens on main and on the branch with the same bridge and compares the images; it is removed before the merge.

### Known differences to settle before increments 2 to 7

These are visible or behavioural, so the swap cannot be byte-identical until each is decided or the kit grows an option:

- Approval (settled, done): the kit's bar replaces the card. It sits above the composer and reads Approve, For session and Deny with the keys 1, 2 and 3. It names the tool and its key argument (a command, path, URL, title, query or page) on one line, cut with a tooltip; Details opens the full arguments as indented JSON. The old `agent-approve-*` keys are gone and the tests find the buttons by their text.
- Edit rows (settled): the kit's `onUndo` returns a future and the row reads "Undoing…" until it completes, "Undo failed" if it throws (agent-kit 0.8.0).
- Edit rows: the kit's undo is a void callback and its row cannot show that an undo is running or failed; Scratch's finishes later and reports.
- Composer (settled): the kit's `onSubmit` returns `FutureOr<bool>` (agent-kit 0.8.0) and the composer clears only on `true`, so a failed send keeps the text, the mentions, the chips and the quote. `agent_composer_input_test.dart` proves it.
- Transcript: Scratch groups a turn's messages, activity, edits and cells into one `AgentTurn` item per outline segment; the kit's items are flatter. The mapping in increment 1 has to carry segment ids so the outline and "keep message position" still find their rows.

## Approval bar

A request the agent waits on is the kit's `ApprovalBar` (agent-kit 0.8.0), not a card in the transcript. `ScratchChatPane` draws one bar per pending approval above the composer (`AgentApprovalBars`), each from `kitApproval(AgentApproval)` (`kit_backend.dart`): tool name, a target taken from the call's `path`, `command`, `url`, `title`, `query`, `page`, `name` or `id` argument (first present), the request time for "waiting 12m" (read against the app clock), and the arguments for Details. Approve, For session and Deny (with an optional reason) call `AgentStore.decide` as `approve`, `approve_session` and `deny`. The first bar answers to 1, 2 and 3 while no text field has focus, focus is inside the bar, or the composer is empty (`AgentComposer` takes the draft's controller for that). With the chat on screen and in the dock, each chat is an `ApprovalKeyPane` (agent-kit 0.10.0): 1, 2 and 3 go only to the bar of the pane that has focus, else the pane focused last, never to two bars (`test/agent_approval_keys_test.dart`). The transcript no longer has approval items (`ApprovalItem` is gone from `agentTurns`). `test/agent_test.dart` covers approve, deny with a reason, the keys, and the `project_open` request.
