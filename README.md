# Echo

A private, general-purpose AI assistant that runs entirely on the phone. The
app downloads a model once, then works offline: no account, no server, and
chats never leave the device.

Built with Flutter (latest stable, 3.50). Inference uses [llamadart](https://pub.dev/packages/llamadart),
which runs GGUF models with llama.cpp on Android and iOS.

## Screens

| Welcome | Choose a model | Download |
|---|---|---|
| ![](screenshots/goldens/01_welcome.png) | ![](screenshots/goldens/02_choose.png) | ![](screenshots/goldens/03_downloading.png) |

| Chat | Conversation | Chats |
|---|---|---|
| ![](screenshots/goldens/04_chat_empty.png) | ![](screenshots/goldens/05_conversation.png) | ![](screenshots/goldens/06_drawer.png) |

| Thinking | Memories | Settings |
|---|---|---|
| ![](screenshots/goldens/12_thinking.png) | ![](screenshots/goldens/11_memories.png) | ![](screenshots/goldens/09_settings.png) |

| What Echo has learned | Rating a reply |
|---|---|
| ![](screenshots/goldens/19_learned.png) | ![](screenshots/goldens/20_rating.png) |

| Calculator |
|---|
| ![](screenshots/goldens/21_calculator.png) |

Regenerate with `flutter test screenshots --update-goldens`.

## What's in the app

- **First run:** reads the phone's RAM and recommends a model, then downloads it
  with progress, cancel and resume.
- **Models:** three Qwen 3.5 sizes (Quick 0.8B, Balanced 2B, Smart 4B). All are
  Apache 2.0 and need no Hugging Face login. Download, switch and delete them.
  The list is in `lib/services/catalog.dart`.
- **Context:** Echo sends the model one system prompt plus the conversation,
  and the model works out what you want from the whole chat. There is no
  keyword routing, so a follow-up like "make it 5 days" stays part of the
  trip plan. See "How Echo uses context" below.
- **Two kinds of memory:**
  - *Saved memories:* when a message says something about you ("I…",
    "my…"), the model picks out facts worth keeping (name, work, family,
    preferences, plans). A fact is saved only if your message supports it.
    "Remember that…", "Forget…", "remove the dog memory" and corrections like
    "there's no dog named Max" work directly, and Settings › Manage memories
    lists, edits and erases them. Only the memories related to a message go
    into the prompt (by shared words, or by meaning with the search model).
  - *Past chats:* Echo searches earlier chats for exchanges related to your
    message (`lib/services/chat_search.dart`). With the optional search model
    (nomic-embed-text v1.5, Apache 2.0, 146 MB) it searches by meaning;
    without it, by keywords. Each is a separate switch in Settings.
- **Rename the assistant:** "your name is Echo from now on", or Settings ›
  Assistant's name.
- **The agent decides, per message** (`judgeEffort` in
  `lib/services/agent.dart`):
  - *Which model answers:* with more than one model downloaded and the
    model picker on **Auto**, small talk goes to the fastest model, everyday
    questions to Balanced, and maths, code, plans and long questions to the
    strongest. The loaded model is kept when it's close enough, so a chat
    doesn't reload on every message. The whole conversation goes to whichever
    model answers, and the reply shows which one it was. Picking a model by
    hand turns Auto off.
  - *Whether to think:* only hard questions, never small talk and never on
    Quick. Thinking that runs too long or says "wait" over and over is cut
    off, and Echo answers directly instead of showing nothing.
- **Replies in the background:** switch apps while Echo is writing and
  - *Android:* it keeps going. A foreground service shows a live notification
    ("Thinking…", "Writing… <first words>"), which Android 16 promotes to a
    Live Update with a status-bar chip. When the reply is done, "Reply ready"
    shows its first lines; tapping it opens the chat.
  - *iPhone:* iOS doesn't let background apps use the GPU, which runs the
    model, so the reply pauses where it is and a notification says it's
    waiting. Tapping it, or coming back, finishes it from where it stopped
    (or starts it again if it had barely begun).
- **Downloads that keep going with Echo closed:** models (0.5 to 2.7 GB)
  download through the phone's background transfer service (WorkManager or
  user-initiated jobs on Android, a background URLSession on iPhone), with a
  progress notification. With no internet, the download waits and resumes
  where it stopped. A download that finished while Echo was closed is
  checked (GGUF header, full size) and picked up at the next launch. Where the
  service isn't available, Echo downloads in-app as before.
- **A calculator for maths:** small models predict numbers rather than
  compute them, so they slip. For a question with numbers, the model first
  writes the working as named steps ("dry_weight = 100 * 1%",
  "new_weight = dry_weight / 2%") without computing anything. Echo works each
  step out exactly with its own parser (no code is run), and the model answers
  from those results. The steps show under the reply as "Calculated 3 steps".
- **Learns from you, offline:** the model is never retrained. Instead Echo
  keeps short notes, in one file on the phone, that shape later replies:
  - *How you like replies:* "keep it shorter", "reply in Roman Urdu", "no
    emojis". Said with "always" or "from now on", or twice, it becomes a
    lesson in every prompt.
  - *Which model to use:* a question you retried, or rated 👎 for making
    things up, sends similar questions to a stronger model next time.
  - *Replies you liked:* 👍 keeps a reply as a style example for similar
    questions.
  - *Daily review:* once a day, while the phone charges and Echo is open and
    idle, the model merges repeated memories and removes ones a newer memory
    replaced. Its suggestions are checked against the memories, and it never
    removes more than a third. A message cancels it.
  - Settings › What Echo has learned lists every note with why it was
    learned, deletes any of them, and turns learning off.
- **Sources:** a reply that used memories or earlier chats shows "Used 1
  memory · 1 earlier chat". Tap it to see exactly what was used and open the
  chat it came from.
- **Voice input:** tap the mic in an empty message box. A live waveform
  replaces the box while you speak. Tap ✓ and your words land in the box to
  check and edit before sending (✕ throws the recording away). Two engines,
  chosen in Settings › Voice input:
  - *Phone:* the phone's own recognizer. No download and instant, but some
    phones send the audio to their maker.
  - *Echo offline:* Qwen3-ASR 0.6B (Apache 2.0, about 1 GB) runs inside Echo
    through llamadart, so audio never leaves the phone. Recordings are cut
    into 25-second clips, since the model handles up to about 30 s well.
- **Temporary chat:** the ghost button on a new chat. It isn't saved, doesn't
  use or create memories and isn't searched later.
- **Chat:** replies are typed out character by character and rendered as
  Markdown. While Echo works, a shimmering line says what it is actually
  doing ("Reading the conversation…", "Searching your chats…"). Stop, Copy, Regenerate,
  and an optional "think before answering" mode.
- **History:** conversations saved on the device (JSON files in app support
  storage), with rename and delete.
- **Design:** Apple's Liquid Glass look. Translucent glass bars, buttons,
  sheets and sidebar float over the content, with blur, a light-catching
  rim and press feedback (`lib/ui/glass.dart`). It also has iOS system
  colours, continuous corners, Phosphor icons (MIT, bundled), iOS switches, sliders and
  segmented controls. Text uses Apple's type scale: SF Pro on iPhone, and
  Inter on Android, because SF Pro is licensed for Apple devices only.
  The default theme is light blue and white, with a dark mode.
- **Feels like iOS on every phone:**
  - bouncing scroll and swipe-from-edge to go back
  - iOS text selection and copy/paste menu
  - large titles that collapse into the bar as you scroll
  - long-press a message for the iOS context menu (Copy, Try again)
  - swipe left on a chat to delete it, and a jump-to-latest button
  - the message box rides on top of the keyboard; dragging or tapping
    the chat dismisses the keyboard
- **Settings:** your name and about you, personality (friendly, direct,
  formal, playful), custom instructions, saved memories and past-chat
  search on/off, the search model, creativity, reply
  length, delete chats, erase memories.

## How Echo uses context

Each step follows what the big AI assistants document, or the research they
build on.

1. **No keyword routing.** The model reads the whole conversation and works
   out the intent. OpenAI's GPT-5 router decides from "conversation type,
   complexity, tool needs, and explicit intent", not single keywords
   ([GPT-5 system card](https://openai.com/index/gpt-5-system-card)).
   Anthropic advises "the smallest possible set of high-signal tokens"
   ([Effective context engineering](https://www.anthropic.com/research/effective-context-engineering-for-ai-agents)).
2. **Summarize, don't drop.** When a chat nears the 4K-token window, older
   messages are folded into a running summary and the latest 4 stay word for
   word. Apple's on-device model has the same 4,096-token limit and Apple
   recommends a condensed transcript
   ([TN3193](https://developer.apple.com/tutorials/data/documentation/technotes/tn3193-managing-the-on-device-foundation-model-s-context-window.md)).
   OpenAI calls this compaction
   ([guide](https://developers.openai.com/api/docs/guides/compaction)).
3. **Saved memories and past chats are separate.** ChatGPT has "saved
   memories" and "reference chat history"
   ([OpenAI help](https://help.openai.com/en/articles/11146739-how-does-reference-saved-memories-work)).
   Gemini has saved info and past chats
   ([Google help](https://support.google.com/gemini/answer/16413516)).
4. **Search past chats by meaning.** Claude searches past chats with
   retrieval (RAG)
   ([Claude help](https://support.claude.com/en/articles/11817273-using-memory-in-claude)).
   Echo embeds each exchange on the phone with llama.cpp.
5. **Rewrite follow-ups before searching.** "What about hotels?" becomes a
   standalone query first: the standard step in conversational search
   ([CONQRR](https://arxiv.org/abs/2112.08558v3),
   [ChatQA](https://arxiv.org/pdf/2401.10225)).
6. **Few notes, at the start.** At most 8 memories and 3 earlier exchanges,
   placed before the instructions. Models use the start and end of a prompt
   best ([Lost in the Middle](https://aclanthology.org/2024.tacl-1.9/)).
7. **Show sources.** Claude cites the chats it used; Gemini lists "Your saved
   info" under a reply.
8. **Temporary chat.** Like ChatGPT's Temporary Chat
   ([OpenAI help](https://help.openai.com/en/articles/8983136-what-is-chatgpt-temporary-chat)).

## Layout

```
lib/
  main.dart                 startup, theme, first-run routing
  app_scope.dart            hands services to the widgets
  services/
    catalog.dart            the models offered + RAM-based recommendation
    model_manager.dart      download / list / delete (llamadart cache)
    assistant.dart          the llama.cpp engine: load, stream, stop
    agent.dart              query classification, prompt planning, memory commands
    memory_store.dart       long-term memory on disk
    chat_controller.dart    the open chat, typewriter, background learning
    chat_store.dart         conversations on disk
    settings.dart           preferences
  ui/                       theme (dark-first palette), shared widgets
  screens/                  onboarding, chat, drawer, models, settings, memories
```

## Build

```bash
flutter pub get
flutter test
flutter build apk --release --target-platform android-arm64
```

The first build downloads llamadart's prebuilt llama.cpp libraries, so it
needs internet.

**Signing:** release builds are signed with the debug key unless you
provide your own: an `android/release.properties` with `storeFile`,
`storePassword`, `keyAlias` and `keyPassword`, or the environment variables
`LOCAL_AI_UPLOAD_STORE_FILE`, `LOCAL_AI_UPLOAD_STORE_PASSWORD`,
`LOCAL_AI_UPLOAD_KEY_ALIAS` and `LOCAL_AI_UPLOAD_KEY_PASSWORD`. Keys are
git-ignored: never commit them.

**iOS:** the deployment target is already 16.4 (llamadart's minimum), and the
`llamadart_llama_cpp_flutter` companion links the llama.cpp XCFramework. An iOS
build needs a Mac with Xcode (or a macOS CI runner) and an Apple developer
account.

## License

MIT. See [LICENSE](LICENSE).
