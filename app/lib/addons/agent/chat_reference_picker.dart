import 'outline_names.dart';
// The Chat picker for a chat_ref block: chats, then a chat's chapters, then a
// chapter's sections (a chapter with no sections is picked directly). It only
// returns the reference; the block's insert body fills the block from it.

import 'package:flutter/widgets.dart';

import '../../src/rust/api/agent.dart' show OutlineChapter, OutlineSection;
import '../../ui/ui.dart';
import 'chat_reference.dart';

/// A chat and its outline, as the picker lists them.
class ChatRefChat {
  const ChatRefChat({
    required this.sessionId,
    required this.title,
    required this.chapters,
  });
  final String sessionId;
  final String title;
  final List<OutlineChapter> chapters;
}

/// Shows the picker. Completes with the reference to insert, or null.
Future<ChatReference?> showChatReferencePicker(
  BuildContext context, {
  required Future<List<ChatRefChat>> Function() load,
}) => showPickerSheet<ChatReference>(
  context,
  (_) => ChatReferencePicker(load: load),
  desktopWidth: 480,
  shrink: true,
);

/// The picker's content. Public for tests.
class ChatReferencePicker extends StatefulWidget {
  const ChatReferencePicker({super.key, required this.load});
  final Future<List<ChatRefChat>> Function() load;

  @override
  State<ChatReferencePicker> createState() => _ChatReferencePickerState();
}

class _ChatReferencePickerState extends State<ChatReferencePicker> {
  late final Future<List<ChatRefChat>> _chats = widget.load();
  ChatRefChat? _chat;
  OutlineChapter? _chapter;

  void _pick(ChatReference r) => Navigator.of(context).pop(r);

  void _back() => setState(() {
    if (_chapter != null) {
      _chapter = null;
    } else {
      _chat = null;
    }
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ty = context.type;
    return Actions(
      actions: {
        _PickChatIntent: IntentAction<_PickChatIntent>(
          (intent, _) => setState(() => _chat = intent.chat),
        ),
        _PickChapterIntent: IntentAction<_PickChapterIntent>(
          (intent, _) {
            if (intent.chapter.sections.isEmpty) {
              _pick(
                ChatReference.fromChapter(
                  sessionId: intent.chat.sessionId,
                  chatTitle: intent.chat.title,
                  chapter: intent.chapter,
                ),
              );
            } else {
              setState(() => _chapter = intent.chapter);
            }
          },
        ),
        _PickWholeChapterIntent: IntentAction<_PickWholeChapterIntent>(
          (intent, _) => _pick(
            ChatReference.fromChapter(
              sessionId: intent.chat.sessionId,
              chatTitle: intent.chat.title,
              chapter: intent.chapter,
            ),
          ),
        ),
        _PickSectionIntent: IntentAction<_PickSectionIntent>(
          (intent, _) => _pick(
            ChatReference.fromSection(
              sessionId: intent.chat.sessionId,
              chatTitle: intent.chat.title,
              chapter: intent.chapter,
              section: intent.section,
            ),
          ),
        ),
        _BackIntent: IntentAction<_BackIntent>((_, _) => _back()),
      },
      child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: AgentSheets.picker),
      child: PickerSheet(
        header: Padding(
          padding: const EdgeInsets.fromLTRB(
            Layout.gutter,
            Space.lg,
            Layout.gutter,
            Space.sm,
          ),
          child: Text('Chat reference', style: tsDisplay(ty.h3, c.textPrimary)),
        ),
        listHeight: 360,
        list: FutureBuilder<List<ChatRefChat>>(
          future: _chats,
          builder: (context, snap) {
            if (snap.hasError) {
              return _Empty('Chats are unavailable right now', ty: ty, c: c);
            }
            if (!snap.hasData) {
              return _Empty('Loading chats…', ty: ty, c: c);
            }
            final chats = snap.data!;
            if (chats.isEmpty) {
              return _Empty('No chats yet', ty: ty, c: c);
            }
            final chat = _chat;
            if (chat == null) {
              return Column(
                children: [
                  for (final ch in chats)
                    SheetItem(
                      key: ValueKey('picker-chat-${ch.sessionId}'),
                      label: ch.title,
                      icon: Ico.comment,
                      intent: _PickChatIntent(ch),
                    ),
                ],
              );
            }
            final chapter = _chapter;
            if (chapter == null) {
              return Column(
                children: [
                  _BackRow(label: chat.title),
                  if (chat.chapters.isEmpty)
                    _Empty('No chapters yet', ty: ty, c: c),
                  for (final chp in chat.chapters)
                    SheetItem(
                      key: ValueKey('picker-chapter-${chp.id}'),
                      label: outlineNameGist(chp.title, chp.summary).name,
                      icon: Ico.page,
                      intent: _PickChapterIntent(chat, chp),
                    ),
                ],
              );
            }
            return Column(
              children: [
                _BackRow(
                  label: outlineNameGist(chapter.title, chapter.summary).name,
                ),
                SheetItem(
                  key: const ValueKey('picker-whole-chapter'),
                  label: 'Whole chapter',
                  icon: Ico.page,
                  intent: _PickWholeChapterIntent(chat, chapter),
                ),
                for (final s in chapter.sections)
                  SheetItem(
                    key: ValueKey('picker-section-${s.id}'),
                    label: outlineNameGist(
                      s.title,
                      s.summary,
                      chapterName: outlineNameGist(
                        chapter.title,
                        chapter.summary,
                      ).name,
                    ).name,
                    icon: Ico.text,
                    intent: _PickSectionIntent(chat, chapter, s),
                  ),
              ],
            );
          },
        ),
      ),
    ),
    );
  }
}

class _BackRow extends StatelessWidget {
  const _BackRow({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) =>
      SheetItem(label: label, icon: Ico.chevronLeft, intent: const _BackIntent());
}

class _PickChatIntent extends ValueIntent {
  const _PickChatIntent(this.chat);
  final ChatRefChat chat;
  @override
  List<Object?> get props => [chat.sessionId];
}

class _PickChapterIntent extends ValueIntent {
  const _PickChapterIntent(this.chat, this.chapter);
  final ChatRefChat chat;
  final OutlineChapter chapter;
  @override
  List<Object?> get props => [chat.sessionId, chapter.id];
}

class _PickWholeChapterIntent extends ValueIntent {
  const _PickWholeChapterIntent(this.chat, this.chapter);
  final ChatRefChat chat;
  final OutlineChapter chapter;
  @override
  List<Object?> get props => [chat.sessionId, chapter.id];
}

class _PickSectionIntent extends ValueIntent {
  const _PickSectionIntent(this.chat, this.chapter, this.section);
  final ChatRefChat chat;
  final OutlineChapter chapter;
  final OutlineSection section;
  @override
  List<Object?> get props => [chat.sessionId, chapter.id, section.id];
}

class _BackIntent extends Intent {
  const _BackIntent();
}

class _Empty extends StatelessWidget {
  const _Empty(this.text, {required this.ty, required this.c});
  final String text;
  final TypeScale ty;
  final AppColors c;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(Space.lg),
    child: Text(text, style: ts(ty.ui, c.textTertiary)),
  );
}
